//
//  ImageReadiness.swift
//  SilverScreen
//
//  Demo launches only: tells the marketing capture when every remote image on
//  screen has drawn, so App Store screenshots never show a gray placeholder.
//

import Foundation
import SwiftUI

/// Counts remote image views on screen that still show a placeholder for an image
/// they expect, and writes the count to a status file the capture script polls.
///
/// `settled` turns true only after nothing has been waiting for `quietPeriod` and at
/// least one image has drawn. A load that fails keeps its view waiting, so the
/// capture times out and retries instead of saving a placeholder.
@MainActor
final class ImageReadiness {
    /// What the status file holds.
    struct Status: Codable, Equatable {
        var pending: Int
        var shown: Int
        var settled: Bool
    }

    private let statusURL: URL
    private let sleeper: any Sleeper
    private let quietPeriod: TimeInterval
    private var pending: Set<UUID> = []
    private var shown = 0
    private var settleTask: Task<Void, Never>?

    init(statusURL: URL, sleeper: any Sleeper = TaskSleeper(), quietPeriod: TimeInterval = 1.5) {
        self.statusURL = statusURL
        self.sleeper = sleeper
        self.quietPeriod = quietPeriod
        write(settled: false)
    }

    /// The status file a demo launch writes: `tmp/demo-images.json` in the app's container.
    static func demoStatusURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("demo-images.json")
    }

    /// A view's latest state. `expecting` is false when it has no image to show.
    func report(_ id: UUID, expecting: Bool, loaded: Bool) {
        if expecting, !loaded {
            pending.insert(id)
        } else {
            pending.remove(id)
            if loaded { shown += 1 }
        }
        update()
    }

    /// The view left the screen; it no longer holds the capture up.
    func remove(_ id: UUID) {
        pending.remove(id)
        update()
    }

    /// Pending ids, for tests.
    var pendingCount: Int { pending.count }

    private func update() {
        settleTask?.cancel()
        write(settled: false)
        guard pending.isEmpty, shown > 0 else { return }
        settleTask = Task { [sleeper, quietPeriod] in
            try? await sleeper.sleep(seconds: quietPeriod)
            guard !Task.isCancelled else { return }
            self.write(settled: true)
        }
    }

    /// Waits for the pending settle check, for tests.
    func waitForSettle() async {
        await settleTask?.value
    }

    private func write(settled: Bool) {
        let status = Status(pending: pending.count, shown: shown, settled: settled)
        guard let data = try? JSONEncoder().encode(status) else { return }
        try? data.write(to: statusURL, options: .atomic)
    }
}

extension EnvironmentValues {
    /// Set on demo launches only; nil (no tracking) everywhere else.
    @Entry var imageReadiness: ImageReadiness? = nil
}

/// Reports one remote image view's placeholder state to `ImageReadiness`.
private struct ImageReadinessReporter: ViewModifier {
    let expecting: Bool
    let loaded: Bool

    @Environment(\.imageReadiness) private var readiness
    @State private var id = UUID()

    func body(content: Content) -> some View {
        if let readiness {
            content
                .onAppear { readiness.report(id, expecting: expecting, loaded: loaded) }
                .onChange(of: expecting) { readiness.report(id, expecting: expecting, loaded: loaded) }
                .onChange(of: loaded) { readiness.report(id, expecting: expecting, loaded: loaded) }
                .onDisappear { readiness.remove(id) }
        } else {
            content
        }
    }
}

extension View {
    /// Lets a demo capture wait for this image. `expecting` is whether there is an image
    /// to load; `loaded` whether it is on screen. No effect outside demo launches.
    func reportsImageReadiness(expecting: Bool, loaded: Bool) -> some View {
        modifier(ImageReadinessReporter(expecting: expecting, loaded: loaded))
    }
}
