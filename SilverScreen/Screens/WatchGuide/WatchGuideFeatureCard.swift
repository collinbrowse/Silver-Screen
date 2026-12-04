//
//  WatchGuideFeatureCard.swift
//  SilverScreen
//
//  The card that promotes a watch guide on Browse and Search. Tapping it opens the guide.
//

import SwiftUI

struct WatchGuideFeatureCard: View {
    let feature: WatchGuideFeature
    let imageLoader: ImageLoader
    let open: (Route) -> Void

    var body: some View {
        Button {
            open(feature.route)
        } label: {
            SurfaceCard {
                HStack(spacing: DesignSpacing.md) {
                    RemoteImageView(
                        path: feature.posterPath,
                        kind: .poster,
                        width: 56,
                        aspectRatio: 2.0 / 3.0,
                        imageLoader: imageLoader,
                        placeholderSystemImage: "film",
                        cornerRadius: DesignSpacing.sm
                    )
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Watch Guide")
                            .font(DesignTypography.factLabel)
                            .textCase(.uppercase)
                            .foregroundStyle(DesignTheme.accent)
                        Text(feature.headline)
                            .font(DesignTypography.section)
                            .foregroundStyle(DesignTheme.textPrimary)
                        Text(feature.detail)
                            .font(DesignTypography.metadata)
                            .foregroundStyle(DesignTheme.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(DesignTheme.textMuted)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Watch guide. \(feature.headline). \(feature.detail)")
        .accessibilityHint("Opens the watch guide")
    }
}
