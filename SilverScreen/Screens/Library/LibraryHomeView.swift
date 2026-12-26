//
//  LibraryHomeView.swift
//  SilverScreen
//
//  Movies & TV and People are separate libraries. Watched and Watchlist stay
//  pinned. Custom lists and watch guides share one section and can be reordered;
//  lists can be renamed and deleted, guides removed.
//

import SwiftUI

struct LibraryHomeView: View {
    @Bindable var viewModel: LibraryHomeViewModel
    let imageLoader: ImageLoader
    /// Opens a list from a multi-column row; see `columnLink(_:)`.
    let router: NavigationRouter
    let settings: SettingsContext
    /// Reopens onboarding from the empty state.
    let onGetStarted: () -> Void
    @State private var showingSettings = false
    @State private var showingProSurvey = false
    @State private var editMode: EditMode = .inactive
    @State private var showingNameDialog = false
    @State private var nameDialogIsRename = false
    @State private var dialogName = ""
    @State private var renameTarget: LibraryList?

    var body: some View {
        Group {
            switch viewModel.state {
                case .idle, .loading:
                    LoadingStateView()
                case .empty:
                    EmptyStateView(
                        title: String(localized: "No Lists"),
                        message: emptyMessage,
                        systemImage: "books.vertical",
                        actionTitle: viewModel.segment == .moviesAndTV ? String(localized: "Get started") : nil,
                        action: onGetStarted
                    )
                case .loaded(_, let activity):
                    list
                    .overlay(alignment: .top) {
                        LoadActivityBanner(activity: activity)
                    }
                case .failed(let error):
                    ErrorStateView(error: error) {
                    await viewModel.load()
                    }
            }
        }
        .background(DesignTheme.canvas)
        .safeAreaInset(edge: .top, spacing: 0) {
            if case .loaded = viewModel.state {
                segmentPicker
                    .background(DesignTheme.canvas)
            }
        }
        .navigationSearch(text: $viewModel.searchText, prompt: "Find list")
        .navigationTitle("Library")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            // Settings stays in the trailing group: with a large inline title, the iOS 26 SDK
            // moves a leading item into a "…" button that does nothing, even on iOS 27.
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showingSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
                NavigationLink(value: Route.diary) {
                    Image(systemName: "book.closed")
                }
                .accessibilityLabel("Diary")
                if viewModel.canReorderLists {
                    EditButton()
                        .accessibilityLabel(editMode == .active ? "Done reordering" : "Reorder lists")
                }
                Button {
                    viewModel.nameError = nil
                    dialogName = ""
                    nameDialogIsRename = false
                    renameTarget = nil
                    showingNameDialog = true
                } label: {
                    Image(systemName: "plus")
                        .tourAnchor(.newList)
                }
                .accessibilityLabel("New list")
            }
        }
        .environment(\.editMode, $editMode)
        .sheet(isPresented: $showingSettings) {
            SettingsView(context: settings)
        }
        .sheet(isPresented: $showingProSurvey) {
            NavigationStack {
                ProSurveyView(viewModel: settings.proSurvey.makeViewModel(source: .libraryCard))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showingProSurvey = false }
                        }
                    }
            }
        }
        .onChange(of: viewModel.canReorderLists) { _, canReorder in
            if !canReorder {
                editMode = .inactive
            }
        }
        .onChange(of: viewModel.segment) { _, _ in
            editMode = .inactive
        }
        .listNamePrompt(
            title: nameDialogIsRename ? "Rename List" : "New List",
            confirmTitle: nameDialogIsRename ? "Save" : "Create",
            name: $dialogName,
            errorMessage: viewModel.nameError,
            isPresented: $showingNameDialog
        ) { submitted in
            let target = renameTarget
            let renaming = nameDialogIsRename
            Task {
                if renaming, let target {
                    await finishRename(target, to: submitted)
                } else {
                    await finishCreate(named: submitted)
                }
            }
        }
        .onAppear {
            Task { await viewModel.load() }
        }
        // Rows ignore taps in edit mode, so coming back with it on makes them look broken.
        .onDisappear {
            editMode = .inactive
        }
    }

    private var segmentPicker: some View {
        Picker("Library", selection: $viewModel.segment) {
            ForEach(LibrarySegment.allCases, id: \.self) { segment in
                Text(segment.title).tag(segment)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, DesignSpacing.lg)
        .padding(.vertical, DesignSpacing.sm)
        .readableColumn()
        .foldPane()
        .accessibilityLabel("Library")
    }

    private var list: some View {
        let displayed = viewModel.displayedLists
        let system = displayed.filter { $0.isSystem }
        let custom = viewModel.displayedCustomRows
        return Group {
            if system.isEmpty && custom.isEmpty {
                EmptyStateView(
                    title: noMatchesTitle,
                    message: noMatchesMessage,
                    systemImage: "magnifyingglass"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Reordering drags whole rows, so edit mode is always one column.
                CatalogColumnsReader(singleColumn: editMode.isEditing) { columns in
                    List {
                        if viewModel.showsGetStarted {
                            Section {
                                EmptyStateView(
                                    title: String(localized: "Nothing Saved Yet"),
                                    message: emptyMessage,
                                    systemImage: "books.vertical",
                                    actionTitle: String(localized: "Get started"),
                                    action: onGetStarted
                                )
                                .listRowSeparator(.hidden)
                            }
                        }
                        if settings.proSurvey.isCardVisible, viewModel.searchText.isEmpty, !editMode.isEditing {
                            Section {
                                ProSurveyCard {
                                    showingProSurvey = true
                                } onDismiss: {
                                    settings.proSurvey.dismissCard()
                                }
                                .onAppear { settings.proSurvey.cardAppeared() }
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: DesignSpacing.sm, leading: DesignSpacing.lg, bottom: DesignSpacing.sm, trailing: DesignSpacing.lg))
                            }
                        }
                        if !system.isEmpty {
                            Section {
                                if columns == 1 {
                                    ForEach(Array(system.enumerated()), id: \.element.id) { index, list in
                                        listLink(list)
                                            .listRowSeparatorBetweenCells(
                                                isFirst: index == 0,
                                                isLast: custom.isEmpty && index == system.count - 1
                                            )
                                    }
                                } else {
                                    columnRows(
                                        system.map(LibraryCustomRow.list),
                                        columns: columns,
                                        isFirstSection: true,
                                        isLastSection: custom.isEmpty
                                    )
                                }
                            }
                            .listSectionSeparatorBetweenCells(isFirstSection: true, isLastSection: custom.isEmpty)
                        }
                        if !custom.isEmpty {
                            Section {
                                if columns == 1 {
                                    customRows(custom, isFirstSection: system.isEmpty)
                                } else {
                                    columnRows(custom, columns: columns, isFirstSection: system.isEmpty, isLastSection: true)
                                }
                            }
                            .listSectionSeparatorBetweenCells(isFirstSection: system.isEmpty, isLastSection: true)
                        }
                    }
                    .listStyle(.plain)
                    .environment(\.editMode, viewModel.canReorderLists ? $editMode : .constant(.inactive))
                }
            }
        }
    }

    /// Custom lists and guides one per row, dragged into one order.
    private func customRows(_ custom: [LibraryCustomRow], isFirstSection: Bool) -> some View {
        ForEach(Array(custom.enumerated()), id: \.element.id) { index, row in
            customRow(row)
                .listRowSeparatorBetweenCells(
                    isFirst: isFirstSection && index == 0,
                    isLast: index == custom.count - 1
                )
        }
        .onMove(perform: viewModel.canReorderLists ? { source, destination in
            Task { await viewModel.moveCustomRows(from: source, to: destination) }
            } : nil)
    }

    @ViewBuilder
    private func customRow(_ row: LibraryCustomRow) -> some View {
        switch row {
            case .list(let list):
                customListRow(list)
            case .guide(let guide):
                guideLink(guide)
        }
    }

    /// A custom list with swipe to rename or delete.
    private func customListRow(_ list: LibraryList) -> some View {
        listLink(list)
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button("Rename") {
                    beginRename(list)
                }
                .accessibilityLabel("Rename \(list.displayName)")
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button("Delete", role: .destructive) {
                    Task { await viewModel.delete(list) }
                }
                .accessibilityLabel("Delete \(list.displayName)")
            }
            .contextMenu {
                customListActions(list)
            }
    }

    /// Two or three lists per row on a wide screen. A swipe would act on the whole
    /// row, so custom lists offer Rename and Delete from their context menu and as
    /// VoiceOver actions. Cells are buttons, not `NavigationLink`s: a `List` row fires
    /// every link inside it, which pushed all of the row's lists at once.
    private func columnRows(
        _ rows: [LibraryCustomRow],
        columns: Int,
        isFirstSection: Bool,
        isLastSection: Bool
    ) -> some View {
        ForEach(CatalogGrid.rows(rows, columns: columns, id: \.id)) { row in
            CatalogColumnsRow(row: row, columns: columns, id: \.id) { item in
                columnCell(item)
            }
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            .listRowSeparatorBetweenCells(
                isFirst: isFirstSection && row.isFirst,
                isLast: isLastSection && row.isLast
            )
        }
    }

    @ViewBuilder
    private func columnCell(_ row: LibraryCustomRow) -> some View {
        switch row {
            case .list(let list):
                columnLink(list)
                    .contextMenu {
                        if !list.isSystem {
                            customListActions(list)
                        }
                    }
                    .accessibilityActions {
                        if !list.isSystem {
                            customListActions(list)
                        }
                    }
            case .guide(let guide):
                Button {
                    router.push(guide.route)
                } label: {
                    HStack(spacing: DesignSpacing.sm) {
                        guideLabel(guide)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(DesignTheme.textMuted)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.borderless)
                .contextMenu { removeGuideButton(guide) }
                .accessibilityActions { removeGuideButton(guide) }
        }
    }

    @ViewBuilder
    private func customListActions(_ list: LibraryList) -> some View {
        Button("Rename") { beginRename(list) }
        Button("Delete", role: .destructive) {
            Task { await viewModel.delete(list) }
        }
    }

    private func listLink(_ list: LibraryList) -> some View {
        NavigationLink(value: viewModel.route(for: list)) {
            listLabel(list)
        }
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        .tourAnchor(Self.tourAnchor(for: list))
    }

    /// One cell of a multi-column row. Draws its own chevron, since only a
    /// `NavigationLink` gets one from the list.
    private func columnLink(_ list: LibraryList) -> some View {
        Button {
            router.push(viewModel.route(for: list))
        } label: {
            HStack(spacing: DesignSpacing.sm) {
                listLabel(list)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(DesignTheme.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.borderless)
        .tourAnchor(Self.tourAnchor(for: list))
    }

    /// A watch guide row. Swipe, the context menu, or a VoiceOver action removes it.
    private func guideLink(_ guide: LibraryGuideRow) -> some View {
        NavigationLink(value: guide.route) {
            guideLabel(guide)
        }
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            removeGuideButton(guide)
        }
        .contextMenu {
            removeGuideButton(guide)
        }
        .accessibilityActions {
            removeGuideButton(guide)
        }
    }

    private func guideLabel(_ guide: LibraryGuideRow) -> some View {
        HStack(alignment: .center, spacing: DesignSpacing.md) {
            RemoteImageView(
                path: guide.posterPath,
                kind: .poster,
                width: 64,
                aspectRatio: 1,
                imageLoader: imageLoader,
                placeholderSystemImage: "list.number"
            )
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignSpacing.xs) {
                Text(guide.title)
                    .font(DesignTypography.section)
                    .foregroundStyle(DesignTheme.textPrimary)
                Text(guide.detail)
                    .font(DesignTypography.metadata)
                    .foregroundStyle(DesignTheme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func removeGuideButton(_ guide: LibraryGuideRow) -> some View {
        Button("Remove", role: .destructive) {
            withAnimation { viewModel.removeGuide(guide) }
        }
        .accessibilityLabel("Remove \(guide.title)")
    }

    private func listLabel(_ list: LibraryList) -> some View {
        HStack(alignment: .center, spacing: DesignSpacing.md) {
            LibraryListCoverView(
                artwork: viewModel.artwork(for: list),
                segment: list.segment,
                imageLoader: imageLoader
            )
            VStack(alignment: .leading, spacing: DesignSpacing.xs) {
                Text(list.displayName)
                    .font(DesignTypography.section)
                    .foregroundStyle(DesignTheme.textPrimary)
                Text(countText(for: list))
                    .font(DesignTypography.metadata)
                    .foregroundStyle(DesignTheme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The pinned Movies & TV lists the tour's first stop highlights.
    private static func tourAnchor(for list: LibraryList) -> TourAnchor? {
        guard list.segment == .moviesAndTV else { return nil }
        switch list.system {
            case .watched: return .libraryWatched
            case .inProgress: return .libraryInProgress
            case .watchlist: return .libraryWatchlist
            case nil: return nil
        }
    }

    private func countText(for list: LibraryList) -> String {
        let count = viewModel.membershipCount(for: list.id)
        if count == 0 {
            return list.segment == .people ? String(localized: "No people") : String(localized: "No titles")
        }
        if list.segment == .people {
            return count == 1 ? String(localized: "1 person") : String(localized: "\(count) people")
        }
        return count == 1 ? String(localized: "1 title") : String(localized: "\(count) titles")
    }

    private var emptyMessage: String {
        viewModel.segment == .people
            ? String(localized: "Create a list to save people.")
            : String(localized: "Your lists will show up here.")
    }

    private var noMatchesTitle: String {
        let query = viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty, viewModel.segment == .people {
            return String(localized: "No Lists")
        }
        return String(localized: "No Matches")
    }

    private var noMatchesMessage: String {
        let query = viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty, viewModel.segment == .people {
            return String(localized: "Create a list to save people.")
        }
        if query.isEmpty {
            return String(localized: "No lists match.")
        }
        return String(localized: "No lists match \"\(query)\".")
    }

    private func beginRename(_ list: LibraryList) {
        viewModel.nameError = nil
        dialogName = list.name
        renameTarget = list
        nameDialogIsRename = true
        showingNameDialog = true
    }

    private func finishCreate(named submitted: String) async {
        let saved = await viewModel.createList(named: submitted)
        guard !saved, viewModel.nameError != nil else {
            if saved { dialogName = "" }
            return
        }
        nameDialogIsRename = false
        try? await Task.sleep(for: .milliseconds(350))
        showingNameDialog = true
    }

    private func finishRename(_ list: LibraryList, to submitted: String) async {
        let saved = await viewModel.rename(list, to: submitted)
        guard !saved, viewModel.nameError != nil else {
            if saved {
                renameTarget = nil
                nameDialogIsRename = false
            }
            return
        }
        renameTarget = list
        nameDialogIsRename = true
        try? await Task.sleep(for: .milliseconds(350))
        showingNameDialog = true
    }
}
