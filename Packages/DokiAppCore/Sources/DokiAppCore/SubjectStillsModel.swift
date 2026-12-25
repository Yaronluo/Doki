import Foundation
import DokiCore

/// One show-level TMDB backdrop. `thumbURL` feeds the detail rail/grid and
/// `viewerURL` is the larger immersive viewer image. This type never carries
/// episode stills; those stay on `EpisodeStillSnapshot`.
public struct SubjectStill: Identifiable, Hashable, Sendable {
    public let id: String
    public let thumbURL: URL
    public let viewerURL: URL
    /// DEBUG-only demo artwork name; production rows always use remote URLs.
    public let fixtureAsset: String?

    public init(
        id: String,
        thumbURL: URL,
        viewerURL: URL,
        fixtureAsset: String? = nil
    ) {
        self.id = id
        self.thumbURL = thumbURL
        self.viewerURL = viewerURL
        self.fixtureAsset = fixtureAsset
    }
}

/// Identifies which still in a subject's gallery was selected. The viewer
/// re-reads the current gallery from the model so late updates never point at
/// a stale snapshot.
public struct SubjectStillViewerSelection: Identifiable, Hashable, Sendable {
    public let subjectID: String
    public let index: Int
    public var id: String { "\(subjectID)#\(index)" }

    public init(subjectID: String, index: Int) {
        self.subjectID = subjectID
        self.index = index
    }
}

/// TMDB work selected for a subject, with the public map entry when it came
/// from the bangumi-tmdb map. The detail portrait uses the mapping to choose a
/// season poster; the still gallery only needs the identity.
struct TMDBSubjectWork: Sendable {
    let mediaType: String
    let mediaID: Int
    let mapping: MappedArtwork?
}

public extension AppModel {
    func subjectStills(for subjectID: String) -> [SubjectStill] {
        subjectStills[subjectID] ?? []
    }

    /// Loads only TMDB `/images` backdrops. There is deliberately no episode
    /// still fallback: if TMDB has no show-level stills, the row stays hidden.
    func loadSubjectStills(_ subjectID: String, force: Bool = false) async {
        #if DEBUG
        if usesFixtures {
            seedFixtureStillsIfNeeded(subjectID)
            return
        }
        #endif
        guard let subject = subject(id: subjectID), subject.isRealCatalog else { return }
        guard let work = await resolvedTMDBWork(for: subjectID) else {
            if subjectStills[subjectID] == nil { subjectStills[subjectID] = [] }
            return
        }
        let language = tmdbLanguage
        let configuration = serviceConfigurationRevision
        let key = "\(work.mediaType)/\(work.mediaID)|\(language)|\(configuration)"
        if !force, subjectStillKeys[subjectID] == key, subjectStills[subjectID] != nil {
            return
        }
        if subjectStillInflightKeys[subjectID] == key {
            return
        }
        guard let tmdb = directTMDB else { return }

        subjectStillInflightKeys[subjectID] = key
        loadingStillSubjectIDs.insert(subjectID)
        let revision = UUID()
        subjectStillRevisions[subjectID] = revision
        defer {
            if subjectStillInflightKeys[subjectID] == key {
                subjectStillInflightKeys[subjectID] = nil
                loadingStillSubjectIDs.remove(subjectID)
            }
        }

        do {
            let backdrops = try await tmdb.subjectStills(
                mediaType: work.mediaType,
                mediaID: work.mediaID
            )
            try Task.checkCancellation()
            guard subjectStillRevisions[subjectID] == revision,
                  configuration == serviceConfigurationRevision,
                  language == tmdbLanguage else { return }

            let stills = backdrops.compactMap { backdrop -> SubjectStill? in
                guard let thumb = backdrop.thumbnailURL,
                      let viewer = backdrop.viewerURL else { return nil }
                return SubjectStill(
                    id: "tmdb:" + backdrop.path,
                    thumbURL: thumb,
                    viewerURL: viewer
                )
            }
            subjectStills[subjectID] = stills
            subjectStillKeys[subjectID] = key
            prefetchSubjectStillThumbs(stills)
        } catch is CancellationError {
            return
        } catch {
            // The gallery is an optional image enhancement. Keep a previously
            // successful list and never turn a transient TMDB failure into a
            // detail-page error or a fake placeholder.
            if subjectStills[subjectID] == nil { subjectStills[subjectID] = [] }
        }
    }

    internal func resolvedTMDBWork(
        for subjectID: String,
        mappingLookup: (@Sendable (Int) async -> MappedArtwork?)? = nil
    ) async -> TMDBSubjectWork? {
        let allowed = Set(["tv", "movie"])
        if let manual = artworkChoices[subjectID],
           manual.id > 0, allowed.contains(manual.mediaType) {
            return TMDBSubjectWork(mediaType: manual.mediaType, mediaID: manual.id, mapping: nil)
        }
        if let subject = subject(id: subjectID),
           let mapped = await Self.resolveMapping(subject.bgmSubjectId, lookup: mappingLookup),
           mapped.mediaID > 0, allowed.contains(mapped.mediaType) {
            return TMDBSubjectWork(mediaType: mapped.mediaType, mediaID: mapped.mediaID, mapping: mapped)
        }
        if let selected = artworkResults[subjectID]?.selected,
           selected.id > 0, allowed.contains(selected.mediaType) {
            return TMDBSubjectWork(mediaType: selected.mediaType, mediaID: selected.id, mapping: nil)
        }
        return nil
    }

    private static func resolveMapping(
        _ subjectID: Int,
        lookup: (@Sendable (Int) async -> MappedArtwork?)?
    ) async -> MappedArtwork? {
        if let lookup { return await lookup(subjectID) }
        return await PublicArtworkMap.shared.lookup(subjectID)
    }

    private func prefetchSubjectStillThumbs(_ stills: [SubjectStill]) {
        let thumbs = stills.prefix(8).map(\.thumbURL)
        let viewers = stills.prefix(4).map(\.viewerURL)
        guard !thumbs.isEmpty else { return }
        let cache = environment.artworkCache
        Task.detached(priority: .utility) {
            for url in thumbs {
                if Task.isCancelled { return }
                await cache.prefetchToDisk(url)
            }
            // Warm the first few immersive viewer images so opening a still
            // does not sit on a blank placeholder while w1280 downloads.
            for url in viewers {
                if Task.isCancelled { return }
                await cache.prefetchToDisk(url)
            }
        }
    }

    #if DEBUG
    private func seedFixtureStillsIfNeeded(_ subjectID: String) {
        guard usesFixtures,
              ProcessInfo.processInfo.arguments.contains("--demo-detail-stills"),
              subjectStills[subjectID] == nil,
              subject(id: subjectID) != nil else { return }
        subjectStills[subjectID] = (1...8).map { index in
            let asset = String(format: "backdrop-%02d", (index - 1) % 6 + 1)
            let thumb = URL(string: "https://image.tmdb.org/t/p/w780/fixture-\(index).jpg")!
            let viewer = URL(string: "https://image.tmdb.org/t/p/w1280/fixture-\(index).jpg")!
            return SubjectStill(
                id: "fixture-\(index)",
                thumbURL: thumb,
                viewerURL: viewer,
                fixtureAsset: asset
            )
        }
    }
    #endif
}
