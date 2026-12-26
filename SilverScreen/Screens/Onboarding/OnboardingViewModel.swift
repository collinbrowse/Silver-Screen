//
//  OnboardingViewModel.swift
//  SilverScreen
//
//  The first-launch flow: welcome, what you have seen, what you want to watch, or a
//  Letterboxd import in place of the two grids.
//  Skip and finish both close through `OnboardingGate`, which writes the marker.
//

import Foundation

/// The screens of the onboarding flow.
enum OnboardingStep: Sendable, Equatable {
    case welcome
    /// A side branch off Welcome that finishes the flow without the two grids.
    case letterboxdImport
    case seen
    case watchlist
}

/// Owns the current step and the view models of the steps after Welcome.
@Observable
@MainActor
final class OnboardingViewModel {
    private(set) var step: OnboardingStep = .welcome
    let seen: OnboardingSeenViewModel
    let watchlist: OnboardingWatchlistViewModel
    /// The same import Settings runs. Kept for the whole flow, so going back to Welcome
    /// and returning finds the matched films or the summary still there.
    let letterboxdImport: LetterboxdImportViewModel

    private let gate: OnboardingGate

    init(
        movies: MovieRepository,
        shows: TVRepository,
        lists: ListsRepository,
        annotations: AnnotationsRepository,
        tvWatch: TVWatchRepository,
        watches: WatchRepository,
        awards: AwardsRepository,
        letterboxdImport: LetterboxdImportViewModel,
        gate: OnboardingGate
    ) {
        self.seen = OnboardingSeenViewModel(
            movies: movies,
            shows: shows,
            lists: lists,
            annotations: annotations,
            tvWatch: tvWatch,
            watches: watches,
            awards: awards
        )
        self.watchlist = OnboardingWatchlistViewModel(movies: movies, shows: shows, lists: lists)
        self.letterboxdImport = letterboxdImport
        self.gate = gate
    }

    func getStarted() {
        step = .seen
    }

    func importFromLetterboxd() {
        step = .letterboxdImport
    }

    /// Moves to the watchlist grid at any rating count.
    func continueToWatchlist() {
        step = .watchlist
    }

    func back() {
        switch step {
            case .welcome:
                break
            case .letterboxdImport:
                guard canLeaveImport else { return }
                letterboxdImport.cancelMatching()
                step = .welcome
            case .seen:
                step = .welcome
            case .watchlist:
                step = .seen
        }
    }

    /// False while the import is writing. Leaving then could close the flow first, and
    /// ratings saved after its completion date would count toward the review prompt.
    var canLeaveImport: Bool {
        if case .importing = letterboxdImport.phase { return false }
        return true
    }

    /// The import wrote what it could, so the flow can finish from the summary.
    var isImportFinished: Bool {
        if case .finished = letterboxdImport.phase { return true }
        return false
    }

    /// Picks already saved stay saved; skipping only stops the flow.
    func skip() {
        gate.skip()
    }

    func finish() async {
        await gate.finish()
    }
}
