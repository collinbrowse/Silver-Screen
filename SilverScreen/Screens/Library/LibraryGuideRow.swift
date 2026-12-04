//
//  LibraryGuideRow.swift
//  SilverScreen
//
//  A watch guide in the Library: it joins once the person has watched one of its
//  titles and stays until they remove it.
//

import Foundation

struct LibraryGuideRow: Sendable, Identifiable, Equatable {
    /// The guide's id.
    let id: String
    /// "Avengers: Doomsday Watch Guide".
    let title: String
    /// "63 titles".
    let detail: String
    let posterPath: String?

    var route: Route { .watchGuide(id: id) }

    init(guide: WatchGuide) {
        id = guide.id
        title = String(localized: "\(guide.title) Watch Guide")
        detail = String(localized: "\(guide.entries.count) titles")
        posterPath = guide.target.posterPath
    }

    /// Whether the person has watched any title in `guide`: a movie on Watched, or a
    /// series on Watched or In Progress. `watchedKeys` holds those lists' item keys.
    static func hasWatchedAny(of guide: WatchGuide, watchedKeys: Set<String>) -> Bool {
        guide.entries.contains { entry in
            switch entry.work {
                case .movie(let id):
                    return watchedKeys.contains(ListEntry.itemKey(id: id, kind: .movie))
                case .season(let seriesID, _, _):
                    return watchedKeys.contains(ListEntry.itemKey(id: seriesID, kind: .tv))
            }
        }
    }
}
