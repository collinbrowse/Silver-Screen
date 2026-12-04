//
//  WatchGuidePlacementTests.swift
//  SilverScreenTests
//
//  The guide cards and links each screen's view model hands its view.
//

import Synchronization
import XCTest
@testable import SilverScreen

@MainActor
final class WatchGuidePlacementTests: XCTestCase {
    private let guides = WatchGuideFixtures.repository()
    private let libraryLists = ListsRepository.empty()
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

    func test_search_insideTheFeatureWindow_leadsTheAwardShelvesWithTheGuide() {
        let ids = makeSearch(now: WatchGuideFixtures.date("2027-01-20")).homeShelves.map(\.id)

        XCTAssertEqual(ids, ["guide-finale", "award-academy", "award-bafta", "award-emmy"])
    }

    func test_search_moreThan45DaysAfterRelease_showsOnlyAwardShelves() {
        let ids = makeSearch(now: WatchGuideFixtures.date("2027-02-05")).homeShelves.map(\.id)

        XCTAssertEqual(ids, ["award-academy", "award-bafta", "award-emmy"])
    }

    func test_search_moreThan45DaysAfterRelease_stillFindsTheGuideByName() async {
        let viewModel = makeSearch(now: WatchGuideFixtures.date("2027-06-01"))
        viewModel.query = "finale"

        await viewModel.submit()

        XCTAssertEqual(viewModel.matchingGuideFeatures.map(\.id), ["finale"])
    }

    func test_browse_refreshFeaturedGuides_whenTheWindowOpensLater_featuresTheGuide() {
        let clock = TestClock(WatchGuideFixtures.date("2026-01-01"))
        let client = FakeHTTPClient(stub: .success(emptyPage))
        let viewModel = BrowseListViewModel(
            movies: MovieRepository.test(client: client),
            shows: TVRepository.test(client: client),
            annotations: .empty(),
            watchGuides: guides,
            today: { clock.now }
        )

        clock.now = WatchGuideFixtures.date("2026-12-03")
        viewModel.refreshFeaturedGuides()

        XCTAssertEqual(viewModel.featuredGuides.map(\.headline), ["Get ready for Finale"])
    }

    func test_browse_dismissFeaturedGuide_removesTheCard() {
        let viewModel = makeBrowse(today: WatchGuideFixtures.date("2026-12-03"))

        viewModel.dismissFeaturedGuide(id: "finale")

        XCTAssertTrue(viewModel.featuredGuides.isEmpty)
    }

    func test_browse_dismissedGuide_staysHiddenForANewViewModel() {
        let day = WatchGuideFixtures.date("2026-12-03")
        makeBrowse(today: day).dismissFeaturedGuide(id: "finale")

        XCTAssertTrue(makeBrowse(today: day).featuredGuides.isEmpty)
    }

    func test_library_withNoGuideTitleWatched_listsNoGuide() async {
        let viewModel = LibraryHomeViewModel(lists: .empty(), watchGuides: guides)

        await viewModel.load()

        XCTAssertTrue(viewModel.displayedGuides.isEmpty)
    }

    func test_library_afterWatchingAGuideMovie_listsTheGuide() async throws {
        let lists = ListsRepository.empty()
        _ = try await lists.addToWatched(movieDraft(id: 1))
        let viewModel = LibraryHomeViewModel(lists: lists, watchGuides: guides)

        await viewModel.load()

        XCTAssertEqual(viewModel.displayedGuides.map(\.title), ["Finale"])
        XCTAssertEqual(viewModel.displayedGuides.map(\.detail), ["Watch Guide · 4 titles"])
        XCTAssertEqual(viewModel.displayedGuides.first?.route, .watchGuide(id: "finale"))
    }

    func test_library_removeGuide_keepsItOutAfterReload() async throws {
        let lists = ListsRepository.empty()
        _ = try await lists.addToWatched(movieDraft(id: 1))
        let viewModel = LibraryHomeViewModel(lists: lists, watchGuides: guides)
        await viewModel.load()
        let row = try XCTUnwrap(viewModel.displayedGuides.first)

        viewModel.removeGuide(row)
        await viewModel.load()

        XCTAssertTrue(viewModel.displayedGuides.isEmpty)
    }

    func test_library_peopleSegment_listsNoGuide() async throws {
        let lists = ListsRepository.empty()
        _ = try await lists.addToWatched(movieDraft(id: 1))
        let viewModel = LibraryHomeViewModel(lists: lists, watchGuides: guides)
        await viewModel.load()

        viewModel.segment = .people

        XCTAssertTrue(viewModel.displayedGuides.isEmpty)
    }

    func test_library_newGuide_joinsTheTopOfTheCustomLists() async throws {
        let viewModel = try await libraryWithGuideAndLists()

        XCTAssertEqual(names(viewModel.displayedCustomRows), ["Finale", "Noir", "Friday"])
        XCTAssertTrue(viewModel.canReorderLists)
    }

    func test_library_dragGuideBelowAList_keepsThatPlaceAfterReload() async throws {
        let viewModel = try await libraryWithGuideAndLists()

        await viewModel.moveCustomRows(from: [0], to: 2)
        let reopened = LibraryHomeViewModel(lists: libraryLists, watchGuides: guides)
        await reopened.load()

        XCTAssertEqual(names(viewModel.displayedCustomRows), ["Noir", "Finale", "Friday"])
        XCTAssertEqual(names(reopened.displayedCustomRows), ["Noir", "Finale", "Friday"])
    }

    func test_library_dragListAboveGuide_movesTheListInTheListsStore() async throws {
        let viewModel = try await libraryWithGuideAndLists()

        await viewModel.moveCustomRows(from: [2], to: 0)

        XCTAssertEqual(names(viewModel.displayedCustomRows), ["Friday", "Finale", "Noir"])
        let stored = try await libraryLists.snapshot().lists(in: .moviesAndTV).filter { !$0.isSystem }
        XCTAssertEqual(stored.map(\.name), ["Friday", "Noir"])
    }

    func test_library_dragInPeople_keepsTheGuidesPlace() async throws {
        let viewModel = try await libraryWithGuideAndLists()
        await viewModel.moveCustomRows(from: [0], to: 2)
        _ = try await libraryLists.createList(name: "Directors", segment: .people)
        _ = try await libraryLists.createList(name: "Actors", segment: .people)
        viewModel.segment = .people
        await viewModel.load()

        await viewModel.moveCustomRows(from: [1], to: 0)
        let reopened = LibraryHomeViewModel(lists: libraryLists, watchGuides: guides)
        await reopened.load()

        XCTAssertEqual(names(reopened.displayedCustomRows), ["Noir", "Finale", "Friday"])
    }

    func test_library_whileFindListHidesTheGuide_cannotReorder() async throws {
        let viewModel = try await libraryWithGuideAndLists()

        viewModel.searchText = "Noir"

        XCTAssertFalse(viewModel.canReorderLists)
    }

    func test_customRows_guideWhoseListWasDeleted_followsTheListBeforeIt() throws {
        let (a, b, c) = (customList("A"), customList("B"), customList("C"))
        let guide = LibraryGuideRow(guide: try XCTUnwrap(guides.guide(id: "finale")))
        let saved = [a, b].map { LibraryCustomRow.list($0).id } + [LibraryCustomRow.guide(guide).id]

        let rows = LibraryCustomRow.merged(lists: [a, c], guides: [guide], savedOrder: saved)

        XCTAssertEqual(rows.map(\.id), [LibraryCustomRow.list(a).id, LibraryCustomRow.guide(guide).id, LibraryCustomRow.list(c).id])
    }

    /// Two custom lists, Noir then Friday, and the guide joined through a watched movie.
    private func libraryWithGuideAndLists() async throws -> LibraryHomeViewModel {
        _ = try await libraryLists.createList(name: "Noir", segment: .moviesAndTV)
        _ = try await libraryLists.createList(name: "Friday", segment: .moviesAndTV)
        _ = try await libraryLists.addToWatched(movieDraft(id: 1))
        let viewModel = LibraryHomeViewModel(lists: libraryLists, watchGuides: guides)
        await viewModel.load()
        return viewModel
    }

    private func customList(_ name: String) -> LibraryList {
        LibraryList(id: UUID(), name: name, segment: .moviesAndTV, system: nil, sort: .dateAdded, position: 0)
    }

    private func names(_ rows: [LibraryCustomRow]) -> [String] {
        rows.map { row in
            switch row {
                case .list(let list): list.name
                case .guide(let guide): guide.title
            }
        }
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

    private func movieDraft(id: Int) -> ListItemDraft {
        ListItemDraft(
            id: id,
            kind: .movie,
            title: "Origins",
            imagePath: nil,
            releaseDate: nil,
            genreNames: [],
            voteAverage: 0,
            popularity: 0
        )
    }

    private func makeSearch(now: Date = WatchGuideFixtures.date("2026-12-03")) -> SearchViewModel {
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
            now: { now }
        )
    }
}

/// A date a test can move forward between calls to a view model's `today`.
private final class TestClock: Sendable {
    private let value: Mutex<Date>

    init(_ date: Date) {
        value = Mutex(date)
    }

    var now: Date {
        get { value.withLock { $0 } }
        set { value.withLock { $0 = newValue } }
    }
}
