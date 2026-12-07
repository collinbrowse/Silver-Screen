//
//  CarouselRatingBadge.swift
//  SilverScreen
//
//  Top-trailing status on a carousel poster: nothing → partly watched ring → watched
//  eye → personal rating (rating wins, then watched, then the ring).
//

import SwiftUI

struct CarouselRatingBadge: View {
    let formattedScore: String?
    var isWatched: Bool = false
    /// Episodes watched, for a season poster. Shows only while partly watched.
    var progress: EpisodeProgress?

    var body: some View {
        if let formattedScore, !formattedScore.isEmpty {
            Text(formattedScore)
                .font(DesignTypography.chip.weight(.semibold))
                .foregroundStyle(DesignTheme.accent)
                .padding(.horizontal, DesignSpacing.sm)
                .padding(.vertical, DesignSpacing.xs)
                .background(Color.black.opacity(0.55), in: Capsule())
                .accessibilityLabel("Your rating, \(formattedScore)")
        } else if isWatched {
            Image(systemName: "eye.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DesignTheme.accent)
                .frame(width: 28, height: 28)
                .background(Color.black.opacity(0.55), in: Circle())
                .accessibilityLabel("Watched")
        } else if let progress, progress.isPartial {
            EpisodeProgressRing(progress: progress, style: .badge)
        }
    }
}
