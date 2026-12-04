//
//  WatchGuideFeatureCard.swift
//  SilverScreen
//
//  The card that promotes a watch guide on Browse and in Search results. Tapping it
//  opens the guide. With `onDismiss`, an X closes it instead of a chevron.
//

import SwiftUI

struct WatchGuideFeatureCard: View {
    let feature: WatchGuideFeature
    let imageLoader: ImageLoader
    /// Set on Browse, where the card can be closed for good.
    var onDismiss: (() -> Void)?
    let open: (Route) -> Void

    var body: some View {
        ZStack(alignment: .trailing) {
            openButton
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(DesignTheme.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, DesignSpacing.xs)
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
                    if onDismiss == nil {
                        Image(systemName: "chevron.right")
                            .foregroundStyle(DesignTheme.textMuted)
                            .accessibilityHidden(true)
                    } else {
                        // Room for the X drawn over the card.
                        Color.clear.frame(width: 32, height: 1)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Watch guide. \(feature.headline). \(feature.detail)")
        .accessibilityHint("Opens the watch guide")
    }
}
