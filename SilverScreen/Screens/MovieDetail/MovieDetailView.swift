//
//  MovieDetailView.swift
//  SilverScreen
//

import SwiftUI

struct MovieDetailView: View {
    @State var viewModel: MovieDetailViewModel
    let lists: ListsRepository
    let listsIndex: ListsIndex
    let imageLoader: ImageLoader
    var router: NavigationRouter?
    var showsToolbarFavorite: Bool = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Namespace private var heroTransition
    @State private var selectedBackdropID: String?
    @State private var playingTrailer: MediaTrailer?
    @State private var loadingTrailerID: String?
    @Environment(DiaryContext.self) private var diaryContext: DiaryContext?
    /// The Watch History card's summary; the card shows only once it has history.
    @State private var watchHistory: WatchHistoryCardViewModel?
    @State private var titleWatch: TitleWatchViewModel?

    private let portraitCardWidth: CGFloat = 140

    private var fullscreenBinding: Binding<FullscreenImages?> {
        Binding(
            get: {
                if case .loaded(let content, _) = viewModel.state {
                    return content.fullscreenImages
                }
                return nil
            },
            set: { newValue in
                if newValue == nil {
                    viewModel.dismissImages()
                }
            }
        )
    }

    var body: some View {
        Group {
            switch viewModel.state {
                case .idle, .loading:
                    LoadingStateView()
                case .empty:
                    EmptyStateView(
                        title: String(localized: "Movie Unavailable"),
                        message: String(localized: "This movie could not be shown."),
                        systemImage: "film"
                    )
                case .loaded(let content, let activity):
                    loadedBody(content: content, activity: activity)
                case .failed(let error):
                    ErrorStateView(error: error) {
                    await viewModel.retry()
                    }
            }
        }
        .background(DesignTheme.canvas)
        .toolbar {
            if showsToolbarFavorite, case .loaded(let content, _) = viewModel.state {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    WatchedToggleButton(
                        draft: content.detail.listItem(),
                        lists: lists,
                        index: listsIndex,
                        chrome: false
                    ) {
                        viewModel.noteListSaveFailed()
                    }
                    ListMembershipButton(
                        draft: content.detail.listItem(),
                        lists: lists,
                        index: listsIndex
                    ) {
                        viewModel.noteListSaveFailed()
                    }
                }
            }
        }
        .task {
            if case .idle = viewModel.state {
                await viewModel.load()
            }
        }
        // Reloads when the movie finishes loading and whenever a screen writes the diary.
        .task(id: WatchHistoryLoadKey(subject: loadedSubject, revision: diaryContext?.revision)) {
            watchHistory = await WatchHistoryCardViewModel.refreshed(
                watchHistory,
                subject: loadedSubject,
                context: diaryContext
            )
            titleWatch = await TitleWatchViewModel.refreshed(
                titleWatch,
                title: loadedTitle,
                context: diaryContext
            )
        }
        // A rated newest watch also sets the movie's rating, so the rating card re-reads it.
        .onChange(of: diaryContext?.revision) { _, _ in
            Task { await viewModel.reloadPersonalDetail() }
        }
        .trailerPlayer($playingTrailer, loadingID: $loadingTrailerID)
        .fullScreenCover(item: showsToolbarFavorite ? fullscreenBinding : .constant(nil)) { selection in
            FullscreenImageViewer(
                images: selection.images,
                initialID: selection.initialID,
                imageKind: selection.kind,
                imageLoader: imageLoader
            ) {
                viewModel.dismissImages()
            }
            .navigationTransition(.zoom(sourceID: selection.initialID, in: heroTransition))
        }
    }

    /// The movie once its details have loaded, for Watch History.
    private var loadedTitle: LogWatchTitle? {
        if case .loaded(let content, _) = viewModel.state {
            return LogWatchTitle(movie: content.detail)
        }
        return nil
    }

    private var loadedSubject: DiarySubject? {
        if case .loaded(let content, _) = viewModel.state {
            return .movie(content.detail.id)
        }
        return nil
    }

    private var navigationTitle: String {
        if case .loaded(let content, _) = viewModel.state {
            return content.detail.title
        }
        return ""
    }

    @ViewBuilder
    private func loadedBody(content: MovieDetailContent, activity: LoadActivity) -> some View {
        ScrollViewReader { proxy in
            loadedScroll(content: content, activity: activity, scrollTo: { id in
                proxy.scrollTo(id, anchor: .top)
                })
            .tourScrolls(with: proxy)
        }
    }

    private func loadedScroll(
        content: MovieDetailContent,
        activity: LoadActivity,
        scrollTo: @escaping (String) -> Void
    ) -> some View {
        let bleedsToTop = content.images?.items.isEmpty == false
        return DetailPageReader { page in
            ScrollView {
                DetailPageSections(
                    page: page,
                    plan: MovieDetailLayout.plan(for: page.layout, showing: shownSections(content))
                ) { section, slot in
                    sectionView(section, in: slot, layout: page.layout, content: content, scrollTo: scrollTo)
                }
                .padding(.bottom, DesignSpacing.lg)
                .readableColumn(maxWidth: page.layout.columnCap)
                .coordinateSpace(.named("detailScroll"))
            }
            .overlay(alignment: .top) {
                if case .failed(let error) = activity {
                    Text("\(error.title): \(error.message)")
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(DesignSpacing.sm)
                        .frame(maxWidth: .infinity)
                        .background(Color.red)
                        .accessibilityLabel("\(error.title). \(error.message)")
                }
            }
        }
        .heroStatusBarBleed(enabled: bleedsToTop)
        .scrollingInlineTitle(navigationTitle, showsToolbarBackground: !bleedsToTop)
    }

    private func shownSections(_ content: MovieDetailContent) -> Set<MovieDetailLayout.Section> {
        var shown: Set<MovieDetailLayout.Section> = [
            .hero(.all), .hero(.backdrop), .hero(.identity), .rating, .storyline, .facts,
        ]
        if watchHistory?.hasHistory == true { shown.insert(.watchHistory) }
        if !viewModel.awardRows.isEmpty { shown.insert(.awards) }
        if content.cast != nil { shown.insert(.cast) }
        if content.crew != nil { shown.insert(.crew) }
        if content.similar != nil { shown.insert(.similar) }
        if content.collection != nil { shown.insert(.collection) }
        if content.reviews != nil { shown.insert(.reviews) }
        if !content.detail.streamingProviders.isEmpty { shown.insert(.attribution) }
        return shown
    }

    @ViewBuilder
    private func sectionView(
        _ section: MovieDetailLayout.Section,
        in slot: DetailSlot,
        layout: DetailPageLayout,
        content: MovieDetailContent,
        scrollTo: @escaping (String) -> Void
    ) -> some View {
        switch section {
            case .hero(let part):
                hero(content, layout: layout, part: part)
            case .rating:
                VStack(alignment: .leading, spacing: DesignSpacing.md) {
                    ratingCard(content)
                    WatchGuideLinkCard(subject: .movie(id: content.detail.id), router: router)
                }
            case .watchHistory:
                if let watchHistory {
                    WatchHistoryCard(
                        viewModel: watchHistory,
                        route: .titleHistory(kind: .movie, id: content.detail.id, title: content.detail.title)
                    )
                }
            case .storyline:
                storyline(content, scrollTo: scrollTo)
            case .facts:
                factsCard(content)
            case .awards:
                AwardRowsSection(rows: viewModel.awardRows)
            case .cast:
                if let cast = content.cast {
                    castCarousel(cast)
                }
            case .crew:
                if let crew = content.crew {
                    crewCarousel(crew)
                }
            case .similar:
                if let similar = content.similar {
                    similarCarousel(similar)
                }
            case .collection:
                if let collection = content.collection {
                    collectionCarousel(collection)
                }
            case .reviews:
                if let reviews = content.reviews {
                    reviewsSection(reviews, scrollTo: scrollTo, columns: layout.gridColumns(in: slot))
                }
            case .attribution:
                JustWatchAttributionFooter()
        }
    }

    private func hero(_ content: MovieDetailContent, layout: DetailPageLayout, part: DetailHeroPart) -> some View {
        DetailHero(
            title: content.detail.title,
            posterPath: content.detail.posterPath,
            images: content.images?.items ?? [],
            selectedImageID: $selectedBackdropID,
            imageLoader: imageLoader,
            transitionNamespace: heroTransition,
            onOpenPoster: { viewModel.openPoster() },
            onOpenImage: { viewModel.openImages(initialID: $0) },
            streamingProviders: content.detail.streamingProviders,
            aspectRatio: layout.heroAspectRatio,
            part: part
        ) {
            VStack(alignment: .leading, spacing: DesignSpacing.lg) {
                if !content.heroMetadataLine.isEmpty {
                    Text(content.heroMetadataLine)
                        .font(DesignTypography.metadata)
                        .foregroundStyle(DesignTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(content.heroMetadataAccessibilityLabel)
                }
                if !content.detail.trailers.isEmpty {
                    MediaMetadataPills(
                        trailers: content.detail.trailers,
                        loadingTrailerID: loadingTrailerID,
                        playTrailer: { presentTrailer($0, loadingID: $loadingTrailerID, selection: $playingTrailer) }
                    )
                }
            }
        }
    }

    /// The rating card, which the feature tour points at and scrolls to.
    private func ratingCard(_ content: MovieDetailContent) -> some View {
        TitleWatchSection(
            viewModel: titleWatch,
            formattedRating: content.formattedRating,
            ratingAccessibilityLabel: content.ratingAccessibilityLabel
        )
        .id(TourAnchor.ratingCard.scrollID)
        .tourAnchor(.ratingCard)
    }

    private func storyline(_ content: MovieDetailContent, scrollTo: @escaping (String) -> Void) -> some View {
        MediaDescriptionSection(
            overview: content.detail.overview,
            note: titleWatch?.reviewWatch?.review ?? content.userNote,
            notedOn: titleWatch?.formattedReviewDay ?? content.formattedNotedOn,
            onEdit: { titleWatch?.openReview() },
            scrollTo: scrollTo
        )
    }

    // MARK: - Carousels

    private func castCarousel(
        _ section: MovieDetailContent.CastSection
    ) -> some View {
        DetailCarousel(title: String(localized: "Top Billed Cast")) {
            ForEach(section.members) { member in
                Button {
                    router?.push(.person(id: member.personID))
                } label: {
                    VStack(alignment: .leading, spacing: DesignSpacing.sm) {
                        RemoteImageView(
                            path: member.profilePath,
                            kind: .profile,
                            width: portraitCardWidth,
                            aspectRatio: 2 / 3,
                            imageLoader: imageLoader,
                            placeholderSystemImage: "person.fill"
                        )
                        .carouselCard(width: portraitCardWidth, aspectRatio: 2 / 3)

                        VStack(alignment: .leading, spacing: DesignSpacing.sm) {
                            Text(member.name)
                                .font(DesignTypography.metadata.weight(.semibold))
                                .foregroundStyle(DesignTheme.textPrimary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(member.character.isEmpty ? " " : member.character)
                                .font(DesignTypography.chip)
                                .foregroundStyle(DesignTheme.textSecondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(castAccessibilityLabel(member))
                    }
                    .frame(width: portraitCardWidth, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disabled(router == nil)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(router == nil ? [] : .isButton)
            }
        }
    }

    private func crewCarousel(
        _ section: MovieDetailContent.CrewSection
    ) -> some View {
        DetailCarousel(title: String(localized: "Directors & Writers")) {
            ForEach(section.people) { person in
                Button {
                    router?.push(.person(id: person.id))
                } label: {
                    VStack(alignment: .leading, spacing: DesignSpacing.sm) {
                        RemoteImageView(
                            path: person.profilePath,
                            kind: .profile,
                            width: portraitCardWidth,
                            aspectRatio: 2 / 3,
                            imageLoader: imageLoader,
                            placeholderSystemImage: "person.fill"
                        )
                        .carouselCard(width: portraitCardWidth, aspectRatio: 2 / 3)

                        VStack(alignment: .leading, spacing: DesignSpacing.sm) {
                            Text(person.name)
                                .font(DesignTypography.metadata.weight(.semibold))
                                .foregroundStyle(DesignTheme.textPrimary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(person.rolesLabel)
                                .font(DesignTypography.chip)
                                .foregroundStyle(DesignTheme.textSecondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(person.name), \(person.rolesLabel)")
                    }
                    .frame(width: portraitCardWidth, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disabled(router == nil)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(router == nil ? [] : .isButton)
            }
        }
    }

    private func similarCarousel(
        _ section: MovieDetailContent.SimilarSection
    ) -> some View {
        DetailCarousel(title: String(localized: "More Like This")) {
            ForEach(section.items) { item in
                similarMovieCell(item)
            }
        }
    }

    private func collectionCarousel(
        _ section: MovieDetailContent.CollectionSection
    ) -> some View {
        DetailCarousel(title: section.title, onTitle: {
            router?.push(.collection(id: section.id))
            }) {
            ForEach(section.movies) { movie in
                moviePosterCell(
                    movie: movie,
                    subtitle: nil
                )
            }
        }
    }

    private func similarMovieCell(
        _ item: MovieDetailContent.SimilarSection.Item
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignSpacing.sm) {
            MoviePosterView(
                posterPath: item.movie.posterPath,
                imageLoader: imageLoader,
                width: portraitCardWidth
            )
            .overlay(alignment: .topTrailing) {
                CarouselRatingBadge(
                    formattedScore: viewModel.userScore(forMovieID: item.id),
                    isWatched: listsIndex.isOnWatched(item.movie.listItem().itemKey)
                )
                .padding(DesignSpacing.xs)
            }

            VStack(alignment: .leading, spacing: DesignSpacing.sm) {
                Text(item.movie.title)
                    .font(DesignTypography.metadata.weight(.semibold))
                    .foregroundStyle(DesignTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if !item.genreNames.isEmpty {
                    Text(item.genreNames.joined(separator: ", "))
                        .font(DesignTypography.chip)
                        .foregroundStyle(DesignTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if item.formattedReleaseDate != String(localized: "Not available") {
                    Text(item.formattedReleaseDate)
                        .font(DesignTypography.chip)
                        .foregroundStyle(DesignTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(similarAccessibilityLabel(item))
            .accessibilityAddTraits(router == nil ? [] : .isButton)
        }
        .frame(width: portraitCardWidth, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            router?.push(.movieDetail(id: item.id))
        }
        .accessibilityElement(children: .contain)
    }

    private func moviePosterCell(
        movie: Movie,
        subtitle: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignSpacing.sm) {
            MoviePosterView(
                posterPath: movie.posterPath,
                imageLoader: imageLoader,
                width: portraitCardWidth
            )
            .overlay(alignment: .topTrailing) {
                CarouselRatingBadge(
                    formattedScore: viewModel.userScore(forMovieID: movie.id),
                    isWatched: listsIndex.isOnWatched(movie.listItem().itemKey)
                )
                .padding(DesignSpacing.xs)
            }

            VStack(alignment: .leading, spacing: DesignSpacing.sm) {
                Text(movie.title)
                    .font(DesignTypography.metadata.weight(.semibold))
                    .foregroundStyle(DesignTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(DesignTypography.chip)
                        .foregroundStyle(DesignTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(movie.title)
            .accessibilityAddTraits(router == nil ? [] : .isButton)
        }
        .frame(width: portraitCardWidth, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            router?.push(.movieDetail(id: movie.id))
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Reviews

    private func reviewsSection(
        _ section: MovieDetailContent.ReviewsSection,
        scrollTo: @escaping (String) -> Void,
        columns: Int
    ) -> some View {
        ReviewPageList(
            items: section.items,
            hasMore: section.hasMore,
            totalCount: section.totalCount,
            isLoadingPage: section.isLoadingPage,
            pageError: section.pageError,
            loadMore: { await viewModel.loadMoreReviews() },
            scrollTo: scrollTo,
            columns: columns
        )
    }

    // MARK: - Story 1 metadata

    private func factsCard(_ content: MovieDetailContent) -> some View {
        SurfaceCard {
            let stack = dynamicTypeSize.isAccessibilitySize
            Group {
                if stack {
                    VStack(alignment: .leading, spacing: DesignSpacing.lg) {
                        factCell(label: String(localized: "Budget"), value: content.formattedBudget, accessibility: content.budgetAccessibilityLabel)
                        Divider()
                        factCell(label: String(localized: "Revenue"), value: content.formattedRevenue, accessibility: content.revenueAccessibilityLabel)
                        Divider()
                        factCell(label: String(localized: "Release Date"), value: content.formattedReleaseDate, accessibility: content.formattedReleaseDate)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top, spacing: 0) {
                            factCell(label: String(localized: "Budget"), value: content.formattedBudget, accessibility: content.budgetAccessibilityLabel)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Rectangle()
                                .fill(DesignTheme.separator.opacity(0.35))
                                .frame(width: 0.5)
                                .padding(.vertical, DesignSpacing.xs)
                            factCell(label: String(localized: "Revenue"), value: content.formattedRevenue, accessibility: content.revenueAccessibilityLabel)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, DesignSpacing.lg)
                        }
                        Divider()
                            .padding(.vertical, DesignSpacing.md)
                        factCell(label: String(localized: "Release Date"), value: content.formattedReleaseDate, accessibility: content.formattedReleaseDate)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func factCell(label: String, value: String, accessibility: String) -> some View {
        VStack(alignment: .leading, spacing: DesignSpacing.xs) {
            Text(label.uppercased())
                .font(DesignTypography.factLabel)
                .foregroundStyle(DesignTheme.textMuted)
                .tracking(0.6)
            Text(value)
                .font(DesignTypography.factValue)
                .foregroundStyle(DesignTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label), \(accessibility)")
    }

    private func castAccessibilityLabel(_ member: CastMember) -> String {
        if member.character.isEmpty {
            return member.name
        }
        return String(localized: "\(member.name) as \(member.character)")
    }

    private func similarAccessibilityLabel(_ item: MovieDetailContent.SimilarSection.Item) -> String {
        var parts = [item.movie.title]
        if !item.genreNames.isEmpty {
            parts.append(item.genreNames.joined(separator: ", "))
        }
        if item.formattedReleaseDate != String(localized: "Not available") {
            parts.append(item.formattedReleaseDate)
        }
        return parts.joined(separator: ", ")
    }
}

/// Where each section of a movie page goes.
enum MovieDetailLayout {
    enum Section: DetailPageSection {
        case hero(DetailHeroPart)
        case rating
        /// Watch History, under the rating card, once the movie has diary watches.
        case watchHistory
        case storyline
        case facts
        case awards
        case cast
        case crew
        case similar
        case collection
        case reviews
        case attribution

        var carriesOwnInset: Bool {
            switch self {
                case .hero, .cast, .crew, .similar, .collection, .reviews:
                    true
                case .rating, .watchHistory, .storyline, .facts, .awards, .attribution:
                    false
            }
        }
    }

    /// The sections in `shown`, placed for `layout`.
    ///
    /// - Phone and wide page: rating, Log watch, storyline, then facts and awards. A wide page puts
    ///   awards in the side column with facts in the main one, since a long awards card
    ///   already outweighs the rest; with no awards, facts take the side column.
    ///   Carousels and reviews run full width below.
    /// - Across a fold: the leading pane has the title, facts, rating, Log watch,
    ///   storyline, and reviews; the trailing pane has awards and the carousels.
    static func plan(for layout: DetailPageLayout, showing shown: Set<Section>) -> DetailPagePlan<Section> {
        let hasAwards = shown.contains(.awards)
        let plan = switch layout {
            case .stacked, .columns:
                DetailPagePlan<Section>(
                    top: [.hero(.all)],
                    main: hasAwards ? [.rating, .watchHistory, .storyline, .facts] : [.rating, .watchHistory, .storyline],
                    side: hasAwards ? [.awards] : [.facts],
                    below: [.cast, .crew, .similar, .collection, .reviews, .attribution]
                )
            case .panes:
                DetailPagePlan<Section>(
                    top: [.hero(.backdrop)],
                    main: [.hero(.identity), .facts, .rating, .watchHistory, .storyline, .reviews],
                    side: [.awards, .cast, .crew, .similar, .collection],
                    below: [.attribution]
                )
        }
        return plan.keeping(shown.contains)
    }
}
