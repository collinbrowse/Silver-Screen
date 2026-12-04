//
//  WatchGuideRouteView.swift
//  SilverScreen
//
//  Builds a watch guide screen for a `.watchGuide` route.
//

import SwiftUI

struct WatchGuideRouteView: View {
    @State private var viewModel: WatchGuideViewModel
    let lists: ListsRepository
    let listsIndex: ListsIndex
    let imageLoader: ImageLoader
    let router: NavigationRouter

    init(
        guideID: String,
        guides: WatchGuidesRepository,
        tvWatch: TVWatchRepository,
        lists: ListsRepository,
        listsIndex: ListsIndex,
        imageLoader: ImageLoader,
        router: NavigationRouter
    ) {
        _viewModel = State(
            initialValue: WatchGuideViewModel(
                guideID: guideID,
                guides: guides,
                tvWatch: tvWatch,
                listsIndex: listsIndex
            )
        )
        self.lists = lists
        self.listsIndex = listsIndex
        self.imageLoader = imageLoader
        self.router = router
    }

    var body: some View {
        WatchGuideView(
            viewModel: viewModel,
            imageLoader: imageLoader,
            lists: lists,
            listsIndex: listsIndex,
            router: router
        )
    }
}
