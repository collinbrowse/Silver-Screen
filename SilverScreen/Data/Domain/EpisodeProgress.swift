//
//  EpisodeProgress.swift
//  SilverScreen
//
//  Episodes watched out of a total, for a season or a whole series. Drives
//  `EpisodeProgressRing` on guide rows, season posters, and In Progress rows.
//

import Foundation

struct EpisodeProgress: Sendable, Equatable {
    let watched: Int
    let total: Int

    /// 0...1. Nothing to watch reads as empty.
    var fraction: Double {
        total > 0 ? min(1, Double(watched) / Double(total)) : 0
    }

    var isComplete: Bool { total > 0 && watched >= total }

    /// Some episodes watched, but not all.
    var isPartial: Bool { watched > 0 && !isComplete }

    /// "3 of 6 episodes watched", "All episodes watched", or "No episodes watched".
    var accessibilityLabel: String {
        if isComplete { return String(localized: "All episodes watched") }
        if watched == 0 { return String(localized: "No episodes watched") }
        return String(localized: "\(watched) of \(total) episodes watched")
    }
}

extension TVSeriesWatchState {
    /// Checked-off episodes numbered 1 through `episodeCount` in one season. Orphans past
    /// a shrunk TMDB count do not count.
    func episodeProgress(seasonNumber: Int, episodeCount: Int) -> EpisodeProgress {
        guard episodeCount > 0 else { return EpisodeProgress(watched: 0, total: 0) }
        let watched = completed.count(where: {
            $0.seasonNumber == seasonNumber && (1...episodeCount).contains($0.episodeNumber)
        })
        return EpisodeProgress(watched: watched, total: episodeCount)
    }

    /// Progress across every regular season (specials left out), for a whole series.
    func episodeProgress(against seasons: [TVSeasonSummary]) -> EpisodeProgress {
        Self.regularSeasons(seasons).reduce(EpisodeProgress(watched: 0, total: 0)) { sum, season in
            let one = episodeProgress(seasonNumber: season.seasonNumber, episodeCount: season.episodeCount)
            return EpisodeProgress(watched: sum.watched + one.watched, total: sum.total + one.total)
        }
    }
}
