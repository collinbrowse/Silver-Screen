//
//  WatchGuideViewModelTests.swift
//  SilverScreenTests
//

import XCTest
@testable import SilverScreen

@MainActor
final class WatchGuideViewModelTests: XCTestCase {
    private let now = WatchGuideFixtures.date("2026-12-03")

    private func guide() throws -> WatchGuide {
        try XCTUnwrap(WatchGuideFixtures.repository().guide(id: "finale"))
    }

    private func content(
        order: WatchGuideOrder = .release,
        hidesWatched: Bool = false,
        watchedMovies: Set<Int> = [],
        completed: [Int: [TVEpisodeRef]] = [:]
    ) throws -> WatchGuideContent {
        WatchGuideViewModel.content(
            guide: try guide(),
            order: order,
            hidesWatched: hidesWatched,
            isMovieWatched: { watchedMovies.contains($0) },
            completedEpisodes: completed,
            now: now
        )
    }

    func test_content_essentials_listsOnlyEssentialsNumberedFromOne() throws {
        let content = try WatchGuideViewModel.content(
            guide: guide(),
            order: .story,
            scope: .essentials,
            hidesWatched: false,
            isMovieWatched: { _ in false },
            completedEpisodes: [:],
            now: now
        )

        XCTAssertEqual(content.rows.map(\.id), ["movie-1", "season-9-2"])
        XCTAssertEqual(content.rows.map(\.number), [1, 2])
        XCTAssertEqual(content.rows.map(\.essentialNote), ["Introduces the hero.", "Sets up the finale."])
        XCTAssertEqual(content.progress.total, 2)
        XCTAssertEqual(content.essentialsToggleLabel, "Essentials Only (2)")
        XCTAssertEqual(content.viewLine, "Story Order · Essentials")
        XCTAssertTrue(content.isFiltered)
    }

    func test_content_allScope_hidesEssentialNotes() throws {
        let content = try content(order: .story)

        XCTAssertEqual(content.rows.count, 4)
        XCTAssertTrue(content.rows.allSatisfy { $0.essentialNote == nil })
        XCTAssertEqual(content.viewLine, "Story Order")
        XCTAssertFalse(content.isFiltered)
    }

    func test_content_essentials_countsOnlyEssentialsAsWatched() throws {
        let content = try WatchGuideViewModel.content(
            guide: guide(),
            order: .story,
            scope: .essentials,
            hidesWatched: false,
            isMovieWatched: { $0 == 1 || $0 == 2 },
            completedEpisodes: [:],
            now: now
        )

        XCTAssertEqual(content.progress.watched, 1)
        // The only essential left, Show S2, has no release date yet.
        XCTAssertNil(content.upNext)
    }

    func test_setScope_essentials_thenAll_restoresEveryRow() async {
        let viewModel = viewModel()
        await viewModel.load()

        viewModel.setScope(.essentials)
        guard case .loaded(let essentials, _) = viewModel.state else { return XCTFail("expected loaded") }
        viewModel.setScope(.all)
        guard case .loaded(let all, _) = viewModel.state else { return XCTFail("expected loaded") }

        XCTAssertEqual(essentials.rows.count, 2)
        XCTAssertEqual(all.rows.count, 4)
    }

    func test_content_essentialsAndHideWatched_listsUnwatchedEssentials() throws {
        let content = try WatchGuideViewModel.content(
            guide: guide(),
            order: .release,
            scope: .essentials,
            hidesWatched: true,
            isMovieWatched: { $0 == 1 },
            completedEpisodes: [:],
            now: now
        )

        XCTAssertEqual(content.rows.map(\.id), ["season-9-2"])
        XCTAssertEqual(content.viewLine, "Release Order · Essentials · Hiding watched")
    }

    func test_clearFilters_turnsOffEssentialsAndHideWatchedButKeepsOrder() async {
        let viewModel = viewModel()
        await viewModel.load()
        viewModel.setOrder(.release)
        viewModel.setScope(.essentials)
        viewModel.setHidesWatched(true)

        viewModel.clearFilters()

        guard case .loaded(let content, _) = viewModel.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(content.scope, .all)
        XCTAssertFalse(content.hidesWatched)
        XCTAssertEqual(content.order, .release)
    }

    func test_toggleLibrary_addsTheGuideThenRemovesIt() {
        let guides = WatchGuideFixtures.repository()
        let viewModel = viewModel(guides: guides)
        XCTAssertFalse(viewModel.isInLibrary)

        viewModel.toggleLibrary()
        XCTAssertTrue(viewModel.isInLibrary)
        XCTAssertTrue(guides.isInLibrary(id: "finale"))

        viewModel.toggleLibrary()
        XCTAssertFalse(viewModel.isInLibrary)
        XCTAssertFalse(guides.isInLibrary(id: "finale"))
    }

    func test_toggleLibrary_bringsBackAGuideRemovedFromTheLibrary() {
        let guides = WatchGuideFixtures.repository()
        _ = guides.libraryGuides { _ in true }
        guides.removeFromLibrary(id: "finale")
        let viewModel = viewModel(guides: guides)

        viewModel.toggleLibrary()

        XCTAssertEqual(guides.libraryGuides { _ in false }.map(\.id), ["finale"])
    }

    private func viewModel(guides: WatchGuidesRepository = WatchGuideFixtures.repository()) -> WatchGuideViewModel {
        let tvWatch = TVWatchRepository(store: InMemoryTVWatchStore(), lists: .empty(), logger: SilentLogger())
        return WatchGuideViewModel(
            guideID: "finale",
            guides: guides,
            tvWatch: tvWatch,
            listsIndex: ListsIndex(),
            now: { [now] in now }
        )
    }

    func test_content_releaseOrder_numbersRowsByPremiere() throws {
        let rows = try content(order: .release).rows

        XCTAssertEqual(rows.map(\.id), ["movie-2", "movie-1", "season-9-1", "season-9-2"])
        XCTAssertEqual(rows.map(\.number), [1, 2, 3, 4])
    }

    func test_content_storyOrder_followsGuideSource() throws {
        XCTAssertEqual(try content(order: .story).rows.map(\.id), ["movie-1", "season-9-1", "movie-2", "season-9-2"])
    }

    func test_content_progressCountsWatchedEntriesAndMinutesLeft() throws {
        let completed = [9: (1...4).map { TVEpisodeRef(seasonNumber: 1, episodeNumber: $0) }]

        let progress = try content(watchedMovies: [2], completed: completed).progress

        XCTAssertEqual(progress, WatchGuideProgress(watched: 2, total: 4, minutesLeft: 120 + 300))
    }

    func test_content_upNextSkipsWatchedAndUnreleasedEntries() throws {
        let completed = [9: (1...4).map { TVEpisodeRef(seasonNumber: 1, episodeNumber: $0) }]

        let upNext = try content(order: .release, watchedMovies: [1, 2], completed: completed).upNext

        XCTAssertNil(upNext, "season 2 has no release date, so nothing released is left")
    }

    func test_content_upNextIsFirstUnwatchedInChosenOrder() throws {
        XCTAssertEqual(try content(order: .story, watchedMovies: [1]).upNext?.id, "season-9-1")
    }

    func test_content_hideWatchedKeepsNumbersFromTheFullList() throws {
        let rows = try content(order: .release, hidesWatched: true, watchedMovies: [2]).rows

        XCTAssertEqual(rows.map(\.id), ["movie-1", "season-9-1", "season-9-2"])
        XCTAssertEqual(rows.map(\.number), [2, 3, 4])
    }

    func test_content_partialSeasonShowsEpisodeCount() throws {
        let completed = [9: [TVEpisodeRef(seasonNumber: 1, episodeNumber: 2)]]

        let row = try XCTUnwrap(try content(completed: completed).rows.first { $0.id == "season-9-1" })

        XCTAssertEqual(row.statusLine, "1 of 4 episodes watched")
        XCTAssertEqual(row.detailLine, "Season 1 · 4 episodes")
        XCTAssertFalse(row.isWatched)
        XCTAssertEqual(row.episodeProgress, EpisodeProgress(watched: 1, total: 4))
        XCTAssertEqual(row.episodeProgress?.fraction, 0.25)
    }

    func test_content_seasonProgressCircleIsEmptyThenComplete_andMoviesHaveNone() throws {
        let untouched = try content().rows
        XCTAssertEqual(untouched.first { $0.id == "season-9-1" }?.episodeProgress, EpisodeProgress(watched: 0, total: 4))
        XCTAssertNil(untouched.first { $0.id == "movie-1" }?.episodeProgress)

        let completed = [9: (1...4).map { TVEpisodeRef(seasonNumber: 1, episodeNumber: $0) }]
        let done = try XCTUnwrap(try content(completed: completed).rows.first { $0.id == "season-9-1" }?.episodeProgress)
        XCTAssertTrue(done.isComplete)
        XCTAssertEqual(done.accessibilityLabel, "Season watched")
    }

    func test_episodeProgress_labelsAndClampsTheFraction() {
        XCTAssertEqual(EpisodeProgress(watched: 3, total: 6).accessibilityLabel, "3 of 6 episodes watched")
        XCTAssertEqual(EpisodeProgress(watched: 0, total: 6).accessibilityLabel, "Season not watched")
        XCTAssertEqual(EpisodeProgress(watched: 0, total: 0).fraction, 0)
        XCTAssertFalse(EpisodeProgress(watched: 0, total: 0).isComplete)
        XCTAssertEqual(EpisodeProgress(watched: 7, total: 6).fraction, 1)
    }

    func test_content_undatedEntryIsUnreleasedWithoutAnEye() throws {
        let row = try XCTUnwrap(try content().rows.first { $0.id == "season-9-2" })

        XCTAssertFalse(row.isReleased)
        XCTAssertEqual(row.statusLine, "Release date to be announced")
    }

    func test_content_movieRowShowsYearAndRuntime() throws {
        let row = try XCTUnwrap(try content().rows.first { $0.id == "movie-1" })

        XCTAssertEqual(row.detailLine, "2011 · 2h")
        XCTAssertNotNil(row.movieDraft)
    }

    func test_runtime_formatsHoursAndMinutes() {
        XCTAssertEqual(WatchGuideViewModel.runtime(126), "2h 6m")
        XCTAssertEqual(WatchGuideViewModel.runtime(45), "45m")
    }

    func test_progress_timeLeftRoundsUpToWholeHours() {
        XCTAssertEqual(WatchGuideProgress(watched: 0, total: 1, minutesLeft: 61).timeLeftLine, "About 2 hours left")
        XCTAssertEqual(WatchGuideProgress(watched: 1, total: 1, minutesLeft: 0).timeLeftLine, "All caught up")
    }

    func test_load_whenGuideIsUnknown_isEmpty() async {
        let viewModel = WatchGuideViewModel(
            guideID: "missing",
            guides: WatchGuideFixtures.repository(),
            tvWatch: TVWatchRepository(store: InMemoryTVWatchStore(), lists: .empty(), logger: SilentLogger()),
            listsIndex: ListsIndex()
        )

        await viewModel.load()

        XCTAssertEqual(viewModel.state, .empty)
    }

    func test_load_withEmptyLibrary_loadsEveryRowUnwatched() async throws {
        let viewModel = viewModel()

        await viewModel.load()

        guard case .loaded(let content, .none) = viewModel.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(content.progress.watched, 0)
        XCTAssertEqual(content.rows.count, 4)
    }

    func test_load_opensInStoryOrder() async {
        let viewModel = viewModel()

        await viewModel.load()

        guard case .loaded(let content, _) = viewModel.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(content.order, .story)
        XCTAssertEqual(content.rows.map(\.id), ["movie-1", "season-9-1", "movie-2", "season-9-2"])
    }

    func test_setOrder_release_isNotCarriedToTheNextGuideScreen() async {
        let guides = WatchGuideFixtures.repository()
        let first = viewModel(guides: guides)
        await first.load()

        first.setOrder(.release)
        let second = viewModel(guides: guides)
        await second.load()

        guard case .loaded(let content, _) = second.state else { return XCTFail("expected loaded") }
        XCTAssertEqual(content.order, .story)
    }
}
