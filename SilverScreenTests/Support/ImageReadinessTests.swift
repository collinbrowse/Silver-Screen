//
//  ImageReadinessTests.swift
//  SilverScreenTests
//

import XCTest
@testable import SilverScreen

@MainActor
final class ImageReadinessTests: XCTestCase {
    private var statusURL: URL!

    override func setUp() async throws {
        statusURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("readiness-\(UUID().uuidString).json")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: statusURL)
    }

    private func status() throws -> ImageReadiness.Status {
        try JSONDecoder().decode(ImageReadiness.Status.self, from: Data(contentsOf: statusURL))
    }

    func test_settlesOnlyAfterEveryExpectedImageHasDrawn() async throws {
        let readiness = ImageReadiness(statusURL: statusURL, sleeper: NoopSleeper())
        let poster = UUID(), backdrop = UUID()
        readiness.report(poster, expecting: true, loaded: false)
        readiness.report(backdrop, expecting: true, loaded: false)
        readiness.report(poster, expecting: true, loaded: true)
        await readiness.waitForSettle()
        XCTAssertEqual(try status(), ImageReadiness.Status(pending: 1, shown: 1, settled: false))

        readiness.report(backdrop, expecting: true, loaded: true)
        await readiness.waitForSettle()
        XCTAssertEqual(try status(), ImageReadiness.Status(pending: 0, shown: 2, settled: true))
    }

    func test_aFailedLoadKeepsTheCaptureWaiting() async throws {
        let readiness = ImageReadiness(statusURL: statusURL, sleeper: NoopSleeper())
        readiness.report(UUID(), expecting: true, loaded: true)
        readiness.report(UUID(), expecting: true, loaded: false)
        await readiness.waitForSettle()
        XCTAssertFalse(try status().settled)
        XCTAssertEqual(readiness.pendingCount, 1)
    }

    func test_viewsWithoutAnImageOrOffScreenDoNotHoldItUp() async throws {
        let readiness = ImageReadiness(statusURL: statusURL, sleeper: NoopSleeper())
        let scrolledAway = UUID()
        readiness.report(UUID(), expecting: true, loaded: true)
        readiness.report(UUID(), expecting: false, loaded: false)
        readiness.report(scrolledAway, expecting: true, loaded: false)
        readiness.remove(scrolledAway)
        await readiness.waitForSettle()
        XCTAssertTrue(try status().settled)
    }

    func test_nothingDrawnYetIsNotSettled() async throws {
        let readiness = ImageReadiness(statusURL: statusURL, sleeper: NoopSleeper())
        readiness.report(UUID(), expecting: false, loaded: false)
        await readiness.waitForSettle()
        XCTAssertEqual(try status(), ImageReadiness.Status(pending: 0, shown: 0, settled: false))
    }
}
