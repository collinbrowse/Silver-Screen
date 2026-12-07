//
//  WatchGuideHeader.swift
//  SilverScreen
//
//  Top of a watch guide: the release it leads into, overall progress, and an
//  Up Next button that opens the first unwatched title in the chosen order.
//

import SwiftUI

struct WatchGuideHeader: View {
    let content: WatchGuideContent
    let imageLoader: ImageLoader
    let open: (Route) -> Void

    var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: DesignSpacing.md) {
                Button {
                    open(content.targetRoute)
                } label: {
                    HStack(alignment: .top, spacing: DesignSpacing.md) {
                        RemoteImageView(
                            path: content.posterPath,
                            kind: .poster,
                            width: 72,
                            aspectRatio: 2.0 / 3.0,
                            imageLoader: imageLoader,
                            placeholderSystemImage: "film",
                            cornerRadius: DesignSpacing.md
                        )
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: DesignSpacing.xs) {
                            Text(content.title)
                                .font(DesignTypography.title)
                                .foregroundStyle(DesignTheme.textPrimary)
                            if let releaseLine = content.releaseLine {
                                Text(releaseLine)
                                    .font(DesignTypography.metadata.weight(.semibold))
                                    .foregroundStyle(DesignTheme.accent)
                            }
                            Text(content.tagline)
                                .font(DesignTypography.metadata)
                                .foregroundStyle(DesignTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens \(content.title)")

                VStack(alignment: .leading, spacing: DesignSpacing.xs) {
                    ProgressView(value: content.progress.fraction)
                        .tint(DesignTheme.accent)
                        .accessibilityHidden(true)
                    HStack {
                        Text(content.progress.countLine)
                        Spacer(minLength: DesignSpacing.sm)
                        Text(content.progress.timeLeftLine)
                    }
                    .font(DesignTypography.metadata)
                    .foregroundStyle(DesignTheme.textSecondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Progress, \(content.progress.countLine), \(content.progress.timeLeftLine)")

                if let upNext = content.upNext {
                    Button {
                        open(upNext.route)
                    } label: {
                        Label("Up next: \(upNext.number). \(upNext.title)", systemImage: "play.fill")
                            .font(DesignTypography.metadata.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DesignTheme.accent)
                    .foregroundStyle(DesignTheme.accentOnFill)
                }
            }
        }
    }
}
