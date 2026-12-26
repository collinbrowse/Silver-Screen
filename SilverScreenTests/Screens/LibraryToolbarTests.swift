//
//  LibraryToolbarTests.swift
//  SilverScreenTests
//

import SwiftUI
import XCTest
@testable import SilverScreen

/// Where the Library's bar buttons sit, read from the hosted navigation bar.
@MainActor
final class LibraryToolbarTests: XCTestCase {
    /// A leading item under a large inline title turns into a "…" button that does
    /// nothing on iOS 26, and on iOS 27 for builds made with the iOS 26 SDK.
    func test_toolbar_settingsAndOtherButtons_areAllTrailing() async throws {
        let item = try await hostedNavigationItem()

        XCTAssertEqual(item.leadingItemGroups.flatMap(\.barButtonItems).count, 0)
        // Settings, Diary, and New list. Edit needs a custom list.
        XCTAssertEqual(item.trailingItemGroups.flatMap(\.barButtonItems).count, 3)
    }

    private func hostedNavigationItem() async throws -> UINavigationItem {
        let viewModel = LibraryHomeViewModel(lists: .empty())
        await viewModel.load()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: NavigationStack {
            LibraryHomeView(
                viewModel: viewModel,
                imageLoader: .test(client: FakeHTTPClient(result: .failure(URLError(.notConnectedToInternet)))),
                router: NavigationRouter(),
                settings: makeSettings(),
                onGetStarted: {}
            )
        })
        window.isHidden = false
        window.layoutIfNeeded()
        // SwiftUI hands its toolbar to UIKit after the first layout pass.
        for _ in 0..<200 {
            if let item = navigationItem(in: window.rootViewController),
               !item.trailingItemGroups.isEmpty { return item }
            await Task.yield()
            window.layoutIfNeeded()
        }
        return try XCTUnwrap(navigationItem(in: window.rootViewController))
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
