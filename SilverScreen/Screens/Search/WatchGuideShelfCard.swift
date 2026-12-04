//
//  WatchGuideShelfCard.swift
//  SilverScreen
//
//  A watch guide drawn as a Search shelf card: the same size, corners, and border
//  as the award cards, with the release's backdrop behind its name.
//

import SwiftUI

struct WatchGuideShelfCard: View {
    let feature: WatchGuideFeature
    let imageLoader: ImageLoader

    /// Matches `AwardShelfCard` and `GenreShelfCard`.
    private static let height: CGFloat = 112

    var body: some View {
        Color.black
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .overlay {
                GeometryReader { proxy in
                    RemoteImageView(
                        path: feature.backdropPath ?? feature.posterPath,
                        kind: feature.backdropPath == nil ? .poster : .backdrop,
                        width: proxy.size.width,
                        aspectRatio: proxy.size.width / max(proxy.size.height, 1),
                        imageLoader: imageLoader,
                        placeholderSystemImage: "list.number",
                        cornerRadius: 0
                    )
                }
                .accessibilityHidden(true)
            }
            .overlay {
                LinearGradient(
                    colors: [.black.opacity(0.05), .black.opacity(0.8)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Watch Guide")
                        .font(DesignTypography.factLabel)
                        .textCase(.uppercase)
                        .foregroundStyle(.white.opacity(0.85))
                    Text(feature.targetTitle)
                        .font(DesignTypography.section)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                .padding(DesignSpacing.sm)
            }
            .clipShape(RoundedRectangle(cornerRadius: DesignRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignRadius.card, style: .continuous)
                    .strokeBorder(DesignTheme.separator.opacity(0.5), lineWidth: 1)
            )
            .accessibilityElement(children: .ignore)
    }
}
