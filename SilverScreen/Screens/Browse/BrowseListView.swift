//
//  BrowseListView.swift
//  SilverScreen
//
//  Movies, TV, and the mixed list. Media spans the width under the title.
//  Window and sort live in the Filters menu. The list control is its own button.
//

import SwiftUI

struct BrowseListView: View {
    @Bindable var viewModel: BrowseListViewModel
    let imageLoader: ImageLoader
    let lists: ListsRepository
    let listsIndex: ListsIndex
    let shows: TVRepository
    let tvWatch: TVWatchRepository
    var router: NavigationRouter?

    @State private var scrolledID: String?

    var body: some View {
        content
            .background(DesignTheme.canvas)
            .refreshable { await viewModel.refresh() }
            .safeAreaInset(edge: .top, spacing: 0) {
                mediaControl
                    .background(DesignTheme.canvas)
            }
            .navigationTitle("Browse")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    filterMenu
                }
            }
        .task {
            if case .idle = viewModel.state {
                await viewModel.load()
            }
        }
        .onAppear {
            viewModel.refreshFeaturedGuides()
            Task { await viewModel.reloadDisplayedScores() }
        }
        .onChange(of: router?.path.count ?? 0) { _, _ in
            Task { await viewModel.reloadDisplayedScores() }
        }
        .onChange(of: viewModel.selectionToken) { _, _ in
            scrolledID = nil
        }
    }

    private var mediaControl: some View {
        FittingSegmentedControl(
            title: String(localized: "Media"),
            options: MediaTypes.allCases,
            selection: Binding(
                get: { viewModel.media },
                set: { newValue in Task { await viewModel.setMedia(newValue) } }
            ),
            label: { $0.title },
            symbol: { $0.symbol }
        )
        .padding(.horizontal, DesignSpacing.lg)
        .padding(.vertical, DesignSpacing.sm)
        .readableColumn()
        .foldPane()
    }

    /// Window and sort, in the trailing navigation-bar slot.
    private var filterMenu: some View {
        Menu {
            Picker("Window", selection: windowSelection) {
                ForEach(BrowseWindow.allCases, id: \.self) { option in
                    Label(option.title, systemImage: option.symbol).tag(option)
                }
            }
            .pickerStyle(.inline)

            Picker("Sort", selection: sortSelection) {
                ForEach(BrowseSort.allCases, id: \.self) { option in
                    Label(option.title, systemImage: option.symbol).tag(option)
                }
            }
            .pickerStyle(.inline)
            .disabled(viewModel.window != .all)
        } label: {
            Image(systemName: "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("Filters")
        .accessibilityValue("\(viewModel.window.title), \(viewModel.sort.title)")
    }

    private var windowSelection: Binding<BrowseWindow> {
        Binding(
            get: { viewModel.window },
            set: { newValue in Task { await viewModel.setWindow(newValue) } }
        )
    }

    private var sortSelection: Binding<BrowseSort> {
        Binding(
            get: { viewModel.sort },
            set: { newValue in Task { await viewModel.setSort(newValue) } }
        )
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
            case .idle, .loading:
                LoadingStateView()
            case .empty:
                EmptyStateView(
                    title: String(localized: "Nothing to Browse"),
                    message: viewModel.window == .newTrailers
                        ? String(localized: "No new trailers came out this week.")
                        : String(localized: "No titles match \(viewModel.media.title), \(viewModel.window.title)."),
                    systemImage: "film"
                )
            case .loaded(let rows, let activity):
                list(rows, activity: activity)
            case .failed(let error):
                ErrorStateView(error: error) {
                    await viewModel.retry()
                }
        }
    }

    /// One row per title on a phone. Wider screens put two or three titles in each
    /// list row; see `CatalogGridMetrics`.
    private func list(_ rows: [BrowseRow], activity: LoadActivity) -> some View {
        CatalogColumnsReader { columns in
            List {
                let featuredGuides = viewModel.featuredGuides
                if !featuredGuides.isEmpty {
                    Section {
                        ForEach(featuredGuides) { feature in
                            WatchGuideFeatureCard(
                                feature: feature,
                                imageLoader: imageLoader,
                                onDismiss: {
                                    withAnimation { viewModel.dismissFeaturedGuide(id: feature.id) }
                                },
                                open: { route in router?.push(route) }
                            )
                            // Extra top and trailing room for the X on the card's corner.
                            .listRowInsets(EdgeInsets(top: 22, leading: 16, bottom: 8, trailing: 24))
                            .listRowSeparator(.hidden)
                        }
                    }
                    .listSectionSeparator(.hidden)
                }
                Section {
                    ForEach(CatalogGrid.rows(rows, columns: columns, id: \.id)) { gridRow in
                        CatalogColumnsRow(row: gridRow, columns: columns, id: \.id) { row in
                            rowCell(row, isFirst: row.id == rows.first?.id)
                        }
                        .id(gridRow.id)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 8))
                        .listRowSeparatorBetweenCells(
                            isFirst: gridRow.isFirst,
                            isLast: gridRow.isLast && activity != .loadingMore
                        )
                        .onAppear {
                            if gridRow.isLast {
                                Task { await viewModel.loadMore() }
                            }
                        }
                    }

                    if activity == .loadingMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .listRowSeparator(.hidden)
                    }
                }
                .listSectionSeparatorBetweenCells(isFirstSection: true, isLastSection: true)
            }
            .listStyle(.plain)
            .scrollPosition(id: $scrolledID)
            .overlay(alignment: .top) {
                LoadActivityBanner(activity: activity)
            }
        }
    }

    /// One title. The first title's watched eye is the feature tour's Browse stop.
    private func rowCell(_ row: BrowseRow, isFirst: Bool) -> some View {
        CatalogRowLayout {
            Button {
                open(row)
            } label: {
                CatalogRowView(
                    title: row.title,
                    nextUp: row.nextUp,
                    genre: row.genreLine,
                    metadata: row.formattedDate,
                    userScore: row.formattedUserScore,
                    kindLabel: row.media == .movie ? String(localized: "Movie") : String(localized: "TV"),
                    imagePath: row.posterPath,
                    imageKind: .poster,
                    placeholderSystemImage: row.media == .movie ? "film" : "tv",
                    imageLoader: imageLoader
                )
            }
            .buttonStyle(.plain)
        } control: {
            WatchedToggleButton(
                draft: row.listItem(),
                lists: lists,
                index: listsIndex,
                tvWatch: tvWatch,
                shows: shows
            ) {
                viewModel.noteListSaveFailed()
            }
            .tourAnchor(isFirst ? .browseEye : nil)
        }
    }

    private func open(_ row: BrowseRow) {
        switch row.media {
            case .movie:
                router?.push(.movieDetail(id: row.mediaID))
            case .tv:
                router?.push(.tvSeries(id: row.mediaID))
        }
    }
}
