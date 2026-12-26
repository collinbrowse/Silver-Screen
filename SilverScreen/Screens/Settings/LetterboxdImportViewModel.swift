//
//  LetterboxdImportViewModel.swift
//  SilverScreen
//
//  Drives Import from Letterboxd, in Settings and in onboarding: read the picked
//  export, match films on TMDB, show what matched, then write it.
//

import Foundation

@Observable @MainActor
final class LetterboxdImportViewModel {
    /// Where the import is. Each step replaces the last, so the screen never shows a
    /// stale count next to a new phase.
    enum Phase: Equatable {
        /// Waiting for the person to pick the export.
        case choosing
        /// The picked files held no diary, ratings, watched, watchlist, or list rows.
        case nothingFound
        /// Searching TMDB, `done` of `total` films.
        case matching(done: Int, total: Int)
        /// Matched; waiting for the person to confirm.
        case review(LetterboxdImportReview)
        /// Writing, `done` of `total` films.
        case importing(done: Int, total: Int)
        case finished(LetterboxdImportSummary)
        /// Matching or writing stopped. The person can pick the export again.
        case failed(AppError)
    }

    private(set) var phase: Phase = .choosing

    private let importer: LetterboxdImporter
    /// Tells open screens the library changed once an import writes something.
    private let didImport: @MainActor () -> Void
    private var matches: [LetterboxdMatch] = []
    private var lists: [LetterboxdList] = []
    /// The TMDB search in flight, kept so `cancelMatching` can stop it.
    @ObservationIgnored private var matching: Task<[LetterboxdMatch], any Error>?

    init(importer: LetterboxdImporter, didImport: @escaping @MainActor () -> Void = {}) {
        self.importer = importer
        self.didImport = didImport
    }

    /// Reads the files or folder the person picked, then matches like `load(files:)`.
    func load(urls: [URL]) async {
        let contents = LetterboxdExport.read(urls: urls)
        await load(files: contents.files, lists: contents.lists)
    }

    /// Reads the picked files and matches every film, including films only on lists.
    /// Matching takes a while for a big export (a few films a second), so the phase
    /// carries progress.
    func load(files: [LetterboxdFile: String], lists listTexts: [String] = []) async {
        lists = listTexts.compactMap(LetterboxdExport.list(from:))
        let plans = LetterboxdExport.plans(from: files, lists: lists)
        guard !plans.isEmpty else {
            phase = .nothingFound
            return
        }
        phase = .matching(done: 0, total: plans.count)
        let search = Task { [importer] in
            try await importer.match(plans) { [weak self] done in
                await self?.noteMatched(done, of: plans.count)
            }
        }
        matching = search
        let result = await withTaskCancellationHandler {
            await search.result
        } onCancel: {
            search.cancel()
        }
        // Cancelled by `cancelMatching`, which already reset the phase. Another export
        // may be matching by now, so leave everything alone.
        guard matching == search else { return }
        matching = nil
        do {
            matches = try result.get()
            phase = .review(LetterboxdImportReview(matches: matches, lists: lists))
        } catch is CancellationError {
            phase = .choosing
        } catch let error as AppError {
            phase = .failed(error)
        } catch {
            phase = .failed(.unknown)
        }
    }

    /// Writes the matched films. Unmatched films are listed in the summary.
    func confirm() async {
        guard case .review = phase else { return }
        let total = matches.count
        phase = .importing(done: 0, total: total)
        do {
            let summary = try await importer.apply(matches, lists: lists) { [weak self] done in
                await self?.setPhase(.importing(done: done, total: total))
            }
            phase = .finished(summary)
            if summary.watchesAdded > 0 || summary.watchlistAdded > 0 || summary.listTitlesAdded > 0 {
                didImport()
            }
        } catch is CancellationError {
            phase = .review(LetterboxdImportReview(matches: matches, lists: lists))
        } catch let error as AppError {
            phase = .failed(error)
        } catch {
            phase = .failed(.persistence)
        }
    }

    /// Stops the TMDB search, for a screen the person can leave while it runs. A big
    /// export otherwise keeps using most of the proxy's request limit for minutes.
    /// Does nothing in any other phase.
    func cancelMatching() {
        guard let search = matching else { return }
        matching = nil
        search.cancel()
        reset()
    }

    /// Back to the picker, dropping any matches.
    func reset() {
        matches = []
        lists = []
        phase = .choosing
    }

    /// Progress from the search; ignored once it was cancelled.
    private func noteMatched(_ done: Int, of total: Int) {
        guard matching?.isCancelled == false, case .matching = phase else { return }
        phase = .matching(done: done, total: total)
    }

    private func setPhase(_ next: Phase) {
        phase = next
    }
}

/// Counts for the confirm step.
struct LetterboxdImportReview: Equatable, Sendable {
    let matchedFilms: Int
    let watches: Int
    let ratings: Int
    let reviews: Int
    let watchlist: Int
    /// Letterboxd lists with at least one matched film; each becomes a custom list.
    let lists: Int
    let unmatched: [LetterboxdFilm]

    init(matches: [LetterboxdMatch], lists letterboxdLists: [LetterboxdList] = []) {
        let matchedPlans = matches.filter { $0.movie != nil }.map(\.plan)
        // Films only on lists add list entries, not films, watches, or watchlist titles.
        let matched = matchedPlans.filter { !$0.watches.isEmpty || $0.onWatchlist }
        matchedFilms = matched.count
        watches = matched.reduce(0) { $0 + $1.watches.count }
        ratings = matched.reduce(0) { $0 + $1.watches.filter { $0.stars != nil }.count }
        reviews = matched.reduce(0) { $0 + $1.watches.filter { $0.review != nil }.count }
        watchlist = matched.filter { $0.onWatchlist && $0.watches.isEmpty }.count
        let matchedFilms = Set(matchedPlans.map(\.film))
        lists = letterboxdLists.filter { $0.films.contains(where: matchedFilms.contains) }.count
        unmatched = matches.filter { $0.movie == nil }.map(\.plan.film)
    }
}
