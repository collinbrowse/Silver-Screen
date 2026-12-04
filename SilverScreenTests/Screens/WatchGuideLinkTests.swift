//
//  WatchGuideLinkTests.swift
//  SilverScreenTests
//

import XCTest
@testable import SilverScreen

final class WatchGuideLinkTests: XCTestCase {
    private let guides = WatchGuideFixtures.repository()

    func test_links_forListedMovie_namesStoryPosition() {
        let links = WatchGuideLink.links(for: .movie(id: 2), in: guides)

        XCTAssertEqual(links.map(\.detail), ["No. 3 of 4 in story order"])
        XCTAssertEqual(links.first?.title, "Finale Watch Guide")
        XCTAssertEqual(links.first?.route, .watchGuide(id: "finale"))
    }

    func test_links_forTargetMovie_countsTitlesLeadingIn() {
        XCTAssertEqual(WatchGuideLink.links(for: .movie(id: 100), in: guides).map(\.detail), ["4 titles lead into this film"])
    }

    func test_links_forSeries_listsEverySeasonPosition() {
        XCTAssertEqual(WatchGuideLink.links(for: .series(id: 9), in: guides).map(\.detail), ["Nos. 2 and 4 of 4 in story order"])
    }

    func test_links_forListedSeason_namesThatSeasonOnly() {
        XCTAssertEqual(
            WatchGuideLink.links(for: .season(seriesID: 9, seasonNumber: 2), in: guides).map(\.detail),
            ["No. 4 of 4 in story order"]
        )
    }

    func test_links_forUnlistedSeason_isEmpty() {
        XCTAssertTrue(WatchGuideLink.links(for: .season(seriesID: 9, seasonNumber: 3), in: guides).isEmpty)
    }

    func test_feature_beforeRelease_saysGetReady() throws {
        let guide = try XCTUnwrap(guides.guide(id: "finale"))

        let feature = WatchGuideFeature(guide: guide, now: WatchGuideFixtures.date("2026-12-03"))

        XCTAssertEqual(feature.headline, "Get ready for Finale")
        XCTAssertTrue(feature.detail.hasSuffix("· 4 titles"))
    }

    func test_feature_afterRelease_saysCatchUp() throws {
        let guide = try XCTUnwrap(guides.guide(id: "finale"))

        XCTAssertEqual(WatchGuideFeature(guide: guide, now: WatchGuideFixtures.date("2026-12-20")).headline, "Catch up on Finale")
    }

    func test_guidesMatching_findsByKeywordAndFranchise() {
        XCTAssertEqual(WatchGuideFeature.guides(matching: "saga", in: guides).map(\.id), ["finale"])
        XCTAssertEqual(WatchGuideFeature.guides(matching: "test univ", in: guides).map(\.id), ["finale"])
    }

    func test_guidesMatching_blankOrUnrelatedFindsNothing() {
        XCTAssertTrue(WatchGuideFeature.guides(matching: "  ", in: guides).isEmpty)
        XCTAssertTrue(WatchGuideFeature.guides(matching: "paddington", in: guides).isEmpty)
    }
}
