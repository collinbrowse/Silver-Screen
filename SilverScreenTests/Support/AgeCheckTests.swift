//
//  AgeCheckTests.swift
//  SilverScreenTests
//
//  When the app asks for an age range, what it keeps, and what under 13 turns off.
//

import XCTest
@testable import SilverScreen

@MainActor
final class AgeCheckTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_800_000)
    private var store: AgeCheckStore!
    private var decisions: [Bool] = []
    private var requests = 0

    override func setUp() async throws {
        store = AgeCheckStore(suiteName: makeTestSuite())
        decisions = []
        requests = 0
    }

    private func makeCheck(required: Result<Bool, any Error> = .success(true)) -> AgeCheck {
        AgeCheck(
            store: store,
            logger: SilentLogger(),
            isSignalRequired: { try required.get() },
            onDecided: { [unowned self] in decisions.append($0) }
        )
    }

    private func run(_ check: AgeCheck, at date: Date? = nil, answer: Result<AgeSignal, any Error>) async {
        await check.run(at: date ?? now) {
            self.requests += 1
            return try answer.get()
        }
    }

    func test_run_whenNotRequired_neverAsksAndClears() async {
        let check = makeCheck(required: .success(false))

        await run(check, answer: .success(.shared(lowerBound: nil)))

        XCTAssertEqual(requests, 0)
        XCTAssertFalse(check.isRestricted)
        XCTAssertEqual(store.status, .cleared)
        XCTAssertEqual(decisions, [false])
    }

    func test_run_whenRequirementUnknown_neverAsks() async {
        let check = makeCheck(required: .failure(URLError(.notConnectedToInternet)))

        await run(check, answer: .success(.shared(lowerBound: nil)))

        XCTAssertEqual(requests, 0)
        XCTAssertEqual(decisions, [false])
    }

    func test_run_whenYoungestBracket_restricts() async {
        let check = makeCheck()

        await run(check, answer: .success(.shared(lowerBound: nil)))

        XCTAssertTrue(check.isRestricted)
        XCTAssertEqual(store.status, .under13)
        XCTAssertEqual(decisions, [true])
    }

    func test_run_whenThirteenOrOlder_doesNotRestrict() async {
        for lowerBound in [13, 16, 18] {
            store = AgeCheckStore(suiteName: makeTestSuite())
            let check = makeCheck()

            await run(check, answer: .success(.shared(lowerBound: lowerBound)))

            XCTAssertFalse(check.isRestricted, "\(lowerBound)")
        }
    }

    func test_run_whenDeclined_doesNotAskAgainNextLaunch() async {
        await run(makeCheck(), answer: .success(.declined))
        await run(makeCheck(), at: now.addingTimeInterval(86_400), answer: .success(.declined))

        XCTAssertEqual(requests, 1)
        XCTAssertEqual(decisions, [false, false])
    }

    func test_run_whenRequestFails_decidesAndCanAskAgain() async {
        let check = makeCheck()

        await run(check, answer: .failure(URLError(.timedOut)))
        XCTAssertEqual(decisions, [false])
        await run(check, answer: .success(.shared(lowerBound: nil)))

        XCTAssertEqual(requests, 2)
        XCTAssertTrue(check.isRestricted)
    }

    func test_run_whenLaterRequestFailsOrIsDeclined_keepsRestriction() async {
        store.save(.under13)

        await run(makeCheck(), answer: .failure(URLError(.timedOut)))
        XCTAssertEqual(store.status, .under13)
        await run(makeCheck(), answer: .success(.declined))

        XCTAssertEqual(store.status, .under13)
        XCTAssertEqual(decisions, [true, true])
    }

    func test_run_afterSignalExpires_asksAgainAndLiftsRestriction() async {
        await run(makeCheck(), answer: .success(.shared(lowerBound: nil)))
        let relaunched = makeCheck()
        XCTAssertTrue(relaunched.isRestricted)

        await run(
            relaunched,
            at: now.addingTimeInterval(AgeCheck.signalLifetime),
            answer: .success(.shared(lowerBound: 13))
        )

        XCTAssertFalse(relaunched.isRestricted)
    }

    func test_run_twiceInOneLaunch_asksOnce() async {
        let check = makeCheck()

        await run(check, answer: .success(.shared(lowerBound: 18)))
        await run(check, answer: .success(.shared(lowerBound: 18)))

        XCTAssertEqual(requests, 1)
    }

    func test_run_whenCancelledByAnotherScreen_decidesNothingAndLetsTheNextCheckAsk() async {
        let check = makeCheck()
        let asked = expectation(description: "first check is asking")
        let covered = Task {
            await check.run(at: now) {
                asked.fulfill()
                try await Task.sleep(for: .seconds(60))
                return .shared(lowerBound: 18)
            }
        }
        await fulfillment(of: [asked], timeout: 5)
        let onTop = Task { await run(check, answer: .success(.shared(lowerBound: nil))) }
        // Let the second check arrive while the first is still running.
        await Task.yield()
        XCTAssertEqual(requests, 0)

        covered.cancel()
        await covered.value
        await onTop.value

        XCTAssertEqual(requests, 1)
        XCTAssertEqual(store.status, .under13)
        XCTAssertEqual(decisions, [true])
    }

    // MARK: - What a restriction turns off

    func test_analyticsSharing_whenUnder13_isOffAndKeepsChoice() {
        let suite = makeTestSuite()
        let preferences = AnalyticsPreferences(suiteName: suite)
        let ageStore = AgeCheckStore(suiteName: suite)

        ageStore.save(.under13)
        XCTAssertFalse(preferences.isSharingEnabled)
        XCTAssertFalse(preferences.hasOptedOut)
        ageStore.save(.cleared)

        XCTAssertTrue(preferences.isSharingEnabled)
    }

    func test_heldAnalytics_holdsEventsInOrderUntilReleased() {
        let spy = SpyAnalyticsClient()
        let held = HeldAnalytics(wrapping: spy)

        held.send(.sessionStarted)
        held.send(.listCreated)
        XCTAssertEqual(spy.events, [])
        held.release()
        held.send(.firstRating)

        XCTAssertEqual(spy.events, [.sessionStarted, .listCreated, .firstRating])
    }

    func test_sentryTiming_isSampledOnlyOnceCleared() {
        XCTAssertEqual(SentryBootstrap.tracesSampleRate(for: nil), 0)
        XCTAssertEqual(SentryBootstrap.tracesSampleRate(for: .under13), 0)
        XCTAssertEqual(SentryBootstrap.tracesSampleRate(for: .cleared), 0.2)
    }
}
