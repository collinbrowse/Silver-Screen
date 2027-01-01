//
//  LibraryToolbarTests.swift
//  SilverScreenTests
//

import SwiftUI
import XCTest
@testable import SilverScreen

/// The Library's bar buttons, read from the hosted navigation bar.
@MainActor
final class LibraryToolbarTests: XCTestCase {
    private let router = NavigationRouter()
    private var window: UIWindow?
    private var libraryHasDisappeared = false

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        UIView.setAnimationsEnabled(true)
    }

    /// A leading item under a large inline title turns into a "…" button that does
    /// nothing on iOS 26, and on iOS 27 for builds made with the iOS 26 SDK.
    func test_toolbar_settingsAndOtherButtons_areAllTrailing() async throws {
        try await hostLibrary(lists: .empty())

        await settle { self.trailingItems.count == 3 }

        // Settings, Diary, and New list. Edit needs a custom list.
        XCTAssertEqual(trailingItems.count, 3)
        XCTAssertEqual(navigationItem(in: window?.rootViewController)?.leadingItemGroups.count, 0)
    }

    /// Edit mode left on makes list and guide rows ignore taps when the person comes back.
    func test_editMode_afterLeavingAndReturning_isOff() async throws {
        let lists = ListsRepository.empty()
        _ = try await lists.createList(name: "Friday", segment: .moviesAndTV)
        try await hostLibrary(lists: lists)
        await settle { self.item(titled: "Edit") != nil }
        let edit = try XCTUnwrap(item(titled: "Edit"))
        _ = try XCTUnwrap(edit.target).perform(try XCTUnwrap(edit.action), with: edit)
        await settle { self.item(titled: "Done") != nil }
        XCTAssertNotNil(item(titled: "Done"))

        router.push(.diary)
        await settle { self.libraryHasDisappeared }
        XCTAssertTrue(libraryHasDisappeared)
        router.path.removeAll()
        await settle { self.item(titled: "Edit") != nil }

        XCTAssertNotNil(item(titled: "Edit"))
    }

    private func hostLibrary(lists: ListsRepository) async throws {
        let viewModel = LibraryHomeViewModel(lists: lists)
        await viewModel.load()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        UIView.setAnimationsEnabled(false)
        window.rootViewController = UIHostingController(
            rootView: HostedLibrary(
                router: router,
                viewModel: viewModel,
                settings: makeSettings(),
                onLibraryDisappear: { self.libraryHasDisappeared = true }
            )
        )
        window.isHidden = false
        self.window = window
    }

    /// SwiftUI hands toolbar changes to UIKit over a few layout passes.
    private func settle(until done: () -> Bool) async {
        for _ in 0..<500 where !done() {
            window?.layoutIfNeeded()
            await Task.yield()
        }
    }

    private var trailingItems: [UIBarButtonItem] {
        navigationItem(in: window?.rootViewController)?.trailingItemGroups.flatMap(\.barButtonItems) ?? []
    }

    /// Looks up by title: SwiftUI fills in accessibility labels only while an assistive
    /// technology is on, which it isn't on a fresh simulator.
    private func item(titled title: String) -> UIBarButtonItem? {
        trailingItems.first { $0.title == title }
    }

    private func navigationItem(in controller: UIViewController?) -> UINavigationItem? {
        guard let controller else { return nil }
        if let navigation = controller as? UINavigationController {
            return navigation.topViewController?.navigationItem
        }
        return controller.children.lazy.compactMap { self.navigationItem(in: $0) }.first
    }

    private func makeSettings() -> SettingsContext {
        let client = FakeHTTPClient(result: .failure(URLError(.notConnectedToInternet)))
        let logger = SilentLogger()
        let lists = ListsRepository.empty()
        let appInfo = AppInfo(marketingVersion: "1.0", build: "1")
        let surveyStore = ProSurveyStore(suiteName: makeTestSuite())
        return SettingsContext(
            appInfo: appInfo,
            ageCheck: AgeCheck(
                store: AgeCheckStore(suiteName: makeTestSuite()),
                logger: logger,
                isSignalRequired: { false }
            ),
            analyticsSharing: AnalyticsSharing(preferences: AnalyticsPreferences(suiteName: makeTestSuite())),
            sendFeedback: { _ in true },
            proSurvey: ProSurveyPrompt(
                repository: ProSurveyRepository(
                    client: client,
                    endpoint: nil,
                    store: surveyStore,
                    appInfo: appInfo,
                    isTestMode: true,
                    logger: logger
                ),
                store: surveyStore,
                analytics: SpyAnalyticsClient()
            ),
            letterboxdImporter: LetterboxdImporter(
                movies: .test(client: client),
                watches: WatchRepository(
                    diary: DiaryRepository(store: InMemoryDiaryStore(), logger: logger),
                    lists: lists,
                    annotations: .empty(),
                    logger: logger
                ),
                lists: lists,
                logger: logger
            ),
            didImport: {}
        )
    }
}

/// The Library in its own stack, with a stand-in for every pushed screen.
private struct HostedLibrary: View {
    @Bindable var router: NavigationRouter
    let viewModel: LibraryHomeViewModel
    let settings: SettingsContext
    let onLibraryDisappear: () -> Void

    var body: some View {
        NavigationStack(path: $router.path) {
            LibraryHomeView(
                viewModel: viewModel,
                imageLoader: .test(client: FakeHTTPClient(result: .failure(URLError(.notConnectedToInternet)))),
                router: router,
                settings: settings,
                onGetStarted: {}
            )
            .onDisappear(perform: onLibraryDisappear)
            .navigationDestination(for: Route.self) { _ in Text(verbatim: "Pushed") }
        }
    }
}
