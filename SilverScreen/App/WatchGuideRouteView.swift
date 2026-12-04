//
//  WatchGuideRouteView.swift
//  SilverScreen
//
//  Builds a watch guide screen from the guides repository the root installs in the
//  environment, so the route table does not carry it to every tab.
//

import SwiftUI

extension EnvironmentValues {
    /// Bundled watch guides. Nil only in previews and tests that do not install them.
    @Entry var watchGuides: WatchGuidesRepository? = nil
}

struct WatchGuideRouteView: View {
    let guideID: String
    let tvWatch: TVWatchRepository
    let lists: ListsRepository
    let listsIndex: ListsIndex
    let imageLoader: ImageLoader
    let router: NavigationRouter

    @Environment(\.watchGuides) private var guides

    var body: some View {
        if let guides {
            WatchGuideView(
                viewModel: WatchGuideViewModel(
                    guideID: guideID,
                    guides: guides,
                    tvWatch: tvWatch,
                    listsIndex: listsIndex
                ),
                imageLoader: imageLoader,
                lists: lists,
                listsIndex: listsIndex,
                router: router
            )
        } else {
            EmptyStateView(
                title: String(localized: "Guide Unavailable"),
                message: String(localized: "Watch guides could not be opened."),
                systemImage: "list.number"
            )
        }
    }
}
