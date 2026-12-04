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
                    // The 44pt target is centered on the card's corner, so the badge sits half on, half off.
                    .offset(x: 22, y: -22)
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
