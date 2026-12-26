//
//  WatchGuideTitleTests.swift
//  SilverScreenTests
//

import SwiftUI
import XCTest
@testable import SilverScreen

/// The navigation bar centers the title between its buttons only while the title asks
/// for more than the gap and then takes exactly the gap it is given.
@MainActor
final class WatchGuideTitleTests: XCTestCase {
    func test_intrinsicWidth_isWiderThanAnyBar() {
        XCTAssertGreaterThan(host(title: "Dune").view.intrinsicContentSize.width, 1400)
    }

    func test_size_shortTitle_fillsTheGapItIsGiven() {
        let host = host(title: "Dune")

        for gap in [CGFloat(180), 254, 600] {
            XCTAssertEqual(host.sizeThatFits(in: CGSize(width: gap, height: 44)).width, gap, accuracy: 0.5)
        }
    }

    func test_size_longTitle_staysInsideTheGap() {
        let host = host(title: "A Guide Title Much Too Long for the Bar on Any iPhone")

        XCTAssertEqual(host.sizeThatFits(in: CGSize(width: 180, height: 44)).width, 180, accuracy: 0.5)
    }

    private func host(title: String) -> UIHostingController<WatchGuideTitle> {
        UIHostingController(rootView: WatchGuideTitle(title: title, viewLine: "Story Order", isFiltered: false))
    }
}
