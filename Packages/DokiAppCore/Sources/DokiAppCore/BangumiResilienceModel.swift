import Foundation
import DokiCore

/// One matched anime entry discovered directly from a user-subscribed online source rule,
/// bypassing Bangumi and TMDB metadata when external catalog services are unavailable.
public struct DirectSourceSearchResult: Identifiable, Hashable, Sendable {
    public let id: String
    public let ruleID: String
    public let ruleName: String
    public let sourceSubject: OnlineSourceSubject
    public let subject: Subject

    public init(
        id: String,
        ruleID: String,
        ruleName: String,
        sourceSubject: OnlineSourceSubject,
        subject: Subject
    ) {
        self.id = id
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.sourceSubject = sourceSubject
        self.subject = subject
    }
}

@MainActor
public extension AppModel {
    // MARK: - Global Bangumi Circuit Breaker & Degraded Banner

    var isBangumiDegraded: Bool {
        bangumiCircuitState != .closed
    }

    var bangumiDegradedBannerMessage: String? {
        guard !usesFixtures, isBangumiDegraded else { return nil }
        if isProbingBangumiRecovery {
            return "正在重新检测 Bangumi 连接…"
        }
        return "Bangumi 暂不可达 · 已自动切换至本地缓存与备源模式"
    }

    /// Synchronizes the observable circuit state from `bangumiRoutePolicy`.
    func syncBangumiCircuitState() {
        let snapshot = bangumiRoutePolicy.circuitSnapshot
        if bangumiCircuitState != snapshot.state {
            bangumiCircuitState = snapshot.state
        }
        if bangumiCircuitRetryAfter != snapshot.retryAfter {
            bangumiCircuitRetryAfter = snapshot.retryAfter
        }
    }

    /// Manual user-initiated recovery probe from any degraded status banner.
    /// Resets the circuit, probes Bangumi `/calendar` once, and refreshes key feeds on success.
    @discardableResult
    func retryBangumiConnection() async -> Bool {
        guard !usesFixtures, !isProbingBangumiRecovery else { return false }
        isProbingBangumiRecovery = true
        defer { isProbingBangumiRecovery = false }
        bangumiRoutePolicy.resetCircuit()
        syncBangumiCircuitState()
        do {
            let days = try await catalogClient.calendar(force: true)
            try Task.checkCancellation()
            guard !days.isEmpty else { throw CatalogError.unavailable }
            syncBangumiCircuitState()
            noteBangumiRoute()
            showToast("Bangumi 已恢复连接，正在刷新资料")
            await refreshCatalog()
            return true
        } catch is CancellationError {
            return false
        } catch {
            syncBangumiCircuitState()
            showToast("Bangumi 仍暂不可达，继续使用备源模式")
            return false
        }
    }

    // MARK: - Independent bgmlist Calendar Fallback

    /// Builds a complete 7-day broadcast schedule directly from `bgmlist` when Bangumi
    /// `/calendar` is unreachable or circuit-broken, enriching posters/backdrops from
    /// `PublicArtworkMap` and preserving any already-cached subjects.
    @discardableResult
    func applyBgmlistCalendarFallback(schedule overrideSchedule: BgmlistSchedule? = nil) async -> Bool {
        guard !usesFixtures else { return false }
        let schedule: BgmlistSchedule?
        if let overrideSchedule {
            schedule = overrideSchedule
        } else {
            schedule = await loadBgmlistScheduleForFallback()
        }
        guard let schedule else { return false }

        let entries = schedule.onAirEntries(asOf: .now)
        guard !entries.isEmpty else { return false }

        var nextDays: [Int: [String]] = [:]
        var nextAirings = calendarAirings
        var newlyCreatedBGMIDs: [(subjectID: String, bgmID: Int)] = []

        for entry in entries {
            let id: String
            let bgmID: Int
            if let mappedBGM = entry.bgmSubjectID, mappedBGM > 0 {
                id = "bgm-\(mappedBGM)"
                bgmID = mappedBGM
                nextAirings[mappedBGM] = entry.airing
            } else {
                let digest = String(ResourceCache.digest(entry.originalTitle).prefix(12))
                id = "direct-bgmlist-\(digest)"
                bgmID = 0
            }

            if var existing = catalogSubjects[id] {
                if existing.broadcastTime.isEmpty || existing.broadcastTime == "时间未公布" {
                    let updated = Subject(
                        id: existing.id,
                        bgmSubjectId: existing.bgmSubjectId,
                        title: existing.title,
                        originalTitle: existing.originalTitle,
                        tagline: existing.tagline,
                        synopsis: existing.synopsis,
                        year: existing.year,
                        season: existing.season,
                        genres: existing.genres,
                        posterAsset: existing.posterAsset,
                        backdropAsset: existing.backdropAsset,
                        accentHex: existing.accentHex,
                        rating: existing.rating,
                        totalEpisodes: existing.totalEpisodes,
                        weekday: entry.appleWeekday,
                        broadcastTime: entry.airing.clockTime,
                        followState: resolvedFollowState(for: existing.id),
                        updateState: .available,
                        isSeasonPick: existing.isSeasonPick,
                        posterURL: existing.posterURL,
                        cardPosterURL: existing.cardPosterURL,
                        backdropURL: existing.backdropURL,
                        airDate: existing.airDate ?? entry.airDate,
                        titleLogoURL: existing.titleLogoURL,
                        titleLogoAspect: existing.titleLogoAspect,
                        aliases: existing.aliases ?? (entry.aliases.isEmpty ? nil : entry.aliases)
                    )
                    var copy = updated
                    copy.statistics = existing.statistics
                    copy.heroPortraitURL = existing.heroPortraitURL
                    copy.detailPortraitURL = existing.detailPortraitURL
                    copy.detailWideURL = existing.detailWideURL
                    copy.detailWideSource = existing.detailWideSource
                    copy.detailHeroSeason = existing.detailHeroSeason
                    copy.detailHeroVersion = existing.detailHeroVersion
                    existing = copy
                    catalogSubjects[id] = existing
                }
            } else {
                let year = entry.airDate.flatMap { Int($0.prefix(4)) } ?? Calendar.current.component(.year, from: .now)
                let created = Subject(
                    id: id,
                    bgmSubjectId: bgmID,
                    title: entry.title,
                    originalTitle: entry.originalTitle,
                    tagline: [entry.airDate, entry.platform].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                    synopsis: "暂无简介",
                    year: year,
                    season: entry.platform,
                    genres: [],
                    posterAsset: nil,
                    backdropAsset: nil,
                    accentHex: "8BB8C8",
                    rating: nil,
                    totalEpisodes: 0,
                    weekday: entry.appleWeekday,
                    broadcastTime: entry.airing.clockTime,
                    followState: resolvedFollowState(for: id),
                    updateState: .available,
                    isSeasonPick: true,
                    posterURL: nil,
                    cardPosterURL: nil,
                    backdropURL: nil,
                    airDate: entry.airDate,
                    aliases: entry.aliases.isEmpty ? nil : entry.aliases
                )
                catalogSubjects[id] = created
                if bgmID > 0 {
                    newlyCreatedBGMIDs.append((id, bgmID))
                }
            }
            nextDays[entry.appleWeekday, default: []].append(id)
        }

        // Deduplicate per weekday while preserving order.
        for (weekday, list) in nextDays {
            var seen = Set<String>()
            nextDays[weekday] = list.filter { seen.insert($0).inserted }
        }
        guard !nextDays.isEmpty else { return false }

        // Enrich newly created bgm-* items from the local PublicArtworkMap table (0 Bangumi requests).
        var mappedTMDBBySubject: [String: (mediaType: String, mediaID: Int)] = [:]
        for (subjectID, bgmID) in newlyCreatedBGMIDs {
            if let mapped = await PublicArtworkMap.shared.lookup(bgmID) {
                if let backdrop = mapped.backdropURL, catalogSubjects[subjectID]?.backdropURL == nil {
                    catalogSubjects[subjectID]?.backdropURL = backdrop
                }
                if let logo = mapped.logoURL, catalogSubjects[subjectID]?.titleLogoURL == nil {
                    catalogSubjects[subjectID]?.titleLogoURL = logo
                    catalogSubjects[subjectID]?.titleLogoAspect = mapped.logoAspect
                }
                if mapped.mediaID > 0 {
                    mappedTMDBBySubject[subjectID] = (mapped.mediaType, mapped.mediaID)
                }
            }
        }

        calendarAirings = nextAirings
        calendarTimesUpdatedAt = calendarTimesUpdatedAt ?? .now
        catalogDays = nextDays
        catalogError = "Bangumi 放送表暂不可达 · 已由 bgmlist 接管当季放送表"
        lastRefresh = .now
        updateDiscoveryToday()
        persistCatalog()

        // Hydrate missing posters/synopses/ratings via TMDB for today's broadcast items
        // so Calendar timeline rows & Discover's today broadcast rail never render blank boxes.
        if directTMDB != nil {
            let todayWeekday = Calendar.current.component(.weekday, from: .now)
            let todayIDs = (nextDays[todayWeekday] ?? []).filter { catalogSubjects[$0]?.posterURL == nil }
            if !todayIDs.isEmpty {
                await hydrateMissingCardMetadataBatch(todayIDs, mappedTMDB: mappedTMDBBySubject)
                updateDiscoveryToday()
                persistCatalog()
            }
        }
        return true
    }

    func hydrateMissingCardMetadataBatch(
        _ subjectIDs: [String],
        mappedTMDB: [String: (mediaType: String, mediaID: Int)] = [:]
    ) async {
        guard directTMDB != nil, !subjectIDs.isEmpty else { return }
        let concurrency = 4
        var index = 0
        await withTaskGroup(of: Void.self) { group in
            while index < min(concurrency, subjectIDs.count) {
                let id = subjectIDs[index]
                let hintType = mappedTMDB[id]?.mediaType
                let hintID = mappedTMDB[id]?.mediaID
                index += 1
                group.addTask {
                    await self.hydrateMissingCardMetadataFromTMDB(
                        id,
                        mediaType: hintType,
                        mediaID: hintID
                    )
                }
            }
            for await _ in group {
                if index < subjectIDs.count {
                    let id = subjectIDs[index]
                    let hintType = mappedTMDB[id]?.mediaType
                    let hintID = mappedTMDB[id]?.mediaID
                    index += 1
                    group.addTask {
                        await self.hydrateMissingCardMetadataFromTMDB(
                            id,
                            mediaType: hintType,
                            mediaID: hintID
                        )
                    }
                }
            }
        }
    }

    /// Backfills missing vertical poster, backdrop, localized synopsis, and score
    /// from TMDB when Bangumi is unreachable (e.g. cold-start `bgmlist` calendar items).
    func hydrateMissingCardMetadataFromTMDB(
        _ subjectID: String,
        mediaType: String? = nil,
        mediaID: Int? = nil
    ) async {
        guard let tmdb = directTMDB,
              let subject = catalogSubjects[subjectID],
              subject.posterURL == nil else { return }
        let address = hubURLString
        let readIdentity = catalogReadIdentity
        var resolvedHit: TMDBAnimeSearchHit?
        if let mediaType, let mediaID, mediaID > 0 {
            resolvedHit = await tmdb.cardMetadata(
                mediaType: mediaType,
                mediaID: mediaID,
                language: tmdbLanguage
            )
        } else if let identity = subject.tmdbIdentity {
            resolvedHit = await tmdb.cardMetadata(
                mediaType: identity.mediaType,
                mediaID: identity.mediaID,
                language: tmdbLanguage
            )
        } else if subject.isBangumiBacked,
                  let mapped = await PublicArtworkMap.shared.lookup(subject.bgmSubjectId),
                  mapped.mediaID > 0 {
            resolvedHit = await tmdb.cardMetadata(
                mediaType: mapped.mediaType,
                mediaID: mapped.mediaID,
                language: tmdbLanguage
            )
        }
        if resolvedHit == nil {
            let queries = [subject.title, subject.originalTitle]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            var tried = Set<String>()
            for q in queries where tried.insert(q).inserted {
                if let hits = try? await tmdb.searchAnime(query: q, language: tmdbLanguage, limit: 4),
                   !hits.isEmpty {
                    resolvedHit = hits.first(where: { $0.year == subject.year && $0.posterURL != nil })
                        ?? hits.first(where: { $0.posterURL != nil })
                        ?? hits.first
                    if resolvedHit != nil { break }
                }
            }
        }
        guard let hit = resolvedHit,
              !Task.isCancelled,
              address == hubURLString,
              readIdentity == catalogReadIdentity,
              var current = catalogSubjects[subjectID] else { return }

        let cleanOverview = hit.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentSynopsis = current.synopsis.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextSynopsis = (!cleanOverview.isEmpty && (currentSynopsis.isEmpty || currentSynopsis == "暂无简介"))
            ? cleanOverview
            : current.synopsis
        let nextRating = current.rating ?? hit.rating
        let nextPoster = current.posterURL ?? hit.posterURL
        let nextCardPoster = current.cardPosterURL ?? hit.posterURL
        let nextBackdrop = current.backdropURL ?? hit.backdropURL
        let changed = nextPoster != current.posterURL
            || nextCardPoster != current.cardPosterURL
            || nextBackdrop != current.backdropURL
            || nextSynopsis != current.synopsis
            || nextRating != current.rating
        if changed {
            var updated = Subject(
                id: current.id,
                bgmSubjectId: current.bgmSubjectId,
                title: current.title,
                originalTitle: current.originalTitle,
                tagline: current.tagline,
                synopsis: nextSynopsis,
                year: current.year,
                season: current.season,
                genres: current.genres,
                posterAsset: current.posterAsset,
                backdropAsset: current.backdropAsset,
                accentHex: current.accentHex,
                rating: nextRating,
                totalEpisodes: current.totalEpisodes,
                weekday: current.weekday,
                broadcastTime: current.broadcastTime,
                followState: current.followState,
                updateState: current.updateState,
                isSeasonPick: current.isSeasonPick,
                posterURL: nextPoster,
                cardPosterURL: nextCardPoster,
                backdropURL: nextBackdrop,
                airDate: current.airDate,
                titleLogoURL: current.titleLogoURL,
                titleLogoAspect: current.titleLogoAspect,
                aliases: current.aliases
            )
            updated.statistics = current.statistics
            updated.heroPortraitURL = current.heroPortraitURL
            updated.detailPortraitURL = current.detailPortraitURL
            updated.detailWideURL = current.detailWideURL
            updated.detailWideSource = current.detailWideSource
            updated.detailHeroSeason = current.detailHeroSeason
            updated.detailHeroVersion = current.detailHeroVersion
            catalogSubjects[subjectID] = updated
            if updated.isRealCatalog {
                catalogDB.upsertSubjects([updated], pinnedIDs: pinnedCatalogSubjectIDs)
            }
            if !cleanOverview.isEmpty && subjectEnrichments[subjectID] == nil {
                let record = SubjectTMDBEnrichment(
                    language: tmdbLanguage,
                    mapRef: nil,
                    tmdbMediaType: hit.mediaType,
                    tmdbID: hit.mediaID,
                    tmdbSeason: nil,
                    subjectOverview: cleanOverview,
                    showOverview: cleanOverview,
                    tagline: nil,
                    updatedAt: .now
                )
                publishSubjectEnrichment(record, subjectID: subjectID)
                catalogDB.saveSubjectEnrichment(
                    record,
                    for: subjectID,
                    isPinned: pinnedCatalogSubjectIDs.contains(subjectID)
                )
            }
            schedulePersistCatalog()
        }
    }

    private func loadBgmlistScheduleForFallback() async -> BgmlistSchedule? {
        struct CachedBgmlistPayload: Codable {
            let fetchedAt: Date
            let schedule: BgmlistSchedule
        }
        if let data = contentStore.read("bgmlist-onair-v1"),
           let cached = try? JSONDecoder().decode(CachedBgmlistPayload.self, from: data),
           !cached.schedule.onAirEntries(asOf: .now).isEmpty {
            return cached.schedule
        }
        let client = cachedBgmlistClient ?? DirectBgmlistClient()
        cachedBgmlistClient = client
        guard let live = try? await client.schedule() else { return nil }
        contentStore.write(CachedBgmlistPayload(fetchedAt: .now, schedule: live), key: "bgmlist-onair-v1")
        return live
    }

    // MARK: - First-Class TMDB Subjects (`tmdb-tv-*` / `tmdb-movie-*`)

    /// Creates or enriches an unmapped TMDB-backed catalog subject (`tmdb-tv-<id>` / `tmdb-movie-<id>`)
    /// so TMDB search, trending, catalog discovery, and recommendations never discard valid hits
    /// just because `PublicArtworkMap` has no Bangumi ID yet.
    @discardableResult
    func subjectFromTMDBHitUnmapped(_ hit: TMDBAnimeSearchHit) -> Subject {
        let kind = hit.mediaType.lowercased() == "movie" ? "movie" : "tv"
        let id = "tmdb-\(kind)-\(hit.mediaID)"
        let overview = hit.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = hit.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let original = hit.originalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = title.isEmpty ? (original.isEmpty ? "TMDB \(hit.mediaID)" : original) : title
        let subject: Subject
        if var existing = catalogSubjects[id] {
            if existing.backdropURL == nil, let backdrop = hit.backdropURL {
                existing.backdropURL = backdrop
            }
            if existing.posterURL == nil, let poster = hit.posterURL {
                existing.posterURL = poster
            }
            if existing.cardPosterURL == nil, let poster = hit.posterURL {
                existing.cardPosterURL = poster
            }
            catalogSubjects[id] = existing
            subject = existing
        } else {
            let created = Subject(
                id: id,
                bgmSubjectId: 0,
                title: fallbackTitle,
                originalTitle: original.isEmpty ? fallbackTitle : original,
                tagline: [hit.airDate, kind == "movie" ? "剧场版" : "TV"].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                synopsis: overview.isEmpty ? "暂无简介" : overview,
                year: hit.year,
                season: kind == "movie" ? "剧场版" : "TV",
                genres: [],
                posterAsset: nil,
                backdropAsset: nil,
                accentHex: "#FB7299",
                rating: hit.rating,
                totalEpisodes: 0,
                weekday: 0,
                broadcastTime: "",
                followState: resolvedFollowState(for: id),
                updateState: .available,
                isSeasonPick: false,
                posterURL: hit.posterURL,
                cardPosterURL: hit.posterURL,
                backdropURL: hit.backdropURL,
                airDate: hit.airDate
            )
            catalogSubjects[id] = created
            subject = created
        }
        catalogDB.upsertSubjects([subject], pinnedIDs: pinnedCatalogSubjectIDs)
        if !overview.isEmpty {
            let existing = subjectEnrichments[id]
            let record = SubjectTMDBEnrichment(
                language: tmdbLanguage,
                mapRef: "tmdb:\(kind):\(hit.mediaID)",
                tmdbMediaType: kind,
                tmdbID: hit.mediaID,
                tmdbSeason: nil,
                subjectOverview: overview,
                showOverview: overview,
                tagline: existing?.tagline,
                updatedAt: .now
            )
            publishSubjectEnrichment(record, subjectID: id)
            catalogDB.saveSubjectEnrichment(
                record,
                for: id,
                isPinned: pinnedCatalogSubjectIDs.contains(id)
            )
            synopsisEnrichmentSettledIDs.insert(id)
        }
        schedulePersistCatalog()
        return subject
    }

    /// Resolves a TMDB hit to its canonical `bgm-<id>` when mapped (automatically reconciling
    /// any prior unmapped `tmdb-*` state), or preserves it as a first-class `tmdb-*` subject.
    @discardableResult
    func subjectFromTMDBHitOrUnmapped(_ hit: TMDBAnimeSearchHit) async -> Subject {
        let kind = hit.mediaType.lowercased() == "movie" ? "movie" : "tv"
        let unmappedID = "tmdb-\(kind)-\(hit.mediaID)"
        let ids = await tmdbBangumiIDs(for: hit)
        if let bgmID = ids.first, bgmID > 0 {
            let mapped = subjectFromTMDBHit(hit, bgmID: bgmID)
            reconcileTMDBSubjectToBangumi(tmdbSubjectID: unmappedID, bgmID: bgmID)
            return mapped
        }
        return subjectFromTMDBHitUnmapped(hit)
    }

    // MARK: - Late Identity Reconciliation (`tmdb-*` -> `bgm-*`)

    /// Migrates local playback positions, follow states, manual watch overrides, source bindings,
    /// track preferences, and danmaku mappings from an unmapped `tmdb-*` subject into its newly
    /// confirmed `bgm-<bgmID>` canonical identity without losing user progress.
    func reconcileTMDBSubjectToBangumi(tmdbSubjectID: String, bgmID: Int) {
        guard tmdbSubjectID.hasPrefix("tmdb-"), bgmID > 0 else { return }
        let targetSubjectID = "bgm-\(bgmID)"
        var touchedProgress = false
        var touchedPreferences = false

        // 1. Follow state & synced collection record
        if let state = followOverrides.removeValue(forKey: tmdbSubjectID) {
            if followOverrides[targetSubjectID] == nil {
                followOverrides[targetSubjectID] = state
                catalogSubjects[targetSubjectID]?.followState = state
                if let targetSubject = catalogSubjects[targetSubjectID] {
                    enqueueCollection(targetSubject, state: state)
                }
            }
            markPreferenceDeleted(kind: .collectionState, recordKey: tmdbSubjectID)
            if let targetSubject = catalogSubjects[targetSubjectID] {
                recordSyncedCollectionState(for: targetSubject, state: followOverrides[targetSubjectID] ?? state)
            }
            touchedPreferences = true
        }

        // 2. Playback positions (remap subjectID + bgmSubjectID; episode IDs reconcile via EpisodeResilienceModel)
        let matchingPositions = progress.positions.values.filter { $0.subjectID == tmdbSubjectID }
        for pos in matchingPositions {
            let sort = pos.episodeSort ?? Double(pos.episodeNumber ?? 1)
            let sortToken = sort.rounded() == sort ? String(Int(sort)) : String(format: "%.1f", sort)
            let newEpisodeID = "provisional-\(targetSubjectID)-sort-\(sortToken)"
            let existing = progress.position(for: newEpisodeID)
            if existing == nil || pos.updatedAt > existing!.updatedAt {
                progress.record(
                    subjectID: targetSubjectID,
                    episodeID: newEpisodeID,
                    positionSeconds: pos.positionSeconds,
                    durationSeconds: pos.durationSeconds,
                    sourceID: pos.sourceID,
                    at: pos.updatedAt,
                    subjectTitle: catalogSubjects[targetSubjectID]?.title ?? pos.subjectTitle,
                    episodeTitle: pos.episodeTitle,
                    episodeNumber: pos.episodeNumber,
                    episodeSort: pos.episodeSort,
                    posterURL: catalogSubjects[targetSubjectID]?.posterURL ?? pos.posterURL,
                    bgmSubjectID: bgmID,
                    bgmEpisodeID: pos.bgmEpisodeID
                )
            }
            progress.clear(episodeID: pos.episodeID)
            touchedProgress = true
        }

        // 3. Manual watch overrides keyed by provisional episode IDs
        let oldPrefix = "provisional-\(tmdbSubjectID)-sort-"
        let matchingOverrideKeys = manualWatchOverrides.keys.filter { $0.hasPrefix(oldPrefix) }
        for oldKey in matchingOverrideKeys {
            guard let watched = manualWatchOverrides.removeValue(forKey: oldKey) else { continue }
            let suffix = String(oldKey.dropFirst(oldPrefix.count))
            let newKey = "provisional-\(targetSubjectID)-sort-\(suffix)"
            if manualWatchOverrides[newKey] == nil {
                manualWatchOverrides[newKey] = watched
            }
        }

        // 4. Source bindings, manual source memory, track preferences
        if let memory = manualMemories.removeValue(forKey: tmdbSubjectID) {
            if manualMemories[targetSubjectID] == nil {
                manualMemories[targetSubjectID] = memory
                markManualMemoryDirty(subjectID: targetSubjectID)
            }
            markPreferenceDeleted(kind: .manualMemory, recordKey: tmdbSubjectID)
            touchedPreferences = true
        }
        if let binding = subjectSourceBindings.removeValue(forKey: tmdbSubjectID) {
            if subjectSourceBindings[targetSubjectID] == nil {
                subjectSourceBindings[targetSubjectID] = binding
                markPreferenceDirty(kind: .sourcePolicy, recordKey: Self.sourceBindingRecordKey(subjectID: targetSubjectID))
            }
            markPreferenceDeleted(kind: .sourcePolicy, recordKey: Self.sourceBindingRecordKey(subjectID: tmdbSubjectID))
            touchedPreferences = true
        }
        if let track = subjectTrackPreferences.removeValue(forKey: tmdbSubjectID) {
            if subjectTrackPreferences[targetSubjectID] == nil {
                subjectTrackPreferences[targetSubjectID] = track
            }
            touchedPreferences = true
        }

        // If official episodes for `targetSubjectID` are already cached, finish episode reconciliation immediately.
        if let officialEpisodes = catalogEpisodes[targetSubjectID], !officialEpisodes.isEmpty {
            reconcileProvisionalProgress(for: targetSubjectID, officialEpisodes: officialEpisodes)
        }

        if touchedProgress {
            scheduleProgressSync(reason: .mutation)
        }
        if touchedPreferences {
            scheduleDebouncedPreferenceSync()
        }
    }

    // MARK: - Direct-Source Search Escape Hatch (`direct-*`)

    /// Searches enabled user-subscribed online source rules directly for `query`, producing
    /// playable `direct-*` entries even when both Bangumi and TMDB are unreachable.
    func searchDirectSources(query rawQuery: String) async {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        directSourceSearchGeneration += 1
        let generation = directSourceSearchGeneration
        guard !query.isEmpty else {
            directSourceSearchResults = []
            directSourceSearchQuery = ""
            directSourceSearchError = nil
            isSearchingDirectSources = false
            return
        }
        let enabledRules = onlineRules.filter { $0.supported && isOnlineRuleEnabled($0.id) }
        guard !enabledRules.isEmpty else {
            directSourceSearchResults = []
            directSourceSearchQuery = query
            directSourceSearchError = "尚未启用任何在线片源订阅，请先在设置中添源。"
            isSearchingDirectSources = false
            return
        }

        directSourceSearchQuery = query
        directSourceSearchError = nil
        isSearchingDirectSources = true
        defer {
            if directSourceSearchGeneration == generation {
                isSearchingDirectSources = false
            }
        }

        let candidates = Array(enabledRules.prefix(6))
        let client = onlineSource
        let gathered: [(rule: OnlineSourceRule, items: [OnlineSourceSubject])] = await withTaskGroup(
            of: (OnlineSourceRule, [OnlineSourceSubject])?.self
        ) { group in
            for rule in candidates {
                group.addTask {
                    let result = await withTaskGroup(of: [OnlineSourceSubject]?.self) { inner in
                        inner.addTask { try? await client.search(query, rule: rule) }
                        inner.addTask {
                            try? await Task.sleep(for: .seconds(6))
                            return nil
                        }
                        let first = await inner.next() ?? nil
                        inner.cancelAll()
                        return first
                    }
                    guard let items = result, !items.isEmpty else { return nil }
                    return (rule, items)
                }
            }
            var out: [(OnlineSourceRule, [OnlineSourceSubject])] = []
            for await item in group {
                if let item { out.append(item) }
            }
            return out
        }

        guard !Task.isCancelled, directSourceSearchGeneration == generation else { return }

        var results: [DirectSourceSearchResult] = []
        var seen = Set<String>()
        for (rule, items) in gathered {
            for item in items.prefix(8) {
                let digest = String(ResourceCache.digest("\(rule.id)|\(item.url.absoluteString)").prefix(12))
                let subjectID = "direct-\(rule.id)-\(digest)"
                guard seen.insert(subjectID).inserted else { continue }
                let subject = Subject(
                    id: subjectID,
                    bgmSubjectId: 0,
                    title: item.name,
                    originalTitle: item.name,
                    tagline: "片源直搜 · \(rule.name)",
                    synopsis: "直接来自已订阅片源「\(rule.name)」，无需 Bangumi/TMDB 即可选集播放。",
                    year: 0,
                    season: rule.name,
                    genres: [],
                    posterAsset: nil,
                    backdropAsset: nil,
                    accentHex: "8BB8C8",
                    rating: nil,
                    totalEpisodes: 0,
                    weekday: 0,
                    broadcastTime: "",
                    followState: resolvedFollowState(for: subjectID),
                    updateState: .available,
                    isSeasonPick: false,
                    aliases: item.aliases
                )
                catalogSubjects[subjectID] = subject
                let entry = DirectSourceSearchResult(
                    id: subjectID,
                    ruleID: rule.id,
                    ruleName: rule.name,
                    sourceSubject: item,
                    subject: subject
                )
                directSourceResultEntries[subjectID] = entry
                results.append(entry)
            }
        }

        directSourceSearchResults = results
        if results.isEmpty {
            directSourceSearchError = "已订阅片源中暂未搜到「\(query)」"
        } else {
            directSourceSearchError = nil
        }
    }

    /// Loads episodes directly from the matched online source rule for a `direct-*` entry
    /// so its detail view renders real playable chapters without touching Bangumi or TMDB.
    @discardableResult
    func loadDirectSourceEpisodes(for subjectID: String) async -> [Episode] {
        guard let entry = directSourceResultEntries[subjectID],
              let rule = onlineRules.first(where: { $0.id == entry.ruleID }) else {
            return []
        }
        loadingEpisodeSubjectIDs.insert(subjectID)
        defer { loadingEpisodeSubjectIDs.remove(subjectID) }
        do {
            let rawEpisodes = try await onlineSource.episodes(entry.sourceSubject, rule: rule)
            try Task.checkCancellation()
            var seen = Set<String>()
            let episodes: [Episode] = rawEpisodes.enumerated().compactMap { index, ep in
                let sort = ep.number ?? Double(index + 1)
                let number = max(1, Int(sort.rounded()))
                let epID = "direct-ep-\(subjectID)-\(index + 1)"
                guard seen.insert(epID).inserted else { return nil }
                sourceBindings[epID] = DirectSourceBinding(
                    ruleID: rule.id,
                    subject: entry.sourceSubject,
                    episode: ep,
                    bgmEpisodeID: 0,
                    revision: (sourceBindings[epID]?.revision ?? 0) + 1,
                    provenance: "片源直搜 · \(rule.name)"
                )
                return Episode(
                    id: epID,
                    bgmEpisodeId: 0,
                    subjectID: subjectID,
                    number: number,
                    sort: sort,
                    title: ep.title.isEmpty ? "第 \(number) 话" : ep.title,
                    synopsis: "",
                    durationSeconds: 1440,
                    airDate: nil,
                    availability: .available,
                    isProvisional: true
                )
            }
            if !episodes.isEmpty {
                catalogEpisodes[subjectID] = episodes
                episodeLoadFailures[subjectID] = nil
                detailErrors[subjectID] = nil
            } else {
                episodeLoadFailures[subjectID] = "片源「\(rule.name)」未返回可播分集"
            }
            return episodes
        } catch is CancellationError {
            return []
        } catch {
            episodeLoadFailures[subjectID] = "无法从片源「\(rule.name)」读取分集"
            return []
        }
    }

    /// Opens a `direct-*` search result immediately for playback or episode browsing.
    func openDirectSourceSearchResult(_ result: DirectSourceSearchResult) async {
        catalogSubjects[result.subject.id] = result.subject
        directSourceResultEntries[result.subject.id] = result
        let episodes = await loadDirectSourceEpisodes(for: result.subject.id)
        if let first = episodes.first {
            presentPlayer(for: result.subject, episode: first, startAt: savedResumeSeconds(for: first) > 3 ? savedResumeSeconds(for: first) : nil)
        } else {
            openEmergencySourceSearch(for: result.subject, episodeNumber: 1)
        }
    }

    // MARK: - Detail Secondary TMDB Fallback (Studios, Credits, Recommendations)

    /// Resolves `(mediaType, mediaID)` for any catalog subject (directly from `tmdb-*` ID,
    /// or via `PublicArtworkMap` for `bgm-*` subjects).
    func resolvedTMDBIdentity(for subject: Subject) async -> Subject.TMDBIdentity? {
        if let direct = subject.tmdbIdentity {
            return direct
        }
        if subject.bgmSubjectId > 0,
           let mapped = await PublicArtworkMap.shared.lookup(subject.bgmSubjectId),
           mapped.mediaID > 0,
           ["tv", "movie"].contains(mapped.mediaType.lowercased()) {
            return Subject.TMDBIdentity(mediaType: mapped.mediaType.lowercased(), mediaID: mapped.mediaID)
        }
        return nil
    }

    /// Loads studios, cast/staff credits, and anime recommendations from TMDB when Bangumi
    /// credits/recommendations fail or the subject has no Bangumi ID.
    @discardableResult
    func loadTMDBSecondaryFallbackIfNeeded(_ id: String) async -> Bool {
        guard !usesFixtures,
              let subject = subject(id: id),
              subject.isRealCatalog,
              !subject.isDirectSourceOnly,
              let tmdb = directTMDB,
              let identity = await resolvedTMDBIdentity(for: subject) else {
            return false
        }
        let address = hubURLString
        let readIdentity = catalogReadIdentity
        let language = tmdbLanguage
        guard let secondary = try? await tmdb.detailSecondaryFallback(
            mediaType: identity.mediaType,
            mediaID: identity.mediaID,
            language: language
        ) else {
            return false
        }
        guard !Task.isCancelled,
              address == hubURLString,
              readIdentity == catalogReadIdentity else {
            return false
        }
        var applied = false
        if (characterCredits[id]?.isEmpty ?? true), !secondary.characters.isEmpty {
            characterCredits[id] = secondary.characters
            applied = true
        }
        let combinedStaff = secondary.studios + secondary.staff
        if (staffCredits[id]?.isEmpty ?? true), !combinedStaff.isEmpty {
            staffCredits[id] = combinedStaff
            applied = true
        }
        if !secondary.studios.isEmpty, (subjectInfoboxStudios[id]?.isEmpty ?? true) {
            subjectInfoboxStudios[id] = secondary.studios.map(\.name)
            applied = true
        }
        if !secondary.recommendations.isEmpty {
            var recIDs: [String] = []
            var seen = Set<String>([id])
            for hit in secondary.recommendations.prefix(16) {
                let rec = await subjectFromTMDBHitOrUnmapped(hit)
                if seen.insert(rec.id).inserted {
                    recIDs.append(rec.id)
                }
            }
            if !recIDs.isEmpty {
                tmdbFallbackRecommendationIDs[id] = recIDs
                applied = true
            }
        }
        if applied {
            creditErrors[id] = nil
            relatedErrors["recommendations:\(id)"] = nil
        }
        return applied
    }

    // MARK: - Independent SyncServer Collection & Watched State Helpers

    func recordSyncedCollectionState(for subject: Subject, state: Subject.FollowState, rate: Int? = nil) {
        guard !usesFixtures, subject.isRealCatalog else { return }
        let payload = SyncedCollectionStatePayload(
            subjectID: subject.id,
            state: state,
            rate: rate ?? accountCollectionRates[subject.id],
            bgmSubjectID: subject.bgmSubjectId > 0 ? subject.bgmSubjectId : nil,
            title: subject.title,
            posterURL: subject.posterURL?.absoluteString,
            updatedAt: .now
        )
        syncedCollectionRecords[subject.id] = payload
        markPreferenceDirty(kind: .collectionState, recordKey: subject.id)
        scheduleDebouncedPreferenceSync()
    }

    func recordSyncedWatchedEpisode(_ episode: Episode, watched: Bool) {
        guard !usesFixtures, Subject.isCatalogSubjectID(episode.subjectID) else { return }
        let bgmSubjectID = subject(id: episode.subjectID)?.bgmSubjectId
        let payload = SyncedWatchedEpisodePayload(
            subjectID: episode.subjectID,
            episodeID: episode.id,
            episodeSort: episode.sort,
            watched: watched,
            bgmSubjectID: (bgmSubjectID ?? 0) > 0 ? bgmSubjectID : nil,
            bgmEpisodeID: episode.bgmEpisodeId > 0 ? episode.bgmEpisodeId : nil,
            updatedAt: .now
        )
        syncedWatchedRecords[episode.id] = payload
        markPreferenceDirty(kind: .watchedEpisode, recordKey: episode.id)
        scheduleDebouncedPreferenceSync()
    }
}
