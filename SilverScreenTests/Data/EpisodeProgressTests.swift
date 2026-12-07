//
//  EpisodeProgressTests.swift
//  SilverScreenTests
//

import XCTest
@testable import SilverScreen

final class EpisodeProgressTests: XCTestCase {
    private func state(_ refs: [(Int, Int)]) -> TVSeriesWatchState {
        var state = TVSeriesWatchState(seriesID: 1)
        for (season, episode) in refs {
            state.mark(seasonNumber: season, episodeNumber: episode)
        }
        return state
    }

    private func season(_ number: Int, episodes: Int) -> TVSeasonSummary {
        TVSeasonSummary(id: number, name: "Season \(number)", seasonNumber: number, episodeCount: episodes, airDate: nil, posterPath: nil)
    }

    func test_seasonProgress_countsOnlyThatSeasonsNumberedEpisodes() {
        let progress = state([(1, 1), (1, 2), (1, 9), (2, 1)]).episodeProgress(seasonNumber: 1, episodeCount: 6)

        XCTAssertEqual(progress, EpisodeProgress(watched: 2, total: 6), "episode 9 is past a shrunk count")
        XCTAssertTrue(progress.isPartial)
    }

    func test_seriesProgress_sumsRegularSeasonsAndSkipsSpecials() {
        let seasons = [season(0, episodes: 4), season(1, episodes: 6), season(2, episodes: 8)]

        let progress = state([(1, 1), (2, 3)]).episodeProgress(against: seasons)

        XCTAssertEqual(progress, EpisodeProgress(watched: 2, total: 14))
    }

    func test_labelsAndClampsTheFraction() {
        XCTAssertEqual(EpisodeProgress(watched: 3, total: 6).accessibilityLabel, "3 of 6 episodes watched")
        XCTAssertEqual(EpisodeProgress(watched: 0, total: 6).accessibilityLabel, "No episodes watched")
        XCTAssertEqual(EpisodeProgress(watched: 6, total: 6).accessibilityLabel, "All episodes watched")
        XCTAssertEqual(EpisodeProgress(watched: 0, total: 0).fraction, 0)
        XCTAssertFalse(EpisodeProgress(watched: 0, total: 0).isComplete)
        XCTAssertFalse(EpisodeProgress(watched: 6, total: 6).isPartial)
        XCTAssertEqual(EpisodeProgress(watched: 7, total: 6).fraction, 1)
    }
}
