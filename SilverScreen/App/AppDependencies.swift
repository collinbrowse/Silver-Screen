//
//  AppDependencies.swift
//  SilverScreen
//

import Foundation

@MainActor
struct AppDependencies {
    let movies: MovieRepository
    let shows: TVRepository
    let people: PersonRepository
    let lists: ListsRepository
    let listsIndex: ListsIndex
    let listChanges: ListChangeNotice
    let annotations: AnnotationsRepository
    let tvWatch: TVWatchRepository
    let watches: WatchRepository
    let diary: DiaryContext
    let awards: AwardsRepository
    /// Bundled watch guides, installed in the environment by `SceneDelegate`.
    let watchGuides: WatchGuidesRepository
    let imageLoader: ImageLoader
    let libraryStore: SQLiteLibraryStore
    let router: AppRouter
    let logger: any AppLogging
    let settings: SettingsContext
    let reviewPrompter: ReviewPrompter
    /// App-wide reachability for the offline banner and auto-retry.
    let network: NetworkMonitor
    /// Anonymous product events. Disabled without a TelemetryDeck app ID and for demo launches.
    let analytics: any AnalyticsClient
    /// Screen details for analytics, reported by `SceneDelegate`.
    let analyticsDevice: AnalyticsDeviceContext
    /// Starts analytics sessions on launch and on returning to the app.
    let analyticsSession: AnalyticsSessionTracker

    /// The awards download cache, or nil when Application Support is unavailable. The cache
    /// only holds newer catalog downloads, so losing it must not stop the app from starting.
    private static func awardsCacheURL(logger: any AppLogging) -> URL? {
        do {
            return try AwardsRepository.cacheURL()
        } catch {
            logger.error(
                "Awards cache unavailable: \(StartupFailureView.errorCode(error))",
                category: .persistence
            )
            return nil
        }
    }

    /// Builds the app's dependency graph. A demo launch swaps in a throwaway library.
    static func live(demo: DemoMode? = nil) throws -> AppDependencies {
        let logger = OSAppLogger()
        let connection = try TMDBConnection.fromBundle()
        let httpClient = URLSessionHTTPClient()
        let appInfo = AppInfo.live()
        let analyticsPreferences = AnalyticsPreferences()
        let analyticsDevice = AnalyticsDeviceContext()
        // Demo launches write a seeded library for screenshots; those writes are not real use.
        let analyticsClient: any AnalyticsClient = demo == nil
            ? TelemetryDeckClient.live(
                infoDictionary: Bundle.main.infoDictionary ?? [:],
                client: httpClient,
                preferences: analyticsPreferences,
                appInfo: appInfo,
                device: analyticsDevice,
                logger: logger
            )
            : DisabledAnalytics()
        let analytics = HeldAnalytics(wrapping: analyticsClient)
        let isDemo = demo != nil
        let ageCheck = AgeCheck(
            store: AgeCheckStore(),
            logger: logger,
            // Demo launches are for screenshots; a system sheet would cover them.
            isSignalRequired: { isDemo ? false : try await AgeSignalRequirement.isRequired() },
            onDecided: { isRestricted in
                if isRestricted {
                    analyticsPreferences.forgetIdentity()
                }
                analytics.release()
            }
        )
        let movies = MovieRepository(
            client: httpClient,
            connection: connection,
            logger: logger
        )
        let people = PersonRepository(
            client: httpClient,
            connection: connection,
            logger: logger
        )
        let shows = TVRepository(
            client: httpClient,
            connection: connection,
            logger: logger
        )
        let libraryStore = try demo?.libraryStore() ?? SQLiteLibraryStore.live()
        let listsIndex = ListsIndex()
        let lists = ListsRepository(
            store: LibraryListsStoreAdapter(library: libraryStore),
            logger: logger,
            index: listsIndex,
            analytics: analytics
        )
        let annotations = AnnotationsRepository(
            store: LibraryAnnotationsStoreAdapter(library: libraryStore),
            logger: logger,
            analytics: analytics
        )
        let diaryRepository = DiaryRepository(store: LibraryDiaryStoreAdapter(library: libraryStore), logger: logger)
        let tvWatch = TVWatchRepository(
            store: LibraryTVWatchStoreAdapter(library: libraryStore),
            lists: lists,
            diary: diaryRepository,
            annotations: annotations,
            logger: logger
        )
        let watches = WatchRepository(
            diary: diaryRepository,
            lists: lists,
            annotations: annotations,
            tvWatch: tvWatch,
            logger: logger
        )
        let diary = DiaryContext(
            diary: diaryRepository,
            lists: lists,
            logger: logger,
            annotations: annotations,
            shows: shows,
            watches: watches
        )
        // The toast reports what the eye did, and its Undo and Rate & review act on that watch.
        let listChanges = ListChangeNotice(annotations: annotations, diary: diary, watches: watches)
        let imageLoader = ImageLoader(client: URLSessionHTTPClient.images(), logger: logger)
        let awards = AwardsRepository(
            client: httpClient,
            bundleURL: Bundle.main.url(forResource: "AwardsCatalog", withExtension: "json"),
            cacheURL: awardsCacheURL(logger: logger),
            logger: logger
        )
        let watchGuides = WatchGuidesRepository(
            bundleURL: Bundle.main.url(forResource: "WatchGuides", withExtension: "json"),
            logger: logger
        )
        let router = AppRouter()
        let reviewPrompter = ReviewPrompter(
            appVersion: appInfo.marketingVersion,
            defaults: .standard
        ) { cutoff in
            try await libraryStore.countRatings(createdAfter: cutoff)
        }
        #if DEBUG
        let isTestBuild = true
        #else
        let isTestBuild = false
        #endif
        let proSurveyStore = ProSurveyStore()
        let proSurvey = ProSurveyPrompt(
            repository: ProSurveyRepository(
                client: httpClient,
                // Demo launches are for screenshots, not answers.
                endpoint: demo == nil ? ProSurveyRequest.endpoint(for: connection) : nil,
                store: proSurveyStore,
                appInfo: appInfo,
                isTestMode: isTestBuild,
                logger: logger
            ),
            store: proSurveyStore,
            analytics: analytics,
            isRestricted: { ageCheck.isRestricted }
        )
        let settings = SettingsContext(
            appInfo: appInfo,
            ageCheck: ageCheck,
            analyticsSharing: AnalyticsSharing(preferences: analyticsPreferences),
            sendFeedback: { submission in
                // The check can finish while the form is already open.
                guard !ageCheck.isRestricted else { return false }
                return SentryBootstrap.sendFeedback(message: submission.message, email: submission.email)
            },
            proSurvey: proSurvey,
            letterboxdImporter: LetterboxdImporter(
                movies: movies,
                watches: watches,
                lists: lists,
                logger: logger
            ),
            didImport: {
                listChanges.noteWatchChange()
                diary.noteChange()
            }
        )
        return AppDependencies(
            movies: movies,
            shows: shows,
            people: people,
            lists: lists,
            listsIndex: listsIndex,
            listChanges: listChanges,
            annotations: annotations,
            tvWatch: tvWatch,
            watches: watches,
            diary: diary,
            awards: awards,
            watchGuides: watchGuides,
            imageLoader: imageLoader,
            libraryStore: libraryStore,
            router: router,
            logger: logger,
            settings: settings,
            reviewPrompter: reviewPrompter,
            network: NetworkMonitor(),
            analytics: analytics,
            analyticsDevice: analyticsDevice,
            analyticsSession: AnalyticsSessionTracker(analytics: analytics)
        )
    }
}
