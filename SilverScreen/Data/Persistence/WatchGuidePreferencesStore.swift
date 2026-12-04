//
//  WatchGuidePreferencesStore.swift
//  SilverScreen
//
//  What the device remembers about watch guides, in UserDefaults: guides dismissed
//  from Browse, guides in the Library, guides the person removed from it, and where
//  each guide sits among the custom lists.
//

import Foundation

/// UserDefaults-backed guide state. Holds a suite name rather than the instance,
/// because `UserDefaults` is not `Sendable`.
struct WatchGuidePreferencesStore: Sendable {
    let suiteName: String?

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    private enum Key {
        static let dismissedFromBrowse = "watchGuide.dismissedFromBrowse"
        static let inLibrary = "watchGuide.inLibrary"
        static let removedFromLibrary = "watchGuide.removedFromLibrary"
        static let libraryOrder = "watchGuide.libraryOrder"
    }

    /// Guides whose Browse card the person closed.
    var dismissedFromBrowse: Set<String> { ids(Key.dismissedFromBrowse) }
    /// Guides in the Library, in the order they were added.
    var inLibrary: [String] { defaults.stringArray(forKey: Key.inLibrary) ?? [] }
    /// Guides the person took out of the Library. They are not added back on their own.
    var removedFromLibrary: Set<String> { ids(Key.removedFromLibrary) }

    /// The Library's custom section as the person last arranged it, as
    /// `LibraryCustomRow` ids. Lists keep their own order in the lists store; this
    /// only says which list each guide follows.
    var libraryOrder: [String] {
        get { defaults.stringArray(forKey: Key.libraryOrder) ?? [] }
        nonmutating set { defaults.set(newValue, forKey: Key.libraryOrder) }
    }

    func dismissFromBrowse(_ id: String) {
        insert(id, into: Key.dismissedFromBrowse)
    }

    func addToLibrary(_ ids: [String]) {
        let current = inLibrary
        let added = ids.filter { !current.contains($0) }
        guard !added.isEmpty else { return }
        defaults.set(current + added, forKey: Key.inLibrary)
    }

    /// Puts a guide back on the person's say-so, clearing an earlier removal.
    func restoreToLibrary(_ id: String) {
        var removed = removedFromLibrary
        if removed.remove(id) != nil {
            defaults.set(removed.sorted(), forKey: Key.removedFromLibrary)
        }
        addToLibrary([id])
    }

    func removeFromLibrary(_ id: String) {
        defaults.set(inLibrary.filter { $0 != id }, forKey: Key.inLibrary)
        insert(id, into: Key.removedFromLibrary)
    }

    private func ids(_ key: String) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    private func insert(_ id: String, into key: String) {
        var current = ids(key)
        guard current.insert(id).inserted else { return }
        defaults.set(current.sorted(), forKey: key)
    }
}
