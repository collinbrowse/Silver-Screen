//
//  WatchGuide.swift
//  SilverScreen
//
//  A watch guide: every film and season that leads into one release (Avengers:
//  Doomsday), in story order, with the facts needed to sort by release and count
//  hours left offline. Guides are bundled; see WATCH_GUIDES.md.
//

import Foundation

/// The order a guide's entries are listed in. Story order is the default everywhere;
/// release order is only a view on the guide screen.
enum WatchGuideOrder: String, Sendable, CaseIterable, Hashable {
    /// In-universe order, as the guide's source lists it.
    case story
    /// Premiere date, oldest first. Taken from TMDB.
    case release
}

/// One guide, built around the release it prepares for.
struct WatchGuide: Sendable, Identifiable, Hashable {
    /// Stable slug (`avengers-doomsday`), used in routes.
    let id: String
    let title: String
    let tagline: String
    /// Franchise name for search and the header (`Marvel Cinematic Universe`).
    let franchise: String?
    /// Extra words that should find this guide in search (`mcu`, `marvel`).
    let keywords: [String]
    let target: WatchGuideTarget
    /// Entries in story order. Use `entries(in:)` for display.
    let entries: [WatchGuideEntry]

    /// Whether the guide has a short list of essentials to offer.
    var hasEssentials: Bool { entries.contains(where: \.isEssential) }

    /// Entries in `order`. Release order puts undated entries last and breaks ties by
    /// story position, so the list never reshuffles between launches.
    func entries(in order: WatchGuideOrder) -> [WatchGuideEntry] {
        switch order {
            case .story:
                return entries.sorted { $0.storyPosition < $1.storyPosition }
            case .release:
                return entries.sorted { lhs, rhs in
                    switch (lhs.releaseDate, rhs.releaseDate) {
                        case let (left?, right?) where left != right:
                            return left < right
                        case (.some, nil):
                            return true
                        case (nil, .some):
                            return false
                        default:
                            return lhs.storyPosition < rhs.storyPosition
                    }
                }
        }
    }

    /// The entry for a movie, when this guide lists it.
    func entry(movieID: Int) -> WatchGuideEntry? {
        entries.first { $0.work == .movie(id: movieID) }
    }

    /// Every season of a series this guide lists, in story order.
    func entries(seriesID: Int) -> [WatchGuideEntry] {
        entries.filter { $0.work.seriesID == seriesID }.sorted { $0.storyPosition < $1.storyPosition }
    }

    /// Whether a TMDB calendar day (parsed as UTC midnight) has arrived on the device's
    /// own calendar. Comparing the raw instant to `now` would call a film out the evening
    /// before its release anywhere west of UTC.
    static func hasArrived(_ day: Date, now: Date, calendar: Calendar = .current) -> Bool {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        guard let todayAsUTCDay = utc.date(from: today) else { return day <= now }
        return day <= todayAsUTCDay
    }
}

/// The release a guide leads into.
struct WatchGuideTarget: Sendable, Hashable {
    let movieID: Int
    let title: String
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: Date?
}

/// What an entry points at. TV entries are single seasons so a show split across the
/// timeline (Loki season 1 and 2) can sit in two places.
enum WatchGuideWork: Sendable, Hashable {
    case movie(id: Int)
    case season(seriesID: Int, seasonNumber: Int, episodeCount: Int)

    var seriesID: Int? {
        if case .season(let seriesID, _, _) = self { return seriesID }
        return nil
    }
}

/// One film or season in a guide.
struct WatchGuideEntry: Sendable, Identifiable, Hashable {
    /// `movie-<id>` or `season-<seriesID>-<number>`.
    let id: String
    let work: WatchGuideWork
    /// Movie title, or the series name for a season.
    let title: String
    let posterPath: String?
    /// Theatrical release, or the season's premiere.
    let releaseDate: Date?
    /// Whole runtime; a season sums its episodes. Zero when TMDB has no runtime yet.
    let runtimeMinutes: Int
    let genreNames: [String]
    let voteAverage: Double
    let popularity: Double
    /// 1-based place in story order.
    let storyPosition: Int
    /// The series' own poster and premiere, for a season's list snapshot.
    let seriesPosterPath: String?
    let seriesFirstAirDate: Date?
    /// On the guide's short list: it introduces a character or storyline the target uses.
    let isEssential: Bool
    /// Why it made the short list ("Introduces Yelena Belova and Red Guardian").
    let essentialNote: String?

    var route: Route {
        switch work {
            case .movie(let id):
                return .movieDetail(id: id)
            case .season(let seriesID, let seasonNumber, _):
                return .tvSeason(
                    seriesID: seriesID,
                    seriesName: title,
                    seasonNumber: seasonNumber,
                    seriesSnapshot: seriesSnapshot,
                    scrollToEpisodeNumber: nil
                )
        }
    }

    /// Snapshot for the eye on a movie row. Seasons have no row eye: marking one would
    /// mark the whole series, so a season is checked off on its own screen.
    var movieListDraft: ListItemDraft? {
        guard case .movie(let id) = work else { return nil }
        return ListItemDraft(
            id: id,
            kind: .movie,
            title: title,
            imagePath: posterPath,
            releaseDate: releaseDate,
            genreNames: genreNames,
            voteAverage: voteAverage,
            popularity: popularity
        )
    }

    private var seriesSnapshot: SeriesListSnapshot {
        SeriesListSnapshot(
            posterPath: seriesPosterPath,
            firstAirDate: seriesFirstAirDate,
            genreNames: genreNames,
            voteAverage: voteAverage,
            popularity: popularity
        )
    }
}

/// How far someone is through one entry.
enum WatchGuideEntryStatus: Sendable, Equatable {
    case unwatched
    /// Some of a season's episodes are checked off.
    case partial(watched: Int, of: Int)
    case watched

    /// Status from what the library already records: the Watched list for a movie, and
    /// the episode ledger for a season. A season with no episodes is never complete.
    static func of(
        _ entry: WatchGuideEntry,
        isMovieWatched: (Int) -> Bool,
        completedEpisodes: [Int: [TVEpisodeRef]]
    ) -> WatchGuideEntryStatus {
        switch entry.work {
            case .movie(let id):
                return isMovieWatched(id) ? .watched : .unwatched
            case .season(let seriesID, let seasonNumber, let episodeCount):
                let watched = completedEpisodes[seriesID, default: []]
                    .filter { $0.seasonNumber == seasonNumber && $0.episodeNumber <= episodeCount }
                    .count
                if episodeCount > 0, watched >= episodeCount { return .watched }
                return watched == 0 ? .unwatched : .partial(watched: watched, of: episodeCount)
        }
    }

    /// Minutes still to watch. A partly watched season counts its unwatched share.
    func minutesLeft(of entry: WatchGuideEntry) -> Int {
        switch self {
            case .watched:
                return 0
            case .unwatched:
                return entry.runtimeMinutes
            case .partial(let watched, let total):
                guard total > 0 else { return entry.runtimeMinutes }
                return entry.runtimeMinutes * (total - watched) / total
        }
    }
}

/// Where a title sits in a guide, for the link on its detail screen.
struct WatchGuideMembership: Sendable, Identifiable, Hashable {
    var id: String { guide.id }
    let guide: WatchGuide
    /// Story positions of the matched entries (one for a movie, one per season for a show).
    let storyPositions: [Int]
}
