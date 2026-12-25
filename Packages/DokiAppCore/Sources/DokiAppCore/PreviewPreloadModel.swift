import Foundation
import DokiCore

@MainActor
public extension AppModel {
    func preparePosterPreview(_ id: String) async {
        // Prefer the shared catalog warm path when the wall can supply neighbours.
        if selectedTab == .catalog {
            await preheatCatalogTitleArtwork(centerID: id, wall: catalogBrowser.subjects)
        }
        // If backdrop/logo URLs are already known, start warming them right away instead
        // of blocking behind subject metadata and chapter preheating.
        let initialSubject = subject(id: id)
        let artworkCache = environment.artworkCache
        if let backdrop = initialSubject?.backdropURL {
            Task(priority: .userInitiated) { try? await artworkCache.prefetch(backdrop) }
        }
        if let logo = initialSubject?.titleLogoURL {
            Task(priority: .userInitiated) { try? await artworkCache.prefetchTitleLogo(logo) }
        }
        async let metadata: Void = refreshSubjectMetadata(id)
        async let artwork: Void = warmPreviewArtwork(
            id,
            initialBackdrop: initialSubject?.backdropURL,
            initialLogo: initialSubject?.titleLogoURL
        )
        // Warm chapters during preview so detail opens with the play control ready.
        async let chapters: Void = preheatDetailChapters(id)
        _ = await (metadata, artwork, chapters)
        // Catalogue path: start still URLs while the user is still on preview so
        // the episode row is not empty photo placeholders after opening detail.
        Task { await loadEpisodeStills(id) }
    }

    private func warmPreviewArtwork(_ id: String, initialBackdrop: URL?, initialLogo: URL?) async {
        await loadArtwork(id)
        guard !Task.isCancelled, let updated = subject(id: id) else { return }
        if let backdrop = updated.backdropURL, backdrop != initialBackdrop {
            try? await environment.artworkCache.prefetch(backdrop)
        }
        if let logo = updated.titleLogoURL, logo != initialLogo {
            try? await environment.artworkCache.prefetchTitleLogo(logo)
        }
    }

    func preheatDetailChapters(_ id: String) async {
        guard let subject = subject(id: id), subject.isRealCatalog else { return }
        _ = try? await resolveCatalogEpisodes(subjectID: id, bangumiID: subject.bgmSubjectId)
    }

    /// Home and "我的" continue shelves show this episode's 16:9 still even when
    /// the user has not opened the subject detail in this install. Disk-restored
    /// stills paint first; only missing episodes trigger a bounded TMDB pass.
    func prepareContinueWatchingStills(limit: Int = 8) {
        let items = Array(continueWatching.prefix(max(1, limit)))
        guard !items.isEmpty else { return }
        for item in items {
            restoreEpisodeStills(item.subject.id)
        }
        for item in items where item.subject.isRealCatalog {
            let subjectID = item.subject.id
            guard episodeStillURL(subjectID: subjectID, episodeID: item.episode.bgmEpisodeId) == nil,
                  continueStillTasks[subjectID] == nil else { continue }
            continueStillTasks[subjectID] = Task { [weak self] in
                await self?.loadEpisodeStills(subjectID)
                self?.continueStillTasks[subjectID] = nil
            }
        }
    }

    /// Restores cached TMDB episode stills for merged playback history shows
    /// (including completed/watched shows not present in `continueWatching`)
    /// and schedules background fetches for any show missing stills.
    func preparePlaybackHistoryStills(limit: Int = 24) {
        let groups = Array(playbackHistoryGroups.prefix(max(1, limit)))
        guard !groups.isEmpty else { return }
        for group in groups {
            restoreEpisodeStills(group.subjectID)
        }
        for group in groups {
            let subjectID = group.subjectID
            guard subject(id: subjectID)?.isRealCatalog == true else { continue }
            let missingAnyStill = group.episodes.contains { item in
                guard resolvedHistoryBGMEpisodeID(for: item) != nil else { return false }
                return historyEpisodeStillURL(for: item) == nil
            }
            guard missingAnyStill, continueStillTasks[subjectID] == nil else { continue }
            continueStillTasks[subjectID] = Task { [weak self] in
                await self?.loadEpisodeStills(subjectID)
                self?.continueStillTasks[subjectID] = nil
            }
        }
    }
}
