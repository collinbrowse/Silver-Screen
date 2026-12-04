//
//  WatchGuideLinkCard.swift
//  SilverScreen
//
//  A tappable card on movie, series, and season screens when the title is part of
//  a watch guide. Shows nothing otherwise.
//

import SwiftUI

struct WatchGuideLinkCard: View {
    let subject: WatchGuideSubject
    let router: NavigationRouter?

    @Environment(\.watchGuides) private var guides

    private var links: [WatchGuideLink] {
        guard let guides else { return [] }
        return WatchGuideLink.links(for: subject, in: guides)
    }

    var body: some View {
        let links = links
        if !links.isEmpty {
            VStack(spacing: DesignSpacing.sm) {
                ForEach(links) { link in
                    Button {
                        router?.push(link.route)
                    } label: {
                        SurfaceCard {
                            HStack(spacing: DesignSpacing.md) {
                                Image(systemName: "list.number")
                                    .font(.title2)
                                    .foregroundStyle(DesignTheme.accent)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(link.title)
                                        .font(DesignTypography.section)
                                        .foregroundStyle(DesignTheme.textPrimary)
                                    Text(link.detail)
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
                    .disabled(router == nil)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Opens the watch guide")
                }
            }
        }
    }
}
