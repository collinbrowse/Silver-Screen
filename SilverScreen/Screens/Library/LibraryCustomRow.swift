//
//  LibraryCustomRow.swift
//  SilverScreen
//
//  The Library's reorderable section: custom lists and watch guides in one order
//  the person sets by dragging.
//

import Foundation

/// One row in the custom section: a list the person made, or a watch guide.
enum LibraryCustomRow: Sendable, Identifiable, Equatable {
    case list(LibraryList)
    case guide(LibraryGuideRow)

    /// "list:<uuid>" or "guide:<id>". Also the token saved in the section's order.
    var id: String {
        switch self {
            case .list(let list): "list:\(list.id.uuidString)"
            case .guide(let guide): "guide:\(guide.id)"
        }
    }

    var isGuide: Bool {
        if case .guide = self { return true }
        return false
    }

    /// Places guides among `lists`, which keep their saved order. A guide follows the
    /// list it followed in `savedOrder`; one with no list before it, or one never placed
    /// (it just joined), goes to the top.
    static func merged(lists: [LibraryList], guides: [LibraryGuideRow], savedOrder: [String]) -> [LibraryCustomRow] {
        let listRows = lists.map(LibraryCustomRow.list)
        let guideRows = guides.map(LibraryCustomRow.guide)
        let listTokens = Set(listRows.map(\.id))
        let guidesByToken = Dictionary(uniqueKeysWithValues: guideRows.map { ($0.id, $0) })
        let placedTokens = Set(savedOrder)

        var leading = guideRows.filter { !placedTokens.contains($0.id) }
        var following: [String: [LibraryCustomRow]] = [:]
        var anchor: String?
        for token in savedOrder {
            if listTokens.contains(token) {
                anchor = token
            } else if let guide = guidesByToken[token] {
                if let anchor {
                    following[anchor, default: []].append(guide)
                } else {
                    leading.append(guide)
                }
            }
        }
        return leading + listRows.flatMap { [$0] + following[$0.id, default: []] }
    }
}
