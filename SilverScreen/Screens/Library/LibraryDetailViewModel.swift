//
//  LibraryDetailViewModel.swift
//  SilverScreen
//
//  One list. Watched and Watchlist sort from the snapshot saved at add time.
//  Every other list keeps the order the user arranged.
//

import Foundation

@Observable
@MainActor
final class LibraryDetailViewModel {
    private(set) var state: LoadState<LibraryListDetail> = .idle
    var searchText: String = ""
    /// All / Movies / TV. People lists ignore this.
    var mediaFilter: TitleMediaFilter = .all
    private(set) var userScores: [String: SavedUserScore] = [:]
    /// TV progress line under a row title (In Progress episode line or Watched season count).
    private(set) var progressCaptions: [String: String] = [:]
    /// Last completed episode per In Progress TV row — used to open that season scrolled to it.
    private(set) var progressAnchors: [String: TVEpisodeRef] = [:]
    /// Whole-series episode progress per In Progress TV row, for the row's ring. Filled
    /// after the captions, from each show's season list; a show that fails to load has none.
    private(set) var progressRings: [String: EpisodeProgress] = [:]

    let listID: UUID
    private let lists: ListsRepository
    private let annotations: AnnotationsRepository
    let tvWatch: TVWatchRepository?
    /// Season lists for the In Progress rings. Nil leaves rows without a ring.
    private let shows: TVRepository?

    init(
        listID: UUID,
        lists: ListsRepository,
        annotations: AnnotationsRepository,
        tvWatch: TVWatchRepository? = nil,
        shows: TVRepository? = nil
    ) {
        self.listID = listID
        self.lists = lists
        self.annotations = annotations
        self.tvWatch = tvWatch
        self.shows = shows
    }

    var displayedEntries: [ListEntry] {
        guard case .loaded(let detail, _) = state else { return [] }
        let filter = showsMediaFilter ? mediaFilter : .all
        return LibraryQuery.entries(detail.entries, matching: searchText, filter: filter)
    }

    /// All / Movies / TV picker. Hidden on People lists and on In Progress, which only holds TV.
    var showsMediaFilter: Bool {
        guard case .loaded(let detail, _) = state else { return false }
        return detail.list.segment == .moviesAndTV && detail.list.system != .inProgress
    }

    /// Dragging is off for system lists and while a filter is hiding rows.
    var allowsReorder: Bool {
        guard case .loaded(let detail, _) = state, detail.list.system == nil else { return false }
        return !detail.entries.isEmpty && displayedEntries.count == detail.entries.count
    }

    func load() async {
        if case .loaded(let current, _) = state {
            state = .loaded(current, activity: .refreshing)
        } else if case .empty = state {
        } else {
            state = .loading
        }
        do {
            let snapshot = try await lists.snapshot()
            guard let list = snapshot.lists.first(where: { $0.id == listID }) else {
                state = .empty
                userScores = [:]
                progressCaptions = [:]
                progressAnchors = [:]
                return
            }
            let entries = LibraryOrdering.displayed(snapshot.entries, list: list)
            state = .loaded(LibraryListDetail(list: list, entries: entries))
            await reloadScores(entries)
            await reloadProgressCaptions(list: list, entries: entries)
        } catch is CancellationError {
            return
        } catch let error as AppError {
            fail(with: error)
        } catch {
            fail(with: .unknown)
        }
    }

    func setSort(_ sort: LibrarySort) async {
        do {
            try await lists.setSort(sort, listID: listID)
            await load()
        } catch is CancellationError {
            return
        } catch {
            fail(with: .persistence)
        }
    }

    /// Whether removing `entry` here means removing its watches, not just a list row: a
    /// title is watched exactly when it has a watch, so it cannot leave Watched alone.
    func removesWatches(_ entry: ListEntry) -> Bool {
        guard case .loaded(let detail, _) = state else { return false }
        switch entry.kind {
            case .movie: return detail.list.system == .watched
            case .tv: return tvWatch != nil && (detail.list.system == .watched || detail.list.system == .inProgress)
            case .person: return false
        }
    }

    /// Removes every watch of the show and takes it off Watched and In Progress. The
    /// outcome carries the Undo. Nil after a failure, which shows on the list.
    func removeShowWatches(_ entry: ListEntry) async -> TVWatchOutcome? {
        guard let tvWatch else { return nil }
        do {
            let outcome = try await tvWatch.clearSeries(seriesID: entry.itemID, draft: entry.listItem())
            await load()
            return outcome
        } catch is CancellationError {
            return nil
        } catch {
            fail(with: .persistence)
            return nil
        }
    }

    /// Shows a failed watch removal the view ran through the toast.
    func noteRemovalFailed() {
        fail(with: .persistence)
    }

    func remove(_ entry: ListEntry) async -> MembershipChange? {
        do {
            let change = try await lists.remove(itemKey: entry.itemKey, listID: listID)
            await load()
            return change
        } catch is CancellationError {
            return nil
        } catch {
            fail(with: .persistence)
            return nil
        }
    }

    func moveEntries(from source: IndexSet, to destination: Int) async {
        guard allowsReorder else { return }
        do {
            try await lists.moveEntries(listID: listID, fromOffsets: source, toOffset: destination)
            await load()
        } catch is CancellationError {
            return
        } catch {
            fail(with: .persistence)
        }
    }

    /// Destination for a list row. In Progress TV opens the season scrolled one episode
    /// above the last watched (so last watched sits under a bit of context; Next up below that).
    func route(for entry: ListEntry) -> Route {
        switch entry.kind {
            case .movie:
                return .movieDetail(id: entry.itemID)
            case .person:
                return .person(id: entry.itemID)
            case .tv:
                if case .loaded(let detail, _) = state,
                   detail.list.system == .inProgress,
                   let last = progressAnchors[entry.itemKey] {
                    return .tvSeason(
                        seriesID: entry.itemID,
                        seriesName: entry.title,
                        seasonNumber: last.seasonNumber,
                        seriesSnapshot: SeriesListSnapshot(entry: entry),
                        scrollToEpisodeNumber: max(1, last.episodeNumber - 1)
                    )
                }
                return .tvSeries(id: entry.itemID)
        }
    }

    private func reloadScores(_ entries: [ListEntry]) async {
        let scores = await annotations.formattedScores()
        var mapped: [String: SavedUserScore] = [:]
        for entry in entries {
            let key: AnnotationKey? = switch entry.kind {
                case .movie: .movie(entry.itemID)
                case .tv: .series(entry.itemID)
                case .person: nil
            }
            if let key, let score = scores[key] {
                mapped[entry.itemKey] = score
            }
        }
        userScores = mapped
    }

    private func reloadProgressCaptions(list: LibraryList, entries: [ListEntry]) async {
        guard let tvWatch else {
            progressCaptions = [:]
            progressAnchors = [:]
            progressRings = [:]
            return
        }
        let tvEntries = entries.filter { $0.kind == .tv }
        guard !tvEntries.isEmpty else {
            progressCaptions = [:]
            progressAnchors = [:]
            progressRings = [:]
            return
        }
        do {
            let states = try await tvWatch.states(for: tvEntries.map(\.itemID))
            var captions: [String: String] = [:]
            var anchors: [String: TVEpisodeRef] = [:]
            for entry in tvEntries {
                guard let state = states[entry.itemID] else { continue }
                switch list.system {
                    case .inProgress:
                        if let subtitle = state.progressSubtitle {
                            captions[entry.itemKey] = subtitle
                        }
                        if let last = state.lastCompleted {
                            anchors[entry.itemKey] = last
                        }
                    case .watched:
                        if let caption = state.watchedSeasonCaption {
                            captions[entry.itemKey] = caption
                        } else {
                            captions[entry.itemKey] = String(localized: "Complete", comment: "Caption for a show the user has watched every season of")
                        }
                    case .watchlist, nil:
                        break
                }
            }
            progressCaptions = captions
            progressAnchors = anchors
            if list.system == .inProgress {
                progressRings = await rings(for: tvEntries, states: states)
            } else {
                progressRings = [:]
            }
        } catch {
            progressCaptions = [:]
            progressAnchors = [:]
            progressRings = [:]
        }
    }

    /// Fetches each show's season list in parallel and measures the ledger against it.
    private func rings(
        for entries: [ListEntry],
        states: [Int: TVSeriesWatchState]
    ) async -> [String: EpisodeProgress] {
        guard let shows else { return [:] }
        let work = entries.compactMap { entry in states[entry.itemID].map { (entry.itemKey, $0) } }
        return await withTaskGroup(of: (String, EpisodeProgress)?.self) { group in
            for (key, state) in work {
                group.addTask {
                    guard let seasons = try? await shows.seriesCatalog(id: state.seriesID).seasons else {
                        return nil
                    }
                    let progress = state.episodeProgress(against: seasons)
                    return progress.total > 0 ? (key, progress) : nil
                }
            }
            var rings: [String: EpisodeProgress] = [:]
            for await result in group {
                if let (key, progress) = result { rings[key] = progress }
            }
            return rings
        }
    }

    private func fail(with error: AppError) {
        if case .loaded(let current, _) = state {
            state = .loaded(current, activity: .failed(error))
        } else {
            state = .failed(error)
        }
    }
}

/// A list and its entries already in display order.
struct LibraryListDetail: Sendable, Equatable {
    var list: LibraryList
    var entries: [ListEntry]
}
