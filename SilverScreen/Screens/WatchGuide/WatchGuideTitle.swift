//
//  WatchGuideTitle.swift
//  SilverScreen
//

import SwiftUI

/// The guide's title centered between the bar's buttons, with what the list shows as
/// its subtitle, so a filtered list never looks like the whole guide.
///
/// It asks for more width than any bar has, so iOS gives it the whole gap between the
/// buttons and the text centers there. Do not measure the title and offset it to match:
/// inside a toolbar item the offset moves the measured frame too, so each measurement
/// asks for another one, and the title jumps around when the person comes back here.
struct WatchGuideTitle: View {
    let title: String
    let viewLine: String
    let isFiltered: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.headline)
                .foregroundStyle(DesignTheme.textPrimary)
            Text(viewLine)
                .font(.caption)
                .foregroundStyle(isFiltered ? DesignTheme.accent : DesignTheme.textSecondary)
        }
        .lineLimit(1)
        .frame(idealWidth: Self.widerThanAnyBar, maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private static let widerThanAnyBar: CGFloat = 2000
}
