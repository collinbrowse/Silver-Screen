//
//  OnboardingImportTests.swift
//  SilverScreenTests
//
//  The Letterboxd branch of onboarding: Welcome → import → finish, leaving it at each
//  phase, and imported ratings staying out of the review prompt's count.
//

import XCTest
@testable import SilverScreen

@MainActor
final class OnboardingImportTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "test.onboarding-import.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func test_importThenBack_returnsToWelcomeWithoutCompleting() {
        let flow = OnboardingFixtures.flow(gate: makeGate())

        flow.importFromLetterboxd()
        XCTAssertEqual(flow.step, .letterboxdImport)
        flow.back()

        XCTAssertEqual(flow.step, .welcome)
        XCTAssertNil(OnboardingMarkerStore(defaults: defaults).completedAt())
    }

    func test_backFromSeen_returnsToWelcome() {
        let flow = OnboardingFixtures.flow(gate: makeGate())
        flow.getStarted()

        flow.back()

        XCTAssertEqual(flow.step, .welcome)
    }

    func test_backDuringReview_keepsMatchedFilmsForTheNextVisit() async {
        let flow = OnboardingFixtures.flow(gate: makeGate(), letterboxdImport: heatImport())
        flow.importFromLetterboxd()
        await flow.letterboxdImport.load(files: Self.heatRating)
        let matched = flow.letterboxdImport.phase

        flow.back()
        flow.importFromLetterboxd()

        guard case .review = matched else { return XCTFail("Expected review, got \(matched)") }
        XCTAssertEqual(flow.letterboxdImport.phase, matched)
        XCTAssertFalse(flow.isImportFinished)
    }

    func test_backWhileMatching_stopsSearchAndReturnsToPicker() async {
        let client = BlockingHTTPClient(responseData: Self.heatPage)
        let lists = ListsRepository.empty()
        let importing = LetterboxdImportViewModel(
            importer: LetterboxdImporter(
                movies: .test(client: client),
                watches: WatchRepository(
                    diary: DiaryRepository(store: InMemoryDiaryStore(), logger: SilentLogger()),
                    lists: lists,
                    logger: SilentLogger()
                ),
                lists: lists,
                logger: SilentLogger(),
                sleeper: NoopSleeper(),
                spacing: 0
            )
        )
        let flow = OnboardingFixtures.flow(gate: makeGate(), letterboxdImport: importing)
        flow.importFromLetterboxd()
        let matching = Task {
            await importing.load(files: [
                .ratings: "Date,Name,Year,Letterboxd URI,Rating\n2023-05-01,Heat,1995,u,5\n2023-05-01,Fargo,1996,v,4\n",
            ])
        }
        await client.waitUntilEntered()

        flow.back()
        await client.release()
        await matching.value

        XCTAssertEqual(flow.step, .welcome)
        XCTAssertEqual(importing.phase, .choosing)
        let requests = await client.requestCount
        XCTAssertEqual(requests, 1, "The second film must not be searched")
    }

    func test_importDidSave_writesMarkerAndKeepsFlowOpen() {
        let gate = makeGate()
        gate.reopen()

        gate.importDidSave()

        XCTAssertNotNil(OnboardingMarkerStore(defaults: defaults).completedAt())
        XCTAssertTrue(gate.isPresented)
    }

    func test_failedImport_canGoBackAndCannotContinue() async {
        let offline = LetterboxdImportViewModel(
            importer: ImportHarness(failure: URLError(.notConnectedToInternet)).importer
        )
        let flow = OnboardingFixtures.flow(gate: makeGate(), letterboxdImport: offline)
        flow.importFromLetterboxd()
        await flow.letterboxdImport.load(files: Self.heatRating)

        XCTAssertEqual(flow.letterboxdImport.phase, .failed(.offline))
        XCTAssertFalse(flow.isImportFinished)
        flow.back()

        XCTAssertEqual(flow.step, .welcome)
    }

    func test_backWhileWriting_staysOnImport() async {
        let flow = OnboardingFixtures.flow(gate: makeGate(), letterboxdImport: heatImport())
        flow.importFromLetterboxd()
        await flow.letterboxdImport.load(files: Self.heatRating)
        let writing = Task { await flow.letterboxdImport.confirm() }
        // `confirm` enters the writing phase before its first suspension.
        await Task.yield()

        XCTAssertFalse(flow.canLeaveImport)
        flow.back()
        XCTAssertEqual(flow.step, .letterboxdImport)

        await writing.value
        XCTAssertTrue(flow.canLeaveImport)
    }

    func test_finishAfterImport_completesOnceOpensLibraryAndStartsTour() async {
        let analytics = SpyAnalyticsClient()
        let router = AppRouter()
        let tour = TourController(router: router, lists: .empty())
        let gate = makeGate(router: router, analytics: analytics, tour: tour)
        gate.reopen()
        let flow = OnboardingFixtures.flow(gate: gate, letterboxdImport: heatImport())
        flow.importFromLetterboxd()
        await flow.letterboxdImport.load(files: Self.heatRating)
        await flow.letterboxdImport.confirm()
        XCTAssertTrue(flow.isImportFinished)

        await flow.finish()

        XCTAssertNotNil(OnboardingMarkerStore(defaults: defaults).completedAt())
        XCTAssertFalse(gate.isPresented)
        XCTAssertEqual(router.selectedTab, .library)
        XCTAssertTrue(tour.isActive)
        XCTAssertEqual(analytics.events, [.onboardingFinished])
    }

    func test_importedRatings_doNotCountTowardReviewPrompt() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("onboarding-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SQLiteLibraryStore(
            databaseURL: directory.appendingPathComponent("library.sqlite"),
            listsJSONURL: directory.appendingPathComponent("lists.json"),
            annotationsJSONURL: directory.appendingPathComponent("annotations.json"),
            tvWatchJSONURL: directory.appendingPathComponent("tv-progress.json")
        )
        let flow = OnboardingFixtures.flow(
            gate: makeGate(),
            letterboxdImport: LetterboxdImportViewModel(importer: importer(writingTo: store))
        )
        flow.importFromLetterboxd()
        await flow.letterboxdImport.load(files: Self.heatRating)
        await flow.letterboxdImport.confirm()

        await flow.finish()

        let all = try await store.countRatings(createdAfter: nil)
        XCTAssertEqual(all, 1)
        let completedAt = try XCTUnwrap(OnboardingCompletion.date(in: defaults))
        let counted = try await store.countRatings(createdAfter: completedAt)
        XCTAssertEqual(counted, 0)
    }

    // MARK: - Helpers

    private static let heatRating: [LetterboxdFile: String] = [
        .ratings: "Date,Name,Year,Letterboxd URI,Rating\n2023-05-01,Heat,1995,u,5\n",
    ]

    private static let heatPage = ImportHarness.page([(949, "Heat", "1995-12-15")])

    private func heatImport() -> LetterboxdImportViewModel {
        LetterboxdImportViewModel(importer: ImportHarness(searchPages: [Self.heatPage]).importer)
    }

    /// The app's import wiring over a real library database.
    private func importer(writingTo store: SQLiteLibraryStore) -> LetterboxdImporter {
        let lists = ListsRepository(store: LibraryListsStoreAdapter(library: store), logger: SilentLogger())
        return LetterboxdImporter(
            movies: .test(client: SequencingHTTPClient(stubs: [.success(Self.heatPage, status: 200)])),
            watches: WatchRepository(
                diary: DiaryRepository(store: LibraryDiaryStoreAdapter(library: store), logger: SilentLogger()),
                lists: lists,
                annotations: AnnotationsRepository(
                    store: LibraryAnnotationsStoreAdapter(library: store),
                    logger: SilentLogger()
                ),
                logger: SilentLogger()
            ),
            lists: lists,
            logger: SilentLogger(),
            sleeper: NoopSleeper(),
            spacing: 0
        )
    }

    private func makeGate(
        router: AppRouter = AppRouter(),
        analytics: any AnalyticsClient = DisabledAnalytics(),
        tour: TourController? = nil
    ) -> OnboardingGate {
        OnboardingGate(
            marker: OnboardingMarkerStore(defaults: defaults),
            lists: .empty(),
            annotations: .empty(),
            isDemo: false,
            router: router,
            analytics: analytics,
            tour: tour
        )
    }
}
