//
//  WatchGuideView.swift
//  SilverScreen
//
//  A watch guide: header with progress, a toolbar menu for order and filters, and one
//  numbered row per film or season. Movie rows carry the watched eye; seasons are
//  checked off on their own screen and show a read-only circle that fills with the
//  share of episodes watched.
//

import SwiftUI

struct WatchGuideView: View {
    @State private var viewModel: WatchGuideViewModel
    /// Where the screen and iOS's own title placement sit, measured so the title can be
    /// moved to the middle of the gap between the bar's buttons. See `titleShift`.
    @State private var screenFrame: CGRect = .zero
    @State private var placedTitleFrame: CGRect = .zero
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
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { screenFrame = $0 }
        .navigationTitle(viewModel.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if case .loaded(let content, _) = viewModel.state {
                ToolbarItem(placement: .principal) {
                    titleStack(content)
                }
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
            if content.isFiltered {
                Section {
                    Button("Clear Filters", systemImage: "xmark.circle") {
                        viewModel.clearFilters()
                    }
                }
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

    /// The guide's title centered in the bar, with what the list shows as its subtitle,
    /// so a filtered list never looks like the whole guide.
    private func titleStack(_ content: WatchGuideContent) -> some View {
        VStack(spacing: 0) {
            Text(viewModel.navigationTitle)
                .font(.headline)
                .foregroundStyle(DesignTheme.textPrimary)
            Text(content.viewLine)
                .font(.caption)
                .foregroundStyle(content.isFiltered ? DesignTheme.accent : DesignTheme.textSecondary)
        }
        .lineLimit(1)
        // Measured before the offset, so this is where iOS put the title, not where it is drawn.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { placedTitleFrame = $0 }
        .offset(x: titleShift)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// How far to move the title from where iOS placed it so it centers between the back
    /// button and the Sort and Filter plus Library group. iOS centers a title on the screen
    /// when it fits and slides it over when it does not, so a fixed shift is wrong on one
    /// phone or another; this works from the measured placement instead.
    private var titleShift: CGFloat {
        guard screenFrame.width > 0, placedTitleFrame.width > 0 else { return 0 }
        let gapStart = screenFrame.minX + Self.backButtonTrailingInset
        let gapEnd = screenFrame.maxX - Self.trailingGroupLeadingInset
        guard gapEnd > gapStart else { return 0 }
        // Keep the whole title inside the gap when it is wider than the gap allows centered.
        let centeredMinX = (gapStart + gapEnd - placedTitleFrame.width) / 2
        let targetMinX = min(max(centeredMinX, gapStart), max(gapStart, gapEnd - placedTitleFrame.width))
        return targetMinX - placedTitleFrame.minX
    }

    /// The back button's glass pill ends this far in from the screen's leading edge.
    private static let backButtonTrailingInset: CGFloat = 64
    /// The two-button glass pill starts this far in from the screen's trailing edge.
    private static let trailingGroupLeadingInset: CGFloat = 122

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
            } else if let progress = row.episodeProgress {
                EpisodeProgressRing(progress: progress)
            }
        }
    }
}
