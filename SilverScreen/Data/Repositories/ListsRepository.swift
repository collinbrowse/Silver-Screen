//
//  ListsRepository.swift
//  SilverScreen
//
//  Personal library. Watched, In Progress, and Watchlist are created the first
//  time the library is read. favorites.json is not imported. Writes run one at
//  a time so two adds cannot clobber each other.
//

import Foundation

/// A list that was just created, plus the membership change when it started with a title.
struct ListCreation: Sendable, Equatable {
    let list: LibraryList
    let change: MembershipChange?
}

/// What `importList` did: the list it filled, whether it made that list, and how many titles it added.
struct ListImport: Sendable, Equatable {
    let list: LibraryList
    let created: Bool
    let added: Int
}

actor ListsRepository {
    private let store: any ListsStore
    private let logger: any AppLogging
    private let index: ListsIndex
    private let analytics: any AnalyticsClient
    private var cached: LibrarySnapshot?
    private var loadTask: Task<LibrarySnapshot, Error>?
    /// Tail of the serialized write chain. See `serializeWrite`.
    private var writeBarrier: Task<Void, Never>?

    @MainActor
    init(
        store: any ListsStore,
        logger: any AppLogging,
        index: ListsIndex = ListsIndex(),
        analytics: any AnalyticsClient = DisabledAnalytics()
    ) {
        self.store = store
        self.logger = logger
        self.index = index
        self.analytics = analytics
    }

    /// Reads persistence into the shared index. Call once at launch; later calls hit the cache.
    func loadIndex() async throws {
        _ = try await loadCache()
    }

    func snapshot() async throws -> LibrarySnapshot {
        try await loadCache()
    }

    /// Adds the title, or removes it when it is already on the list.
    func toggle(draft: ListItemDraft, listID: UUID, at date: Date = Date()) async throws -> MembershipChange {
        try await serializeWrite { [self] in
            try await performToggle(draft: draft, listID: listID, at: date)
        }
    }

    func add(draft: ListItemDraft, listID: UUID, at date: Date = Date()) async throws -> MembershipChange {
        try await serializeWrite { [self] in
            try await performAdd(draft: draft, listID: listID, at: date)
        }
    }

    /// Puts a title on Watched. A title already there keeps its row and date.
    /// Watchlist and In Progress membership for that title are removed.
    func addToWatched(
        _ draft: ListItemDraft,
        at date: Date = Date(),
        messageOverride: String? = nil
    ) async throws -> MembershipChange {
        try await serializeWrite { [self] in
            let snapshot = try await loadCache()
            guard let watched = snapshot.list(.watched) else {
                throw ListEditError.missingList
            }
            return try await performAdd(
                draft: draft,
                listID: watched.id,
                at: date,
                messageOverride: messageOverride
            )
        }
    }

    /// Puts a TV series on In Progress. Removes it from Watched and Watchlist.
    /// Movies and people are rejected — In Progress is TV-only.
    func addToInProgress(
        _ draft: ListItemDraft,
        at date: Date = Date(),
        messageOverride: String? = nil
    ) async throws -> MembershipChange {
        try await serializeWrite { [self] in
            let snapshot = try await loadCache()
            guard let inProgress = snapshot.list(.inProgress) else {
                throw ListEditError.missingList
            }
            return try await performAdd(
                draft: draft,
                listID: inProgress.id,
                at: date,
                messageOverride: messageOverride
            )
        }
    }

    /// Fills empty snapshot fields on every list that already has this title.
    /// Non-empty draft fields also refresh stale values (for example a new poster path).
    func enrich(draft: ListItemDraft) async throws {
        try await serializeWrite { [self] in
            try await performEnrich(draft: draft)
        }
    }

    func remove(itemKey: String, listID: UUID) async throws -> MembershipChange {
        try await serializeWrite { [self] in
            try await performRemove(itemKey: itemKey, listID: listID)
        }
    }

    /// Reverses an add or removal. An add to Watched also puts back the Watchlist row it displaced.
    func undo(_ change: MembershipChange) async throws {
        try await serializeWrite { [self] in
            try await performUndo(change)
        }
    }

    /// Creates a custom list. Pass `adding` to put that title at the top in the same write.
    @discardableResult
    func createList(
        name: String,
        segment: LibrarySegment,
        adding draft: ListItemDraft? = nil,
        at date: Date = Date()
    ) async throws -> ListCreation {
        try await serializeWrite { [self] in
            try await performCreate(name: name, segment: segment, adding: draft, at: date)
        }
    }

    /// Fills a custom Movies & TV list from an import, in one write. Reuses the custom list
    /// whose name matches (ignoring case and accents) so importing again only adds what is
    /// missing; otherwise creates it. A name that is taken by a system list (Watchlist)
    /// gets " (Letterboxd)" added. New titles go below the ones already on the list, in
    /// `drafts` order; titles already on it stay where they are.
    func importList(named name: String, drafts: [ListItemDraft], at date: Date = Date()) async throws -> ListImport {
        try await serializeWrite { [self] in
            try await performImportList(named: name, drafts: drafts, at: date)
        }
    }

    func renameList(id: UUID, name: String) async throws {
        try await serializeWrite { [self] in
            try await performRename(id: id, name: name)
        }
    }

    func deleteList(id: UUID) async throws {
        try await serializeWrite { [self] in
            try await performDelete(id: id)
        }
    }

    /// Reorders custom lists in one segment. Offsets refer to the custom lists only.
    func moveLists(in segment: LibrarySegment, fromOffsets source: IndexSet, toOffset destination: Int) async throws {
        try await serializeWrite { [self] in
            try await performMoveLists(in: segment, fromOffsets: source, toOffset: destination)
        }
    }

    /// Remembers a sort on Watched or Watchlist. Custom lists keep manual order.
    func setSort(_ sort: LibrarySort, listID: UUID) async throws {
        try await serializeWrite { [self] in
            try await performSetSort(sort, listID: listID)
        }
    }

    /// Rewrites manual order. Offsets refer to the list's current position order. System lists ignore this.
    func moveEntries(listID: UUID, fromOffsets source: IndexSet, toOffset destination: Int) async throws {
        try await serializeWrite { [self] in
            try await performMoveEntries(listID: listID, fromOffsets: source, toOffset: destination)
        }
    }

    // MARK: - Write serialization

    /// Runs `work` strictly after any previously enqueued mutation so a save cannot
    /// overwrite a membership the previous write had not finished persisting.
    private func serializeWrite<T: Sendable>(
        _ work: @Sendable @escaping () async throws -> T
    ) async throws -> T {
        let previous = writeBarrier
        let task = Task<T, Error> {
            _ = await previous?.value
            return try await work()
        }
        writeBarrier = Task { _ = try? await task.value }
        return try await task.value
    }

    // MARK: - Mutations

    private func performToggle(draft: ListItemDraft, listID: UUID, at date: Date) async throws -> MembershipChange {
        let snapshot = try await loadCache()
        if snapshot.entries.contains(where: { $0.listID == listID && $0.itemKey == draft.itemKey }) {
            return try await performRemove(itemKey: draft.itemKey, listID: listID)
        }
        return try await performAdd(draft: draft, listID: listID, at: date)
    }

    private func performAdd(
        draft: ListItemDraft,
        listID: UUID,
        at date: Date,
        messageOverride: String? = nil
    ) async throws -> MembershipChange {
        var snapshot = try await loadCache()
        guard let list = snapshot.lists.first(where: { $0.id == listID }) else {
            throw ListEditError.missingList
        }
        guard draft.kind.segment == list.segment else {
            throw ListEditError.wrongSegment
        }
        // In Progress is TV-only on every path, not just `addToInProgress`.
        guard list.system != .inProgress || draft.kind == .tv else {
            throw ListEditError.wrongSegment
        }
        if snapshot.entries.contains(where: { $0.listID == listID && $0.itemKey == draft.itemKey }) {
            try await performEnrich(draft: draft)
            return MembershipChange(
                action: .unchanged,
                listID: list.id,
                listName: list.displayName,
                itemKey: draft.itemKey,
                restores: [],
                removed: nil,
                messageOverride: messageOverride
            )
        }

        var restores: [ListEntry] = []
        switch list.system {
            case .watched:
                if let watchlist = snapshot.list(.watchlist) {
                    let removal = Self.removing(
                        itemKey: draft.itemKey,
                        listID: watchlist.id,
                        from: snapshot.entries
                    )
                    snapshot.entries = removal.entries
                    if let removed = removal.removed { restores.append(removed) }
                }
                if let inProgress = snapshot.list(.inProgress) {
                    let removal = Self.removing(
                        itemKey: draft.itemKey,
                        listID: inProgress.id,
                        from: snapshot.entries
                    )
                    snapshot.entries = removal.entries
                    if let removed = removal.removed { restores.append(removed) }
                }
            case .inProgress:
                if let watched = snapshot.list(.watched) {
                    let removal = Self.removing(
                        itemKey: draft.itemKey,
                        listID: watched.id,
                        from: snapshot.entries
                    )
                    snapshot.entries = removal.entries
                    if let removed = removal.removed { restores.append(removed) }
                }
                if let watchlist = snapshot.list(.watchlist) {
                    let removal = Self.removing(
                        itemKey: draft.itemKey,
                        listID: watchlist.id,
                        from: snapshot.entries
                    )
                    snapshot.entries = removal.entries
                    if let removed = removal.removed { restores.append(removed) }
                }
            case .watchlist, nil:
                break
        }

        snapshot.entries = Self.prepending(draft, listID: list.id, at: date, to: snapshot.entries)
        try await persist(snapshot)
        if list.system == .watchlist {
            analytics.send(.titleAddedToWatchlist)
        }
        return MembershipChange(
            action: .added,
            listID: list.id,
            listName: list.displayName,
            itemKey: draft.itemKey,
            restores: restores,
            removed: nil,
            messageOverride: messageOverride
        )
    }

    private func performEnrich(draft: ListItemDraft) async throws {
        var snapshot = try await loadCache()
        var didChange = false
        snapshot.entries = snapshot.entries.map { entry in
            guard entry.itemKey == draft.itemKey,
                  let updated = entry.mergingSnapshot(from: draft) else {
                return entry
            }
            didChange = true
            return updated
        }
        guard didChange else { return }
        try await persist(snapshot)
    }

    private func performRemove(itemKey: String, listID: UUID) async throws -> MembershipChange {
        var snapshot = try await loadCache()
        guard let list = snapshot.lists.first(where: { $0.id == listID }) else {
            throw ListEditError.missingList
        }
        let removal = Self.removing(itemKey: itemKey, listID: listID, from: snapshot.entries)
        guard let removed = removal.removed else {
            return MembershipChange(
                action: .unchanged,
                listID: list.id,
                listName: list.displayName,
                itemKey: itemKey,
                restores: [],
                removed: nil
            )
        }
        snapshot.entries = removal.entries
        try await persist(snapshot)
        return MembershipChange(
            action: .removed,
            listID: list.id,
            listName: list.displayName,
            itemKey: itemKey,
            restores: [],
            removed: removed
        )
    }

    private func performUndo(_ change: MembershipChange) async throws {
        guard change.action != .unchanged else { return }
        var snapshot = try await loadCache()
        switch change.action {
            case .added:
                snapshot.entries = Self.removing(
                    itemKey: change.itemKey,
                    listID: change.listID,
                    from: snapshot.entries
                ).entries
                for restore in change.restores {
                    snapshot.entries = Self.inserting(restore, into: snapshot.entries)
                }
            case .removed:
                if let removed = change.removed {
                    snapshot.entries = Self.inserting(removed, into: snapshot.entries)
                }
            case .unchanged:
                return
        }
        try await persist(snapshot)
    }

    private func performCreate(
        name: String,
        segment: LibrarySegment,
        adding draft: ListItemDraft?,
        at date: Date
    ) async throws -> ListCreation {
        var snapshot = try await loadCache()
        if let draft, draft.kind.segment != segment {
            throw ListEditError.wrongSegment
        }
        let trimmed = try Self.validatedName(name, segment: segment, lists: snapshot.lists, excluding: nil)
        let position = (snapshot.lists
            .filter { $0.segment == segment && !$0.isSystem }
            .map(\.position)
            .max() ?? -1) + 1
        let list = LibraryList(
            id: UUID(),
            name: trimmed,
            segment: segment,
            system: nil,
            sort: .dateAdded,
            position: position
        )
        snapshot.lists.append(list)
        var change: MembershipChange?
        if let draft {
            snapshot.entries = Self.prepending(draft, listID: list.id, at: date, to: snapshot.entries)
            change = MembershipChange(
                action: .added,
                listID: list.id,
                listName: list.displayName,
                itemKey: draft.itemKey,
                restores: [],
                removed: nil
            )
        }
        try await persist(snapshot)
        analytics.send(.listCreated)
        return ListCreation(list: list, change: change)
    }

    private func performImportList(named raw: String, drafts: [ListItemDraft], at date: Date) async throws -> ListImport {
        var snapshot = try await loadCache()
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ListEditError.emptyName }
        let name = Self.isReservedMovieTVName(trimmed) ? "\(trimmed) (Letterboxd)" : trimmed
        var created = false
        let list: LibraryList
        if let existing = snapshot.lists.first(where: { candidate in
            candidate.segment == .moviesAndTV && !candidate.isSystem
                && candidate.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }) {
            list = existing
        } else {
            let position = (snapshot.lists
                .filter { $0.segment == .moviesAndTV && !$0.isSystem }
                .map(\.position)
                .max() ?? -1) + 1
            list = LibraryList(id: UUID(), name: name, segment: .moviesAndTV, system: nil, sort: .dateAdded, position: position)
            snapshot.lists.append(list)
            created = true
        }
        var keys = Set(snapshot.entries.filter { $0.listID == list.id }.map(\.itemKey))
        var next = (snapshot.entries.filter { $0.listID == list.id }.map(\.position).max() ?? -1) + 1
        var added = 0
        for draft in drafts where draft.kind.segment == .moviesAndTV && keys.insert(draft.itemKey).inserted {
            snapshot.entries.append(ListEntry(listID: list.id, draft: draft, addedAt: date, position: next))
            next += 1
            added += 1
        }
        guard created || added > 0 else {
            return ListImport(list: list, created: false, added: 0)
        }
        try await persist(snapshot)
        if created {
            analytics.send(.listCreated)
        }
        return ListImport(list: list, created: created, added: added)
    }

    private func performRename(id: UUID, name: String) async throws {
        var snapshot = try await loadCache()
        guard let index = snapshot.lists.firstIndex(where: { $0.id == id }) else {
            throw ListEditError.missingList
        }
        guard snapshot.lists[index].system == nil else {
            throw ListEditError.systemListLocked
        }
        let trimmed = try Self.validatedName(
            name,
            segment: snapshot.lists[index].segment,
            lists: snapshot.lists,
            excluding: id
        )
        snapshot.lists[index].name = trimmed
        try await persist(snapshot)
    }

    private func performDelete(id: UUID) async throws {
        var snapshot = try await loadCache()
        guard let list = snapshot.lists.first(where: { $0.id == id }) else {
            throw ListEditError.missingList
        }
        guard list.system == nil else {
            throw ListEditError.systemListLocked
        }
        snapshot.lists.removeAll { $0.id == id }
        snapshot.entries.removeAll { $0.listID == id }
        try await persist(snapshot)
    }

    private func performMoveLists(
        in segment: LibrarySegment,
        fromOffsets source: IndexSet,
        toOffset destination: Int
    ) async throws {
        var snapshot = try await loadCache()
        var custom = snapshot.lists(in: segment).filter { !$0.isSystem }
        guard !source.isEmpty, custom.count > 1 else { return }
        custom = Self.applyingMove(custom, fromOffsets: source, toOffset: destination)
        for (position, list) in custom.enumerated() {
            guard let index = snapshot.lists.firstIndex(where: { $0.id == list.id }) else { continue }
            snapshot.lists[index].position = position
        }
        try await persist(snapshot)
    }

    private func performSetSort(_ sort: LibrarySort, listID: UUID) async throws {
        var snapshot = try await loadCache()
        guard let index = snapshot.lists.firstIndex(where: { $0.id == listID }) else {
            throw ListEditError.missingList
        }
        guard snapshot.lists[index].system != nil else { return }
        guard snapshot.lists[index].sort != sort else { return }
        snapshot.lists[index].sort = sort
        try await persist(snapshot)
    }

    private func performMoveEntries(
        listID: UUID,
        fromOffsets source: IndexSet,
        toOffset destination: Int
    ) async throws {
        var snapshot = try await loadCache()
        guard let list = snapshot.lists.first(where: { $0.id == listID }) else {
            throw ListEditError.missingList
        }
        guard list.system == nil, !source.isEmpty else { return }
        var ordered = LibraryOrdering.displayed(snapshot.entries, list: list)
        guard ordered.count > 1 else { return }
        ordered = Self.applyingMove(ordered, fromOffsets: source, toOffset: destination)
        var byKey: [String: ListEntry] = [:]
        for entry in snapshot.entries where entry.listID == listID {
            byKey[entry.itemKey] = entry
        }
        for (position, entry) in ordered.enumerated() {
            byKey[entry.itemKey]?.position = position
        }
        snapshot.entries = snapshot.entries.map { entry in
            guard entry.listID == listID, let updated = byKey[entry.itemKey] else { return entry }
            return updated
        }
        try await persist(snapshot)
    }

    // MARK: - Load and save

    private func loadCache() async throws -> LibrarySnapshot {
        if let cached {
            return cached
        }
        if let loadTask {
            return try await loadTask.value
        }
        let task = Task { try await self.performLoad() }
        loadTask = task
        do {
            let snapshot = try await task.value
            loadTask = nil
            return snapshot
        } catch {
            loadTask = nil
            throw error
        }
    }

    private func performLoad() async throws -> LibrarySnapshot {
        do {
            let loaded = try await store.load()
            let seeded = Self.ensuringSystemLists(loaded)
            if seeded != loaded {
                try await store.save(seeded)
            }
            cached = seeded
            await index.replace(with: seeded)
            return seeded
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            logger.error("Lists load failed", category: .persistence)
            throw AppError.persistence
        }
    }

    private func persist(_ snapshot: LibrarySnapshot) async throws {
        do {
            try await store.save(snapshot)
            cached = snapshot
            await index.replace(with: snapshot)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            logger.error(
                "Lists save failed: \(String(describing: error))",
                category: .persistence
            )
            throw AppError.persistence
        }
    }

    /// Watched, In Progress, and Watchlist exist on Movies & TV. People starts with no lists.
    private static func ensuringSystemLists(_ snapshot: LibrarySnapshot) -> LibrarySnapshot {
        var lists = snapshot.lists
        if !lists.contains(where: { $0.system == .watched }) {
            lists.append(.system(.watched, position: 0))
        }
        if !lists.contains(where: { $0.system == .inProgress }) {
            lists.append(.system(.inProgress, position: 1))
        }
        if !lists.contains(where: { $0.system == .watchlist }) {
            lists.append(.system(.watchlist, position: 2))
        }
        return LibrarySnapshot(lists: lists, entries: snapshot.entries)
    }

    /// In-memory Watched add used by the batched launch path. Already-on-Watched is a no-op.
    private static func addingToWatched(
        draft: ListItemDraft,
        at date: Date,
        watchedID: UUID,
        snapshot: LibrarySnapshot
    ) throws -> LibrarySnapshot {
        var snapshot = snapshot
        guard let watched = snapshot.lists.first(where: { $0.id == watchedID }) else {
            throw ListEditError.missingList
        }
        guard draft.kind.segment == watched.segment else {
            throw ListEditError.wrongSegment
        }
        if snapshot.entries.contains(where: { $0.listID == watchedID && $0.itemKey == draft.itemKey }) {
            return snapshot
        }
        if let watchlist = snapshot.list(.watchlist) {
            snapshot.entries = Self.removing(
                itemKey: draft.itemKey,
                listID: watchlist.id,
                from: snapshot.entries
            ).entries
        }
        if let inProgress = snapshot.list(.inProgress) {
            snapshot.entries = Self.removing(
                itemKey: draft.itemKey,
                listID: inProgress.id,
                from: snapshot.entries
            ).entries
        }
        snapshot.entries = Self.prepending(draft, listID: watchedID, at: date, to: snapshot.entries)
        return snapshot
    }

    /// Trimmed name, or a rejection. System names are reserved on Movies & TV.
    private static func validatedName(
        _ raw: String,
        segment: LibrarySegment,
        lists: [LibraryList],
        excluding id: UUID?
    ) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw ListEditError.emptyName }
        if segment == .moviesAndTV, isReservedMovieTVName(name) {
            throw ListEditError.duplicateName
        }
        let duplicate = lists.contains { list in
            list.id != id
                && list.segment == segment
                && list.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        if duplicate {
            throw ListEditError.duplicateName
        }
        return name
    }

    private static func isReservedMovieTVName(_ name: String) -> Bool {
        // Stored English names, plus the names shown in the device language.
        let kinds: [SystemListKind] = [.watched, .inProgress, .watchlist]
        let reserved = kinds.map(\.name) + kinds.map(\.displayName)
        return reserved.contains { candidate in
            name.compare(candidate, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    private static func prepending(
        _ draft: ListItemDraft,
        listID: UUID,
        at date: Date,
        to entries: [ListEntry]
    ) -> [ListEntry] {
        var entries = entries
        for index in entries.indices where entries[index].listID == listID {
            entries[index].position += 1
        }
        entries.append(ListEntry(listID: listID, draft: draft, addedAt: date, position: 0))
        return entries
    }

    private static func removing(
        itemKey: String,
        listID: UUID,
        from entries: [ListEntry]
    ) -> (entries: [ListEntry], removed: ListEntry?) {
        var entries = entries
        guard let index = entries.firstIndex(where: { $0.listID == listID && $0.itemKey == itemKey }) else {
            return (entries, nil)
        }
        let removed = entries.remove(at: index)
        let ordered = entries.indices
            .filter { entries[$0].listID == listID }
            .sorted { entries[$0].position < entries[$1].position }
        for (position, entryIndex) in ordered.enumerated() {
            entries[entryIndex].position = position
        }
        return (entries, removed)
    }

    private static func inserting(_ entry: ListEntry, into entries: [ListEntry]) -> [ListEntry] {
        guard !entries.contains(where: { $0.listID == entry.listID && $0.itemKey == entry.itemKey }) else {
            return entries
        }
        var entries = entries
        for index in entries.indices where entries[index].listID == entry.listID && entries[index].position >= entry.position {
            entries[index].position += 1
        }
        entries.append(entry)
        return entries
    }

    /// SwiftUI `onMove` offsets: `toOffset` is the index before the move.
    private static func applyingMove<T>(_ items: [T], fromOffsets source: IndexSet, toOffset destination: Int) -> [T] {
        var items = items
        let moving = source.sorted().compactMap { index -> T? in
            items.indices.contains(index) ? items[index] : nil
        }
        for index in source.sorted(by: >) where items.indices.contains(index) {
            items.remove(at: index)
        }
        let adjusted = destination - source.filter { $0 < destination }.count
        let index = min(max(adjusted, 0), items.count)
        items.insert(contentsOf: moving, at: index)
        return items
    }
}
