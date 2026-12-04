//
//  LibraryHomeViewModel.swift
//  SilverScreen
//

import Foundation

/// Library tab root: one segment, then the lists in it. Search matches a list name or a member title.
@Observable
@MainActor
final class LibraryHomeViewModel {
    private(set) var state: LoadState<LibrarySnapshot> = .idle
    var segment: LibrarySegment = .moviesAndTV
    var searchText: String = ""
    var nameError: String?

    /// Watch guides in the Library, refreshed with each load. Read through `displayedGuides`.
    private(set) var guideRows: [LibraryGuideRow] = []
    /// Which list each guide follows in the custom section. See `LibraryCustomRow.merged`.
    private var libraryOrder: [String] = []

    private let lists: ListsRepository
    private let watchGuides: WatchGuidesRepository

    init(lists: ListsRepository, watchGuides: WatchGuidesRepository = WatchGuidesRepository(guides: [])) {
        self.lists = lists
        self.watchGuides = watchGuides
    }

    /// Guides shown among the custom lists: Movies & TV only, filtered by Find list.
    var displayedGuides: [LibraryGuideRow] {
        guard segment == .moviesAndTV else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return guideRows }
        return guideRows.filter { FuzzyTextMatch.matches(query: query, candidate: $0.title) }
    }

    /// Takes a guide out of the Library. It does not come back on its own.
    func removeGuide(_ row: LibraryGuideRow) {
        watchGuides.removeFromLibrary(id: row.id)
        guideRows.removeAll { $0.id == row.id }
    }

    var displayedLists: [LibraryList] {
        guard case .loaded(let snapshot, _) = state else { return [] }
        return LibraryQuery.lists(in: segment, snapshot: snapshot, matching: searchText)
    }

    /// The custom section: the person's lists with their watch guides among them.
    var displayedCustomRows: [LibraryCustomRow] {
        LibraryCustomRow.merged(
            lists: displayedLists.filter { !$0.isSystem },
            guides: displayedGuides,
            savedOrder: libraryOrder
        )
    }

    /// Dragging is off while Find list is hiding a custom row or guide.
    var canReorderLists: Bool {
        guard case .loaded(let snapshot, _) = state else { return false }
        let allCustom = snapshot.lists(in: segment).filter { !$0.isSystem }
        let shownCustom = displayedLists.filter { !$0.isSystem }
        let allGuides = segment == .moviesAndTV ? guideRows.count : 0
        return allCustom.count + allGuides > 0
            && shownCustom.count == allCustom.count
            && displayedGuides.count == allGuides
    }

    /// The Movies & TV segment holds no titles yet, so the Library offers onboarding again.
    /// Hidden while Find list has text, since the rows below are then search results.
    var showsGetStarted: Bool {
        guard segment == .moviesAndTV,
              searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              case .loaded(let snapshot, _) = state else { return false }
        let listIDs = Set(snapshot.lists(in: .moviesAndTV).map(\.id))
        return !snapshot.entries.contains { listIDs.contains($0.listID) }
    }

    /// The screen a list row opens.
    func route(for list: LibraryList) -> Route {
        .libraryList(id: list.id)
    }

    func membershipCount(for listID: UUID) -> Int {
        guard case .loaded(let snapshot, _) = state else { return 0 }
        return snapshot.entries.filter { $0.listID == listID }.count
    }

    /// Icon for Watched and Watchlist. Up to four images for a custom list.
    func artwork(for list: LibraryList) -> LibraryListArtwork {
        let entries: [ListEntry]
        if case .loaded(let snapshot, _) = state {
            entries = snapshot.entries
        } else {
            entries = []
        }
        return LibraryListArtwork.cover(for: list, entries: entries)
    }

    func load() async {
        if case .loaded(let current, _) = state {
            state = .loaded(current, activity: .refreshing)
        } else if case .empty = state {
            // Keep the empty state while the next read is in flight.
        } else {
            state = .loading
        }
        do {
            let snapshot = try await lists.snapshot()
            guideRows = Self.guideRows(for: snapshot, in: watchGuides)
            libraryOrder = watchGuides.libraryOrder
            state = .loaded(snapshot)
        } catch is CancellationError {
            return
        } catch let error as AppError {
            fail(with: error)
        } catch {
            fail(with: .unknown)
        }
    }

    /// Creates an empty list in the current segment. Name rejections leave the dialog open.
    func createList(named raw: String) async -> Bool {
        do {
            _ = try await lists.createList(name: raw, segment: segment)
            nameError = nil
            await load()
            return true
        } catch let error as ListEditError where error.isNameRejection {
            nameError = error.message
            return false
        } catch is CancellationError {
            return false
        } catch {
            fail(with: .persistence)
            return false
        }
    }

    func rename(_ list: LibraryList, to raw: String) async -> Bool {
        do {
            try await lists.renameList(id: list.id, name: raw)
            nameError = nil
            await load()
            return true
        } catch let error as ListEditError where error.isNameRejection {
            nameError = error.message
            return false
        } catch is CancellationError {
            return false
        } catch {
            fail(with: .persistence)
            return false
        }
    }

    func delete(_ list: LibraryList) async {
        do {
            try await lists.deleteList(id: list.id)
            await load()
        } catch is CancellationError {
            return
        } catch {
            fail(with: .persistence)
        }
    }

    /// Drags rows in the custom section, guides included. Guides' places are saved with
    /// the guide preferences; lists move in the lists store as before.
    func moveCustomRows(from source: IndexSet, to destination: Int) async {
        guard canReorderLists else { return }
        let rows = displayedCustomRows
        var moved = rows
        moved.move(fromOffsets: source, toOffset: destination)
        let newOrder = moved.map(\.id)

        // The same move counted over lists alone, which is what the lists store keeps.
        let listOffsets = rows.indices.filter { !rows[$0].isGuide }
        let listSource = IndexSet(source.compactMap { listOffsets.firstIndex(of: $0) })
        guard !listSource.isEmpty else {
            saveGuideOrder(newOrder)
            return
        }
        let listDestination = listOffsets.filter { $0 < destination }.count
        do {
            try await lists.moveLists(in: segment, fromOffsets: listSource, toOffset: listDestination)
            // Saved only once the lists moved, so a failed move leaves guides where they were.
            saveGuideOrder(newOrder)
            await load()
        } catch is CancellationError {
            return
        } catch {
            fail(with: .persistence)
        }
    }

    /// Remembers where guides sit. Guides live only in Movies & TV, so a drag in
    /// People, whose rows hold no guide tokens, must not overwrite their places.
    private func saveGuideOrder(_ order: [String]) {
        guard segment == .moviesAndTV else { return }
        libraryOrder = order
        watchGuides.setLibraryOrder(order)
    }

    /// Adds any guide with a watched title, then lists every guide in the Library.
    private static func guideRows(for snapshot: LibrarySnapshot, in guides: WatchGuidesRepository) -> [LibraryGuideRow] {
        let watchedListIDs = Set(
            snapshot.lists.filter { $0.system == .watched || $0.system == .inProgress }.map(\.id)
        )
        let watchedKeys = Set(snapshot.entries.filter { watchedListIDs.contains($0.listID) }.map(\.itemKey))
        return guides
            .libraryGuides { LibraryGuideRow.hasWatchedAny(of: $0, watchedKeys: watchedKeys) }
            .map(LibraryGuideRow.init(guide:))
    }

    private func fail(with error: AppError) {
        if case .loaded(let current, _) = state {
            state = .loaded(current, activity: .failed(error))
        } else {
            state = .failed(error)
        }
    }
}
