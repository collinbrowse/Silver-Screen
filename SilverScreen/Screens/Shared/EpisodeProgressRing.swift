//
//  EpisodeProgressRing.swift
//  SilverScreen
//
//  A read-only circle for episode progress: the empty gray ring, then a thicker accent
//  arc around it for the share watched, then the filled checkmark once every episode
//  is checked off. `.badge` is the small dark-backed version for poster corners.
//

import SwiftUI

struct EpisodeProgressRing: View {
    enum Style {
        /// Trailing control in a list row: 22 pt ring in a 44 pt frame.
        case row
        /// Poster corner: 14 pt ring on the same dark circle as `CarouselRatingBadge`.
        case badge
    }

    let progress: EpisodeProgress
    var style: Style = .row

    var body: some View {
        switch style {
            case .row:
                ring(diameter: 22, track: DesignTheme.textMuted, arcWidth: 3)
                    .frame(width: 44, height: 44)
                    .accessibilityElement()
                    .accessibilityLabel(progress.accessibilityLabel)
            case .badge:
                ring(diameter: 14, track: Color.white.opacity(0.5), arcWidth: 2.5)
                    .frame(width: 28, height: 28)
                    .background(Color.black.opacity(0.55), in: Circle())
                    .accessibilityElement()
                    .accessibilityLabel(progress.accessibilityLabel)
        }
    }

    /// 22 pt matches the `title3` circle glyph, so empty, partial, and complete line up.
    @ViewBuilder
    private func ring(diameter: CGFloat, track: Color, arcWidth: CGFloat) -> some View {
        Group {
            if progress.isComplete {
                Image(systemName: "checkmark.circle.fill")
                    .resizable()
                    .foregroundStyle(DesignTheme.accent)
                    .frame(width: diameter, height: diameter)
            } else {
                ZStack {
                    Circle()
                        .stroke(track, lineWidth: 1.5)
                    Circle()
                        .trim(from: 0, to: progress.fraction)
                        .stroke(DesignTheme.accent, style: StrokeStyle(lineWidth: arcWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: diameter, height: diameter)
            }
        }
    }
}
