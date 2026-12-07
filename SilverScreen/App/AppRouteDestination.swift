//
//  AppRouteDestination.swift
//  SilverScreen
//

import SwiftUI

struct AppRouteDestination: View {
    let route: Route
    let movies: MovieRepository
    let shows: TVRepository
    let people: PersonRepository
    let lists: ListsRepository
    let listsIndex: ListsIndex
    let annotations: AnnotationsRepository
    let tvWatch: TVWatchRepository
    let awards: AwardsRepository
    let watchGuides: WatchGuidesRepository
    let imageLoader: ImageLoader
    let router: NavigationRouter
    @Environment(\.watchGuideOpeningScope) private var watchGuideOpeningScope

    var body: some View {
        switch route {
            case .movieDetail(let id):
                MovieDetailRouteView(
                    movieID: id,
                    movies: movies,
                    lists: lists,
                    listsIndex: listsIndex,
                    annotations: annotations,
                    awards: awards,
                    watchGuides: watchGuides,
                    imageLoader: imageLoader,
                    router: router
                )
            case .person(let id):
                PersonDetailRouteView(
                    personID: id,
                    people: people,
                    lists: lists,
                    listsIndex: listsIndex,
                    annotations: annotations,
                    awards: awards,
                    imageLoader: imageLoader,
                    router: router
                )
            case .personCredits(let personID, let personName, let department):
                CreditsListView(
                    personID: personID,
                    personName: personName,
                    department: department,
                    people: people,
                    imageLoader: imageLoader,
                    router: router
                )
            case .collection(let id):
                CollectionRouteView(
                    collectionID: id,
                    movies: movies,
                    lists: lists,
                    listsIndex: listsIndex,
                    annotations: annotations,
                    imageLoader: imageLoader,
                    router: router
                )
            case .tvSeries(let id):
                TVSeriesRouteView(
                    seriesID: id,
                    shows: shows,
                    lists: lists,
                    listsIndex: listsIndex,
                    annotations: annotations,
                    tvWatch: tvWatch,
                    awards: awards,
                    watchGuides: watchGuides,
                    imageLoader: imageLoader,
                    router: router
                )
            case .tvSeason(
                let seriesID,
                let seriesName,
                let seasonNumber,
                let seriesSnapshot,
                let scrollToEpisodeNumber
            ):
                TVSeasonRouteView(
                    seriesID: seriesID,
                    seriesName: seriesName,
                    seasonNumber: seasonNumber,
                    seriesSnapshot: seriesSnapshot,
                    scrollToEpisodeNumber: scrollToEpisodeNumber,
                    shows: shows,
                    lists: lists,
                    listsIndex: listsIndex,
                    annotations: annotations,
                    tvWatch: tvWatch,
                    awards: awards,
                    watchGuides: watchGuides,
                    imageLoader: imageLoader,
                    router: router
                )
            case .tvEpisode(let seriesID, let seriesName, let seasonNumber, let episodeNumber, let seriesSnapshot):
                TVEpisodeRouteView(
                    seriesID: seriesID,
                    seriesName: seriesName,
                    seasonNumber: seasonNumber,
                    episodeNumber: episodeNumber,
                    seriesSnapshot: seriesSnapshot,
                    shows: shows,
                    lists: lists,
                    listsIndex: listsIndex,
                    annotations: annotations,
                    tvWatch: tvWatch,
                    awards: awards,
                    imageLoader: imageLoader,
                    router: router
                )
            case .libraryList(let id):
                LibraryDetailRouteView(
                    listID: id,
                    lists: lists,
                    annotations: annotations,
                    tvWatch: tvWatch,
                    shows: shows,
                    imageLoader: imageLoader,
                    router: router
                )
            case .awardFamily(let family):
                AwardFamilyView(family: family, awards: awards, router: router)
            case .awardTitles(let request):
                AwardTitlesView(
                    request: request,
                    awards: awards,
                    movies: movies,
                    shows: shows,
                    annotations: annotations,
                    lists: lists,
                    listsIndex: listsIndex,
                    tvWatch: tvWatch,
                    imageLoader: imageLoader,
                    router: router
                )
            case .diary:
                DiaryRouteView(imageLoader: imageLoader, router: router)
            case .titleHistory(let kind, let id, let title, let episode):
                DiaryRouteView(
                    imageLoader: imageLoader,
                    router: router,
                    scope: DiaryScope(subject: DiarySubject(kind: kind, tmdbID: id, episode: episode), title: title)
                )
            case .watchGuide(let id):
                WatchGuideRouteView(
                    guideID: id,
                    guides: watchGuides,
                    tvWatch: tvWatch,
                    lists: lists,
                    listsIndex: listsIndex,
                    imageLoader: imageLoader,
                    router: router,
                    scope: watchGuideOpeningScope
                )
            case .genreBrowse(let genre):
                GenreBrowseView(
                    genre: genre,
                    movies: movies,
                    shows: shows,
                    annotations: annotations,
                    lists: lists,
                    listsIndex: listsIndex,
                    tvWatch: tvWatch,
                    imageLoader: imageLoader,
                    router: router
                )
        }
    }
}
