//
//  WatchGuideContent.swift
//  SilverScreen
//
//  What the watch guide screen shows: the header, progress, and one row per entry
//  in the chosen order. Built by `WatchGuideViewModel`; views only render it.
//

import Foundation

/// Which titles the guide lists.
enum WatchGuideScope: String, Sendable, Hashable {
    /// Every film and season in the guide.
    case all
    /// Only the short list that introduces characters or storylines in the target.
    case essentials
}

/// One guide, ready to render.
struct WatchGuideContent: Sendable, Equatable {
    let title: String
    let tagline: String
    /// "In theaters Dec 16, 2026", or "Released …" once the target is out.
    let releaseLine: String?
    /// The target's poster, for the header.
    let posterPath: String?
    let targetRoute: Route
    let order: WatchGuideOrder
    let scope: WatchGuideScope
    /// "Essentials Only (14)", or nil when the guide has no short list (the menu leaves
    /// the toggle out).
    let essentialsToggleLabel: String?
    let hidesWatched: Bool
    /// What the list above shows: "Story Order", then any filters, as in
    /// "Release Order · Essentials · Hiding watched".
    let viewLine: String
    /// Essentials or Hide Watched is on, so the list is not every title.
    var isFiltered: Bool { scope == .essentials || hidesWatched }
    let progress: WatchGuideProgress
    /// The first released, unwatched entry in the chosen order. Nil when caught up.
    let upNext: WatchGuideRow?
    /// Rows in the chosen scope and order, without watched rows when `hidesWatched` is on.
    let rows: [WatchGuideRow]
    /// Explains where the chosen order comes from.
    let orderFootnote: String
}

/// Totals across every entry in a guide, ignoring the Hide Watched filter.
struct WatchGuideProgress: Sendable, Equatable {
    let watched: Int
    let total: Int
    let minutesLeft: Int

    var fraction: Double { total == 0 ? 0 : Double(watched) / Double(total) }

    /// "12 of 63 watched".
    var countLine: String { String(localized: "\(watched) of \(total) watched") }

    /// "About 150 hours left", rounded up so the last few minutes still read as an hour.
    var timeLeftLine: String {
        guard minutesLeft > 0 else { return String(localized: "All caught up") }
        let hours = (minutesLeft + 59) / 60
        return hours == 1 ? String(localized: "About 1 hour left") : String(localized: "About \(hours) hours left")
    }
}

/// One film or season in the list.
struct WatchGuideRow: Identifiable, Sendable, Equatable {
    let id: String
    /// 1-based place in the chosen scope and order, counted before Hide Watched filters rows.
    let number: Int
    let title: String
    /// "2008 · 2h 6m" for a movie; "Season 2 · 6 episodes" for a season.
    let detailLine: String
    /// "3 of 6 episodes", "Coming Dec 18, 2026", or nil.
    let statusLine: String?
    /// Why the title is essential. Set only in the Essentials scope.
    let essentialNote: String?
    let isWatched: Bool
    let isReleased: Bool
    let imagePath: String?
    let route: Route
    /// The row eye's snapshot. Nil for seasons, which are checked off on their own screen.
    let movieDraft: ListItemDraft?
    /// Episodes watched for a season's progress circle. Nil for movies.
    let episodeProgress: EpisodeProgress?

    var kindLabel: String {
        movieDraft == nil ? String(localized: "TV") : String(localized: "Movie")
    }
}

extension WatchGuideOrder {
    /// "Story Order" or "Release Order", for the sort menu and the line above the list.
    var title: String {
        switch self {
            case .story: String(localized: "Story Order")
            case .release: String(localized: "Release Order")
        }
    }
}
