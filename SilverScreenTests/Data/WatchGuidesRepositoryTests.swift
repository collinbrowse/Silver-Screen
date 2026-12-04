//
//  WatchGuidesRepositoryTests.swift
//  SilverScreenTests
//

import XCTest
@testable import SilverScreen

/// Catalog JSON shaped like `build_watch_guides.py` output, for repository and view model tests.
enum WatchGuideFixtures {
    /// Story order: Origins (2011), Show S1 (2021), Sequel (2008, released first), Show S2 (no date).
    /// Origins and Show S2 are essentials.
    static let catalogJSON = """
    {
      "generatedAt": "2026-12-03T00:00:00Z",
      "guides": [{
        "id": "finale",
        "title": "Finale",
        "tagline": "Everything before Finale.",
        "franchise": "Test Universe",
        "keywords": ["tu", "saga"],
        "target": {"movieID": 100, "title": "Finale", "posterPath": "/f.jpg", "backdropPath": "/fb.jpg",
                   "releaseDate": "2026-12-16"},
        "entries": [
          {"key": "movie-1", "kind": "movie", "movieID": 1, "title": "Origins", "posterPath": "/1.jpg",
           "releaseDate": "2011-07-22", "runtimeMinutes": 120, "genres": ["Action"], "voteAverage": 7,
           "popularity": 10, "storyPosition": 1, "essential": true, "essentialNote": "Introduces the hero."},
          {"key": "season-9-1", "kind": "season", "seriesID": 9, "seasonNumber": 1, "episodeCount": 4,
           "title": "Show", "posterPath": "/s1.jpg", "releaseDate": "2021-06-09", "runtimeMinutes": 200,
           "genres": ["Drama"], "voteAverage": 8, "popularity": 20, "storyPosition": 2,
           "seriesPosterPath": "/s.jpg", "seriesFirstAirDate": "2021-06-09"},
          {"key": "movie-2", "kind": "movie", "movieID": 2, "title": "Sequel", "posterPath": "/2.jpg",
           "releaseDate": "2008-04-30", "runtimeMinutes": 90, "storyPosition": 3},
          {"key": "season-9-2", "kind": "season", "seriesID": 9, "seasonNumber": 2, "episodeCount": 6,
           "title": "Show", "runtimeMinutes": 300, "storyPosition": 4, "essential": true,
           "essentialNote": "Sets up the finale."},
          {"key": "broken", "kind": "movie", "title": "No id", "storyPosition": 5}
        ]
      }]
    }
    """

    /// A repository over the fixture catalog with its own empty preferences suite.
    static func repository(preferences: WatchGuidePreferencesStore = freshPreferences()) -> WatchGuidesRepository {
        WatchGuidesRepository(data: Data(catalogJSON.utf8), logger: SilentLogger(), preferences: preferences)
    }

    /// An empty UserDefaults suite, so dismissals and Library changes never leak between tests.
    static func freshPreferences() -> WatchGuidePreferencesStore {
        let name = "WatchGuideTests-\(UUID().uuidString)"
        UserDefaults().removePersistentDomain(forName: name)
        return WatchGuidePreferencesStore(suiteName: name)
    }

    static func date(_ raw: String) -> Date {
        MovieRepository.parseReleaseDate(raw)!
    }
}

final class WatchGuidesRepositoryTests: XCTestCase {
    func test_decode_skipsMalformedEntryAndKeepsGuide() {
        let guide = WatchGuideFixtures.repository().guide(id: "finale")

        XCTAssertEqual(guide?.entries.map(\.id), ["movie-1", "season-9-1", "movie-2", "season-9-2"])
        XCTAssertEqual(guide?.target.releaseDate, WatchGuideFixtures.date("2026-12-16"))
    }

    func test_decode_readsEssentialsAndTheirNotes() throws {
        let guide = try XCTUnwrap(WatchGuideFixtures.repository().guide(id: "finale"))

        XCTAssertEqual(guide.entries.filter(\.isEssential).map(\.id), ["movie-1", "season-9-2"])
        XCTAssertEqual(guide.entries.first?.essentialNote, "Introduces the hero.")
        XCTAssertTrue(guide.hasEssentials)
    }

    func test_decode_whenFileIsMalformed_hasNoGuides() {
        let repository = WatchGuidesRepository(data: Data("{".utf8), logger: SilentLogger())

        XCTAssertTrue(repository.guides.isEmpty)
    }

    func test_entriesInReleaseOrder_sortsByDateAndPutsUndatedLast() throws {
        let guide = try XCTUnwrap(WatchGuideFixtures.repository().guide(id: "finale"))

        XCTAssertEqual(
            guide.entries(in: .release).map(\.id),
            ["movie-2", "movie-1", "season-9-1", "season-9-2"]
        )
    }

    func test_entriesInStoryOrder_followsStoryPosition() throws {
        let guide = try XCTUnwrap(WatchGuideFixtures.repository().guide(id: "finale"))

        XCTAssertEqual(
            guide.entries(in: .story).map(\.id),
            ["movie-1", "season-9-1", "movie-2", "season-9-2"]
        )
    }

    func test_membershipsForMovie_returnsStoryPosition() {
        let memberships = WatchGuideFixtures.repository().memberships(movieID: 2)

        XCTAssertEqual(memberships.map(\.guide.id), ["finale"])
        XCTAssertEqual(memberships.first?.storyPositions, [3])
    }

    func test_membershipsForTargetMovie_returnsGuideWithoutPositions() {
        let memberships = WatchGuideFixtures.repository().memberships(movieID: 100)

        XCTAssertEqual(memberships.first?.storyPositions, [])
    }

    func test_membershipsForSeries_listsEverySeason() {
        let memberships = WatchGuideFixtures.repository().memberships(seriesID: 9)

        XCTAssertEqual(memberships.first?.storyPositions, [2, 4])
    }

    func test_membershipsForUnlistedTitle_isEmpty() {
        XCTAssertTrue(WatchGuideFixtures.repository().memberships(movieID: 55).isEmpty)
    }

    func test_featured_includesGuideInsideTheWindow() {
        let repository = WatchGuideFixtures.repository()

        XCTAssertEqual(repository.featured(now: WatchGuideFixtures.date("2026-12-03")).map(\.id), ["finale"])
        XCTAssertEqual(repository.featured(now: WatchGuideFixtures.date("2027-01-20")).map(\.id), ["finale"])
    }

    func test_featured_excludesGuideOutsideTheWindow() {
        let repository = WatchGuideFixtures.repository()

        XCTAssertTrue(repository.featured(now: WatchGuideFixtures.date("2026-01-01")).isEmpty)
        XCTAssertTrue(repository.featured(now: WatchGuideFixtures.date("2027-03-01")).isEmpty)
    }

    func test_featuredOnBrowse_afterDismiss_dropsTheGuideButSearchStillFeaturesIt() {
        let repository = WatchGuideFixtures.repository()
        let now = WatchGuideFixtures.date("2026-12-03")

        repository.dismissFromBrowse(id: "finale")

        XCTAssertTrue(repository.featuredOnBrowse(now: now).isEmpty)
        XCTAssertEqual(repository.featured(now: now).map(\.id), ["finale"])
    }

    func test_dismissFromBrowse_isRememberedAcrossLaunches() {
        let preferences = WatchGuideFixtures.freshPreferences()
        WatchGuideFixtures.repository(preferences: preferences).dismissFromBrowse(id: "finale")

        let relaunched = WatchGuideFixtures.repository(preferences: preferences)

        XCTAssertTrue(relaunched.featuredOnBrowse(now: WatchGuideFixtures.date("2026-12-03")).isEmpty)
    }

    func test_libraryGuides_withNothingWatched_isEmpty() {
        XCTAssertTrue(WatchGuideFixtures.repository().libraryGuides { _ in false }.isEmpty)
    }

    func test_libraryGuides_onceWatched_staysAfterTheTitleIsUnmarked() {
        let repository = WatchGuideFixtures.repository()

        XCTAssertEqual(repository.libraryGuides { _ in true }.map(\.id), ["finale"])
        XCTAssertEqual(repository.libraryGuides { _ in false }.map(\.id), ["finale"])
    }

    func test_libraryGuides_afterRemove_doesNotComeBackOnItsOwn() {
        let repository = WatchGuideFixtures.repository()
        _ = repository.libraryGuides { _ in true }

        repository.removeFromLibrary(id: "finale")

        XCTAssertTrue(repository.libraryGuides { _ in true }.isEmpty)
    }

    func test_hasArrived_usesTheDeviceCalendarDayNotTheUTCInstant() throws {
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let release = WatchGuideFixtures.date("2026-12-18")
        // 6 PM Dec 17 in Los Angeles is already Dec 18 in UTC.
        let eveningBefore = try XCTUnwrap(pacific.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 18)))
        let morningOf = try XCTUnwrap(pacific.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 8)))

        XCTAssertFalse(WatchGuide.hasArrived(release, now: eveningBefore, calendar: pacific))
        XCTAssertTrue(WatchGuide.hasArrived(release, now: morningOf, calendar: pacific))
    }

    func test_seasonEntry_routesToSeasonWithSeriesSnapshot() throws {
        let guide = try XCTUnwrap(WatchGuideFixtures.repository().guide(id: "finale"))
        let season = try XCTUnwrap(guide.entries.first { $0.id == "season-9-1" })

        guard case .tvSeason(let seriesID, let name, let number, let snapshot, _) = season.route else {
            return XCTFail("expected a season route")
        }
        XCTAssertEqual(seriesID, 9)
        XCTAssertEqual(name, "Show")
        XCTAssertEqual(number, 1)
        XCTAssertEqual(snapshot.posterPath, "/s.jpg")
        XCTAssertNil(season.movieListDraft)
    }

    func test_movieEntry_buildsListDraftFromBundledFacts() throws {
        let guide = try XCTUnwrap(WatchGuideFixtures.repository().guide(id: "finale"))
        let draft = try XCTUnwrap(guide.entries.first?.movieListDraft)

        XCTAssertEqual(draft.id, 1)
        XCTAssertEqual(draft.kind, .movie)
        XCTAssertEqual(draft.genreNames, ["Action"])
    }
}

final class WatchGuideEntryStatusTests: XCTestCase {
    private func entry(_ id: String) throws -> WatchGuideEntry {
        let guide = try XCTUnwrap(WatchGuideFixtures.repository().guide(id: "finale"))
        return try XCTUnwrap(guide.entries.first { $0.id == id })
    }

    func test_movie_isWatchedWhenOnWatchedList() throws {
        let status = WatchGuideEntryStatus.of(try entry("movie-1"), isMovieWatched: { $0 == 1 }, completedEpisodes: [:])

        XCTAssertEqual(status, .watched)
    }

    func test_season_isPartialWithSomeEpisodes() throws {
        let completed = [9: [TVEpisodeRef(seasonNumber: 1, episodeNumber: 1), TVEpisodeRef(seasonNumber: 2, episodeNumber: 1)]]

        let status = WatchGuideEntryStatus.of(try entry("season-9-1"), isMovieWatched: { _ in false }, completedEpisodes: completed)

        XCTAssertEqual(status, .partial(watched: 1, of: 4))
        XCTAssertEqual(status.minutesLeft(of: try entry("season-9-1")), 150)
    }

    func test_season_isWatchedWhenEveryEpisodeIsDone() throws {
        let completed = [9: (1...4).map { TVEpisodeRef(seasonNumber: 1, episodeNumber: $0) }]

        let status = WatchGuideEntryStatus.of(try entry("season-9-1"), isMovieWatched: { _ in false }, completedEpisodes: completed)

        XCTAssertEqual(status, .watched)
        XCTAssertEqual(status.minutesLeft(of: try entry("season-9-1")), 0)
    }
}
