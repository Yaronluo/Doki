import Foundation
import DokiCore

/// Explicit, observable episode-list state for detail views across iOS, macOS, and tvOS.
/// Eliminates frame-0 "暂无分集信息" flicker and cleanly separates loading, cached ready,
/// emergency source-direct fallback, and definitively empty subjects.
public enum SubjectEpisodesState: Equatable, Sendable {
    /// Initial load in flight (or frame 0 before `.task` starts) with no local episodes yet.
    case loadingInitial
    /// Real episodes available (from RAM or `DokiCatalogDB`); background refresh may run.
    case ready(episodes: [Episode], isRefreshing: Bool, staleNotice: String?)
    /// Local cache empty & Bangumi unreachable: emergency source-direct playback mode.
    /// `provisional` is populated when `totalEpisodes` or `calendarAirings` gives a count;
    /// empty when unknown (UI opens 9-source live episode picker directly).
    case degradedSourceDirect(provisional: [Episode], reason: String)
    /// Bangumi definitively returned HTTP 200 with 0 episodes (e.g. unannounced future project).
    case emptyConfirmed

    public var episodes: [Episode] {
        switch self {
        case .ready(let episodes, _, _): episodes
        case .degradedSourceDirect(let provisional, _): provisional
        case .loadingInitial, .emptyConfirmed: []
        }
    }

    public var isLoadingInitial: Bool {
        if case .loadingInitial = self { return true }
        return false
    }

    public var isDegraded: Bool {
        if case .degradedSourceDirect = self { return true }
        return false
    }
}

/// Unified external quick-play intent for Discover Hero banners (macOS / tvOS),
/// hover play buttons (macOS), and right-click / long-press menus (macOS / iPhone).
public enum ExternalPlayIntent: Equatable, Sendable {
    /// Concrete episode known from cached chapter list or local playback history.
    case episode(Episode, resumeSeconds: Double?)
    /// Chapters not fetched yet, but the subject has aired (not upcoming): allow immediate play
    /// while concurrently resolving real Bangumi chapters in the background.
    case optimisticFirstEpisode
    /// Subject is scheduled for future release or otherwise not playable externally.
    case unavailable

    public var isPlayable: Bool {
        switch self {
        case .episode, .optimisticFirstEpisode: true
        case .unavailable: false
        }
    }

    public var buttonTitle: String {
        switch self {
        case .episode(let ep, let resume):
            if let resume, resume > 3 {
                return "继续第 \(ep.sort.formatted()) 话"
            }
            return "播放第 \(ep.sort.formatted()) 话"
        case .optimisticFirstEpisode:
            return "播放第 1 话"
        case .unavailable:
            return "暂未开播"
        }
    }

    public var helpText: String {
        switch self {
        case .episode(let ep, let resume):
            if let resume, resume > 3 {
                return "继续播放第 \(ep.sort.formatted()) 话"
            }
            return "播放第 \(ep.sort.formatted()) 话"
        case .optimisticFirstEpisode:
            return "立即播放第 1 话"
        case .unavailable:
            return "尚未开播"
        }
    }
}

@MainActor
public extension AppModel {
    /// Adaptive freshness TTL: finished archive shows older than 180 days with complete
    /// chapter counts refresh once every 7 days; airing/recent shows refresh every 30 minutes.
    func episodeCacheTTL(for subject: Subject?, loadedCount: Int) -> TimeInterval {
        guard let subject,
              subject.totalEpisodes > 0,
              loadedCount >= subject.totalEpisodes,
              let airDate = subject.airDate,
              let parsed = Self.parseAirDateDay(airDate),
              Date.now.timeIntervalSince(parsed) > 180 * 86400 else {
            return 30 * 60
        }
        return 7 * 86400
    }

    private static func parseAirDateDay(_ raw: String) -> Date? {
        guard raw.count >= 10 else { return nil }
        let prefix = String(raw.prefix(10))
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: prefix)
    }

    /// Synchronously hydrates a subject's episode list from `DokiCatalogDB` into memory
    /// if it is not yet loaded in RAM. Returns the DB record when present.
    @discardableResult
    func hydrateEpisodesFromDBIfNeeded(_ subjectID: String) -> DokiCatalogDB.EpisodeListRecord? {
        guard !usesFixtures, Subject.isCatalogSubjectID(subjectID) else { return nil }
        let record = catalogDB.episodeRecord(for: subjectID)
        guard let record else { return nil }
        let key = "\(catalogReadIdentity)|\(subjectID)"
        if !record.episodes.isEmpty {
            if catalogEpisodes[subjectID]?.isEmpty != false {
                catalogEpisodes[subjectID] = record.episodes
            }
            if episodeListRefreshedAt[key] == nil {
                episodeListRefreshedAt[key] = record.fetchedAt
            }
            episodeLoadFailures[subjectID] = nil
            provisionalEpisodesBySubject[subjectID] = nil
            provisionalEpisodeStills[subjectID] = nil
            confirmedEmptyEpisodeSubjects[subjectID] = nil
        } else if record.isEmptyConfirmed, catalogEpisodes[subjectID]?.isEmpty != false {
            confirmedEmptyEpisodeSubjects[subjectID] = record.fetchedAt
        }
        return record
    }

    /// Pure, read-only state derivation for detail views (safe to call inside SwiftUI `body`).
    func episodesState(for subjectID: String) -> SubjectEpisodesState {
        guard let subject = subject(id: subjectID) else {
            return loadingEpisodeSubjectIDs.contains(subjectID) || isResourceRefreshing(.detail, detailID: subjectID)
                ? .loadingInitial
                : .emptyConfirmed
        }
        if !subject.isRealCatalog {
            let local = library.episodes(for: subject).sorted { $0.sort < $1.sort }
            return local.isEmpty ? .emptyConfirmed : .ready(episodes: local, isRefreshing: false, staleNotice: nil)
        }

        let refreshing = loadingEpisodeSubjectIDs.contains(subjectID) || isResourceRefreshing(.detail, detailID: subjectID)

        if let cached = catalogEpisodes[subjectID], !cached.isEmpty {
            let sorted = cached.sorted { $0.sort < $1.sort }
            let notice = episodeLoadFailures[subjectID] != nil ? "使用本地缓存 · 网络恢复后自动更新" : nil
            return .ready(episodes: sorted, isRefreshing: refreshing, staleNotice: notice)
        }

        // Synchronous read-only peek into local SQLite so frame 0 paints cached chapters immediately
        // even for subjects outside the startup preload window (e.g. opened from Search or Catalog).
        if let record = catalogDB.episodeRecord(for: subjectID) {
            if !record.episodes.isEmpty {
                let sorted = record.episodes.sorted { $0.sort < $1.sort }
                let notice = episodeLoadFailures[subjectID] != nil ? "使用本地缓存 · 网络恢复后自动更新" : nil
                return .ready(episodes: sorted, isRefreshing: refreshing, staleNotice: notice)
            }
            if record.isEmptyConfirmed, Date.now.timeIntervalSince(record.fetchedAt) < 15 * 60, !refreshing {
                return .emptyConfirmed
            }
        }

        if let reason = episodeLoadFailures[subjectID] {
            let provisional = provisionalEpisodesBySubject[subjectID] ?? synthesizedProvisionalEpisodes(for: subject)
            return .degradedSourceDirect(provisional: provisional, reason: reason)
        }

        if refreshing {
            return .loadingInitial
        }

        if let confirmedAt = confirmedEmptyEpisodeSubjects[subjectID],
           Date.now.timeIntervalSince(confirmedAt) < 15 * 60 {
            return .emptyConfirmed
        }

        // Frame 0 before `.task` launches `loadDetail`: report `.loadingInitial` so the UI
        // shows skeletons instead of flashing "暂无分集信息".
        return .loadingInitial
    }

    /// Synthesizes playable provisional episodes when Bangumi is completely unreachable
    /// and no local cache exists for this subject.
    func synthesizedProvisionalEpisodes(for subject: Subject, now: Date = .now) -> [Episode] {
        let count: Int
        if subject.totalEpisodes > 0 {
            count = min(subject.totalEpisodes, 200)
        } else if let airing = calendarAirings[subject.bgmSubjectId],
                  airing.anchor <= now {
            let weeks = max(0, Int(now.timeIntervalSince(airing.anchor) / (7 * 86400)))
            count = min(24, weeks + 1)
        } else if let latest = latestPosition(for: subject.id),
                  let num = latest.episodeNumber, num > 0 {
            count = min(200, num)
        } else {
            return []
        }
        return (1...count).map { Episode.provisional(subjectID: subject.id, number: $0) }
    }

    /// Publishes TMDB fallback overview / tagline / backdrop immediately and
    /// persists the subject enrichment, without waiting for or touching episodes.
    @discardableResult
    func publishTMDBDetailFallbackMetadata(_ fallback: TMDBFallbackDetail, subjectID id: String) -> SubjectTMDBEnrichment? {
        guard !usesFixtures else { return nil }
        if let show = fallback.showOverview?.trimmingCharacters(in: .whitespacesAndNewlines), !show.isEmpty,
           tmdbShowOverviewBySubject[id] != show {
            tmdbShowOverviewBySubject[id] = show
        }
        if let season = fallback.subjectOverview?.trimmingCharacters(in: .whitespacesAndNewlines), !season.isEmpty,
           tmdbSeasonOverviewBySubject[id] != season {
            tmdbSeasonOverviewBySubject[id] = season
        }
        if let tagline = fallback.tagline?.trimmingCharacters(in: .whitespacesAndNewlines), !tagline.isEmpty,
           tmdbTaglineBySubject[id] != tagline {
            tmdbTaglineBySubject[id] = tagline
        }
        if let backdrop = fallback.backdropURL,
           var existing = catalogSubjects[id],
           existing.backdropURL == nil {
            existing.backdropURL = backdrop
            catalogSubjects[id] = existing
        }
        let existing = subjectEnrichments[id]
        let enrichment = SubjectTMDBEnrichment(
            language: fallback.language,
            mapRef: fallback.mapRef,
            tmdbMediaType: existing?.tmdbMediaType,
            tmdbID: existing?.tmdbID,
            tmdbSeason: existing?.tmdbSeason,
            subjectOverview: fallback.subjectOverview,
            showOverview: fallback.showOverview,
            tagline: fallback.tagline,
            updatedAt: .now
        )
        guard enrichment.preferredOverview != nil || enrichment.tagline != nil else { return nil }
        publishSubjectEnrichment(enrichment, subjectID: id)
        catalogDB.saveSubjectEnrichment(
            enrichment,
            for: id,
            isPinned: pinnedCatalogSubjectIDs.contains(id)
        )
        if enrichment.preferredOverview != nil {
            synopsisEnrichmentSettledIDs.insert(id)
        }
        return enrichment
    }

    /// Publishes TMDB provisional episodes + stills only when no official
    /// Bangumi episodes have landed. Never overwrites real chapters.
    @discardableResult
    func publishTMDBDetailFallbackEpisodes(
        _ fallback: TMDBFallbackDetail,
        subjectID id: String,
        pendingBangumi: Bool
    ) -> Bool {
        guard !usesFixtures else { return false }
        // Never overwrite official Bangumi episodes if they arrived concurrently.
        guard catalogEpisodes[id]?.isEmpty != false,
              !fallback.episodes.isEmpty else {
            return false
        }
        let today = DiscoveryPolicy.calendar.startOfDay(for: .now)
        var provisional: [Episode] = []
        var stills: [String: URL] = [:]
        provisional.reserveCapacity(fallback.episodes.count)
        for item in fallback.episodes {
            let parsedAirDate = item.airDate.flatMap(Self.parseAirDateDay)
            let availability: Episode.Availability = {
                if let parsedAirDate,
                   DiscoveryPolicy.calendar.startOfDay(for: parsedAirDate) > today {
                    return .scheduled
                }
                return .available
            }()
            let ep = Episode.provisional(
                subjectID: id,
                number: item.number,
                sort: item.sort,
                title: item.title,
                synopsis: item.synopsis,
                durationSeconds: item.durationSeconds,
                airDate: parsedAirDate,
                availability: availability
            )
            provisional.append(ep)
            if let rawStill = item.stillURL,
               let normalized = DirectTMDBClient.normalizedEpisodeStillURL(rawStill) {
                stills[ep.id] = normalized
            }
        }
        provisionalEpisodesBySubject[id] = provisional
        if !stills.isEmpty {
            provisionalEpisodeStills[id] = stills
        }
        episodeLoadFailures[id] = pendingBangumi
            ? "Bangumi 响应较慢 · 已先显示 TMDB 分集与剧照"
            : "Bangumi 暂不可达 · 当前显示 TMDB 分集与剧照"
        return true
    }

    /// When Bangumi detail/episodes are slow or unreachable and no local SQLite chapters exist,
    /// attempts a read-only metadata + episode fallback via TMDB (`PublicArtworkMap` mapping).
    /// Returns `true` when TMDB supplied playable provisional episodes.
    func applyTMDBDetailFallbackIfNeeded(_ id: String, pendingBangumi: Bool = false) async -> Bool {
        guard !usesFixtures,
              let subject = subject(id: id),
              subject.isRealCatalog,
              !subject.isDirectSourceOnly,
              let tmdb = directTMDB else { return false }
        let address = hubURLString
        let readIdentity = catalogReadIdentity
        let language = tmdbLanguage
        let fallback: TMDBFallbackDetail?
        if let tmdbIdentity = subject.tmdbIdentity {
            fallback = try? await tmdb.fallbackDetail(
                mediaType: tmdbIdentity.mediaType,
                mediaID: tmdbIdentity.mediaID,
                knownTotalEpisodes: subject.totalEpisodes,
                language: language
            )
        } else if subject.bgmSubjectId > 0 {
            fallback = try? await tmdb.fallbackDetail(
                subjectID: subject.bgmSubjectId,
                knownTotalEpisodes: subject.totalEpisodes,
                language: language
            )
        } else {
            fallback = nil
        }
        guard let fallback else {
            return false
        }
        guard !Task.isCancelled,
              address == hubURLString,
              readIdentity == catalogReadIdentity else { return false }
        publishTMDBDetailFallbackMetadata(fallback, subjectID: id)
        return publishTMDBDetailFallbackEpisodes(fallback, subjectID: id, pendingBangumi: pendingBangumi)
    }

    /// Opens the 9-source live picker immediately when Bangumi metadata is unavailable
    /// (even when total episode count is unknown).
    func openEmergencySourceSearch(for subject: Subject, episodeNumber: Int? = nil) {
        let number = episodeNumber ?? latestPosition(for: subject.id)?.episodeNumber ?? 1
        let ep = Episode.provisional(subjectID: subject.id, number: max(1, number))
        sourceSelection = DirectSourceSelection(
            subject: subject,
            episode: ep,
            startAt: nil,
            autoStart: false
        )
    }

    /// Reconciles any local progress, manual watch overrides, or source bindings recorded
    /// against `provisional-*` episodes once Bangumi recovers and returns official episodes.
    func reconcileProvisionalProgress(for subjectID: String, officialEpisodes: [Episode]) {
        guard !officialEpisodes.isEmpty else { return }
        let provisionalPositions = progress.positions.values.filter {
            $0.subjectID == subjectID && $0.episodeID.hasPrefix("provisional-")
        }
        var progressChanged = false
        for pos in provisionalPositions {
            let targetSort = pos.episodeSort ?? Double(pos.episodeNumber ?? 1)
            guard let official = officialEpisodes.first(where: { abs($0.sort - targetSort) < 0.01 }) else {
                continue
            }
            let existingOfficial = progress.position(for: official.id)
            if existingOfficial == nil || pos.updatedAt > existingOfficial!.updatedAt {
                progress.record(
                    subjectID: subjectID,
                    episodeID: official.id,
                    positionSeconds: pos.positionSeconds,
                    durationSeconds: pos.durationSeconds > 0 ? pos.durationSeconds : official.durationSeconds,
                    sourceID: pos.sourceID,
                    at: pos.updatedAt,
                    subjectTitle: pos.subjectTitle,
                    episodeTitle: official.title,
                    episodeNumber: official.number,
                    episodeSort: official.sort,
                    posterURL: pos.posterURL,
                    bgmSubjectID: pos.bgmSubjectID,
                    bgmEpisodeID: official.bgmEpisodeId
                )
            }
            progress.clear(episodeID: pos.episodeID)
            progressChanged = true

            if let override = manualWatchOverrides.removeValue(forKey: pos.episodeID) {
                if manualWatchOverrides[official.id] == nil {
                    manualWatchOverrides[official.id] = override
                }
                enqueueWatch(official, watched: override)
            } else if pos.isWatched && manualWatchOverrides[official.id] == nil {
                enqueueWatch(official, watched: true)
            }

            if let binding = sourceBindings.removeValue(forKey: pos.episodeID) {
                if sourceBindings[official.id] == nil {
                    sourceBindings[official.id] = DirectSourceBinding(
                        ruleID: binding.ruleID,
                        subject: binding.subject,
                        episode: binding.episode,
                        bgmEpisodeID: official.bgmEpisodeId,
                        revision: binding.revision,
                        provenance: binding.provenance
                    )
                }
            }
        }

        // Also reconcile any manual overrides recorded on provisional IDs without playback positions.
        let orphanOverrideKeys = manualWatchOverrides.keys.filter { $0.hasPrefix("provisional-\(subjectID)-sort-") }
        for key in orphanOverrideKeys {
            let suffix = String(key.dropFirst("provisional-\(subjectID)-sort-".count))
            guard let targetSort = Double(suffix),
                  let official = officialEpisodes.first(where: { abs($0.sort - targetSort) < 0.01 }),
                  let value = manualWatchOverrides.removeValue(forKey: key) else { continue }
            if manualWatchOverrides[official.id] == nil {
                manualWatchOverrides[official.id] = value
                enqueueWatch(official, watched: value)
            }
        }

        if progressChanged {
            scheduleProgressSync(reason: .activation)
        }
    }

    // MARK: - External Quick Play & Smart Prewarm

    /// Computes whether a subject shown outside the detail page (Hero banner, hover card,
    /// context menu) should offer an immediate Play action.
    func externalPlayIntent(for subject: Subject, now: Date = .now) -> ExternalPlayIntent {
        if let known = nextEpisode(for: subject) {
            let resume = savedResumeSeconds(for: known)
            return .episode(known, resumeSeconds: resume > 3 ? resume : nil)
        }

        // Check local SQLite synchronously for cached chapters outside RAM.
        if subject.isRealCatalog,
           let record = catalogDB.episodeRecord(for: subject.id),
           !record.episodes.isEmpty {
            let candidates = record.episodes.sorted { $0.sort < $1.sort }
            if let manual = candidates.first(where: { manualWatchOverrides[$0.id] == false }) {
                let resume = savedResumeSeconds(for: manual)
                return .episode(manual, resumeSeconds: resume > 3 ? resume : nil)
            }
            if let latest = latestPosition(for: subject.id),
               let current = candidates.first(where: { $0.id == latest.episodeID }) {
                if !isWatched(current) && !latest.isNearEnd {
                    let resume = savedResumeSeconds(for: current)
                    return .episode(current, resumeSeconds: resume > 3 ? resume : nil)
                }
                if let next = candidates.first(where: { $0.sort > current.sort && !isWatched($0) }) {
                    return .episode(next, resumeSeconds: nil)
                }
            }
            if let first = candidates.first(where: { !isWatched($0) }) {
                let resume = savedResumeSeconds(for: first)
                return .episode(first, resumeSeconds: resume > 3 ? resume : nil)
            }
        }

        // Check local playback history even before Bangumi episodes have been fetched.
        if let latest = latestPosition(for: subject.id) {
            let number = latest.episodeNumber ?? 1
            let sort = latest.episodeSort ?? Double(number)
            let bgmEpID = latest.bgmEpisodeID ?? (latest.episodeID.hasPrefix("bgm-ep-") ? Int(latest.episodeID.dropFirst(7)) ?? 0 : 0)
            let isFinished = latest.isNearEnd || manualWatchOverrides[latest.episodeID] == true || remoteEpisodeStates[latest.episodeID] == true
            if !isFinished {
                let ep = Episode(
                    id: latest.episodeID,
                    bgmEpisodeId: bgmEpID,
                    subjectID: subject.id,
                    number: number,
                    sort: sort,
                    title: latest.episodeTitle ?? "第 \(number) 话",
                    synopsis: "",
                    durationSeconds: latest.durationSeconds > 0 ? latest.durationSeconds : 1440,
                    airDate: nil,
                    availability: .available,
                    isProvisional: latest.episodeID.hasPrefix("provisional-") || bgmEpID == 0
                )
                let resume = PlaybackProgressPolicy.resumePosition(position: latest.positionSeconds, duration: latest.durationSeconds)
                return .episode(ep, resumeSeconds: resume > 3 ? resume : nil)
            }
        }

        guard subject.isRealCatalog else { return .unavailable }
        if isSubjectUpcoming(subject, at: now) { return .unavailable }
        return .optimisticFirstEpisode
    }

    private func isSubjectUpcoming(_ subject: Subject, at now: Date) -> Bool {
        if let begin = calendarAirings[subject.bgmSubjectId]?.begin ?? calendarBgmlistBeginDates[subject.bgmSubjectId] {
            return begin > now
        }
        if let effectivePremiere = calendarEffectivePremiereDate(for: subject) {
            return broadcastCalendar.startOfDay(for: effectivePremiere) > broadcastCalendar.startOfDay(for: now)
        }
        if subject.updateState == .scheduled {
            if let airDate = subject.airDate, let parsed = Self.parseAirDateDay(airDate) {
                return DiscoveryPolicy.calendar.startOfDay(for: parsed) > DiscoveryPolicy.calendar.startOfDay(for: now)
            }
            return true
        }
        if let airDate = subject.airDate, let parsed = Self.parseAirDateDay(airDate),
           DiscoveryPolicy.calendar.startOfDay(for: parsed) > DiscoveryPolicy.calendar.startOfDay(for: now) {
            return true
        }
        return false
    }

    /// Immediate external play entrypoint for Hero banners, hover buttons, and context menus.
    /// When real chapters are not yet in memory, resolves Bangumi chapters up to 2s and
    /// seamlessly falls back to a provisional Episode 1 if Bangumi is slow or unreachable.
    func playSubjectExternally(_ subject: Subject) {
        if subject.isRealCatalog {
            _ = hydrateEpisodesFromDBIfNeeded(subject.id)
        }
        switch externalPlayIntent(for: subject) {
        case .episode(let ep, let resume):
            presentPlayer(for: subject, episode: ep, startAt: resume)
        case .optimisticFirstEpisode:
            optimisticPlayTask?.cancel()
            // Open DirectSourceSelection immediately with provisional Ep 1 so there is zero dead click,
            // while concurrently resolving real Bangumi chapters (2s cap) and upgrading seamlessly.
            let provisionalFirst = Episode.provisional(subjectID: subject.id, number: 1)
            let selection = DirectSourceSelection(subject: subject, episode: provisionalFirst, startAt: nil)
            sourceSelection = selection
            optimisticPlayTask = Task { @MainActor [weak self] in
                guard let self, subject.isBangumiBacked else { return }
                let fetchTask = Task { @MainActor [weak self] () -> Bool in
                    guard let self else { return false }
                    _ = try? await self.resolveCatalogEpisodes(subjectID: subject.id, bangumiID: subject.bgmSubjectId)
                    return self.catalogEpisodes[subject.id]?.isEmpty == false
                }
                let timeoutTask = Task {
                    try? await Task.sleep(for: .seconds(2))
                    fetchTask.cancel()
                }
                let resolved = await fetchTask.value
                timeoutTask.cancel()
                guard !Task.isCancelled, resolved,
                      let realTarget = self.nextEpisode(for: subject) else { return }
                // If the user is still on the same optimistic selection and playback hasn't started yet,
                // upgrade to the real Bangumi episode transparently.
                if let current = self.sourceSelection,
                   current.id == selection.id,
                   self.playerRoute == nil {
                    self.sourceSelection = DirectSourceSelection(
                        id: current.id,
                        subject: subject,
                        episode: realTarget,
                        startAt: self.savedResumeSeconds(for: realTarget) > 3 ? self.savedResumeSeconds(for: realTarget) : nil,
                        autoStart: current.autoStart
                    )
                }
            }
        case .unavailable:
            showToast("该作品尚未开播，暂不可播放")
        }
    }

    /// Preheats chapters for the currently visible Hero subject immediately and warms
    /// up to 3 neighbor Hero subjects at `.utility` priority after 400ms (0 network if cached).
    func preheatHeroChapters(activeID: String?, lineup: [Subject]) {
        guard !usesFixtures, !lineup.isEmpty else { return }
        heroPrewarmTask?.cancel()
        let orderedIDs: [String] = {
            guard let activeID, let idx = lineup.firstIndex(where: { $0.id == activeID }) else {
                return Array(lineup.prefix(4).map(\.id))
            }
            var ids = [lineup[idx].id]
            let count = lineup.count
            if count > 1 { ids.append(lineup[(idx + 1) % count].id) }
            if count > 2 { ids.append(lineup[(idx + count - 1) % count].id) }
            if count > 3 { ids.append(lineup[(idx + 2) % count].id) }
            var seen = Set<String>()
            return ids.filter { seen.insert($0).inserted }
        }()
        heroPrewarmTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if let lead = orderedIDs.first {
                await self.preheatSingleSubjectChapters(lead)
            }
            guard orderedIDs.count > 1 else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            for neighbor in orderedIDs.dropFirst() {
                guard !Task.isCancelled else { return }
                await self.preheatSingleSubjectChapters(neighbor)
            }
        }
    }

    /// Preheats chapters on macOS card hover after a 180ms settle delay.
    /// Also warms the detail hero/logo immediately so the first push paints
    /// with a decoded banner instead of starting a 1600px fetch after the
    /// navigation transition.
    func preheatHoverChapters(subjectID: String) {
        guard !usesFixtures, Subject.isCatalogSubjectID(subjectID) else { return }

        if hoverArtworkTasks[subjectID] == nil {
            hoverArtworkTasks[subjectID] = Task(priority: .utility) { @MainActor [weak self] in
                defer { self?.hoverArtworkTasks[subjectID] = nil }
                guard let self, !Task.isCancelled, let subject = self.subject(id: subjectID) else { return }
                let initialHero = subject.backdropURL ?? subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL
                if let initialHero {
                    try? await self.environment.artworkCache.prefetch(initialHero, pixelLimit: 1600)
                }
                if let logo = subject.titleLogoURL {
                    try? await self.environment.artworkCache.prefetchTitleLogo(logo)
                }
                guard !Task.isCancelled, subject.backdropURL == nil else { return }
                await self.loadArtwork(subjectID, preheatLogo: false)
                guard !Task.isCancelled, let refreshed = self.subject(id: subjectID) else { return }
                if let hero = refreshed.backdropURL ?? refreshed.preferredHeroPosterURL,
                   hero != initialHero {
                    try? await self.environment.artworkCache.prefetch(hero, pixelLimit: 1600)
                }
            }
        }

        if catalogEpisodes[subjectID]?.isEmpty == false { return }
        if hydrateEpisodesFromDBIfNeeded(subjectID)?.episodes.isEmpty == false { return }
        guard hoverPrewarmTasks[subjectID] == nil else { return }
        hoverPrewarmTasks[subjectID] = Task(priority: .utility) { @MainActor [weak self] in
            defer { self?.hoverPrewarmTasks[subjectID] = nil }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self else { return }
            await self.preheatSingleSubjectChapters(subjectID)
        }
    }

    func cancelHoverChapterPreheat(subjectID: String) {
        hoverPrewarmTasks[subjectID]?.cancel()
        hoverPrewarmTasks[subjectID] = nil
        hoverArtworkTasks[subjectID]?.cancel()
        hoverArtworkTasks[subjectID] = nil
    }

    private func preheatSingleSubjectChapters(_ subjectID: String) async {
        guard let subject = subject(id: subjectID), subject.isBangumiBacked else { return }
        _ = hydrateEpisodesFromDBIfNeeded(subjectID)
        if let cached = catalogEpisodes[subjectID], !cached.isEmpty {
            let key = "\(catalogReadIdentity)|\(subjectID)"
            let ttl = episodeCacheTTL(for: subject, loadedCount: cached.count)
            if let last = episodeListRefreshedAt[key], Date.now.timeIntervalSince(last) < ttl {
                return
            }
        }
        _ = try? await resolveCatalogEpisodes(subjectID: subjectID, bangumiID: subject.bgmSubjectId)
    }
}
