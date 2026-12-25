import Foundation
import DokiCore

/// Coalesced loading phase for the lower half of the Subject Detail screen
/// (`stills`, `studios`, `characters`, `staff`, `infoAndScore`, `comments`,
/// `series`, `recommendations`, and the Bangumi footer link).
///
/// Mirrors the two-stage reveal pattern: primary hero + episodes appear
/// immediately, while the lower block waits inside a short coalescing window
/// so sections land together instead of popping in below a fake bottom.
public enum SubjectDetailLowerSectionsState: Equatable, Sendable {
    case loadingInitial
    case ready(isLoadingMore: Bool)

    public var showsLowerSections: Bool {
        if case .ready = self { return true }
        return false
    }

    public var isLoadingInitial: Bool {
        if case .loadingInitial = self { return true }
        return false
    }

    public var isLoadingMore: Bool {
        if case .ready(let more) = self { return more }
        return false
    }
}

public extension AppModel {
    func isAnyDetailLowerSectionLoading(_ subjectID: String) -> Bool {
        loadingCreditSubjectIDs.contains(subjectID)
            || loadingComments.contains(subjectID)
            || loadingStillSubjectIDs.contains(subjectID)
            || loadingRelated.contains("series:\(subjectID)")
            || loadingRelated.contains("recommendations:\(subjectID)")
    }

    func detailLowerSectionsState(for subjectID: String) -> SubjectDetailLowerSectionsState {
        if usesFixtures { return .ready(isLoadingMore: false) }
        guard let subject = subject(id: subjectID), subject.isRealCatalog else {
            return .ready(isLoadingMore: false)
        }
        let anyLoading = isAnyDetailLowerSectionLoading(subjectID)
        if detailLowerSettledIdentities[subjectID] == catalogReadIdentity {
            return .ready(isLoadingMore: anyLoading)
        }
        if detailLowerPreparingSubjectIDs.contains(subjectID) || anyLoading {
            return .loadingInitial
        }
        if episodesState(for: subjectID).isDegraded || detailErrors[subjectID] != nil {
            return .ready(isLoadingMore: false)
        }
        let hasSeededLowerData = characterCredits[subjectID] != nil
            || staffCredits[subjectID] != nil
            || subjectComments[subjectID] != nil
            || relatedSources[subjectID] == catalogReadIdentity
            || subjectStills[subjectID] != nil
        if hasSeededLowerData {
            return .ready(isLoadingMore: false)
        }
        return .loadingInitial
    }

    /// Unified three-platform entry point for Subject Detail pages:
    /// 1. Hydrates cached SQLite episodes & disk stills at t = 0ms.
    /// 2. Runs hero portrait / artwork + Bangumi metadata & episodes without
    ///    blocking secondary shelves behind TMDB episode-still downloads or sleeps.
    /// 3. Launches credits, comments, stills, series, and recommendations in parallel
    ///    (at t = 0ms if episodes are already cached, or immediately once metadata +
    ///    episodes finish) and opens `detailLowerSettledIdentities` once all five
    ///    settle or `detailLowerAggregationWindow` elapses.
    func loadDetailPage(
        _ id: String,
        includeCalendar: Bool = false,
        force: Bool = false
    ) async {
        if usesFixtures {
            seedDetailShelves(id)
            await loadComments(id)
            await loadSubjectStills(id)
            detailLowerSettledIdentities[id] = catalogReadIdentity
            return
        }
        guard let initialSubject = subject(id: id), initialSubject.isRealCatalog else { return }

        let readIdentity = catalogReadIdentity
        _ = hydrateEpisodesFromDBIfNeeded(id)
        restoreEpisodeStills(id)
        if episodeStills[id] != nil {
            prefetchDetailEpisodeStills(id, decode: true)
        }

        let alreadySettled = !force && detailLowerSettledIdentities[id] == readIdentity
        if !alreadySettled {
            detailLowerPreparingSubjectIDs.insert(id)
        }
        defer {
            detailLowerPreparingSubjectIDs.remove(id)
        }

        let hasCachedEpisodes = catalogEpisodes[id]?.isEmpty == false

        // Start hero imagery + TMDB episode metadata prewarm in parallel immediately.
        async let heroTask: Void = prepareWideArtwork(id)
        async let discoveryArtworkTask: Void = prepareDiscoveryArtwork(id)
        async let artworkTask: Void = loadArtwork(id)
        async let tmdbPrewarmTask: Void = prewarmEpisodeStillsMetadata(id)

        var resolvedPhase: DetailMetadataPhaseResult?
        if hasCachedEpisodes && !force {
            // Episodes already paint frame 0 from SQLite/RAM: run metadata revalidation
            // AND all lower sections concurrently at t = 0ms.
            async let phaseTask: DetailMetadataPhaseResult? = loadDetailMetadataAndEpisodes(id, force: false)
            async let secondaryOutcome: Bool = runCoalescedLowerSections(
                id,
                readIdentity: readIdentity,
                alreadySettled: alreadySettled,
                includeCalendar: includeCalendar
            )
            async let accountTask: Void = loadAccountEpisodeStates(initialSubject, force: false)
            async let episodeStillsTask: Void = loadEpisodeStills(id)
            let (phase, settledAll, _, _) = await (phaseTask, secondaryOutcome, accountTask, episodeStillsTask)
            resolvedPhase = phase
            if settledAll && !Task.isCancelled && readIdentity == catalogReadIdentity {
                detailLowerSettledIdentities[id] = readIdentity
            }
        } else {
            // No cached episodes yet: let Bangumi subject + episodes win the initial
            // connection slots (~200-400ms), then immediately fan out all lower
            // sections in parallel with TMDB episode stills (never blocked behind stills).
            resolvedPhase = await loadDetailMetadataAndEpisodes(id, force: force)
            guard !Task.isCancelled, readIdentity == catalogReadIdentity else {
                _ = await (heroTask, discoveryArtworkTask, artworkTask, tmdbPrewarmTask)
                return
            }
            let targetSubject = resolvedPhase?.subject ?? subject(id: id) ?? initialSubject
            let skipEpisodeStills = resolvedPhase?.skipEpisodeStills ?? false
            async let secondaryOutcome: Bool = runCoalescedLowerSections(
                id,
                readIdentity: readIdentity,
                alreadySettled: alreadySettled,
                includeCalendar: includeCalendar
            )
            async let accountTask: Void = loadAccountEpisodeStates(targetSubject, force: force)
            async let episodeStillsTask: Void = skipEpisodeStills ? () : loadEpisodeStills(id)
            let (settledAll, _, _) = await (secondaryOutcome, accountTask, episodeStillsTask)
            if settledAll && !Task.isCancelled && readIdentity == catalogReadIdentity {
                detailLowerSettledIdentities[id] = readIdentity
            }
        }

        _ = await (heroTask, discoveryArtworkTask, artworkTask, tmdbPrewarmTask)
        guard !Task.isCancelled, readIdentity == catalogReadIdentity else { return }

        // Background cover decode after leading stills finish so secondary covers
        // do not starve initial episode painting.
        let latestReadIdentity = catalogReadIdentity
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self, self.catalogReadIdentity == latestReadIdentity else { return }
            self.prefetchDetailSecondaryCovers(id)
        }
    }

    private func runCoalescedLowerSections(
        _ id: String,
        readIdentity: String,
        alreadySettled: Bool,
        includeCalendar: Bool
    ) async -> Bool {
        let gateTask: Task<Void, Never>? = alreadySettled ? nil : Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: self.detailLowerAggregationWindow)
            } catch {
                return
            }
            guard !Task.isCancelled, self.catalogReadIdentity == readIdentity else { return }
            self.detailLowerSettledIdentities[id] = readIdentity
            self.detailLowerPreparingSubjectIDs.remove(id)
        }
        defer { gateTask?.cancel() }

        let needsCalendar = includeCalendar && calendarAirings.isEmpty
        async let creditsTask: Void = loadCredits(id)
        async let commentsTask: Void = loadComments(id)
        async let stillsTask: Void = loadSubjectStills(id)
        async let seriesTask: Void = loadSeries(id)
        async let recsTask: Void = loadRecommendations(id)
        async let calendarTask: Void = needsCalendar ? loadCalendarTimes(force: false) : ()
        _ = await (creditsTask, commentsTask, stillsTask, seriesTask, recsTask, calendarTask)

        gateTask?.cancel()
        if !Task.isCancelled && catalogReadIdentity == readIdentity {
            detailLowerSettledIdentities[id] = readIdentity
            detailLowerPreparingSubjectIDs.remove(id)
            return true
        }
        return false
    }
}
