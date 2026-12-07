//
//  WatchGuideFeatureCard.swift
//  SilverScreen
//
//  The card that promotes a watch guide on Browse and in Search results. Tapping it
//  opens the guide. With `onDismiss`, an X sits on the top-right corner to close it.
//

import SwiftUI

struct WatchGuideFeatureCard: View {
    let feature: WatchGuideFeature
    let imageLoader: ImageLoader
    /// Set on Browse, where the card can be closed for good.
    var onDismiss: (() -> Void)?
    let open: (Route) -> Void

    /// Half the 44pt target, less how far the corner's 45° point sits in from each edge.
    /// A continuous corner bows in about 0.32 × its radius there (a circular one, 0.29).
    private static let badgeOffset: CGFloat = 22 - DesignRadius.card * 0.32

    var body: some View {
        openButton
            .overlay(alignment: .topTrailing) {
                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(DesignTheme.textSecondary)
                            .frame(width: 28, height: 28)
                            .background(DesignTheme.canvas, in: Circle())
                            .overlay(Circle().strokeBorder(DesignTheme.separator, lineWidth: 1))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // Center the 44pt target on the midpoint of the card's rounded corner, not the
                    // square corner the radius cuts away, so the badge sits half on, half off the curve.
                    .offset(x: Self.badgeOffset, y: -Self.badgeOffset)
                    .accessibilityLabel("Dismiss \(feature.headline)")
                    .accessibilityHint("Hides this guide on Browse. Search still finds it.")
                }
            }
    }

    private var openButton: some View {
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
