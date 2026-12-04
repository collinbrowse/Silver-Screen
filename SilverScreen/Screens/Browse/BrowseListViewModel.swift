//
//  BrowseListViewModel.swift
//  SilverScreen
//
//  One list for Movies, TV, and the mixed All feed. Changing media, window,
//  or sort drops the pages on screen. A response whose generation does not
//  match that selection is ignored, including a page that arrives after refresh.
//

import Foundation

@Observable
@MainActor
final class BrowseListViewModel {
    private(set) var media: MediaTypes = .movies
    private(set) var window: BrowseWindow = .all
    private(set) var sort: BrowseSort = .popular
    private(set) var state: LoadState<[BrowseRow]> = .idle
    /// Whether another page can still extend the list on screen.
    private(set) var hasMore = true

    /// Changes when the three controls change, so the view can jump back to the top.
    private(set) var selectionToken = 0

    private let movies: MovieRepository
    private let shows: TVRepository
    private let annotations: AnnotationsRepository
    private let tvWatch: TVWatchRepository?
    private let watchGuides: WatchGuidesRepository
    private let locale: Locale
    private let timeZone: TimeZone
    private let today: @Sendable () -> Date

    private var generation = 0
    private var merge = BrowseMerge()
    private var moviePage = 1
    private var showPage = 1
    private var movieHasMore = true
    private var showHasMore = true
    private var activePagingTicket: Int?
    private var pagingTicket = 0
    private var pagingTask: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?

    init(
        movies: MovieRepository,
        shows: TVRepository,
        annotations: AnnotationsRepository,
        tvWatch: TVWatchRepository? = nil,
        watchGuides: WatchGuidesRepository = WatchGuidesRepository(guides: []),
        locale: Locale = .current,
        timeZone: TimeZone = .current,
        today: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.movies = movies
        self.shows = shows
        self.annotations = annotations
        self.tvWatch = tvWatch
        self.watchGuides = watchGuides
        self.locale = locale
        self.timeZone = timeZone
        self.today = today
        self.featuredGuides = Self.featuredGuides(in: watchGuides, now: today())
    }

    /// Guides promoted above the list: release within the feature window and not
    /// closed with the card's X. Refreshed each time Browse appears and on pull to
    /// refresh, so a guide joins and drops off as its window opens and ends.
    private(set) var featuredGuides: [WatchGuideFeature]

    /// Closes a guide's Browse card for good. Search and the Library still list it.
    func dismissFeaturedGuide(id: String) {
        watchGuides.dismissFromBrowse(id: id)
        featuredGuides.removeAll { $0.id == id }
    }

    /// Re-reads the feature window against today's date.
    func refreshFeaturedGuides() {
        featuredGuides = Self.featuredGuides(in: watchGuides, now: today())
    }

    private static func featuredGuides(in guides: WatchGuidesRepository, now: Date) -> [WatchGuideFeature] {
        guides.featuredOnBrowse(now: now).map { WatchGuideFeature(guide: $0, now: now) }
    }

    func load() async {
        guard case .idle = state else { return }
        await reload(keepVisible: false)
    }

    func retry() async {
        await reload(keepVisible: false)
    }

    /// Pull to refresh. The rows stay up until the new first page arrives.
    func refresh() async {
        refreshFeaturedGuides()
        await reload(keepVisible: true)
    }

    /// Each segment opens on that tab's popular list, the same lists Search shows before a query.
    func setMedia(_ media: MediaTypes) async {
        guard media != self.media else { return }
        self.media = media
        selectionToken += 1
        await reload(keepVisible: false)
    }

    func setWindow(_ window: BrowseWindow) async {
        guard window != self.window else { return }
        self.window = window
        selectionToken += 1
        await reload(keepVisible: false)
    }

    func setSort(_ sort: BrowseSort) async {
        guard sort != self.sort else { return }
        self.sort = sort
        selectionToken += 1
        await reload(keepVisible: false)
    }

    func noteListSaveFailed() {
        guard case .loaded(let rows, _) = state else { return }
        state = .loaded(rows, activity: .failed(.persistence))
    }

    /// Fetches the next page while keeping the current list on screen.
    /// A second call while one is in flight does nothing. A page that belongs
    /// to an older selection or an older refresh is discarded.
    func loadMore() async {
        guard hasMore, activePagingTicket == nil else { return }
        guard case .loaded(_, let activity) = state, activity.allowsLoadMore else { return }

        pagingTicket += 1
        let ticket = pagingTicket
        let token = generation
        activePagingTicket = ticket
        let task = Task { @MainActor in
            await self.fetchMore(token: token)
        }
        pagingTask = task
        await task.value
        if activePagingTicket == ticket {
            activePagingTicket = nil
            pagingTask = nil
        }
    }

    private func reload(keepVisible: Bool) async {
        cancelPaging()
        reloadTask?.cancel()
        generation += 1
        let token = generation
        let task = Task { @MainActor in
            await self.performReload(token: token, keepVisible: keepVisible)
        }
        reloadTask = task
        await task.value
    }

    private func performReload(token: Int, keepVisible: Bool) async {
        if Task.isCancelled || token != generation { return }

        let visible = loadedRows
        if keepVisible, let visible {
            state = .loaded(visible, activity: .refreshing)
        } else {
            resetBuffers()
            state = .loading
        }

        do {
            let fresh = try await fetchFirstPages()
            guard token == generation, !Task.isCancelled else { return }
            resetBuffers()
            apply(fresh)
            publish(activity: .none)
            await stampScores(token: token)
        } catch is CancellationError {
            return
        } catch {
            guard token == generation else { return }
            let appError = (error as? AppError) ?? .unknown
            if keepVisible, let visible {
                state = .loaded(visible, activity: .failed(appError))
            } else {
                state = .failed(appError)
            }
        }
    }

    private func fetchMore(token: Int) async {
        guard case .loaded(let current, _) = state else { return }
        state = .loaded(current, activity: .loadingMore)
        do {
            try await fetchNextPages()
            guard token == generation, !Task.isCancelled else { return }
            publish(activity: .none)
            await stampScores(token: token)
        } catch is CancellationError {
            guard token == generation else { return }
            if case .loaded(let rows, _) = state {
                state = .loaded(rows, activity: .none)
            }
        } catch {
            guard token == generation else { return }
            let appError = (error as? AppError) ?? .unknown
            let rows = loadedRows ?? current
            state = .loaded(rows, activity: .failed(appError))
        }
    }

    private struct FreshPages {
        var movies: MoviePage?
        var shows: TVSeriesPage?
    }

    private func fetchFirstPages() async throws -> FreshPages {
        switch media {
            case .movies:
                return FreshPages(movies: try await movieList(page: 1), shows: nil)
            case .tv:
                return FreshPages(movies: nil, shows: try await showList(page: 1))
            case .all:
                async let movieRequest = movieList(page: 1)
                async let showRequest = showList(page: 1)
                return try await FreshPages(movies: movieRequest, shows: showRequest)
        }
    }

    private func fetchNextPages() async throws {
        switch media {
            case .movies:
                guard movieHasMore else { return }
                let page = try await movieList(page: moviePage)
                guard !Task.isCancelled else { throw CancellationError() }
                let added = merge.appendMovies(page.movies.map(BrowseCandidate.movie))
                moviePage = page.page + 1
                movieHasMore = page.hasMore && added > 0
            case .tv:
                guard showHasMore else { return }
                let page = try await showList(page: showPage)
                guard !Task.isCancelled else { throw CancellationError() }
                let added = merge.appendShows(page.series.map(BrowseCandidate.series))
                showPage = page.page + 1
                showHasMore = page.hasMore && added > 0
            case .all:
                let fetchMovies = merge.needsMoviePage && movieHasMore
                let fetchShows = merge.needsShowPage && showHasMore
                if fetchMovies && fetchShows {
                async let movieRequest = movieList(page: moviePage)
                async let showRequest = showList(page: showPage)
                let (movieResult, showResult) = try await (movieRequest, showRequest)
                guard !Task.isCancelled else { throw CancellationError() }
                let moviesAdded = merge.appendMovies(movieResult.movies.map(BrowseCandidate.movie))
                moviePage = movieResult.page + 1
                movieHasMore = movieResult.hasMore && moviesAdded > 0
                let showsAdded = merge.appendShows(showResult.series.map(BrowseCandidate.series))
                showPage = showResult.page + 1
                showHasMore = showResult.hasMore && showsAdded > 0
                } else if fetchMovies {
                let page = try await movieList(page: moviePage)
                guard !Task.isCancelled else { throw CancellationError() }
                let added = merge.appendMovies(page.movies.map(BrowseCandidate.movie))
                moviePage = page.page + 1
                movieHasMore = page.hasMore && added > 0
                } else if fetchShows {
                let page = try await showList(page: showPage)
                guard !Task.isCancelled else { throw CancellationError() }
                let added = merge.appendShows(page.series.map(BrowseCandidate.series))
                showPage = page.page + 1
                showHasMore = page.hasMore && added > 0
                }
                merge.consume(sort: sort, moviesHaveMore: movieHasMore, showsHaveMore: showHasMore)
        }
    }

    /// Popular with the All window is the Search landing list.
    /// Now Playing and Upcoming are TMDB's own lists and ignore sort.
    /// New Trailers is one unpaged list, newest trailer first.

    private func movieList(page: Int) async throws -> MoviePage {
        switch window {
            case .nowPlaying:
                return try await movies.nowPlaying(page: page, locale: locale)
            case .upcoming:
                return try await movies.upcoming(page: page, locale: locale)
            case .newTrailers:
                return try await movies.newTrailers(locale: locale, today: today(), timeZone: timeZone)
            case .all:
                if sort == .popular {
                return try await movies.popular(page: page, locale: locale)
                }
                return try await movies.discover(
                    sort: sort,
                    window: .all,
                    page: page,
                    locale: locale,
                    today: today(),
                    timeZone: timeZone
                )
        }
    }

    private func showList(page: Int) async throws -> TVSeriesPage {
        switch window {
            case .nowPlaying:
                return try await shows.onTheAir(page: page, locale: locale)
            case .upcoming:
                return try await shows.upcoming(
                    page: page,
                    locale: locale,
                    today: today(),
                    timeZone: timeZone
                )
            case .newTrailers:
                return try await shows.newTrailers(locale: locale, today: today(), timeZone: timeZone)
            case .all:
                if sort == .popular {
                return try await shows.popular(page: page, locale: locale)
                }
                return try await shows.discover(
                    sort: sort,
                    window: .all,
                    page: page,
                    locale: locale,
                    today: today(),
                    timeZone: timeZone
                )
        }
    }

    private func apply(_ fresh: FreshPages) {
        if let movies = fresh.movies {
            let added = merge.appendMovies(movies.movies.map(BrowseCandidate.movie))
            moviePage = movies.page + 1
            movieHasMore = movies.hasMore && added > 0
        } else {
            movieHasMore = false
        }
        if let shows = fresh.shows {
            let added = merge.appendShows(shows.series.map(BrowseCandidate.series))
            showPage = shows.page + 1
            showHasMore = shows.hasMore && added > 0
        } else {
            showHasMore = false
        }
        if media == .all {
            merge.consume(sort: sort, moviesHaveMore: movieHasMore, showsHaveMore: showHasMore)
        }
    }

    /// Reads saved scores and TV Next up captions onto rows already on screen.
    /// Used when returning from a detail screen.
    func reloadDisplayedScores() async {
        await stampScores(token: generation)
    }

    private func stampScores(token: Int) async {
        let scores = await annotations.formattedScores()
        guard token == generation, case .loaded(let rows, _) = state else { return }
        let seriesIDs = rows.compactMap { $0.media == .tv ? $0.mediaID : nil }
        let nextUp = await tvWatch?.progressSubtitles(for: seriesIDs) ?? [:]
        guard token == generation else { return }
        let stamped = rows.map { row -> BrowseRow in
            let key: AnnotationKey = row.media == .movie ? .movie(row.mediaID) : .series(row.mediaID)
            let scored = row.withUserScore(scores[key])
            guard row.media == .tv else { return scored }
            return scored.withNextUp(nextUp[row.mediaID])
        }
        // A page or refresh that landed during the awaits stamps itself; writing this older
        // snapshot back would revert it. The activity is re-read so a finished page's
        // `.loadingMore` cannot stick.
        guard stamped != rows, case .loaded(let latest, let activity) = state, latest == rows else { return }
        state = .loaded(stamped, activity: activity)
    }

    private func publish(activity: LoadActivity) {
        let rows = currentCandidates.map { BrowseRow(candidate: $0) }
        switch media {
            case .movies:
                hasMore = movieHasMore
            case .tv:
                hasMore = showHasMore
            case .all:
                let moviesOpen = merge.movieCursor < merge.movies.count || movieHasMore
                let showsOpen = merge.showCursor < merge.shows.count || showHasMore
                hasMore = moviesOpen || showsOpen
        }
        if rows.isEmpty {
            state = activity == .none ? .empty : .loaded(rows, activity: activity)
            hasMore = false
        } else {
            state = .loaded(rows, activity: activity)
        }
    }

    private var currentCandidates: [BrowseCandidate] {
        switch media {
            case .movies: merge.movies
            case .tv: merge.shows
            case .all: merge.shown
        }
    }

    private var loadedRows: [BrowseRow]? {
        if case .loaded(let rows, _) = state { return rows }
        return nil
    }

    private func resetBuffers() {
        merge.reset()
        moviePage = 1
        showPage = 1
        movieHasMore = true
        showHasMore = true
    }

    private func cancelPaging() {
        pagingTask?.cancel()
        pagingTask = nil
        activePagingTicket = nil
    }
}
