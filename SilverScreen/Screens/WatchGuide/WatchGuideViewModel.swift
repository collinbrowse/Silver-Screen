//
//  WatchGuideViewModel.swift
//  SilverScreen
//
//  Turns a bundled guide plus the person's library (Watched list and episode
//  ledger) into rows and progress. Order and Hide Watched only re-sort what is
//  already loaded, so neither shows a spinner.
//

import Foundation

@Observable
@MainActor
final class WatchGuideViewModel {
    private(set) var state: LoadState<WatchGuideContent> = .idle
    /// Whether the guide is in the Library, for the toolbar's plus / checkmark.
    private(set) var isInLibrary: Bool

    private let guideID: String
    private let guides: WatchGuidesRepository
    private let tvWatch: TVWatchRepository
    private let listsIndex: ListsIndex
    private let now: () -> Date
    private var guide: WatchGuide?
    /// Completed episodes by series id, from the last ledger read.
    private var completedEpisodes: [Int: [TVEpisodeRef]] = [:]
    /// Story order on open. Release order lasts only while this screen is up.
    private var order: WatchGuideOrder
    private var hidesWatched: Bool
    /// The full guide on open (marketing captures may ask for Essentials). A change
    /// lasts only while this screen is up.
    private var scope: WatchGuideScope

    init(
        guideID: String,
        guides: WatchGuidesRepository,
        tvWatch: TVWatchRepository,
        listsIndex: ListsIndex,
        scope: WatchGuideScope = .all,
        now: @escaping () -> Date = Date.init
    ) {
        self.guideID = guideID
        self.guides = guides
        self.tvWatch = tvWatch
        self.listsIndex = listsIndex
        self.now = now
        self.order = .story
        self.hidesWatched = false
        self.scope = scope
        self.isInLibrary = guides.isInLibrary(id: guideID)
    }

    /// The toolbar's plus / checkmark: adds the guide to the Library, or takes it out. Adding brings
    /// back a guide the person removed earlier.
    func toggleLibrary() {
        if isInLibrary {
            guides.removeFromLibrary(id: guideID)
        } else {
            guides.addToLibrary(id: guideID)
        }
        isInLibrary = guides.isInLibrary(id: guideID)
    }

    var navigationTitle: String { guide?.title ?? String(localized: "Watch Guide") }

    /// First load. A guide id the catalog no longer has shows the empty state.
    func load() async {
        guard case .idle = state else { return }
        guard let guide = guides.guide(id: guideID) else {
            state = .empty
            return
        }
        self.guide = guide
        state = .loading
        await refresh()
    }

    /// Re-reads the episode ledger and the Watched list, keeping the list on screen.
    /// A ledger failure keeps movie progress and reports a soft failure.
    func refresh() async {
        guard let guide else { return }
        let seriesIDs = Array(Set(guide.entries.compactMap(\.work.seriesID)))
        var failure: AppError?
        do {
            let states = try await tvWatch.states(for: seriesIDs)
            completedEpisodes = states.mapValues(\.completed)
        } catch is CancellationError {
            return
        } catch {
            failure = .persistence
        }
        publish(activity: failure.map { .failed($0) } ?? .none)
    }

    func setOrder(_ newOrder: WatchGuideOrder) {
        guard newOrder != order else { return }
        order = newOrder
        publish(activity: .none)
    }

    func setScope(_ newScope: WatchGuideScope) {
        guard newScope != scope else { return }
        scope = newScope
        publish(activity: .none)
    }

    func setHidesWatched(_ hides: Bool) {
        guard hides != hidesWatched else { return }
        hidesWatched = hides
        publish(activity: .none)
    }

    /// Turns Essentials Only and Hide Watched off. Order stays as chosen.
    func clearFilters() {
        guard scope != .all || hidesWatched else { return }
        scope = .all
        hidesWatched = false
        publish(activity: .none)
    }

    /// Re-stamps rows after a row eye changes the Watched list.
    func watchedListChanged() {
        publish(activity: .none)
    }

    func noteListSaveFailed() {
        guard case .loaded(let content, _) = state else { return }
        state = .loaded(content, activity: .failed(.persistence))
    }

    private func publish(activity: LoadActivity) {
        guard let guide else { return }
        state = .loaded(
            Self.content(
                guide: guide,
                order: order,
                scope: scope,
                hidesWatched: hidesWatched,
                isMovieWatched: { [listsIndex] id in
                    listsIndex.isOnWatched(ListEntry.itemKey(id: id, kind: .movie))
                },
                completedEpisodes: completedEpisodes,
                now: now()
            ),
            activity: activity
        )
    }

    /// Builds the screen payload. Static and synchronous so tests can check ordering,
    /// filtering, and progress without a store.
    static func content(
        guide: WatchGuide,
        order: WatchGuideOrder,
        scope: WatchGuideScope = .all,
        hidesWatched: Bool,
        isMovieWatched: (Int) -> Bool,
        completedEpisodes: [Int: [TVEpisodeRef]],
        now: Date
    ) -> WatchGuideContent {
        let scope: WatchGuideScope = guide.hasEssentials ? scope : .all
        let ordered = guide.entries(in: order).filter { scope == .all || $0.isEssential }
        var rows: [WatchGuideRow] = []
        var watchedCount = 0
        var minutesLeft = 0
        for (index, entry) in ordered.enumerated() {
            let status = WatchGuideEntryStatus.of(
                entry,
                isMovieWatched: isMovieWatched,
                completedEpisodes: completedEpisodes
            )
            if status == .watched { watchedCount += 1 }
            minutesLeft += status.minutesLeft(of: entry)
            rows.append(row(for: entry, number: index + 1, status: status, scope: scope, now: now))
        }
        let upNext = rows.first { !$0.isWatched && $0.isReleased }
        return WatchGuideContent(
            title: guide.title,
            tagline: guide.tagline,
            releaseLine: releaseLine(for: guide.target, now: now),
            posterPath: guide.target.posterPath,
            targetRoute: .movieDetail(id: guide.target.movieID),
            order: order,
            scope: scope,
            essentialsToggleLabel: guide.hasEssentials
                ? String(localized: "Essentials Only (\(guide.entries.filter(\.isEssential).count))")
                : nil,
            hidesWatched: hidesWatched,
            viewLine: viewLine(order: order, scope: scope, hidesWatched: hidesWatched),
            progress: WatchGuideProgress(watched: watchedCount, total: ordered.count, minutesLeft: minutesLeft),
            upNext: upNext,
            rows: hidesWatched ? rows.filter { !$0.isWatched } : rows,
            orderFootnote: scope == .essentials
                ? footnote(for: order) + " " + String(
                    localized: "Essentials are Silver Screen's pick of the titles that move the story into \(guide.target.title)."
                )
                : footnote(for: order)
        )
    }

    private static func row(
        for entry: WatchGuideEntry,
        number: Int,
        status: WatchGuideEntryStatus,
        scope: WatchGuideScope,
        now: Date
    ) -> WatchGuideRow {
        let isReleased = entry.releaseDate.map { WatchGuide.hasArrived($0, now: now) } ?? false
        var detail: [String] = []
        var statusLine: String?
        var episodeProgress: EpisodeProgress?
        switch entry.work {
            case .movie:
                if let year = DisplayDate.year(entry.releaseDate) { detail.append(year) }
                if entry.runtimeMinutes > 0 { detail.append(runtime(entry.runtimeMinutes)) }
            case .season(_, let seasonNumber, let episodeCount):
                detail.append(String(localized: "Season \(seasonNumber)"))
                if episodeCount > 0 {
                    detail.append(
                        episodeCount == 1 ? String(localized: "1 episode") : String(localized: "\(episodeCount) episodes")
                    )
                }
                switch status {
                    case .partial(let watched, let total):
                        statusLine = String(localized: "\(watched) of \(total) episodes watched")
                        episodeProgress = EpisodeProgress(watched: watched, total: total)
                    case .watched:
                        episodeProgress = EpisodeProgress(watched: episodeCount, total: episodeCount)
                    case .unwatched:
                        episodeProgress = EpisodeProgress(watched: 0, total: episodeCount)
                }
        }
        if !isReleased {
            statusLine = entry.releaseDate.map { String(localized: "Coming \(DisplayDate.day($0))") }
                ?? String(localized: "Release date to be announced")
        }
        return WatchGuideRow(
            id: entry.id,
            number: number,
            title: entry.title,
            detailLine: detail.joined(separator: " · "),
            statusLine: statusLine,
            essentialNote: scope == .essentials ? entry.essentialNote : nil,
            isWatched: status == .watched,
            isReleased: isReleased,
            imagePath: entry.posterPath,
            route: entry.route,
            movieDraft: entry.movieListDraft,
            episodeProgress: episodeProgress
        )
    }

    private static func releaseLine(for target: WatchGuideTarget, now: Date) -> String? {
        guard let date = target.releaseDate else { return nil }
        let day = DisplayDate.day(date)
        return WatchGuide.hasArrived(date, now: now)
            ? String(localized: "Released \(day)")
            : String(localized: "In theaters \(day)")
    }

    /// "2h 6m", or "45m" under an hour.
    static func runtime(_ minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return String(localized: "\(rest)m") }
        return rest == 0 ? String(localized: "\(hours)h") : String(localized: "\(hours)h \(rest)m")
    }

    private static func viewLine(order: WatchGuideOrder, scope: WatchGuideScope, hidesWatched: Bool) -> String {
        var parts = [order.title]
        if scope == .essentials { parts.append(String(localized: "Essentials")) }
        if hidesWatched { parts.append(String(localized: "Hiding watched")) }
        return parts.joined(separator: " · ")
    }

    private static func footnote(for order: WatchGuideOrder) -> String {
        switch order {
            case .release:
                return String(localized: "Release order follows each film's premiere and each season's first episode.")
            case .story:
                return String(
                    localized: "Story order follows the studio's published timeline. Silver Screen places titles the studio hasn't placed."
                )
        }
    }
}
