//
//  WatchGuideView.swift
//  SilverScreen
//
//  A watch guide: header with progress, a toolbar menu for order and filters, and one
//  numbered row per film or season. Movie rows carry the watched eye; seasons are
//  checked off on their own screen and show a read-only status mark here.
//

import SwiftUI

struct WatchGuideView: View {
    @State private var viewModel: WatchGuideViewModel
    let imageLoader: ImageLoader
    let lists: ListsRepository
    @Bindable var listsIndex: ListsIndex
    let router: NavigationRouter?

    init(
        viewModel: WatchGuideViewModel,
        imageLoader: ImageLoader,
        lists: ListsRepository,
        listsIndex: ListsIndex,
        router: NavigationRouter?
    ) {
        _viewModel = State(initialValue: viewModel)
        self.imageLoader = imageLoader
        self.lists = lists
        self.listsIndex = listsIndex
        self.router = router
    }

    var body: some View {
        Group {
            switch viewModel.state {
                case .idle, .loading:
                    LoadingStateView()
                case .empty:
                    EmptyStateView(
                        title: String(localized: "Guide Unavailable"),
                        message: String(localized: "This watch guide is no longer in the app."),
                        systemImage: "list.number"
                    )
                case .loaded(let content, let activity):
                    list(content, activity: activity)
                case .failed(let error):
                    ErrorStateView(error: error) {
                        await viewModel.refresh()
                    }
            }
        }
        .background(DesignTheme.canvas)
        .navigationTitle(viewModel.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if case .loaded(let content, _) = viewModel.state {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    viewMenu(content)
                    libraryButton
                }
            }
        }
        .task {
            await viewModel.load()
        }
        .onChange(of: listsIndex.listedItemKeys) { _, _ in
            viewModel.watchedListChanged()
        }
        .onChange(of: router?.path.count ?? 0) { _, _ in
            // Back from a season screen: episodes may have been checked off there.
            Task { await viewModel.refresh() }
        }
    }

    private func list(_ content: WatchGuideContent, activity: LoadActivity) -> some View {
        List {
            Section {
                WatchGuideHeader(content: content, imageLoader: imageLoader) { route in
                    router?.push(route)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16))
                .listRowSeparator(.hidden)
            }
            Section {
                ForEach(content.rows) { row in
                    rowCell(row)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 8))
                }
                if content.rows.isEmpty {
                    Text("Every title in this guide is watched.")
                        .font(DesignTypography.metadata)
                        .foregroundStyle(DesignTheme.textSecondary)
                        .listRowSeparator(.hidden)
                }
            } header: {
                controls(content)
            } footer: {
                Text(content.orderFootnote)
                    .font(.footnote)
                    .foregroundStyle(DesignTheme.textMuted)
                    .padding(.vertical, DesignSpacing.sm)
            }
        }
        .listStyle(.plain)
        .listSectionSpacing(0)
        .overlay(alignment: .top) {
            LoadActivityBanner(activity: activity)
        }
    }

    /// The same plus as any title's list button: one tap saves the guide to the Library
    /// and flips to a checkmark; tapping the checkmark takes it back out.
    private var libraryButton: some View {
        Button {
            viewModel.toggleLibrary()
        } label: {
            Image(systemName: viewModel.isInLibrary ? "checkmark" : "plus")
                .foregroundStyle(viewModel.isInLibrary ? DesignTheme.accent : DesignTheme.textPrimary)
                .contentTransition(.symbolEffect(.replace))
        }
        .sensoryFeedback(.success, trigger: viewModel.isInLibrary) { _, added in added }
        .accessibilityLabel(viewModel.isInLibrary ? "Remove guide from Library" : "Save guide to Library")
        .accessibilityValue(viewModel.isInLibrary ? "In your Library" : "Not in your Library")
    }

    /// Sort and filters in one menu. The icon fills while a filter hides titles.
    private func viewMenu(_ content: WatchGuideContent) -> some View {
        Menu {
            Section("Sort") {
                Picker("Order", selection: Binding(
                    get: { content.order },
                    set: { viewModel.setOrder($0) }
                )) {
                    ForEach(WatchGuideOrder.allCases, id: \.self) { order in
                        Text(order.title).tag(order)
                    }
                }
                .pickerStyle(.inline)
            }
            Section("Show") {
                if let essentialsLabel = content.essentialsToggleLabel {
                    Toggle(essentialsLabel, isOn: Binding(
                        get: { content.scope == .essentials },
                        set: { viewModel.setScope($0 ? .essentials : .all) }
                    ))
                }
                Toggle("Hide Watched", isOn: Binding(
                    get: { content.hidesWatched },
                    set: { viewModel.setHidesWatched($0) }
                ))
            }
        } label: {
            Label(
                "Sort and Filter",
                systemImage: content.isFiltered
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle"
            )
        }
        .accessibilityValue(content.viewLine)
    }

    /// What the list shows, so a filtered list never looks like the whole guide.
    private func controls(_ content: WatchGuideContent) -> some View {
        HStack(spacing: DesignSpacing.sm) {
            Text(content.viewLine)
                .font(DesignTypography.metadata)
                .foregroundStyle(content.isFiltered ? DesignTheme.accent : DesignTheme.textSecondary)
            Spacer(minLength: 0)
            if content.isFiltered {
                Button("Clear") {
                    viewModel.clearFilters()
                }
                .font(DesignTypography.metadata.weight(.semibold))
                .foregroundStyle(DesignTheme.accent)
                .frame(minHeight: 44)
                .accessibilityLabel("Clear filters")
            }
        }
        .padding(.top, DesignSpacing.sm)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .textCase(nil)
        .background(DesignTheme.canvas)
    }

    private func rowCell(_ row: WatchGuideRow) -> some View {
        CatalogRowLayout {
            Button {
                router?.push(row.route)
            } label: {
                CatalogRowView(
                    title: "\(row.number). \(row.title)",
                    nextUp: row.statusLine,
                    genre: row.detailLine,
                    metadata: row.essentialNote ?? "",
                    kindLabel: row.kindLabel,
                    imagePath: row.imagePath,
                    imageKind: .poster,
                    placeholderSystemImage: row.movieDraft == nil ? "tv" : "film",
                    imageLoader: imageLoader
                )
                .opacity(row.isReleased ? 1 : 0.6)
            }
            .buttonStyle(.plain)
        } control: {
            if let draft = row.movieDraft, row.isReleased {
                WatchedToggleButton(
                    draft: draft,
                    lists: lists,
                    index: listsIndex,
                    onToggleComplete: { viewModel.watchedListChanged() },
                    onFailure: { viewModel.noteListSaveFailed() }
                )
            } else if row.movieDraft == nil {
                Image(systemName: row.isWatched ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(row.isWatched ? DesignTheme.accent : DesignTheme.textMuted)
                    .frame(width: 44, height: 44)
                    .accessibilityLabel(row.isWatched ? "Season watched" : "Season not watched")
            }
        }
    }
}
