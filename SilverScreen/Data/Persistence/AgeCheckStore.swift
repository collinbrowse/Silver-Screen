//
//  AgeCheckStore.swift
//  SilverScreen
//
//  What the age check remembers, in UserDefaults: whether the person is under 13,
//  and when the system was last asked. The age range itself is never stored, sent,
//  or logged. See OBSERVABILITY.md → Age signals.
//

import Foundation

/// UserDefaults-backed age check result. Holds a suite name rather than the instance,
/// because `UserDefaults` is not `Sendable`.
struct AgeCheckStore: Sendable {
    /// The outcome of the last check.
    enum Status: String, Sendable {
        /// Nothing says this person is under 13. Also used when no signal is required or
        /// the person declined, so it is not a claim that they are older.
        case cleared
        case under13
    }

    static let statusKey = "ageCheckStatus"
    static let lastAskedKey = "ageCheckLastAskedAt"

    let suiteName: String?

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    /// Nil until the first check finishes.
    var status: Status? {
        defaults.string(forKey: Self.statusKey).flatMap(Status.init(rawValue:))
    }

    var isUnder13: Bool { status == .under13 }

    /// When the system last answered a request, including with a decline.
    var lastAskedAt: Date? {
        defaults.object(forKey: Self.lastAskedKey) as? Date
    }

    func save(_ status: Status) {
        defaults.set(status.rawValue, forKey: Self.statusKey)
    }

    func markAsked(at date: Date) {
        defaults.set(date, forKey: Self.lastAskedKey)
    }
}
