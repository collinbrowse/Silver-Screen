//
//  SearchShelf.swift
//  SilverScreen
//
//  One card in the award section of the empty Search page.
//

import Foundation

enum SearchShelf: Sendable, Identifiable, Hashable {
    /// A watch guide in its feature window, shown before the award cards.
    case guide(WatchGuideFeature)
    case award(AwardShelf)

    var id: String {
        switch self {
            case .guide(let feature): "guide-\(feature.id)"
            case .award(let shelf): "award-\(shelf.id)"
        }
    }
}
