//
//  LibraryTabRoot.swift
//  SilverScreen
//

import SwiftUI

struct LibraryTabRoot: View {
    @Bindable var router: NavigationRouter
    @Bindable var viewModel: LibraryHomeViewModel
    let imageLoader: ImageLoader
    let lists: ListsRepository
    let listsIndex: ListsIndex
    let annotations: AnnotationsRepository
    let tvWatch: TVWatchRepository
    let awards: AwardsRepository
    let watchGuides: WatchGuidesRepository
    let movies: MovieRepository
    let shows: TVRepository
    let people: PersonRepository
    let settings: SettingsContext
    /// Reopens onboarding from the empty Library.
    let onGetStarted: () -> Void

    var body: some View {
        NavigationStack(path: $router.path) {
            LibraryHomeView(
                viewModel: viewModel,
                imageLoader: imageLoader,
                router: router,
                settings: settings,
                onGetStarted: onGetStarted
            )
                .navigationDestination(for: Route.self) { route in
                    AppRouteDestination(
                        route: route,
                        movies: movies,
                        shows: shows,
                        people: people,
                        lists: lists,
                        listsIndex: listsIndex,
                        annotations: annotations,
                        tvWatch: tvWatch,
                        awards: awards,
                        watchGuides: watchGuides,
                        imageLoader: imageLoader,
                        router: router
                    )
                }
        }
    }
}
