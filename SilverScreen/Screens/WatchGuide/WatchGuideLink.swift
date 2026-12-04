//
//  WatchGuideLink.swift
//  SilverScreen
//
//  The line a detail screen shows when its title is part of a watch guide, so people
//  find a guide while browsing the titles in it.
//

import Foundation

/// The title a detail screen is showing.
enum WatchGuideSubject: Sendable, Hashable {
    case movie(id: Int)
    case series(id: Int)
    case season(seriesID: Int, seasonNumber: Int)
}

/// One guide link on a detail screen.
struct WatchGuideLink: Sendable, Identifiable, Equatable {
    var id: String { guideID }
    let guideID: String
    /// The guide's name ("Avengers: Doomsday"). The card labels it Watch Guide first.
    let title: String
    /// "No. 12 of 63 in story order", or "63 titles lead into this film" for the target.
    let detail: String

    var route: Route { .watchGuide(id: guideID) }

    /// Links for `subject` across every guide, numbered in story order, the order a
    /// guide opens in. A season only links guides that list that season; a series
    /// links any guide that lists one of its seasons.
    static func links(for subject: WatchGuideSubject, in guides: WatchGuidesRepository) -> [WatchGuideLink] {
        let memberships: [WatchGuideMembership]
        switch subject {
            case .movie(let id):
                memberships = guides.memberships(movieID: id)
            case .series(let id), .season(let id, _):
                memberships = guides.memberships(seriesID: id)
        }
        return memberships.compactMap { membership in
            let guide = membership.guide
            let matched = entries(matching: subject, in: guide)
            if case .season = subject, matched.isEmpty { return nil }
            return link(guide: guide, positions: matched.map(\.storyPosition).sorted())
        }
    }

    private static func entries(matching subject: WatchGuideSubject, in guide: WatchGuide) -> [WatchGuideEntry] {
        switch subject {
            case .movie(let id):
                return guide.entry(movieID: id).map { [$0] } ?? []
            case .series(let id):
                return guide.entries(seriesID: id)
            case .season(let seriesID, let seasonNumber):
                return guide.entries(seriesID: seriesID).filter { $0.work.seasonNumber == seasonNumber }
        }
    }

    /// No positions means `guide` is built around the subject: it is the target film.
    private static func link(guide: WatchGuide, positions: [Int]) -> WatchGuideLink {
        let total = guide.entries.count
        let detail: String
        switch positions.count {
            case 0:
                detail = String(localized: "\(total) titles lead into this film")
            case 1:
                detail = String(localized: "No. \(positions[0]) of \(total) in story order")
            default:
                let numbers = positions.map { "\($0)" }.formatted(.list(type: .and))
                detail = String(localized: "Nos. \(numbers) of \(total) in story order")
        }
        return WatchGuideLink(guideID: guide.id, title: guide.title, detail: detail)
    }
}

extension WatchGuideWork {
    var seasonNumber: Int? {
        if case .season(_, let seasonNumber, _) = self { return seasonNumber }
        return nil
    }
}

/// A guide promoted on Browse and Search: the release it leads into and how much
/// is in it.
struct WatchGuideFeature: Sendable, Identifiable, Hashable {
    let id: String
    /// "Get ready for Avengers: Doomsday", or "Catch up on …" once it is out.
    let headline: String
    /// "In theaters Dec 16, 2026 · 63 titles".
    let detail: String
    let posterPath: String?
    let backdropPath: String?
    /// The release on its own ("Avengers: Doomsday"), for the Search shelf card.
    let targetTitle: String

    var route: Route { .watchGuide(id: id) }

    init(guide: WatchGuide, now: Date) {
        id = guide.id
        let isOut = guide.target.releaseDate.map { WatchGuide.hasArrived($0, now: now) } ?? false
        headline = isOut
            ? String(localized: "Catch up on \(guide.target.title)")
            : String(localized: "Get ready for \(guide.target.title)")
        var parts: [String] = []
        if let date = guide.target.releaseDate {
            let day = DisplayDate.day(date)
            parts.append(isOut ? String(localized: "Released \(day)") : String(localized: "In theaters \(day)"))
        }
        parts.append(String(localized: "\(guide.entries.count) titles"))
        detail = parts.joined(separator: " · ")
        posterPath = guide.target.posterPath
        backdropPath = guide.target.backdropPath
        targetTitle = guide.target.title
    }

    /// Guides whose title, franchise, or keywords match a typed query. Blank finds nothing.
    static func guides(matching query: String, in guides: WatchGuidesRepository) -> [WatchGuide] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return guides.guides.filter { guide in
            let names = [guide.title, guide.target.title, guide.franchise].compactMap { $0 } + guide.keywords
            return names.contains { FuzzyTextMatch.matches(query: trimmed, candidate: $0) }
        }
    }
}
