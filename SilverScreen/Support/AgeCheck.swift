//
//  AgeCheck.swift
//  SilverScreen
//
//  Asks the system for the person's age range where a law requires it, such as
//  California's Digital Age Assurance Act, and turns off optional data collection
//  for children under 13. See OBSERVABILITY.md → Age signals.
//

import Foundation
import Observation

/// The system's answer to an age range request.
enum AgeSignal: Sendable, Equatable {
    /// `lowerBound` is the youngest age in the shared range, nil for the youngest bracket.
    case shared(lowerBound: Int?)
    case declined
}

/// Runs the age check once per launch and says whether this person is restricted.
@Observable
@MainActor
final class AgeCheck {
    /// The law's brackets: under 13, 13–15, 16–17, and 18 or older.
    static let ageGates = (13, 16, 18)
    /// How long an answer stands before asking again, since children have birthdays.
    /// Applies to a decline too, so nobody is asked at every launch.
    static let signalLifetime: TimeInterval = 30 * 24 * 60 * 60

    /// True when a signal said the person is under 13: no usage counts, Pro survey, or feedback.
    private(set) var isRestricted: Bool

    @ObservationIgnored private let store: AgeCheckStore
    @ObservationIgnored private let isSignalRequired: @Sendable () async throws -> Bool
    @ObservationIgnored private let logger: any AppLogging
    @ObservationIgnored private let onDecided: @MainActor (_ isRestricted: Bool) -> Void
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var isFinished = false
    /// Checks that arrived while another was running.
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []

    /// - Parameters:
    ///   - isSignalRequired: Whether a law requires asking this person. California bans
    ///     asking when it isn't required, so a failure counts as no.
    ///   - onDecided: Called after every check, including one that failed but not one that was cancelled.
    init(
        store: AgeCheckStore,
        logger: any AppLogging,
        isSignalRequired: @escaping @Sendable () async throws -> Bool,
        onDecided: @escaping @MainActor (_ isRestricted: Bool) -> Void = { _ in }
    ) {
        self.store = store
        self.logger = logger
        self.isSignalRequired = isSignalRequired
        self.onDecided = onDecided
        self.isRestricted = store.isUnder13
    }

    /// Checks unless this launch already has an answer. A failed request keeps the last
    /// known result and can run again; everything else settles the launch. A cancelled check
    /// decides nothing: another screen covered this one, and its own check waits here to take over.
    func run(at now: Date = Date(), request: @MainActor () async throws -> AgeSignal) async {
        while isRunning {
            await withCheckedContinuation { waiters.append($0) }
        }
        guard !isFinished, !Task.isCancelled else { return }
        isRunning = true
        defer {
            isRunning = false
            let waiting = waiters
            waiters = []
            waiting.forEach { $0.resume() }
        }

        do {
            if try await needsSignal(at: now) {
                switch try await request() {
                    case .shared(let lowerBound):
                        store.save((lowerBound ?? 0) < Self.ageGates.0 ? .under13 : .cleared)
                    case .declined:
                        break
                }
                store.markAsked(at: now)
            }
            isFinished = true
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            // Never say more than this: an age signal must not reach the logs.
            logger.debug("Age check did not finish", category: .ui)
        }
        if store.status == nil {
            store.save(.cleared)
        }
        isRestricted = store.isUnder13
        onDecided(isRestricted)
    }

    private func needsSignal(at now: Date) async throws -> Bool {
        if let asked = store.lastAskedAt, now.timeIntervalSince(asked) < Self.signalLifetime {
            return false
        }
        return try await isSignalRequired()
    }
}
