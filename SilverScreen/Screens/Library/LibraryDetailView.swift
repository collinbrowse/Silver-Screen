//
//  LibraryDetailView.swift
//  SilverScreen
//
//  Titles on one list. Sort is only offered for Watched and Watchlist.
//  Reorder is off while search or the Movies / TV filter is hiding rows.
//  In Progress holds only TV, so it has no Movies / TV filter.
//

import SwiftUI

struct LibraryDetailView: View {
    
    @Bindable var viewModel: LibraryDetailViewModel
    let imageLoader: ImageLoader
    var router: NavigationRouter?
    @Environment(ListChangeNotice.self) private var notice
    let lists: ListsRepository

    @State private var editMode: EditMode = .inactive
    @State private var pendingRemoval: WatchRemovalRequest?
    /// The list being shared as an image; drives the share sheet.
    @State private var shareCard: ShareCardContent?

    var body: some View {
        Group {
            switch viewModel.state {
                case .idle, .loading:
                    LoadingStateView()
                case .empty:
                    EmptyStateView(
                        title: String(localized: "List Unavailable"),
                        message: String(localized: "That list no longer exists."),
                        systemImage: "books.vertical"
                    )
                case .loaded(let detail, let activity):
                    loaded(detail, activity: activity)
                case .failed(let error):
                    ErrorStateView(error: error) {
                        await viewModel.load()
                    }
            }
        }
        .background(DesignTheme.canvas)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationSearch(text: $viewModel.searchText, prompt: "Find title")
        .toolbar {
            if case .loaded(let detail, _) = viewModel.state, detail.list.system != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    sortMenu(detail.list)
                }
            } else if viewModel.allowsReorder {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                        .accessibilityLabel(editMode == .active ? "Done reordering" : "Reorder")
                }
            }
            if case .loaded(let detail, _) = viewModel.state, !detail.entries.isEmpty, detail.list.segment == .moviesAndTV {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Share List", systemImage: "square.and.arrow.up") {
                        shareCard = .list(detail.list, entries: detail.entries)
                    }
                }
            }
        }
        .sheet(item: $shareCard) { card in
            ShareCardSheet(content: card, imageLoader: imageLoader)
        }
        .environment(\.editMode, $editMode)
        .onChange(of: viewModel.allowsReorder) { _, canReorder in
            if !canReorder {
                editMode = .inactive
            }
        }
        .onAppear {
            Task { await viewModel.load() }
        }
        .removeWatchesAlert($pendingRemoval)
        .onChange(of: notice.watchRevision) { _, _ in
            Task { await viewModel.load() }
        }
    }

    private var title: String {
        if case .loaded(let detail, _) = viewModel.state {
            return detail.list.displayName
        }
        return String(localized: "List")
    }

    private func loaded(_ detail: LibraryListDetail, activity: LoadActivity) -> some View {
        let entries = viewModel.displayedEntries
        return Group {
            if entries.isEmpty {
                EmptyStateView(
                    title: emptyTitle(),
                    message: emptyMessage(detail),
                    systemImage: "line.3.horizontal.decrease.circle"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Reordering drags whole rows, so edit mode is always one column.
                CatalogColumnsReader(singleColumn: editMode.isEditing) { columns in
                    List {
                        Section {
                            if columns == 1 {
                                singleColumnRows(entries)
                            } else {
                                multiColumnRows(entries, columns: columns)
                            }
                        }
                        .listSectionSeparatorBetweenCells(isFirstSection: true, isLastSection: true)
                    }
                    .listStyle(.plain)
                    .environment(\.editMode, viewModel.allowsReorder ? $editMode : .constant(.inactive))
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if viewModel.showsMediaFilter {
                mediaFilter
                    .background(DesignTheme.canvas)
            }
        }
        .overlay(alignment: .top) {
            LoadActivityBanner(activity: activity)
        }
    }

    /// One title per row, with swipe to remove and drag to reorder.
    private func singleColumnRows(_ entries: [ListEntry]) -> some View {
        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            entryLink(entry)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .listRowSeparatorBetweenCells(
                    isFirst: index == 0,
                    isLast: index == entries.count - 1
                )
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    removeButton(entry)
                }
                .contextMenu {
                    removeButton(entry)
                }
        }
        .onMove(perform: viewModel.allowsReorder ? { source, destination in
            Task { await viewModel.moveEntries(from: source, to: destination) }
            } : nil)
    }

    /// Two or three titles per row on a wide screen. A swipe would act on the whole
    /// row, so each title offers Remove from its context menu and as a VoiceOver action.
    private func multiColumnRows(_ entries: [ListEntry], columns: Int) -> some View {
        ForEach(CatalogGrid.rows(entries, columns: columns, id: \.id)) { row in
            CatalogColumnsRow(row: row, columns: columns, id: \.id) { entry in
                entryLink(entry)
                    .contextMenu {
                        removeButton(entry)
                    }
                    .accessibilityAction(named: "Remove") {
                        Task { await remove(entry) }
                    }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .listRowSeparatorBetweenCells(isFirst: row.isFirst, isLast: row.isLast)
        }
    }

    private func removeButton(_ entry: ListEntry) -> some View {
        Button("Remove", role: .destructive) {
            Task { await remove(entry) }
        }
        .accessibilityLabel("Remove \(entry.title)")
    }

    private var mediaFilter: some View {
        Picker("Filter titles", selection: $viewModel.mediaFilter) {
            ForEach(TitleMediaFilter.allCases, id: \.self) { filter in
                Text(filter.title).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, DesignSpacing.lg)
        .padding(.vertical, DesignSpacing.sm)
        .readableColumn()
        .foldPane()
        .accessibilityLabel("Filter titles")
    }

    private func sortMenu(_ list: LibraryList) -> some View {
        Menu {
            Picker("Sort", selection: Binding(
                get: { list.sort },
                set: { sort in Task { await viewModel.setSort(sort) } }
            )) {
                ForEach(LibrarySort.allCases, id: \.self) { sort in
                    Label(sort.title, systemImage: sort.symbol).tag(sort)
                }
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sort")
        .accessibilityValue(list.sort.title)
    }

    /// The row, with the In Progress ring beside it when the show's progress is known.
    private func entryLink(_ entry: ListEntry) -> some View {
        CatalogRowLayout {
            entryButton(entry)
        } control: {
            if let progress = viewModel.progressRings[entry.itemKey] {
                EpisodeProgressRing(progress: progress)
            }
        }
    }

    private func entryButton(_ entry: ListEntry) -> some View {
        Button {
            router?.push(viewModel.route(for: entry))
        } label: {
            CatalogRowView(
                title: entry.title,
                nextUp: nextUp(for: entry),
                genre: genre(for: entry),
                metadata: metadata(for: entry),
                userScore: viewModel.userScores[entry.itemKey]?.formatted,
                kindLabel: kindLabel(for: entry.kind),
                imagePath: entry.imagePath,
                imageKind: entry.kind == .person ? .profile : .poster,
                placeholderSystemImage: placeholder(for: entry.kind),
                imageLoader: imageLoader
            )
        }
        .buttonStyle(.plain)
    }

    private func nextUp(for entry: ListEntry) -> String? {
        if let progress = viewModel.progressCaptions[entry.itemKey], !progress.isEmpty {
            return progress
        }
        return nil
    }
    
    private func genre(for entry: ListEntry) -> String {
        return entry.genreNames.prefix(2).joined(separator: ", ")
    }
    

    private func metadata(for entry: ListEntry) -> String {
        switch entry.kind {
            case .person: String(localized: "Person")
            case .movie, .tv: DisplayDate.year(entry.releaseDate) ?? ""
        }
    }

    private func kindLabel(for kind: ListItemKind) -> String? {
        switch kind {
            case .movie: String(localized: "Movie")
            case .tv: String(localized: "TV")
            case .person: nil
        }
    }

    private func placeholder(for kind: ListItemKind) -> String {
        switch kind {
            case .movie: "film"
            case .tv: "tv"
            case .person: "person.fill"
        }
    }

    private func emptyTitle() -> String {
        let query = viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty || (viewModel.showsMediaFilter && viewModel.mediaFilter != .all) {
            return String(localized: "No Matches")
        }
        return String(localized: "Nothing Here")
    }

    private func emptyMessage(_ detail: LibraryListDetail) -> String {
        let query = viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            return String(localized: "Nothing matches \"\(query)\".")
        }
        if viewModel.showsMediaFilter, viewModel.mediaFilter == .movies {
            return String(localized: "No movies on this list.")
        }
        if viewModel.showsMediaFilter, viewModel.mediaFilter == .tv {
            return String(localized: "No TV on this list.")
        }
        if detail.list.segment == .people {
            return String(localized: "Add a person from Search.")
        }
        return String(localized: "Add a title from Browse or Search.")
    }

    private func remove(_ entry: ListEntry) async {
        guard viewModel.removesWatches(entry) else {
            guard let change = await viewModel.remove(entry) else { return }
            notice.show(change, using: lists)
            return
        }
        let count = await watchCount(of: entry)
        guard count > 1 else {
            await removeWatches(of: entry)
            return
        }
        pendingRemoval = WatchRemovalRequest(
            title: entry.title,
            watchCount: count,
            remove: { await removeWatches(of: entry) }
        )
    }

    /// A movie's watches, or a show's completed episodes.
    private func watchCount(of entry: ListEntry) async -> Int {
        switch entry.kind {
            case .tv:
                return (try? await viewModel.tvWatch?.completedEpisodeCount(seriesID: entry.itemID)) ?? 1
            case .movie, .person:
                return (try? await notice.watchCount(of: .movie(entry.itemID))) ?? 1
        }
    }

    /// Goes through the toast so Undo brings the watches back, not just the row.
    private func removeWatches(of entry: ListEntry) async {
        if entry.kind == .tv {
            guard let tvWatch = viewModel.tvWatch,
                  let outcome = await viewModel.removeShowWatches(entry) else { return }
            notice.presentRemoved(outcome, using: lists, tvWatch: tvWatch)
            return
        }
        do {
            try await notice.removeMovie(entry.listItem(), using: lists)
            await viewModel.load()
        } catch is CancellationError {
            return
        } catch {
            viewModel.noteRemovalFailed()
        }
    }
}
