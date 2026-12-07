//
//  EpisodeProgressRing.swift
//  SilverScreen
//
//  A read-only circle for a season: the empty gray ring, then a thicker accent arc
//  around it for the share of episodes watched, then the filled checkmark once every
//  episode is checked off.
//

import SwiftUI

/// Episodes watched out of a season's total, for `EpisodeProgressRing`.
struct EpisodeProgress: Sendable, Equatable {
    let watched: Int
    let total: Int

    /// 0...1. A season with no episodes reads as empty.
    var fraction: Double {
        total > 0 ? min(1, Double(watched) / Double(total)) : 0
    }

    var isComplete: Bool { total > 0 && watched >= total }

    /// "3 of 6 episodes watched", "Season watched", or "Season not watched".
    var accessibilityLabel: String {
        if isComplete { return String(localized: "Season watched") }
        if watched == 0 { return String(localized: "Season not watched") }
        return String(localized: "\(watched) of \(total) episodes watched")
    }
}

struct EpisodeProgressRing: View {
    let progress: EpisodeProgress

    /// Matches the `title3` circle glyph, so empty, partial, and complete line up.
    private let diameter: CGFloat = 22

    var body: some View {
        Group {
            if progress.isComplete {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(DesignTheme.accent)
            } else {
                ZStack {
                    Circle()
                        .stroke(DesignTheme.textMuted, lineWidth: 1.5)
                    Circle()
                        .trim(from: 0, to: progress.fraction)
                        .stroke(DesignTheme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: diameter, height: diameter)
            }
        }
        .frame(width: 44, height: 44)
        .accessibilityElement()
        .accessibilityLabel(progress.accessibilityLabel)
    }
}
