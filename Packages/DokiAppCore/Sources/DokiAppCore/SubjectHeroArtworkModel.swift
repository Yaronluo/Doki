import Foundation
import DokiCore

public extension AppModel {
    /// The hero currently painted for a detail page. Falls back to the
    /// persisted URLs before the network pass finishes, so a second visit
    /// never waits on TMDB for its first frame.
    func detailHeroArtwork(for subjectID: String) -> DetailHeroArtwork? {
        if let cached = detailHeroArtworks[subjectID] { return cached }
        guard let subject = subject(id: subjectID) else { return nil }
        return persistedHeroArtwork(for: subject)
    }

    /// The single wide-artwork decision for every surface.
    ///
    /// A retryable failure and a still-running request both stay `.resolving`
    /// so the UI keeps a poster placeholder instead of painting the public
    /// map's different backdrop. `.mapFallback` is only exposed after a
    /// completed resolution has confirmed there is no usable TMDB wide image.
    func wideArtworkState(for subject: Subject) -> WideArtworkState {
        if usesFixtures || !subject.isRealCatalog {
            return subject.backdropURL.map(WideArtworkState.mapFallback) ?? .unavailable
        }
        if let hero = detailHeroArtwork(for: subject.id), let wide = hero.wide {
            return .ready(wide)
        }
        if directTMDB == nil || detailHeroSettledSubjectIDs.contains(subject.id) {
            return subject.backdropURL.map(WideArtworkState.mapFallback) ?? .unavailable
        }
        return .resolving
    }

    /// True when the latest detail hero fetch for `subjectID` ended with a
    /// transient failure and no new fetch is currently in flight. Lets UI
    /// stages exit their waiting animation without treating the error as a
    /// confirmed "no TMDB wide image" result.
    func isDetailHeroTransientlyFailed(_ subjectID: String) -> Bool {
        detailHeroFailedSubjectIDs.contains(subjectID)
            && !loadingDetailHeroSubjectIDs.contains(subjectID)
    }

    /// Re-trigger resolution when language, service configuration, or a
    /// manual TMDB association changes.
    func wideArtworkTriggerKey(for subjectID: String) -> String {
        let choice = artworkChoices[subjectID].map { "\($0.mediaType):\($0.id)" } ?? "-"
        return "\(serviceConfigurationRevision)|\(tmdbLanguage)|\(choice)|\(hubURLString)"
    }

    /// Resolve the mapping/search fallback first, then the exact artwork the
    /// detail page would show. Only the 1280px rendition is warmed here; the
    /// detail page loads the original when it opens.
    func prepareWideArtwork(_ subjectID: String) async {
        guard !usesFixtures,
              let subject = subject(id: subjectID), subject.isRealCatalog else { return }
        await prepareDiscoveryArtwork(subjectID)
        await loadDetailHeroArtwork(subjectID, prefetchFull: false)
    }

    /// Resolves a season-specific portrait plus an official 16:9 backdrop.
    /// The portrait is written back to `detailPortraitURL` so the existing
    /// iPhone hero renderer keeps working; the wide URL is persisted for
    /// tvOS/macOS. Failure keeps the last successful hero and never blocks
    /// the rest of the detail page.
    func loadDetailHeroArtwork(_ subjectID: String, force: Bool = false, prefetchFull: Bool = true) async {
        guard !usesFixtures,
              let subject = subject(id: subjectID), subject.isRealCatalog else { return }

        // Seed the fast path from the previous successful visit.
        if let persisted = subject.detailPortraitURL {
            detailPortraits[subjectID] = persisted
        }
        if detailHeroArtworks[subjectID] == nil, let seeded = persistedHeroArtwork(for: subject) {
            detailHeroArtworks[subjectID] = seeded
        }

        if !force,
           subject.detailHeroVersion == DetailHeroArtwork.currentVersion,
           let existing = detailHeroArtworks[subjectID],
           existing.wide != nil {
            detailHeroSettledSubjectIDs.insert(subjectID)
            detailHeroFailedSubjectIDs.remove(subjectID)
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
            return
        }

        guard let tmdb = directTMDB else {
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
            return
        }
        guard let work = await resolvedTMDBWork(
            for: subjectID,
            mappingLookup: { await tmdb.mappedArtwork(for: $0) }
        ) else {
            detailHeroSettledSubjectIDs.insert(subjectID)
            detailHeroFailedSubjectIDs.remove(subjectID)
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
            return
        }
        let identity = DetailHeroArtworkResolver.seasonIdentity(for: work.mapping)
        let season = identity.season
        let startEpisode = DetailHeroArtworkResolver.seasonStartEpisode(for: work.mapping)
        let variant = (startEpisode ?? 1) > 1 ? 1 : 0
        let configuration = serviceConfigurationRevision
        let language = tmdbLanguage
        let key = "\(work.mediaType)/\(work.mediaID)|season=\(season ?? 0)|variant=\(variant)|\(configuration)|\(language)"
        if !force, detailHeroKeys[subjectID] == key {
            detailHeroSettledSubjectIDs.insert(subjectID)
            detailHeroFailedSubjectIDs.remove(subjectID)
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
            return
        }
        if detailHeroInflight[subjectID] == key { return }

        detailHeroInflight[subjectID] = key
        loadingDetailHeroSubjectIDs.insert(subjectID)
        detailHeroFailedSubjectIDs.remove(subjectID)
        let revision = UUID()
        detailHeroRevisions[subjectID] = revision
        defer {
            if detailHeroInflight[subjectID] == key {
                detailHeroInflight[subjectID] = nil
                loadingDetailHeroSubjectIDs.remove(subjectID)
            }
        }

        do {
            let candidates = try await tmdb.detailHeroArtwork(
                mediaType: work.mediaType,
                mediaID: work.mediaID,
                season: season
            )
            try Task.checkCancellation()
            guard detailHeroRevisions[subjectID] == revision,
                  configuration == serviceConfigurationRevision,
                  language == tmdbLanguage else { return }

            let bangumi = bangumiPortrait(for: subject)
            let hero = DetailHeroArtworkResolver.resolve(
                mapping: work.mapping,
                candidates: candidates,
                bangumiPortrait: bangumi,
                variant: variant
            )
            if hero.portrait?.kind == .bangumiPoster, hero.wide == nil,
               let previous = detailHeroArtworks[subjectID],
               previous.portrait?.kind != .bangumiPoster || previous.wide != nil {
                // One TMDB endpoint can succeed with an empty list while the
                // other fails. Keep the last successful key art rather than
                // degrading a working detail page to a printed cover.
                detailHeroSettledSubjectIDs.insert(subjectID)
                detailHeroFailedSubjectIDs.remove(subjectID)
                detailPortraitAttemptedSubjectIDs.insert(subjectID)
                return
            }
            detailHeroArtworks[subjectID] = hero
            detailHeroKeys[subjectID] = key
            persist(hero, for: subjectID)
            detailHeroSettledSubjectIDs.insert(subjectID)
            detailHeroFailedSubjectIDs.remove(subjectID)
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
            prefetch(hero, includeFull: prefetchFull)
        } catch is CancellationError {
            return
        } catch {
            // A transient TMDB failure must not replace a working hero or
            // turn the detail page into an error state, nor leave the iOS
            // detail hero or cross-platform wait stage spinning indefinitely.
            detailHeroFailedSubjectIDs.insert(subjectID)
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
        }
    }

    private func persistedHeroArtwork(for subject: Subject) -> DetailHeroArtwork? {
        let identity: DetailHeroSeasonIdentity = subject.detailHeroSeason.map { .season($0) } ?? .show
        let portrait: DetailHeroImage? = subject.detailPortraitURL.map { url in
            DetailHeroImage(
                previewURL: url,
                fullURL: url,
                kind: .seasonPoster,
                width: 1_000,
                height: 1_500,
                voteCount: 0,
                voteAverage: 0,
                isTextless: true
            )
        }
        let wide: DetailHeroImage? = trustedPersistedWideURL(for: subject).map { url in
            DetailHeroImage(
                previewURL: url,
                fullURL: url,
                kind: .backdrop,
                width: 1_920,
                height: 1_080,
                voteCount: 0,
                voteAverage: 0,
                isTextless: true
            )
        }
        guard portrait != nil || wide != nil else { return nil }
        return DetailHeroArtwork(portrait: portrait, wide: wide, identity: identity)
    }

    private func trustedPersistedWideURL(for subject: Subject) -> URL? {
        guard subject.detailHeroVersion == DetailHeroArtwork.currentVersion,
              let url = subject.detailWideURL else { return nil }
        if subject.detailWideSource == "tmdb" { return url }
        // Older writes labelled canonical TMDB wide artwork as "backdrop".
        // Map fallback was always stored as a w1280 rendition, while TMDB's
        // canonical full backdrop is "original"; only trust the latter.
        if subject.detailWideSource == "backdrop",
           url.host == "image.tmdb.org",
           url.path.contains("/original/") {
            return url
        }
        return nil
    }

    private func bangumiPortrait(for subject: Subject) -> DetailHeroImage? {
        guard let full = subject.preferredHeroPosterURL else { return nil }
        return .bangumi(preview: subject.preferredCardPosterURL ?? full, full: full)
    }

    private func persist(_ hero: DetailHeroArtwork, for subjectID: String) {
        guard var updated = catalogSubjects[subjectID] else { return }
        if let portrait = hero.portrait, portrait.kind != .bangumiPoster {
            detailPortraits[subjectID] = portrait.fullURL
            updated.detailPortraitURL = portrait.fullURL
        } else {
            detailPortraits[subjectID] = nil
            updated.detailPortraitURL = nil
        }
        updated.detailWideURL = hero.wide?.fullURL
        updated.detailWideSource = hero.wide != nil ? "tmdb" : (hero.portrait != nil ? "poster" : nil)
        updated.detailHeroSeason = hero.season
        updated.detailHeroVersion = DetailHeroArtwork.currentVersion
        catalogSubjects[subjectID] = updated
        schedulePersistCatalog()
    }

    private func prefetch(_ hero: DetailHeroArtwork, includeFull: Bool) {
        let cache = environment.artworkCache
        let previews = [hero.wide?.previewURL, hero.portrait?.previewURL].compactMap { $0 }
        let fulls = includeFull
            ? [hero.wide?.fullURL, hero.portrait?.fullURL].compactMap { $0 }
            : []
        guard !previews.isEmpty || !fulls.isEmpty else { return }
        Task(priority: .utility) {
            for url in previews {
                if Task.isCancelled { return }
                await cache.prefetchToDisk(url)
            }
            for url in fulls where !previews.contains(url) {
                if Task.isCancelled { return }
                await cache.prefetchToDisk(url)
            }
        }
    }
}
