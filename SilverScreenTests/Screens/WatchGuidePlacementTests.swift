//
//  WatchGuidePlacementTests.swift
//  SilverScreenTests
//
//  The guide cards and links each screen's view model hands its view.
//

import XCTest
@testable import SilverScreen

@MainActor
final class WatchGuidePlacementTests: XCTestCase {
    private let guides = WatchGuideFixtures.repository()
    private let emptyPage = Data("""
        {"page": 1, "total_pages": 1, "results": []}
        """.utf8)

    func test_movieDetail_whenMovieIsInAGuide_exposesItsLink() {
        let viewModel = MovieDetailViewModel(
            movieID: 2,
            movies: MovieRepository.test(client: FakeHTTPClient(stub: .success(emptyPage))),
            annotations: .empty(),
            lists: .empty(),
            watchGuides: guides
        )

        XCTAssertEqual(viewModel.watchGuideLinks.map(\.detail), ["No. 3 of 4 in story order"])
    }

    func test_movieDetail_whenMovieIsInNoGuide_hasNoLinks() {
        let viewModel = MovieDetailViewModel(
            movieID: 55,
            movies: MovieRepository.test(client: FakeHTTPClient(stub: .success(emptyPage))),
            annotations: .empty(),
            lists: .empty(),
            watchGuides: guides
        )

        XCTAssertTrue(viewModel.watchGuideLinks.isEmpty)
    }

    func test_tvSeries_exposesEverySeasonPosition() {
        let viewModel = TVSeriesViewModel(
            seriesID: 9,
            shows: TVRepository.test(client: FakeHTTPClient(stub: .success(emptyPage))),
            annotations: .empty(),
            lists: .empty(),
            watchGuides: guides
        )

        XCTAssertEqual(viewModel.watchGuideLinks.map(\.detail), ["Nos. 2 and 4 of 4 in story order"])
    }

    func test_tvSeason_exposesOnlyThatSeasonsPosition() {
        let viewModel = TVSeasonViewModel(
            seriesID: 9,
            seriesName: "Show",
            seasonNumber: 2,
            shows: TVRepository.test(client: FakeHTTPClient(stub: .success(emptyPage))),
            annotations: .empty(),
            watchGuides: guides
        )

        XCTAssertEqual(viewModel.watchGuideLinks.map(\.detail), ["No. 4 of 4 in story order"])
    }

    func test_browse_insideTheFeatureWindow_featuresTheGuide() {
        let viewModel = makeBrowse(today: WatchGuideFixtures.date("2026-12-03"))

        XCTAssertEqual(viewModel.featuredGuides.map(\.headline), ["Get ready for Finale"])
    }

    func test_browse_outsideTheFeatureWindow_featuresNothing() {
        let viewModel = makeBrowse(today: WatchGuideFixtures.date("2026-01-01"))

        XCTAssertTrue(viewModel.featuredGuides.isEmpty)
    }

    func test_search_listsEveryGuideOnTheShelfPage() {
        let viewModel = makeSearch()

        XCTAssertEqual(viewModel.allGuideFeatures.map(\.id), ["finale"])
    }

    func test_search_beforeAnyQuery_matchesNoGuides() {
        XCTAssertTrue(makeSearch().matchingGuideFeatures.isEmpty)
    }

    func test_search_whenQueryMatchesAKeyword_listsTheGuide() async {
        let viewModel = makeSearch()
        viewModel.query = "saga"

        await viewModel.submit()

        XCTAssertEqual(viewModel.matchingGuideFeatures.map(\.id), ["finale"])
    }

    func test_search_whenQueryMatchesNothing_listsNoGuide() async {
        let viewModel = makeSearch()
        viewModel.query = "zzzz"

        await viewModel.submit()

        XCTAssertTrue(viewModel.matchingGuideFeatures.isEmpty)
    }

    // MARK: - Helpers

    private func makeBrowse(today: Date) -> BrowseListViewModel {
        let client = FakeHTTPClient(stub: .success(emptyPage))
        return BrowseListViewModel(
            movies: MovieRepository.test(client: client),
            shows: TVRepository.test(client: client),
            annotations: .empty(),
            watchGuides: guides,
            today: { today }
        )
    }

    private func makeSearch() -> SearchViewModel {
        let client = RoutingHTTPClient(routes: [
            "search/movie": .success(emptyPage),
            "search/tv": .success(emptyPage),
            "search/person": .success(emptyPage),
        ])
        return SearchViewModel(
            movies: MovieRepository.test(client: client),
            shows: TVRepository.test(client: client),
            people: PersonRepository.test(client: client),
            annotations: .empty(),
            watchGuides: guides,
            sleeper: NoopSleeper(),
            now: { WatchGuideFixtures.date("2026-12-03") }
        )
    }
}
