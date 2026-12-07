//
//  Route.swift
//  SilverScreen
//

import Foundation

/// Tabs on the bar. A stored `favorites` value still opens Library.
enum AppTab: Hashable, Sendable {
    case browse
    case library
    case search
}

extension AppTab: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? ""
        switch raw {
            case "favorites", "library":
                self = .library
            case "search":
                self = .search
            case "browse":
                self = .browse
            default:
                self = .browse
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
            case .browse:
                try container.encode("browse")
            case .library:
                try container.encode("library")
            case .search:
                try container.encode("search")
        }
    }
}

enum Route: Hashable, Sendable, Codable {
    case movieDetail(id: Int)
    case person(id: Int)
    case personCredits(personID: Int, personName: String, department: CreditDepartment)
    case collection(id: Int)
    case tvSeries(id: Int)
    /// Season detail. When `scrollToEpisodeNumber` is set (In Progress continue), the season
    /// scrolls so that episode sits at the top after load (Library uses one above last watched).
    case tvSeason(
        seriesID: Int,
        seriesName: String,
        seasonNumber: Int,
        seriesSnapshot: SeriesListSnapshot,
        scrollToEpisodeNumber: Int?
    )
    case tvEpisode(
        seriesID: Int,
        seriesName: String,
        seasonNumber: Int,
        episodeNumber: Int,
        seriesSnapshot: SeriesListSnapshot
    )
    /// One library list. The id is the list's stable UUID.
    case libraryList(id: UUID)
    case awardFamily(AwardFamily)
    case awardTitles(AwardTitleRequest)
    case genreBrowse(MergedGenre)
    /// A bundled watch guide, by its slug (`avengers-doomsday`).
    case watchGuide(id: String)
    /// Every logged watch, by month. Diary dependencies come from the environment.
    case diary
    /// One title's watches (and, for a show, its episode check-offs), from its detail page.
    /// `title` is the navigation title, so the screen needs no fetch to name itself.
    case titleHistory(kind: ListItemKind, id: Int, title: String, episode: TVEpisodeRef? = nil)
}

/// A link from outside the app, such as an App Store In-App Event, in the form
/// `thesilverscreen://guide/<guide id>`. The scheme is registered in Info.plist.
enum DeepLink: Equatable, Sendable {
    /// A bundled watch guide, by its slug (`avengers-doomsday`).
    case watchGuide(id: String)

    static let scheme = "thesilverscreen"

    /// Nil for another scheme, an unknown destination, or a missing id, so the app
    /// just opens where it was.
    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        let parts = [url.host()].compactMap { $0 } + url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2, parts[0].lowercased() == "guide", !parts[1].isEmpty else { return nil }
        self = .watchGuide(id: parts[1])
    }
}
