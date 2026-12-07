//
//  LogRewatchButton.swift
//  SilverScreen
//
//  The one way to log a watch of something already watched: under the rating card on
//  movie and episode pages, and at the top of Watch History. A compact capsule sized to
//  its label, so it reads as an action rather than a banner.
//

import SwiftUI

struct LogRewatchButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Log a Rewatch", systemImage: "arrow.counterclockwise")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DesignTheme.accentOnFill)
                // Keeps the tap target near 44pt while the capsule stays small.
                .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(DesignTheme.accent)
        .controlSize(.regular)
        .accessibilityHint("Adds a new watch to your diary, dated today")
    }
}
