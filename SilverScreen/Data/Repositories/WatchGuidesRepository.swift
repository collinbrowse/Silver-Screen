//
//  WatchGuidesRepository.swift
//  SilverScreen
//
//  Reads the bundled watch guide catalog (Data/Resources/WatchGuides.json, built by
//  scripts/build_watch_guides.py). The file is small and never changes at runtime, so
//  it is decoded once and every lookup is synchronous.
//

import Foundation

/// Watch guides and the titles in them. Built once in `AppDependencies`.
final class WatchGuidesRepository: Sendable {
    /// Guides in catalog order (by id).
    let guides: [WatchGuide]

    /// Days before a target's release that its guide starts being featured on Browse.
    static let featureLeadDays = 120
    /// Days after release that the guide stays featured.
    static let featureTrailDays = 45

    /// Dismissals and Library membership. Private: callers go through the methods below.
    private let preferences: WatchGuidePreferencesStore

    init(guides: [WatchGuide], preferences: WatchGuidePreferencesStore = WatchGuidePreferencesStore()) {
        self.guides = guides
        self.preferences = preferences
    }

    /// Decodes catalog JSON. A malformed file yields no guides and logs once, so a bad
    /// catalog hides the feature instead of stopping launch. Malformed entries are skipped.
    convenience init(
        data: Data?,
        logger: (any AppLogging)?,
        preferences: WatchGuidePreferencesStore = WatchGuidePreferencesStore()
    ) {
        guard let data else {
            self.init(guides: [], preferences: preferences)
            return
        }
        do {
            let catalog = try JSONDecoder().decode(WatchGuideCatalogDTO.self, from: data)
            let guides = catalog.guides.compactMap { $0.domain() }
            let skipped = catalog.guides.reduce(0) { $0 + $1.skippedEntries }
            if skipped > 0 {
                logger?.error("Watch guides skipped \(skipped) malformed entries", category: .persistence)
            }
            self.init(guides: guides, preferences: preferences)
        } catch {
            logger?.error("Watch guide catalog decode failed: \(error)", category: .persistence)
            self.init(guides: [], preferences: preferences)
        }
    }

    /// Reads the bundled catalog. A missing resource is logged and yields no guides.
    convenience init(
        bundleURL: URL?,
        logger: any AppLogging,
        preferences: WatchGuidePreferencesStore = WatchGuidePreferencesStore()
    ) {
        var data: Data?
        if let bundleURL {
            do {
                data = try Data(contentsOf: bundleURL)
            } catch {
                logger.error("Watch guide catalog unreadable: \(error)", category: .persistence)
            }
        } else {
            logger.error("Watch guide catalog missing from bundle", category: .persistence)
        }
        self.init(data: data, logger: logger, preferences: preferences)
    }

    func guide(id: String) -> WatchGuide? {
        guides.first { $0.id == id }
    }

    /// Guides whose target opens within `featureLeadDays` or opened within
    /// `featureTrailDays` of `now`, soonest release first.
    func featured(now: Date) -> [WatchGuide] {
        let day: TimeInterval = 86_400
        return guides
            .filter { guide in
                guard let release = guide.target.releaseDate else { return false }
                let lead = release.addingTimeInterval(-Double(Self.featureLeadDays) * day)
                let trail = release.addingTimeInterval(Double(Self.featureTrailDays) * day)
                return now >= lead && now <= trail
            }
            .sorted { ($0.target.releaseDate ?? .distantFuture) < ($1.target.releaseDate ?? .distantFuture) }
    }

    /// `featured(now:)` minus the guides whose Browse card the person closed.
    func featuredOnBrowse(now: Date) -> [WatchGuide] {
        let dismissed = preferences.dismissedFromBrowse
        return featured(now: now).filter { !dismissed.contains($0.id) }
    }

    /// Hides a guide's Browse card for good. Search still lists it.
    func dismissFromBrowse(id: String) {
        preferences.dismissFromBrowse(id)
    }

    /// The guides in the Library. A guide joins once `hasWatchedAny` says the person has
    /// seen one of its titles, then stays until they remove it, even if that title is
    /// later unmarked. A removed guide does not come back on its own.
    func libraryGuides(hasWatchedAny: (WatchGuide) -> Bool) -> [WatchGuide] {
        let removed = preferences.removedFromLibrary
        let current = preferences.inLibrary
        let joining = guides
            .filter { !removed.contains($0.id) && !current.contains($0.id) && hasWatchedAny($0) }
            .map(\.id)
        preferences.addToLibrary(joining)
        return (current + joining).compactMap(guide(id:))
    }

    func isInLibrary(id: String) -> Bool {
        preferences.inLibrary.contains(id)
    }

    /// Adds a guide from its own screen, including one the person removed before.
    func addToLibrary(id: String) {
        preferences.restoreToLibrary(id)
    }

    func removeFromLibrary(id: String) {
        preferences.removeFromLibrary(id)
    }

    /// Where guides sit among the custom lists. See `LibraryCustomRow.merged`.
    var libraryOrder: [String] { preferences.libraryOrder }

    func setLibraryOrder(_ ids: [String]) {
        preferences.libraryOrder = ids
    }

    /// Guides that list this movie, or are built around it.
    func memberships(movieID: Int) -> [WatchGuideMembership] {
        guides.compactMap { guide in
            if let entry = guide.entry(movieID: movieID) {
                return WatchGuideMembership(guide: guide, storyPositions: [entry.storyPosition])
            }
            if guide.target.movieID == movieID {
                return WatchGuideMembership(guide: guide, storyPositions: [])
            }
            return nil
        }
    }

    /// Guides that list any season of this series.
    func memberships(seriesID: Int) -> [WatchGuideMembership] {
        guides.compactMap { guide in
            let entries = guide.entries(seriesID: seriesID)
            guard !entries.isEmpty else { return nil }
            return WatchGuideMembership(guide: guide, storyPositions: entries.map(\.storyPosition))
        }
    }
}

// MARK: - Catalog file

/// The catalog file as `build_watch_guides.py` writes it.
private struct WatchGuideCatalogDTO: Decodable {
    let guides: [WatchGuideDTO]
}

private struct WatchGuideDTO: Decodable {
    struct Target: Decodable {
        let movieID: Int
        let title: String
        let posterPath: String?
        let backdropPath: String?
        let releaseDate: String?
    }

    let id: String
    let title: String
    let tagline: String
    let franchise: String?
    let keywords: [String]?
    let target: Target
    /// Each entry decodes on its own so one bad row cannot drop the guide.
    let entries: [FailableEntry]

    var skippedEntries: Int { entries.filter { $0.value == nil }.count }

    func domain() -> WatchGuide? {
        let mapped = entries.compactMap { $0.value?.domain() }
        guard !mapped.isEmpty else { return nil }
        return WatchGuide(
            id: id,
            title: title,
            tagline: tagline,
            franchise: franchise,
            keywords: keywords ?? [],
            target: WatchGuideTarget(
                movieID: target.movieID,
                title: target.title,
                posterPath: target.posterPath,
                backdropPath: target.backdropPath,
                releaseDate: target.releaseDate.flatMap(MovieRepository.parseReleaseDate)
            ),
            entries: mapped.sorted { $0.storyPosition < $1.storyPosition }
        )
    }
}

private struct FailableEntry: Decodable {
    let value: WatchGuideEntryDTO?

    init(from decoder: Decoder) throws {
        value = try? WatchGuideEntryDTO(from: decoder)
    }
}

private struct WatchGuideEntryDTO: Decodable {
    let key: String
    let kind: String
    let movieID: Int?
    let seriesID: Int?
    let seasonNumber: Int?
    let episodeCount: Int?
    let title: String
    let posterPath: String?
    let releaseDate: String?
    let runtimeMinutes: Int?
    let genres: [String]?
    let voteAverage: Double?
    let popularity: Double?
    let storyPosition: Int
    let seriesPosterPath: String?
    let seriesFirstAirDate: String?
    let essential: Bool?
    let essentialNote: String?

    func domain() -> WatchGuideEntry? {
        let work: WatchGuideWork
        switch kind {
            case "movie":
                guard let movieID else { return nil }
                work = .movie(id: movieID)
            case "season":
                guard let seriesID, let seasonNumber else { return nil }
                work = .season(seriesID: seriesID, seasonNumber: seasonNumber, episodeCount: episodeCount ?? 0)
            default:
                return nil
        }
        return WatchGuideEntry(
            id: key,
            work: work,
            title: title,
            posterPath: posterPath,
            releaseDate: releaseDate.flatMap(MovieRepository.parseReleaseDate),
            runtimeMinutes: runtimeMinutes ?? 0,
            genreNames: genres ?? [],
            voteAverage: voteAverage ?? 0,
            popularity: popularity ?? 0,
            storyPosition: storyPosition,
            seriesPosterPath: seriesPosterPath,
            seriesFirstAirDate: seriesFirstAirDate.flatMap(MovieRepository.parseReleaseDate),
            isEssential: essential ?? false,
            essentialNote: essentialNote
        )
    }
}
