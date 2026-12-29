import Foundation
import DokiCore

public struct CatalogIndexSnapshot: Codable, Sendable {
    public let picks: [String]
    public let days: [Int: [String]]
    public var updatedAt: Date? = nil
    public var popular: [String]? = nil
    public var popularSource: String? = nil
    public var collectionIDs: [String]? = nil
    public var collectionHub: String? = nil
    public var schemaVersion: Int? = nil
}

public struct CatalogSnapshot: Codable, Sendable {
    public let subjects: [String: Subject]
    public let picks: [String]
    public let days: [Int: [String]]
    public var updatedAt: Date? = nil
    public var popular: [String]? = nil
    public var popularSource: String? = nil
    public var collectionIDs: [String]? = nil
    public var collectionHub: String? = nil
    public var resumeEpisodes: [String: [Episode]]? = nil
    /// 2 repaired chapter lists that loadDetail's cache round-trip had
    /// persisted with a zero duration. Older snapshots are treated as 1.
    public var schemaVersion: Int? = nil
}

public struct EpisodeStillSnapshot {
    public let hubURL: URL
    public var images: [Int: URL]
}

public extension AppModel {
    var catalogClient: CatalogClient {
        let key = "direct|\(bangumiRouteMode.rawValue)|\(bangumiCustomRoot)"
        if let cached = cachedCatalogClient, cached.key == key { return cached.client }
        let client = CatalogClient(routePolicy: bangumiRoutePolicy, cacheIdentity: "direct|" + storageNamespace)
        cachedCatalogClient = (key, client)
        return client
    }
    var pinnedCatalogSubjectIDs: Set<String> {
        var pinned = accountCollectionIDs
        pinned.formUnion(followOverrides.keys)
        pinned.formUnion(progress.recent.prefix(24).map(\.subjectID))
        return pinned
    }
    var configuredHubURL: URL? { nil }
    var allFollowedSubjects: [Subject] {
        _ = usesFixtures
        _ = library.subjects.isEmpty
        _ = catalogSubjects.isEmpty
        _ = followOverrides.isEmpty
        _ = accountCollectionIDs.isEmpty
        if usesFixtures { return library.subjects }
        let version = derivedStateVersion
        if let cached = cachedAllFollowedSubjects, cached.version == version {
            return cached.value
        }
        let sorted = catalogSubjects.values
            .filter { followOverrides[$0.id] != nil || accountCollectionIDs.contains($0.id) }
            .sorted { $0.title < $1.title }
        cachedAllFollowedSubjects = (version, sorted)
        return sorted
    }
    var popularSubjects: [Subject] {
        usesFixtures ? Array((hasDiscoveryFixtures ? library.subjects : library.seasonPicks).prefix(CatalogClient.popularLimit)) : catalogPopular.compactMap { catalogSubjects[$0] }
    }
    var discoverHeroLineup: [(subject: Subject, badge: String)] {
        _ = usesFixtures
        _ = library.subjects.isEmpty
        _ = catalogPopular.isEmpty
        _ = catalogSubjects.isEmpty
        _ = discoveryShelves.isEmpty
        _ = curatedDarkHorseIDs.isEmpty
        _ = catalogPicks.isEmpty
        let version = derivedStateVersion
        let provisional = popularIsProvisional
        if let cached = cachedDiscoverHeroLineup,
           cached.version == version,
           cached.provisional == provisional {
            return cached.value
        }
        let result: [(subject: Subject, badge: String)]
        if !usesFixtures && provisional {
            if let lead = popularSubjects.first {
                result = [(lead, "全站热播 #1")]
            } else {
                result = []
            }
        } else {
            let includeCuratedHeroMix = !usesFixtures || hasDiscoveryFixtures
            let homepage = includeCuratedHeroMix ? discoveryHomepage : []
            let personalIDs = includeCuratedHeroMix
                ? homepage
                    .filter { $0.kind == .seasonTaste || $0.kind == .forYouHighRated || $0.kind == .seedForYou }
                    .flatMap { $0.picks.map(\.subjectID) }
                : []
            let personalPicks = personalIDs.compactMap { subject(id: $0) }
            let seasonPicks = includeCuratedHeroMix
                ? ((homepage.first { $0.kind == .season }?.picks.compactMap { subject(id: $0.subjectID) } ?? []) + self.seasonPicks)
                : []
            result = DiscoveryCuration.buildHeroLineup(
                popular: popularSubjects,
                darkHorses: includeCuratedHeroMix ? discoverDarkHorses : [],
                seasonPicks: seasonPicks,
                personalPicks: personalPicks,
                limit: CatalogClient.popularHeroLimit
            )
        }
        cachedDiscoverHeroLineup = (version, provisional, result)
        return result
    }
    var discoverHeroSubjects: [Subject] {
        discoverHeroLineup.map(\.subject)
    }
    func discoverHeroBadge(for subjectID: String) -> String? {
        discoverHeroLineup.first { $0.subject.id == subjectID }?.badge
    }
    var discoverPopularShelfSubjects: [Subject] {
        if usesFixtures {
            return Array(popularSubjects.prefix(CatalogClient.popularShelfLimit))
        }
        return popularIsProvisional ? [] : Array(popularSubjects.prefix(CatalogClient.popularShelfLimit))
    }
    var todayCatalog: [Subject] { calendarSubjects(on: .now) }
    func calendarSubjects(on day: Date, calendar: Calendar = .current) -> [Subject] {
        (catalogDays[calendar.component(.weekday, from: day)] ?? [])
            .compactMap { catalogSubjects[$0] }
            .filter { !isCalendarSubjectEnded($0, on: day, calendar: calendar) }
    }
    func restoreCatalog() {
        if let choices = defaults.data(forKey: "doki.artwork.choices.v1"), let decoded = try? JSONDecoder().decode([String: ArtworkCandidate].self, from: choices) { artworkChoices = decoded }
        restoredCatalogSnapshotUpdatedAt = nil

        // 1. Hydrate local SQLite source of truth (pinned + recent subjects & episode lists).
        let dbSubjects = catalogDB.allSubjects(limit: 800)
        if !dbSubjects.isEmpty {
            var hydrated: [String: Subject] = Dictionary(minimumCapacity: dbSubjects.count)
            for item in dbSubjects {
                hydrated[item.id] = canonicalizedBangumiArtwork(item)
            }
            catalogSubjects.merge(hydrated) { _, updated in updated }
        }
        let dbEpisodes = catalogDB.allEpisodeRecords(limit: 800)
        for (subjectID, record) in dbEpisodes {
            if !record.episodes.isEmpty {
                catalogEpisodes[subjectID] = record.episodes
                episodeListRefreshedAt["\(catalogReadIdentity)|\(subjectID)"] = record.fetchedAt
            }
        }
        hydrateSubjectEnrichmentsFromCatalogDB()

        // 2. Restore structural index (picks, calendar days, trending order, collection IDs).
        // Fast path: when DokiCatalogDB already holds subjects, read the tiny (~5 KB)
        // `catalog-index` snapshot and skip decoding the multi-MB legacy `catalog` blob.
        if !dbSubjects.isEmpty,
           let indexData = contentStore.read("catalog-index"),
           let index = try? JSONDecoder().decode(CatalogIndexSnapshot.self, from: indexData) {
            lastRefresh = index.updatedAt
            restoredCatalogSnapshotUpdatedAt = index.updatedAt
            catalogPicks = index.picks
            catalogDays = index.days
            catalogPopular = index.popularSource == "homepage-trending-v1" ? (index.popular ?? []) : []
            popularIsProvisional = false
            for id in catalogPopular { applyDiscoveryArtworkSeed(id) }
            if let ids = index.collectionIDs {
                accountCollectionIDs = Set(ids)
                accountCollectionHub = index.collectionHub
                if accountCollectionHub != defaults.string(forKey: "doki.account.localScope") {
                    accountCollectionIDs = []
                    accountCollectionHub = nil
                }
            }
        } else if let data = contentStore.read("catalog") ?? defaults.data(forKey: "doki.catalog.snapshot.v1"),
                  let snapshot = try? JSONDecoder().decode(CatalogSnapshot.self, from: data) {
            lastRefresh = snapshot.updatedAt
            restoredCatalogSnapshotUpdatedAt = snapshot.updatedAt
            var migratedSubjects: [Subject] = []
            var newSubjects: [String: Subject] = [:]
            for (id, rawSubject) in snapshot.subjects {
                let normalized = canonicalizedBangumiArtwork(rawSubject)
                if catalogSubjects[id] == nil {
                    newSubjects[id] = normalized
                    if normalized.isRealCatalog { migratedSubjects.append(normalized) }
                }
            }
            if !newSubjects.isEmpty {
                catalogSubjects.merge(newSubjects) { _, updated in updated }
            }
            if !migratedSubjects.isEmpty {
                catalogDB.upsertSubjects(migratedSubjects, pinnedIDs: pinnedCatalogSubjectIDs)
            }
            catalogPicks = snapshot.picks
            catalogDays = snapshot.days
            catalogPopular = snapshot.popularSource == "homepage-trending-v1" ? (snapshot.popular ?? []) : []
            popularIsProvisional = false
            for id in catalogPopular { applyDiscoveryArtworkSeed(id) }
            let snapshotVersion = snapshot.schemaVersion ?? 1
            let resumeEpisodes: [String: [Episode]]
            if snapshotVersion < 2 {
                resumeEpisodes = (snapshot.resumeEpisodes ?? [:]).filter { subjectID, episodes in
                    guard snapshot.subjects[subjectID]?.isRealCatalog == true else { return true }
                    return episodes.allSatisfy { $0.durationSeconds > 0 }
                }
            } else {
                resumeEpisodes = snapshot.resumeEpisodes ?? [:]
            }
            for (subjectID, episodes) in resumeEpisodes where !episodes.isEmpty {
                if catalogEpisodes[subjectID] == nil {
                    catalogEpisodes[subjectID] = episodes
                    catalogDB.saveEpisodes(
                        episodes,
                        for: subjectID,
                        fetchedAt: snapshot.updatedAt ?? .distantPast,
                        isPinned: pinnedCatalogSubjectIDs.contains(subjectID)
                    )
                }
            }
            if let ids = snapshot.collectionIDs {
                accountCollectionIDs = Set(ids)
                accountCollectionHub = snapshot.collectionHub
                if accountCollectionHub != defaults.string(forKey: "doki.account.localScope") {
                    accountCollectionIDs = []
                    accountCollectionHub = nil
                }
            }
        }

        if usesFixtures {
            if isDiscoverFreshnessGating || stalePopularBackup != nil || staleDiscoveryShelvesBackup != nil || staleDarkHorseBackup != nil {
                clearDiscoverFreshnessGate()
            }
        } else if !DiscoverFreshnessPolicy.isSnapshotFresh(restoredCatalogSnapshotUpdatedAt, at: .now) {
            stalePopularBackup = catalogPopular
            catalogPopular = []
            popularIsProvisional = false
            isDiscoverFreshnessGating = true
        } else {
            clearDiscoverFreshnessGate()
        }

        var normalizedSubjects = catalogSubjects
        var normalizedChanged = false
        for (id, current) in catalogSubjects where current.isRealCatalog {
            var updated = current
            updated.followState = resolvedFollowState(for: id)
            updated.cardPosterURL = CatalogSubject.upgradedCardCoverURL(current.posterURL, width: 600)
                ?? CatalogSubject.upgradedCardCoverURL(current.cardPosterURL, width: 600)
            if updated != current {
                normalizedSubjects[id] = updated
                normalizedChanged = true
            }
        }
        if normalizedChanged {
            catalogSubjects = normalizedSubjects
        }
        applyAccountCollectionTypes()
    }
    func schedulePersistCatalog() {
        catalogPersistTask?.cancel()
        catalogPersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let self else { return }
            self.catalogPersistTask = nil
            self.persistCatalog()
        }
    }
    func persistCatalog() {
        catalogPersistTask?.cancel()
        catalogPersistTask = nil
        let pinned = pinnedCatalogSubjectIDs
        let curatedIDs = curatedDarkHorseIDs
            + (isDiscoverFreshnessGating ? (staleDarkHorseBackup ?? []) : [])
            + curatedCollectionItems.values.flatMap { $0 }
            + curatedStudioItems.values.flatMap { $0 }
            + curatedRankingItems.values.flatMap { $0 }
        let stagedShelves = isDiscoverFreshnessGating ? (staleDiscoveryShelvesBackup ?? []) : []
        let retained = Set(progress.recent.prefix(24).map(\.subjectID)
            + discoveryShelves.flatMap { $0.picks.map(\.subjectID) }
            + stagedShelves.flatMap { $0.picks.map(\.subjectID) }
            + curatedIDs
            + catalogPicks
            + catalogPopular
            + (isDiscoverFreshnessGating ? (stalePopularBackup ?? []) : [])
            + (pendingPopular ?? [])
            + catalogDays.values.flatMap { $0 }
            + Array(followOverrides.keys)
            + Array(accountCollectionIDs))
        let subjects = catalogSubjects.filter { retained.contains($0.key) }
        let realSubjects = Array(subjects.values.filter(\.isRealCatalog))
        if !realSubjects.isEmpty {
            catalogDB.upsertSubjects(realSubjects, pinnedIDs: pinned)
        }
        for subjectID in pinned {
            if let episodes = catalogEpisodes[subjectID], !episodes.isEmpty {
                let fetchedAt = episodeListRefreshedAt["\(catalogReadIdentity)|\(subjectID)"] ?? .now
                catalogDB.saveEpisodes(episodes, for: subjectID, fetchedAt: fetchedAt, isEmptyConfirmed: false, isPinned: true)
            }
        }
        catalogDB.updatePinnedIDs(pinned)
        let persistedPopular = pendingPopular ?? (popularIsProvisional ? [] : (isDiscoverFreshnessGating && catalogPopular.isEmpty ? (stalePopularBackup ?? []) : catalogPopular))
        contentStore.write(CatalogIndexSnapshot(
            picks: catalogPicks,
            days: catalogDays,
            updatedAt: lastRefresh,
            popular: persistedPopular,
            popularSource: "homepage-trending-v1",
            collectionIDs: Array(accountCollectionIDs),
            collectionHub: accountCollectionHub,
            schemaVersion: 2
        ), key: "catalog-index")
        contentStore.write(CatalogSnapshot(
            subjects: subjects, picks: catalogPicks, days: catalogDays, updatedAt: lastRefresh,
            popular: persistedPopular,
            popularSource: "homepage-trending-v1", collectionIDs: Array(accountCollectionIDs), collectionHub: accountCollectionHub,
            resumeEpisodes: nil,
            schemaVersion: 2
        ), key: "catalog")
        defaults.removeObject(forKey: "doki.catalog.snapshot.v1")
    }
    func mergeCatalog(_ entry: CatalogSubject, weekday: Int? = nil) {
        let studios = entry.studioNames
        if !studios.isEmpty {
            let sid = "bgm-\(entry.id)"
            if subjectInfoboxStudios[sid] != studios {
                subjectInfoboxStudios[sid] = studios
            }
        }
        guard let subject = mergedCatalogSubject(entry, weekday: weekday), catalogSubjects[subject.id] != subject else { return }
        catalogSubjects[subject.id] = subject
        if subject.isRealCatalog {
            catalogDB.upsertSubjects([subject], pinnedIDs: pinnedCatalogSubjectIDs)
        }
    }
    func mergeCatalog(_ entries: [CatalogSubject]) {
        for entry in entries {
            let studios = entry.studioNames
            if !studios.isEmpty {
                let sid = "bgm-\(entry.id)"
                if subjectInfoboxStudios[sid] != studios {
                    subjectInfoboxStudios[sid] = studios
                }
            }
        }
        let changes = entries.compactMap { entry -> Subject? in
            guard let subject = mergedCatalogSubject(entry), catalogSubjects[subject.id] != subject else { return nil }
            return subject
        }
        guard !changes.isEmpty else { return }
        catalogSubjects.merge(changes.map { ($0.id, $0) }) { _, updated in updated }
        let realChanges = changes.filter(\.isRealCatalog)
        if !realChanges.isEmpty {
            catalogDB.upsertSubjects(realChanges, pinnedIDs: pinnedCatalogSubjectIDs)
        }
    }
    private func canonicalBangumiImage(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw) else { return nil }
        return BangumiRoute.canonicalImageURL(url) ?? CatalogSubject.approvedImage(raw)
    }
    private func canonicalizedBangumiArtwork(_ subject: Subject) -> Subject {
        var updated = subject
        if let poster = updated.posterURL, let canonical = BangumiRoute.canonicalImageURL(poster) { updated.posterURL = canonical }
        if let card = updated.cardPosterURL, let canonical = BangumiRoute.canonicalImageURL(card) { updated.cardPosterURL = canonical }
        if let backdrop = updated.backdropURL, let canonical = BangumiRoute.canonicalImageURL(backdrop) { updated.backdropURL = canonical }
        return updated
    }
    private func mergedCatalogSubject(_ entry: CatalogSubject, weekday: Int? = nil) -> Subject? {
        guard entry.nsfw != true, entry.type == nil || entry.type == 2 else { return nil }
        let id = "bgm-\(entry.id)"
        let old = catalogSubjects[id]
        var subject = entry.subject(
            weekday: weekday ?? old?.weekday ?? 0,
            fallback: old,
            imageURL: { [self] raw in self.canonicalBangumiImage(raw) }
        )
        subject.followState = resolvedFollowState(for: id)
        subject.backdropURL = old?.backdropURL
        subject.heroPortraitURL = old?.heroPortraitURL
        subject.detailPortraitURL = old?.detailPortraitURL
        subject.titleLogoURL = old?.titleLogoURL
        subject.titleLogoAspect = old?.titleLogoAspect
        if subject.posterURL == nil { subject.posterURL = old?.posterURL }
        if subject.cardPosterURL == nil { subject.cardPosterURL = old?.cardPosterURL }
        return subject
    }
    func refreshCatalog() async {
        if usesFixtures { await refreshDemoContent(); return }
        catalogGeneration += 1
        let generation = catalogGeneration
        let address = hubURLString
        let readIdentity = catalogReadIdentity
        for (id, subject) in catalogSubjects {
            if let old = subject.backdropURL, old.path.hasPrefix("/v1/artwork/tmdb/") {
                catalogSubjects[id]?.backdropURL = configuredHubURL.flatMap { URL(string: $0.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + old.path) }
            }
        }
        isRefreshing = true
        defer { if generation == catalogGeneration { isRefreshing = false } }
        do {
            let home = try await catalogClient.home()
            try Task.checkCancellation()
            guard address == hubURLString, readIdentity == catalogReadIdentity, generation == catalogGeneration else { return }
            // A 200 with an empty payload must not erase a displayed catalog
            // and then persist that empty snapshot across launches.
            guard !home.calendar.isEmpty || !home.picks.data.isEmpty else { throw CatalogError.unavailable }
            for day in home.calendar { for item in day.items { mergeCatalog(item, weekday: day.appleWeekday) } }
            for item in home.picks.data { mergeCatalog(item) }
            var days: [Int: [String]] = [:]
            for day in home.calendar {
                days[day.appleWeekday, default: []] += day.items.filter { $0.type == 2 && $0.nsfw != true }.map { "bgm-\($0.id)" }
            }
            catalogDays = days.mapValues { ids in var seen = Set<String>(); return ids.filter { seen.insert($0).inserted } }
            var picksSeen = Set<String>()
            catalogPicks = home.picks.data.filter { DiscoveryPolicy.eligible($0, for: .season, at: .now) }.map { "bgm-\($0.id)" }.filter { picksSeen.insert($0).inserted }
            updateDiscoveryToday()
            lastRefresh = .now; catalogError = nil; persistCatalog()
            noteBangumiRoute()
            async let daily: () = refreshDailyArtwork()
            // Warm off-screen season picks gently (2 at a time, no logo bitmap decode)
            // so the visible Hero and first poster shelf get full bandwidth first.
            let pickIDs = Array(catalogPicks.prefix(8))
            try? await Task.sleep(for: .milliseconds(150))
            for start in stride(from: 0, to: pickIDs.count, by: 2) {
                guard !Task.isCancelled, address == hubURLString, readIdentity == catalogReadIdentity, generation == catalogGeneration else { break }
                await withTaskGroup(of: Void.self) { group in
                    for id in pickIDs.dropFirst(start).prefix(2) {
                        group.addTask { await self.loadArtwork(id, preheatLogo: false) }
                    }
                }
            }
            await daily
        } catch is CancellationError { } catch {
            guard address == hubURLString, readIdentity == catalogReadIdentity, generation == catalogGeneration else { return }
            catalogError = "无法刷新 Bangumi，已显示的内容会保留。网络恢复后会自动更新。"
        }
    }
    func refreshCalendar(revalidate: Bool = false) async {
        let source = catalogReadIdentity
        do {
            let days = try await catalogClient.calendar(force: revalidate)
            try Task.checkCancellation()
            guard source == catalogReadIdentity else { return }
            guard !days.isEmpty else { throw CatalogError.unavailable }
            var next: [Int: [String]] = [:]
            for day in days {
                for entry in day.items { mergeCatalog(entry, weekday: day.appleWeekday) }
                var seen = Set<String>()
                next[day.appleWeekday] = day.items.filter { $0.type == 2 && $0.nsfw != true }.map { "bgm-\($0.id)" }.filter { seen.insert($0).inserted }
            }
            catalogDays = next; catalogError = nil; lastRefresh = .now
            syncBangumiCircuitState()
            updateDiscoveryToday(); persistCatalog()
            await loadCalendarTimes()
            Task(priority: .utility) { [weak self] in
                await self?.verifyFollowedCalendarCompletion()
            }
        } catch is CancellationError {} catch {
            syncBangumiCircuitState()
            if source == catalogReadIdentity {
                let recoveredByBgmlist = await applyBgmlistCalendarFallback()
                if !recoveredByBgmlist {
                    catalogError = "放送资料暂时无法更新，已保留上次资料。"
                }
            }
        }
    }
    func refreshPopular(revalidate: Bool = false) async {
        guard !usesFixtures else { return }
        popularGeneration += 1
        let generation = popularGeneration
        let address = hubURLString
        let readIdentity = catalogReadIdentity
        guard address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || configuredHubURL != nil else {
            failDiscoverFreshnessGateIfNeeded()
            return
        }
        do {
            let page = try await catalogClient.popular(force: revalidate) { [weak self] lead in
                await self?.publishPopularLead(lead, generation: generation, identity: readIdentity)
            }
            try Task.checkCancellation()
            guard generation == popularGeneration, address == hubURLString, readIdentity == catalogReadIdentity else { return }
            var seen = Set<String>()
            let entries = page.data.filter { $0.type == 2 && $0.nsfw != true }
            // An empty/invalid refresh must not erase a successfully displayed set.
            guard !entries.isEmpty else { throw CatalogError.unavailable }
            for entry in entries { mergeCatalog(entry) }
            let replacement = entries.map { "bgm-\($0.id)" }.filter { seen.insert($0).inserted }
            for id in replacement { applyDiscoveryArtworkSeed(id) }
            if !catalogPopular.isEmpty && !popularIsProvisional
                && (discoverBrowsingShelf || !discoverPath.isEmpty || (!revalidate && catalogPopular.count >= CatalogClient.popularLimit && !replacement.starts(with: catalogPopular))) {
                pendingPopular = replacement
            } else {
                catalogPopular = replacement
                pendingPopular = nil
            }
            popularIsProvisional = false
            lastRefresh = .now
            if isDiscoverFreshnessGating {
                completeDiscoverFreshnessGateWithFreshPopular()
            }
            popularError = nil; persistCatalog()
            noteBangumiRoute()
            // Publish IDs first so cold-start hero can leave the spinner; warm the
            // visible Hero immediately, then throttle remaining carousel items.
            let preheatIDs = Array((pendingPopular ?? catalogPopular).prefix(8))
            let preheatGeneration = generation
            let preheatAddress = address
            let preheatIdentity = readIdentity
            if let firstID = preheatIDs.first {
                Task { @MainActor [weak self] in
                    guard let self,
                          self.popularGeneration == preheatGeneration,
                          self.hubURLString == preheatAddress,
                          self.catalogReadIdentity == preheatIdentity else { return }
                    await self.prepareDiscoveryArtwork(firstID)
                    if let logo = self.catalogSubjects[firstID]?.titleLogoURL {
                        try? await self.environment.artworkCache.prefetchTitleLogo(logo)
                    }
                }
            }
            let remainingIDs = Array(preheatIDs.dropFirst())
            if !remainingIDs.isEmpty {
                Task(priority: .utility) { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(250))
                    guard let self else { return }
                    for (index, id) in remainingIDs.enumerated() {
                        guard !Task.isCancelled,
                              self.popularGeneration == preheatGeneration,
                              self.hubURLString == preheatAddress,
                              self.catalogReadIdentity == preheatIdentity else { return }
                        await self.prepareDiscoveryArtwork(id)
                        if let subject = self.catalogSubjects[id] {
                            if index < 2 {
                                async let backdrop: Void = self.preheatDiscoveryImage(subject.backdropURL)
                                if let logo = subject.titleLogoURL {
                                    try? await self.environment.artworkCache.prefetchTitleLogo(logo)
                                }
                                await backdrop
                            } else if index < 6, let logo = subject.titleLogoURL {
                                try? await self.environment.artworkCache.prefetchTitleLogo(logo)
                            }
                        }
                    }
                }
            }
        } catch is CancellationError { } catch {
            syncBangumiCircuitState()
            guard generation == popularGeneration, address == hubURLString, readIdentity == catalogReadIdentity else { return }
            if catalogPopular.isEmpty, let tmdb = directTMDB {
                let language = tmdbLanguage
                let hits = (try? await tmdb.discoverTrendingAnime(language: language, limit: 16)) ?? []
                guard !Task.isCancelled,
                      generation == popularGeneration,
                      address == hubURLString,
                      readIdentity == catalogReadIdentity else { return }
                if !hits.isEmpty {
                    var seen = Set<String>()
                    var replacement: [String] = []
                    for hit in hits {
                        let ids = await tmdbBangumiIDs(for: hit)
                        let kind = hit.mediaType.lowercased() == "movie" ? "movie" : "tv"
                        let targetID = ids.first.flatMap { $0 > 0 ? "bgm-\($0)" : nil } ?? "tmdb-\(kind)-\(hit.mediaID)"
                        guard seen.insert(targetID).inserted else { continue }
                        if let bgmID = ids.first, bgmID > 0 {
                            _ = subjectFromTMDBHit(hit, bgmID: bgmID)
                            reconcileTMDBSubjectToBangumi(tmdbSubjectID: "tmdb-\(kind)-\(hit.mediaID)", bgmID: bgmID)
                        } else {
                            _ = subjectFromTMDBHitUnmapped(hit)
                        }
                        replacement.append(targetID)
                    }
                    if !replacement.isEmpty {
                        guard !Task.isCancelled,
                              generation == popularGeneration,
                              address == hubURLString,
                              readIdentity == catalogReadIdentity else { return }
                        for id in replacement { applyDiscoveryArtworkSeed(id) }
                        catalogPopular = replacement
                        pendingPopular = nil
                        popularIsProvisional = false
                        lastRefresh = .now
                        completeDiscoverFreshnessGateWithFreshPopular()
                        popularError = "Bangumi 热门暂不可达 · 已由 TMDB 动漫热榜兜底"
                        persistCatalog()
                        return
                    }
                }
            }
            popularError = "热门番剧暂时无法刷新"
            failDiscoverFreshnessGateIfNeeded()
        }
    }

    private func publishPopularLead(_ entry: CatalogSubject, generation: Int, identity: String) {
        guard !Task.isCancelled, generation == popularGeneration, identity == catalogReadIdentity,
              catalogPopular.isEmpty else { return }
        let id = "bgm-\(entry.id)"
        if catalogSubjects[id] == nil { mergeCatalog(entry) }
        applyDiscoveryArtworkSeed(id)
        popularIsProvisional = true
        catalogPopular = [id]
    }

    func applyDiscoveryArtworkSeed(_ id: String) {
        guard var subject = catalogSubjects[id],
              let entry = DiscoveryArtworkSeed.bundled?.artwork(for: subject.bgmSubjectId) else { return }
        if subject.backdropURL == nil, artworkChoices[id] == nil { subject.backdropURL = entry.backdropURL }
        if subject.titleLogoURL == nil, let logo = entry.logoURL {
            subject.titleLogoURL = logo
            subject.titleLogoAspect = entry.aspect
        }
        if subject.heroPortraitURL == nil { subject.heroPortraitURL = entry.portraitURL }
        catalogSubjects[id] = subject
    }

    private func preheatDiscoveryImage(_ url: URL?) async {
        if let url { await environment.artworkCache.prefetchToDisk(url) }
    }

    public func prepareDiscoveryPortrait(_ id: String) async {
        guard !usesFixtures, let subject = subject(id: id), subject.isRealCatalog else { return }
        guard subject.heroPortraitURL == nil else {
            discoveryPortraitAttemptedIDs.insert(id)
            return
        }
        guard !preparingDiscoveryPortraitIDs.contains(id),
              !discoveryPortraitAttemptedIDs.contains(id) else { return }
        preparingDiscoveryPortraitIDs.insert(id)
        defer {
            preparingDiscoveryPortraitIDs.remove(id)
            discoveryPortraitAttemptedIDs.insert(id)
        }
        let identity = catalogReadIdentity
        guard let tmdb = directTMDB else { return }
        guard let mapping = await PublicArtworkMap.shared.lookup(subject.bgmSubjectId), !Task.isCancelled,
              let portrait = try? await tmdb.discoveryPortrait(for: mapping),
              !Task.isCancelled, identity == catalogReadIdentity, catalogSubjects[id] != nil else { return }
        catalogSubjects[id]?.heroPortraitURL = portrait
        schedulePersistCatalog()
    }

    public func prepareDiscoveryArtwork(_ id: String) async {
        guard let subject = subject(id: id), subject.backdropURL == nil || subject.titleLogoURL == nil else { return }
        await loadArtwork(id, preheatLogo: false)
    }
    func refreshSubjectMetadata(_ id: String) async {
        let resolvedBgmID: Int? = catalogSubjects[id].flatMap { $0.isRealCatalog ? $0.bgmSubjectId : nil }
            ?? (id.hasPrefix("bgm-") ? Int(id.dropFirst(4)) : nil)
        guard !usesFixtures, let bgmSubjectID = resolvedBgmID, bgmSubjectID > 0 else { return }
        let key = "\(hubURLString)|\(id)"
        if let active = subjectMetadataTasks[key] {
            await active.value
            return
        }
        if let last = subjectMetadataRefresh[key], Date.now.timeIntervalSince(last) < 300,
           catalogSubjects[id] != nil, catalogEpisodes[id]?.isEmpty == false {
            return
        }
        let taskToken = UUID()
        subjectMetadataTaskTokens[key] = taskToken
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performRefreshSubjectMetadata(id, bgmSubjectID: bgmSubjectID, key: key)
        }
        subjectMetadataTasks[key] = task
        await task.value
        if subjectMetadataTaskTokens[key] == taskToken {
            subjectMetadataTasks[key] = nil
            subjectMetadataTaskTokens[key] = nil
        }
    }

    private func performRefreshSubjectMetadata(_ id: String, bgmSubjectID: Int, key: String) async {
        let address = hubURLString
        let readIdentity = catalogReadIdentity
        do {
            let detail = try await catalogClient.subject(bgmSubjectID)
            try Task.checkCancellation()
            guard address == hubURLString, readIdentity == catalogReadIdentity, detail.type == 2, detail.nsfw != true else { return }
            mergeCatalog(detail)
            if catalogEpisodes[id]?.isEmpty != false {
                _ = try? await resolveCatalogEpisodes(subjectID: id, bangumiID: bgmSubjectID)
            }
            guard address == hubURLString, readIdentity == catalogReadIdentity else { return }
            if subjectMetadataRefresh.count >= 256,
               let oldest = subjectMetadataRefresh.min(by: { $0.value < $1.value })?.key { subjectMetadataRefresh.removeValue(forKey: oldest) }
            subjectMetadataRefresh[key] = .now
            persistCatalog()
        } catch { /* Keep the previous reported values; never substitute estimates. */ }
    }
    internal struct DetailMetadataPhaseResult {
        let subject: Subject
        let skipEpisodeStills: Bool
    }

    internal func loadDetailMetadataAndEpisodes(_ id: String, force: Bool = false) async -> DetailMetadataPhaseResult? {
        guard let subject = subject(id: id), subject.isRealCatalog else { return nil }
        if subject.isDirectSourceOnly {
            _ = await loadDirectSourceEpisodes(for: id)
            let latest = self.subject(id: id) ?? subject
            return DetailMetadataPhaseResult(subject: latest, skipEpisodeStills: true)
        }
        // 1. Synchronously hydrate local SQLite episodes & disk stills before any network await
        // so previously viewed subjects paint frame 0 with 0ms delay.
        _ = hydrateEpisodesFromDBIfNeeded(id)
        restoreEpisodeStills(id)
        if episodeStills[id] != nil {
            prefetchDetailEpisodeStills(id, decode: true)
        }
        // Pure TMDB-backed subjects (`tmdb-tv-*` / `tmdb-movie-*`) or circuit-broken Bangumi
        // reads bypass Bangumi immediately (0ms) and load directly from TMDB.
        if !subject.isBangumiBacked || (!force && bangumiRoutePolicy.circuitSnapshot.isDegraded) {
            let applied = await applyTMDBDetailFallbackIfNeeded(id, pendingBangumi: false)
            if applied {
                detailErrors[id] = subject.isBangumiBacked
                    ? "Bangumi 暂不可达 · 当前显示 TMDB 资料与分集，恢复后自动同步"
                    : "当前条目由 TMDB 提供资料与分集"
            } else if catalogEpisodes[id]?.isEmpty != false {
                episodeLoadFailures[id] = subject.isBangumiBacked
                    ? "Bangumi 暂不可达 · 可直接搜源播放"
                    : "TMDB 暂未返回分集 · 可直接搜源播放"
                detailErrors[id] = episodeLoadFailures[id]
            }
            let latest = self.subject(id: id) ?? subject
            return DetailMetadataPhaseResult(subject: latest, skipEpisodeStills: true)
        }
        let client = catalogClient; let address = hubURLString
        let readIdentity = catalogReadIdentity
        let interval = DokiPerformance.signposter.beginInterval("Detail metadata", id: DokiPerformance.signposter.makeSignpostID())
        var recordedMetadata = false
        defer { if !recordedMetadata { DokiPerformance.signposter.endInterval("Detail metadata", interval) } }
        let shouldArmFastFallback = catalogEpisodes[id]?.isEmpty != false && directTMDB != nil
        let fastFallbackDelay = tmdbFastFallbackDelay
        let tmdbFallbackTask: Task<TMDBFallbackDetail?, Never>? = {
            guard shouldArmFastFallback, let tmdb = directTMDB else { return nil }
            let bgmSubjectID = subject.bgmSubjectId
            let knownTotalEpisodes = subject.totalEpisodes
            let language = tmdbLanguage
            let task: Task<TMDBFallbackDetail?, Never> = Task {
                try? await tmdb.fallbackDetail(
                    subjectID: bgmSubjectID,
                    knownTotalEpisodes: knownTotalEpisodes,
                    language: language
                )
            }
            return task
        }()
        let fallbackLanguage = tmdbLanguage
        if let tmdbFallbackTask {
            // Publish Chinese overview / tagline / backdrop the instant TMDB
            // returns, without waiting for Bangumi detail or chapters.
            Task { @MainActor [weak self] in
                guard let self, let fallback = await tmdbFallbackTask.value else { return }
                guard !Task.isCancelled,
                      self.tmdbLanguage == fallbackLanguage,
                      address == self.hubURLString,
                      readIdentity == self.catalogReadIdentity,
                      self.subject(id: id) != nil else { return }
                self.publishTMDBDetailFallbackMetadata(fallback, subjectID: id)
            }
        }
        let fastFallbackTask: Task<Bool, Never>? = tmdbFallbackTask.map { fetchTask in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: fastFallbackDelay)
                guard !Task.isCancelled, let self,
                      address == self.hubURLString,
                      readIdentity == self.catalogReadIdentity,
                      self.catalogEpisodes[id]?.isEmpty != false else { return false }
                guard let fallback = await fetchTask.value else { return false }
                guard !Task.isCancelled,
                      address == self.hubURLString,
                      readIdentity == self.catalogReadIdentity,
                      self.catalogEpisodes[id]?.isEmpty != false else { return false }
                self.publishTMDBDetailFallbackMetadata(fallback, subjectID: id)
                let applied = self.publishTMDBDetailFallbackEpisodes(
                    fallback,
                    subjectID: id,
                    pendingBangumi: true
                )
                if applied, self.catalogEpisodes[id]?.isEmpty != false {
                    self.detailErrors[id] = "Bangumi 响应较慢 · 已先显示 TMDB 分集与剧照，后台继续同步"
                }
                return applied
            }
        }
        defer { fastFallbackTask?.cancel() }
        // Chapter resolution publishes its list independently. A slow or
        // failed description request must not keep a known title from playing.
        async let detail = client.subject(subject.bgmSubjectId, force: force)
        async let chapters = resolveCatalogEpisodes(subjectID: id, bangumiID: subject.bgmSubjectId, revalidate: true, force: force)
        var subjectMetadataFailed = false
        var chaptersFailed = false
        do {
            let item = try await detail
            try Task.checkCancellation(); guard address == hubURLString, readIdentity == catalogReadIdentity else { return nil }
            mergeCatalog(item)
            let metadataKey = "\(hubURLString)|\(id)"
            if subjectMetadataRefresh.count >= 256,
               let oldest = subjectMetadataRefresh.min(by: { $0.value < $1.value })?.key {
                subjectMetadataRefresh.removeValue(forKey: oldest)
            }
            subjectMetadataRefresh[metadataKey] = .now
        } catch is CancellationError { return nil } catch {
            subjectMetadataFailed = true
        }
        do { _ = try await chapters }
        catch is CancellationError { return nil }
        catch { chaptersFailed = true }
        fastFallbackTask?.cancel()
        let fastApplied = await (fastFallbackTask?.value ?? false)
        let metadataFailed = subjectMetadataFailed || chaptersFailed
        var usedTMDBFallback = false
        if metadataFailed, catalogEpisodes[id]?.isEmpty != false {
            if fastApplied && provisionalEpisodesBySubject[id]?.isEmpty == false {
                episodeLoadFailures[id] = "Bangumi 暂不可达 · 当前显示 TMDB 分集与剧照"
                usedTMDBFallback = true
            } else if let tmdbFallbackTask {
                let fallback = await tmdbFallbackTask.value
                if let fallback,
                   !Task.isCancelled,
                   address == hubURLString,
                   readIdentity == catalogReadIdentity,
                   catalogEpisodes[id]?.isEmpty != false {
                    publishTMDBDetailFallbackMetadata(fallback, subjectID: id)
                    usedTMDBFallback = publishTMDBDetailFallbackEpisodes(
                        fallback,
                        subjectID: id,
                        pendingBangumi: false
                    )
                }
            } else {
                usedTMDBFallback = await applyTMDBDetailFallbackIfNeeded(id)
            }
        }
        DokiPerformance.signposter.endInterval("Detail metadata", interval)
        recordedMetadata = true
        guard !Task.isCancelled, address == hubURLString, readIdentity == catalogReadIdentity else { return nil }
        if usedTMDBFallback {
            detailErrors[id] = "Bangumi 暂不可达 · 当前显示 TMDB 资料与分集，恢复后自动同步"
        } else if metadataFailed {
            detailErrors[id] = "简介或章节暂时无法更新，软件会自动重试。"
        } else {
            detailErrors[id] = nil
        }
        noteBangumiRoute()
        let latest = self.subject(id: id) ?? subject
        let skipEpisodeStills = chaptersFailed && catalogEpisodes[id]?.isEmpty != false
        return DetailMetadataPhaseResult(subject: latest, skipEpisodeStills: skipEpisodeStills)
    }

    func loadDetail(_ id: String, includeCredits: Bool = true, force: Bool = false) async {
        if usesFixtures { seedDetailShelves(id); return }
        guard subject(id: id)?.isRealCatalog == true else { return }
        let readIdentity = catalogReadIdentity
        // Prewarm TMDB TV + season metadata in parallel with Bangumi subject/episodes
        // so episode stills (and fast fallback when Bangumi stalls) are ready immediately.
        async let tmdbPrewarm: Void = prewarmEpisodeStillsMetadata(id)
        guard let phase = await loadDetailMetadataAndEpisodes(id, force: force) else {
            _ = await tmdbPrewarm
            return
        }
        async let art: () = loadArtwork(id)
        async let credits: () = includeCredits ? loadCredits(id) : ()
        async let accountEpisodes: () = loadAccountEpisodeStates(phase.subject)
        async let stills: () = phase.skipEpisodeStills ? () : loadEpisodeStills(id)
        _ = await (art, credits, stills, accountEpisodes, tmdbPrewarm)
        // Series/credit posters wait so the six artwork slots finish the
        // leading episode stills first (catalogue detail row paint).
        guard includeCredits else { return }
        do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
        guard readIdentity == catalogReadIdentity else { return }
        prefetchDetailSecondaryCovers(id)
    }
    internal func prewarmEpisodeStillsMetadata(_ id: String) async {
        guard let subject = subject(id: id), subject.isRealCatalog,
              let tmdb = directTMDB else { return }
        let language = tmdbLanguage
        let mapEntry = await PublicArtworkMap.shared.lookup(subject.bgmSubjectId)
        if let record = episodeStillRecords[id],
           !record.images.isEmpty,
           record.matches(language: language, mapRef: mapEntry?.stillsBuildKey),
           !record.airingNeedsRefresh() {
            return
        }
        await tmdb.prewarmEpisodeMetadata(subjectID: subject.bgmSubjectId, language: language)
    }
    private static func isMovieSubject(_ subject: Subject, mapEntry: MappedArtwork?, artworkCandidate: ArtworkCandidate?) -> Bool {
        if mapEntry?.mediaType == "movie" { return true }
        if artworkCandidate?.mediaType == "movie" { return true }
        return ["剧场版", "映画", "Movie"].contains(subject.season)
    }

    func loadEpisodeStills(
        _ id: String,
        artworkMapLookup: (@Sendable (Int) async -> MappedArtwork?)? = nil
    ) async {
        guard let subject = subject(id: id), subject.isRealCatalog else { return }
        let language = tmdbLanguage
        let mapEntry: MappedArtwork?
        if let artworkMapLookup {
            mapEntry = await artworkMapLookup(subject.bgmSubjectId)
        } else {
            mapEntry = await PublicArtworkMap.shared.lookup(subject.bgmSubjectId)
        }
        let mapRef = mapEntry?.stillsBuildKey
        restoreEpisodeStills(id)

        let readIdentity = catalogReadIdentity, configuration = serviceConfigurationRevision
        let revision = UUID(); episodeArtworkRevisions[id] = revision
        defer { if episodeArtworkRevisions[id] == revision { episodeArtworkRevisions[id] = nil } }

        let movieFallbackURL: URL? = {
            guard mapEntry?.mediaType == "movie",
                  let path = mapEntry?.backdropPath,
                  let url = DirectTMDBClient.episodeStillURL(path: path) else { return nil }
            return url
        }()

        do {
            let episodes = try await resolveCatalogEpisodes(subjectID: id, bangumiID: subject.bgmSubjectId)
            try Task.checkCancellation()
            guard episodeArtworkRevisions[id] == revision, readIdentity == catalogReadIdentity,
                  configuration == serviceConfigurationRevision else { return }
            let newestAir = episodes.compactMap(\.airdate).filter { $0.count == 10 }.max()

            if let movieFallbackURL, !episodes.isEmpty {
                let isDirectMovie = mapEntry?.stillReferences.isEmpty != false
                    || mapEntry?.stillReferences.first?.hasPrefix("movie/") == true
                if isDirectMovie, (episodes.count == 1 || directTMDB == nil) {
                    var immediate: [Int: URL] = [:]
                    for ep in episodes { immediate[ep.id] = movieFallbackURL }
                    if episodeStills[id]?.images.isEmpty != false {
                        applyEpisodeStillImages(immediate, subjectID: id)
                    }
                    if directTMDB == nil {
                        let record = EpisodeStillRecord(
                            language: language,
                            mapRef: mapRef,
                            images: immediate.mapValues(\.absoluteString),
                            newestAirDate: newestAir
                        )
                        persistEpisodeStillRecord(record, subjectID: id)
                        prefetchDetailEpisodeStills(id, decode: true)
                        return
                    }
                }
            }

            guard let tmdb = directTMDB else {
                // Unmapped movie without TMDB client: still allow confirmed backdropURL fallback.
                if episodeStills[id]?.images.isEmpty != false,
                   episodes.count == 1, let only = episodes.first,
                   Self.isMovieSubject(subject, mapEntry: mapEntry, artworkCandidate: artworkChoices[id] ?? artworkResults[id]?.selected),
                   let backdrop = subject.backdropURL,
                   let normalized = DirectTMDBClient.normalizedEpisodeStillURL(backdrop) {
                    let images = [only.id: normalized]
                    applyEpisodeStillImages(images, subjectID: id)
                    persistEpisodeStillRecord(
                        EpisodeStillRecord(language: language, mapRef: mapRef, images: images.mapValues(\.absoluteString), newestAirDate: newestAir),
                        subjectID: id
                    )
                }
                if episodeStills[id] != nil {
                    prefetchDetailEpisodeStills(id, decode: true)
                }
                return
            }

            // Compatible metadata: paint from disk and skip a redundant TMDB round-trip.
            if let record = episodeStillRecords[id],
               !record.images.isEmpty,
               record.matches(language: language, mapRef: mapRef),
               !record.needsRefresh(wantedNewestAirDate: newestAir),
               !record.airingNeedsRefresh() {
                prefetchDetailEpisodeStills(id, decode: true)
                return
            }
            if episodeStills[id] != nil {
                prefetchDetailEpisodeStills(id, decode: true)
            }
            var resolved = try await tmdb.episodeImages(
                subjectID: subject.bgmSubjectId,
                episodes: episodes,
                language: language,
                subjectAirDate: subject.airDate
            ) { [weak self] batch in
                await self?.mergeEpisodeStillImages(batch, subjectID: id, revision: revision,
                                                    readIdentity: readIdentity, configuration: configuration)
            }
            await flushEpisodeStillMerge(subjectID: id, revision: revision,
                                         readIdentity: readIdentity, configuration: configuration)
            guard episodeArtworkRevisions[id] == revision,
                  readIdentity == catalogReadIdentity,
                  configuration == serviceConfigurationRevision else { return }

            if resolved.images.isEmpty, episodes.count == 1, let only = episodes.first {
                let chosenCandidate = artworkChoices[id] ?? artworkResults[id]?.selected
                if Self.isMovieSubject(subject, mapEntry: mapEntry, artworkCandidate: chosenCandidate) {
                    if (catalogSubjects[id]?.backdropURL ?? subject.backdropURL) == nil {
                        await loadArtwork(id, preheatLogo: false)
                        guard episodeArtworkRevisions[id] == revision,
                              readIdentity == catalogReadIdentity,
                              configuration == serviceConfigurationRevision else { return }
                    }
                    let latestBackdrop = catalogSubjects[id]?.backdropURL ?? subject.backdropURL
                    if let latestBackdrop,
                       let normalized = DirectTMDBClient.normalizedEpisodeStillURL(latestBackdrop) {
                        resolved.images = [only.id: normalized]
                    }
                }
            }

            if !resolved.images.isEmpty {
                applyEpisodeStillImages(resolved.images, subjectID: id)
            }
            persistEpisodeStillRecord(resolved.record, subjectID: id)
            prefetchDetailEpisodeStills(id, decode: true)
        } catch { }
    }
    /// Prefer the in-memory / local SQLite chapter list; fall back to one shared
    /// Bangumi episodes request (single-flight coalesced, persisted atomically to SQLite).
    func resolveCatalogEpisodes(subjectID: String, bangumiID: Int, revalidate: Bool = false, force: Bool = false) async throws -> [CatalogEpisode] {
        let identity = catalogReadIdentity
        let key = "\(identity)|\(subjectID)"
        _ = hydrateEpisodesFromDBIfNeeded(subjectID)
        let ttl = episodeCacheTTL(for: subject(id: subjectID), loadedCount: catalogEpisodes[subjectID]?.count ?? 0)
        let fresh = episodeListRefreshedAt[key].map { Date.now.timeIntervalSince($0) < ttl } ?? false
        if let cached = catalogEpisodes[subjectID], !cached.isEmpty, !force && (!revalidate || fresh) {
            episodeLoadFailures[subjectID] = nil
            provisionalEpisodesBySubject[subjectID] = nil
            provisionalEpisodeStills[subjectID] = nil
            return Self.catalogEpisodes(from: cached)
        }
        if !force,
           catalogEpisodes[subjectID]?.isEmpty != false,
           let confirmedAt = confirmedEmptyEpisodeSubjects[subjectID],
           Date.now.timeIntervalSince(confirmedAt) < 15 * 60 {
            return []
        }
        if let active = episodeListTasks[key] {
            loadingEpisodeSubjectIDs.insert(subjectID)
            defer { if episodeListTasks[key] == nil { loadingEpisodeSubjectIDs.remove(subjectID) } }
            return try await active.value
        }
        let client = catalogClient
        if force, catalogEpisodes[subjectID]?.isEmpty != false {
            episodeLoadFailures[subjectID] = nil
        }
        loadingEpisodeSubjectIDs.insert(subjectID)
        let task = Task { try await client.episodes(bangumiID, force: force) }
        episodeListTasks[key] = task
        defer {
            episodeListTasks[key] = nil
            loadingEpisodeSubjectIDs.remove(subjectID)
        }
        do {
            let episodes = try await task.value
            guard identity == catalogReadIdentity else { throw CancellationError() }
            if episodeListRefreshedAt.count >= 256,
               let oldest = episodeListRefreshedAt.min(by: { $0.value < $1.value })?.key {
                episodeListRefreshedAt[oldest] = nil
            }
            let now = Date.now
            episodeListRefreshedAt[key] = now
            episodeLoadFailures[subjectID] = nil
            if !episodes.isEmpty {
                let freshEpisodes = episodes.map { $0.episode(subjectID: subjectID) }
                if catalogEpisodes[subjectID] != freshEpisodes { catalogEpisodes[subjectID] = freshEpisodes }
                provisionalEpisodesBySubject[subjectID] = nil
                provisionalEpisodeStills[subjectID] = nil
                confirmedEmptyEpisodeSubjects[subjectID] = nil
                catalogDB.saveEpisodes(
                    freshEpisodes,
                    for: subjectID,
                    fetchedAt: now,
                    isEmptyConfirmed: false,
                    isPinned: pinnedCatalogSubjectIDs.contains(subjectID)
                )
                reconcileProvisionalProgress(for: subjectID, officialEpisodes: freshEpisodes)
                DokiPerformance.signposter.emitEvent("Detail chapters available")
            } else {
                confirmedEmptyEpisodeSubjects[subjectID] = now
                if catalogEpisodes[subjectID]?.isEmpty != false {
                    catalogDB.saveEpisodes(
                        [],
                        for: subjectID,
                        fetchedAt: now,
                        isEmptyConfirmed: true,
                        isPinned: pinnedCatalogSubjectIDs.contains(subjectID)
                    )
                }
            }
            return episodes
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard identity == catalogReadIdentity else { throw error }
            let hasTMDBFallback = provisionalEpisodeStills[subjectID]?.isEmpty == false
                || (provisionalEpisodesBySubject[subjectID]?.contains { !$0.title.isEmpty } ?? false)
            episodeLoadFailures[subjectID] = hasTMDBFallback
                ? "Bangumi 暂不可达 · 当前显示 TMDB 分集与剧照"
                : "Bangumi 暂不可达 · 已开启片源直选"
            if catalogEpisodes[subjectID]?.isEmpty != false,
               provisionalEpisodesBySubject[subjectID]?.isEmpty != false,
               let subj = subject(id: subjectID) {
                provisionalEpisodesBySubject[subjectID] = synthesizedProvisionalEpisodes(for: subj)
            }
            throw error
        }
    }
    private static func catalogEpisodes(from episodes: [Episode]) -> [CatalogEpisode] {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return episodes.map { episode in
            CatalogEpisode(
                id: episode.bgmEpisodeId,
                sort: episode.sort,
                ep: Double(episode.number),
                name: episode.title,
                airdate: episode.airDate.map { formatter.string(from: $0) },
                duration: Self.durationString(episode.durationSeconds)
            )
        }
    }

    /// Round-trips an episode duration through the same "HH:MM:SS" shape
    /// Bangumi returns so `catalogEpisodes(from:)` does not erase it.
    private static func durationString(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        let total = Int(seconds.rounded())
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
    private func mergeEpisodeStillImages(
        _ batch: [Int: URL],
        subjectID: String,
        revision: UUID,
        readIdentity: String,
        configuration: Int
    ) {
        guard !batch.isEmpty, episodeArtworkRevisions[subjectID] == revision,
              readIdentity == catalogReadIdentity,
              configuration == serviceConfigurationRevision else { return }
        var pending = pendingEpisodeStillMerges[subjectID] ?? [:]
        pending.merge(batch) { _, new in new }
        pendingEpisodeStillMerges[subjectID] = pending
        // First paint publishes immediately so the leading row can leave placeholders.
        // Later seasons coalesce (~120ms) so handoff Observation does not cancel cover motion.
        let firstPaint = episodeStills[subjectID]?.images.isEmpty != false
        if firstPaint {
            applyEpisodeStillImages(pending, subjectID: subjectID)
            pendingEpisodeStillMerges[subjectID] = nil
            episodeStillMergeTasks[subjectID]?.cancel()
            episodeStillMergeTasks[subjectID] = nil
            prefetchDetailEpisodeStills(subjectID, decode: true)
            return
        }
        episodeStillMergeTasks[subjectID]?.cancel()
        episodeStillMergeTasks[subjectID] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            await self?.flushEpisodeStillMerge(subjectID: subjectID, revision: revision,
                                               readIdentity: readIdentity, configuration: configuration)
        }
    }
    private func flushEpisodeStillMerge(
        subjectID: String,
        revision: UUID,
        readIdentity: String,
        configuration: Int
    ) async {
        guard episodeArtworkRevisions[subjectID] == revision,
              readIdentity == catalogReadIdentity,
              configuration == serviceConfigurationRevision,
              let pending = pendingEpisodeStillMerges[subjectID], !pending.isEmpty else { return }
        pendingEpisodeStillMerges[subjectID] = nil
        episodeStillMergeTasks[subjectID] = nil
        applyEpisodeStillImages(pending, subjectID: subjectID)
        prefetchDetailEpisodeStills(subjectID, decode: true)
    }
    private func applyEpisodeStillImages(_ batch: [Int: URL], subjectID: String) {
        guard !batch.isEmpty else { return }
        let origin = URL(string: "https://image.tmdb.org")!
        var images = episodeStills[subjectID]?.images ?? [:]
        let normalized = Dictionary(uniqueKeysWithValues: batch.compactMap { id, url in
            DirectTMDBClient.normalizedEpisodeStillURL(url).map { (id, $0) }
        })
        guard !normalized.isEmpty else { return }
        images.merge(normalized) { _, new in new }
        if episodeStills.count >= 128, episodeStills[subjectID] == nil,
           let oldest = episodeStills.keys.first(where: { $0 != subjectID && !pinnedCatalogSubjectIDs.contains($0) }) {
            // Trim only the in-memory dictionary; SQLite keeps LRU 200 + pinned records.
            episodeStills[oldest] = nil
        }
        episodeStills[subjectID] = EpisodeStillSnapshot(hubURL: origin, images: images)
        // Keep painting progressive batches; the full EpisodeStillRecord (language /
        // mapRef / newest air date) is written when loadEpisodeStills finishes.
        let isPinned = pinnedCatalogSubjectIDs.contains(subjectID)
        if var record = episodeStillRecords[subjectID] {
            record.images.merge(images.mapValues(\.absoluteString)) { _, new in new }
            persistEpisodeStillRecord(record, subjectID: subjectID)
        } else if let encoded = try? JSONEncoder().encode(images.mapValues(\.absoluteString)) {
            catalogDB.saveEpisodeStillData(encoded, for: subjectID, isPinned: isPinned)
        }
    }
    private func persistEpisodeStillRecord(_ record: EpisodeStillRecord, subjectID: String) {
        let airingChanged = episodeStillRecords[subjectID]?.airing != record.airing
        episodeStillRecords[subjectID] = record
        if airingChanged {
            calendarCompletionRevision &+= 1
        }
        if let encoded = try? JSONEncoder().encode(record) {
            catalogDB.saveEpisodeStillData(encoded, for: subjectID, isPinned: pinnedCatalogSubjectIDs.contains(subjectID))
        }
        publishTMDBOverview(from: record, subjectID: subjectID)
    }
    private func prioritizedEpisodeStillURLs(for id: String, snapshot: EpisodeStillSnapshot) -> [URL] {
        let episodes = (catalogEpisodes[id] ?? []).sorted { $0.sort < $1.sort }
        guard !episodes.isEmpty else {
            return Array(snapshot.images.values.sorted { $0.absoluteString < $1.absoluteString })
        }
        let anchorIndex: Int = {
            guard let subject = subject(id: id),
                  let primary = nextEpisode(for: subject),
                  let idx = episodes.firstIndex(where: { $0.id == primary.id }) else { return 0 }
            return idx
        }()
        var indices: [Int] = []
        indices.reserveCapacity(episodes.count)
        indices.append(anchorIndex)
        var offset = 1
        while anchorIndex - offset >= 0 || anchorIndex + offset < episodes.count {
            if anchorIndex + offset < episodes.count { indices.append(anchorIndex + offset) }
            if anchorIndex - offset >= 0 { indices.append(anchorIndex - offset) }
            offset += 1
        }
        var seen = Set<URL>()
        var result: [URL] = []
        result.reserveCapacity(indices.count)
        for index in indices {
            if let url = snapshot.images[episodes[index].bgmEpisodeId], seen.insert(url).inserted {
                result.append(url)
            }
        }
        return result
    }

    /// Warm still bytes & decode the visible window centered around the resume episode.
    func prefetchDetailEpisodeStills(_ id: String, decode: Bool = false) {
        guard let snapshot = episodeStills[id] else { return }
        let urls = prioritizedEpisodeStillURLs(for: id, snapshot: snapshot)
        guard !urls.isEmpty else { return }
        let token = UUID()
        detailStillPrefetchRevisions[id] = token
        let leadingURLs = Array(urls.prefix(6))
        let neighborURLs = Array(urls.dropFirst(6).prefix(8))
        let stillLimit = DirectTMDBClient.episodeStillPixelLimit
        let artworkCache = environment.artworkCache
        Task.detached(priority: decode ? .userInitiated : .utility) { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for url in leadingURLs {
                    group.addTask {
                        let alive = await MainActor.run { self?.detailStillPrefetchRevisions[id] == token }
                        guard alive else { return }
                        if decode {
                            try? await artworkCache.prefetch(url, pixelLimit: stillLimit)
                        } else {
                            await artworkCache.prefetchToDisk(url)
                        }
                    }
                }
            }
            guard !neighborURLs.isEmpty else { return }
            await withTaskGroup(of: Void.self) { group in
                var running = 0
                for url in neighborURLs {
                    if running >= 3 {
                        await group.next()
                        running -= 1
                    }
                    let alive = await MainActor.run { self?.detailStillPrefetchRevisions[id] == token }
                    guard alive else { group.cancelAll(); return }
                    running += 1
                    group.addTask {
                        await artworkCache.prefetchToDisk(url)
                    }
                }
            }
        }
    }
    /// Character / similar posters after the first still wave, so they do not
    /// starve the episode row on the shared six download slots.
    func prefetchDetailSecondaryCovers(_ id: String) {
        let creditURLs = ((characterCredits[id] ?? []) + subjectPersonalStaff(for: id))
            .prefix(12)
            .compactMap { credit -> URL? in
                guard let raw = credit.imageURL?.absoluteString else { return nil }
                return bangumiRoutePolicy.imageURL(raw) ?? credit.imageURL
            }
        let similarURLs = recommendations(for: id).prefix(8).compactMap(\.posterURL)
        let urls = Array(creditURLs) + Array(similarURLs)
        guard !urls.isEmpty else { return }
        let token = UUID()
        detailSecondaryPrefetchRevisions[id] = token
        let artworkCache = environment.artworkCache
        Task.detached(priority: .utility) { [weak self] in
            for url in urls {
                let alive = await MainActor.run { self?.detailSecondaryPrefetchRevisions[id] == token }
                guard alive else { return }
                await artworkCache.prefetchToDisk(url)
            }
        }
    }
    func restoreEpisodeStills(_ id: String) {
        // Overview can refresh even when image URLs are already in memory.
        if let record = episodeStillRecords[id] {
            publishTMDBOverview(from: record, subjectID: id)
        }
        guard episodeStills[id] == nil else { return }
        let dbData = catalogDB.episodeStillData(for: id)
        let data: Data
        if let dbData {
            data = dbData
        } else if let legacy = contentStore.read("episode-stills-\(id)") {
            data = legacy
            catalogDB.saveEpisodeStillData(legacy, for: id, isPinned: pinnedCatalogSubjectIDs.contains(id))
            contentStore.remove("episode-stills-\(id)")
        } else {
            return
        }
        let origin = URL(string: "https://image.tmdb.org")!
        if let record = try? JSONDecoder().decode(EpisodeStillRecord.self, from: data) {
            let airingChanged = episodeStillRecords[id]?.airing != record.airing
            episodeStillRecords[id] = record
            if airingChanged {
                calendarCompletionRevision &+= 1
            }
            publishTMDBOverview(from: record, subjectID: id)
            let images = record.urlMap
            // Overview-only records still help Bangumi-empty synopsis fallback.
            guard !images.isEmpty else { return }
            // Stills are language-agnostic: paint immediately; language/mapRef
            // mismatch only forces a background refresh in loadEpisodeStills.
            episodeStills[id] = EpisodeStillSnapshot(hubURL: origin, images: images)
            return
        }
        guard let stored = try? JSONDecoder().decode([Int: String].self, from: data) else { return }
        var images: [Int: URL] = [:]
        for (episodeID, raw) in stored {
            guard let url = URL(string: raw),
                  let normalized = DirectTMDBClient.normalizedEpisodeStillURL(url) else { continue }
            images[episodeID] = normalized
        }
        guard !images.isEmpty else { return }
        episodeStills[id] = EpisodeStillSnapshot(hubURL: origin, images: images)
    }
    func episodeStillURL(subjectID: String, episodeID: Int) -> URL? {
        guard let snapshot = episodeStills[subjectID], snapshot.hubURL.host == "image.tmdb.org",
              let url = snapshot.images[episodeID] else { return nil }
        return DirectTMDBClient.normalizedEpisodeStillURL(url)
    }
    func episodeStillURL(subjectID: String, episode: Episode) -> URL? {
        if episode.bgmEpisodeId > 0,
           let url = episodeStillURL(subjectID: subjectID, episodeID: episode.bgmEpisodeId) {
            return url
        }
        return provisionalEpisodeStills[subjectID]?[episode.id]
    }
    private func mergedCredits(_ entries: [CatalogCredit]) -> [CatalogCredit] {
        var result: [CatalogCredit] = []; var indexes: [Int: Int] = [:]
        for entry in entries {
            if let index = indexes[entry.id] { result[index] = result[index].merging(entry) }
            else { indexes[entry.id] = result.count; result.append(entry) }
        }
        return result
    }
    func loadCredits(_ id: String) async {
        guard let subject = subject(id: id), subject.isRealCatalog, !subject.isDirectSourceOnly else { return }
        guard characterCredits[id] == nil || staffCredits[id] == nil || creditErrors[id] != nil else { return }
        let address = hubURLString
        let readIdentity = catalogReadIdentity; let client = catalogClient
        let key = "\(readIdentity)|\(id)"
        guard creditRequestsInFlight.insert(key).inserted else { return }
        loadingCreditSubjectIDs.insert(id)
        defer {
            creditRequestsInFlight.remove(key)
            if !creditRequestsInFlight.contains(where: { $0.hasSuffix("|\(id)") }) {
                loadingCreditSubjectIDs.remove(id)
            }
        }
        if !subject.isBangumiBacked || bangumiRoutePolicy.circuitSnapshot.isDegraded {
            if await loadTMDBSecondaryFallbackIfNeeded(id) {
                return
            }
            if !subject.isBangumiBacked {
                return
            }
        }
        do {
            async let characters = client.credits(subject.bgmSubjectId, characters: true)
            async let staff = client.credits(subject.bgmSubjectId, characters: false)
            let (c, s) = try await (characters, staff)
            try Task.checkCancellation(); guard address == hubURLString, readIdentity == catalogReadIdentity else { return }
            characterCredits[id] = mergedCredits(c)
            staffCredits[id] = mergedCredits(s)
            creditErrors[id] = nil
            resolveStudioLogos(subjectStudios(for: id))
        } catch is CancellationError { } catch {
            syncBangumiCircuitState()
            if await loadTMDBSecondaryFallbackIfNeeded(id) {
                return
            }
            if address == hubURLString, readIdentity == catalogReadIdentity { creditErrors[id] = "角色与制作人员暂时无法加载。" }
        }
    }
    func loadArtwork(_ id: String, preheatLogo: Bool = true) async {
        guard let subject = subject(id: id), subject.isRealCatalog else { return }
        let key = "\(hubURLString)|\(id)"
        if let active = artworkTasks[key] {
            await active.value
        } else {
            let taskToken = UUID()
            artworkTaskTokens[key] = taskToken
            let task = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.performLoadArtwork(id)
            }
            artworkTasks[key] = task
            await task.value
            if artworkTaskTokens[key] == taskToken {
                artworkTasks[key] = nil
                artworkTaskTokens[key] = nil
            }
        }
        if preheatLogo, !Task.isCancelled, let logo = catalogSubjects[id]?.titleLogoURL {
            try? await environment.artworkCache.prefetchTitleLogo(logo)
        }
    }

    private func performLoadArtwork(_ id: String) async {
        guard let subject = subject(id: id), subject.isRealCatalog else { return }
        let address = hubURLString
        let readIdentity = catalogReadIdentity
        if let tmdbIdentity = subject.tmdbIdentity, !subject.isBangumiBacked {
            if catalogSubjects[id]?.titleLogoURL == nil, let tmdb = directTMDB,
               let picked = try? await tmdb.titleLogo(mediaType: tmdbIdentity.mediaType, mediaID: tmdbIdentity.mediaID),
               !Task.isCancelled, address == hubURLString, readIdentity == catalogReadIdentity,
               let url = URL(string: "https://image.tmdb.org/t/p/w500" + picked.path) {
                applyTitleLogo(url, aspect: picked.aspect, to: id)
                schedulePersistCatalog()
            }
            return
        }
        guard subject.isBangumiBacked else { return }
        if let entry = await PublicArtworkMap.shared.lookup(subject.bgmSubjectId) {
            guard address == hubURLString, readIdentity == catalogReadIdentity, !Task.isCancelled else { return }
            if artworkChoices[id] == nil {
                if let backdrop = entry.backdropURL { catalogSubjects[id]?.backdropURL = backdrop }
            }
            if let logo = entry.logoURL, let path = entry.logoPath {
                applyTitleLogo(logo, aspect: entry.logoAspect, to: id)
                schedulePersistCatalog()
                await TitleLogoResolutionStore.shared.recordHit(
                    subjectID: subject.bgmSubjectId,
                    logoPath: path,
                    logoAspect: entry.logoAspect,
                    mediaType: entry.mediaType,
                    mediaID: entry.mediaID
                )
            } else if entry.mediaID > 0, !entry.manual {
                if entry.backdropURL != nil { schedulePersistCatalog() }
                await resolveTitleLogo(
                    subjectID: id,
                    bangumiID: subject.bgmSubjectId,
                    mediaType: entry.mediaType,
                    mediaID: entry.mediaID,
                    preheat: false
                )
            } else if entry.manual || entry.logoPath == nil {
                // Confirmed map absence: keep any already-painted logo, record miss for TTL.
                if catalogSubjects[id]?.titleLogoURL == nil {
                    await TitleLogoResolutionStore.shared.recordMiss(
                        subjectID: subject.bgmSubjectId,
                        mediaType: entry.mediaType,
                        mediaID: entry.mediaID > 0 ? entry.mediaID : nil
                    )
                }
            }
            if entry.backdropURL != nil || entry.manual {
                guard address == hubURLString, readIdentity == catalogReadIdentity, !Task.isCancelled else { return }
                if catalogSubjects[id]?.posterURL == nil, entry.mediaID > 0 {
                    await hydrateMissingCardMetadataFromTMDB(
                        id,
                        mediaType: entry.mediaType,
                        mediaID: entry.mediaID
                    )
                }
                artworkMapIDs.insert(id)
                schedulePersistCatalog()
                if let manual = artworkChoices[id] { chooseArtwork(manual, subjectID: id, notify: false) }
                return
            }
        } else if let cached = await TitleLogoResolutionStore.shared.lookup(subject.bgmSubjectId),
                  let logo = cached.logoURL {
            applyTitleLogo(logo, aspect: cached.logoAspect, to: id)
        }
        do {
            guard let tmdb = directTMDB else { return }
            let artwork = try await tmdb.search(title: subject.title, originalTitle: subject.originalTitle, year: subject.year)
            try Task.checkCancellation(); guard address == hubURLString, readIdentity == catalogReadIdentity else { return }
            artworkResults[id] = artwork
            if let manual = artworkChoices[id] { chooseArtwork(manual, subjectID: id, notify: false) }
            else if let selected = artwork.selected { chooseArtwork(selected, subjectID: id, notify: false) }
            let media = artworkChoices[id] ?? artwork.selected
            if let media, catalogSubjects[id]?.posterURL == nil {
                await hydrateMissingCardMetadataFromTMDB(
                    id,
                    mediaType: media.mediaType,
                    mediaID: media.id
                )
            }
            if let media, catalogSubjects[id]?.titleLogoURL == nil {
                await resolveTitleLogo(
                    subjectID: id,
                    bangumiID: subject.bgmSubjectId,
                    mediaType: media.mediaType,
                    mediaID: media.id,
                    preheat: false
                )
            }
        } catch { }
    }
    /// Backdrop choice must not erase a mapped or resolved title logo.
    func chooseArtwork(_ candidate: ArtworkCandidate, subjectID: String, notify: Bool = true) {
        guard let path = candidate.backdropURL, let url = URL(string: path), url.scheme == "https", url.host == "image.tmdb.org",
              url.path.hasPrefix("/t/p/w1280/"), url.query == nil, url.user == nil else { return }
        catalogSubjects[subjectID]?.backdropURL = url
        if notify {
            persistCatalog()
        } else {
            schedulePersistCatalog()
        }
        if notify {
            artworkChoices[subjectID] = candidate
            if let data = try? JSONEncoder().encode(artworkChoices) { defaults.set(data, forKey: "doki.artwork.choices.v1") }
            // The gallery follows the manually chosen TMDB work; do not keep
            // showing backdrops from the previous association.
            subjectStills[subjectID] = nil
            subjectStillKeys[subjectID] = nil
            subjectStillRevisions[subjectID] = UUID()
            detailPortraits[subjectID] = nil
            detailPortraitKeys[subjectID] = nil
            detailPortraitRevisions[subjectID] = UUID()
            detailPortraitAttemptedSubjectIDs.remove(subjectID)
            discoveryPortraitAttemptedIDs.remove(subjectID)
            detailHeroArtworks[subjectID] = nil
            detailHeroKeys[subjectID] = nil
            detailHeroRevisions[subjectID] = UUID()
            detailHeroSettledSubjectIDs.remove(subjectID)
            detailHeroFailedSubjectIDs.remove(subjectID)
            catalogSubjects[subjectID]?.detailPortraitURL = nil
            catalogSubjects[subjectID]?.detailWideURL = nil
            catalogSubjects[subjectID]?.detailWideSource = nil
            catalogSubjects[subjectID]?.detailHeroSeason = nil
            catalogSubjects[subjectID]?.detailHeroVersion = nil
            showToast("已选择 TMDB 横幅（本机）")
            if catalogSubjects[subjectID]?.titleLogoURL == nil, let subject = catalogSubjects[subjectID] {
                Task { await resolveTitleLogo(
                    subjectID: subjectID,
                    bangumiID: subject.bgmSubjectId,
                    mediaType: candidate.mediaType,
                    mediaID: candidate.id,
                    preheat: true
                ) }
            }
        }
    }
    private func applyTitleLogo(_ url: URL, aspect: Double?, to subjectID: String) {
        catalogSubjects[subjectID]?.titleLogoURL = url
        if let aspect { catalogSubjects[subjectID]?.titleLogoAspect = aspect }
        catalogBrowser.absorbArtwork(subjectID)
    }

    /// Focus/preview warm-up: resolve the current card and its left/right neighbours
    /// so opening the stage usually hits memory for the title logo and disk for the backdrop.
    func scheduleFocusArtworkPreheat(centerID: String?, wall: [Subject]) async {
        guard let centerID, !usesFixtures else { return }
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        await preheatCatalogTitleArtwork(centerID: centerID, wall: wall)
    }

    func preheatCatalogTitleArtwork(centerID: String, wall: [Subject], includeBackdrop: Bool = true) async {
        guard !usesFixtures else { return }
        var ids: [String] = [centerID]
        if let index = wall.firstIndex(where: { $0.id == centerID }) {
            if index > 0 { ids.append(wall[index - 1].id) }
            if index + 1 < wall.count { ids.append(wall[index + 1].id) }
        }
        var seen = Set<String>()
        await withTaskGroup(of: Void.self) { group in
            for id in ids where seen.insert(id).inserted {
                group.addTask { await self.loadArtwork(id, preheatLogo: true) }
            }
        }
        if includeBackdrop, !Task.isCancelled,
           let backdrop = catalogSubjects[centerID]?.backdropURL {
            await environment.artworkCache.prefetchToDisk(backdrop)
        }
    }
    private func resolveTitleLogo(subjectID: String, bangumiID: Int, mediaType: String, mediaID: Int, preheat: Bool) async {
        if let cached = await TitleLogoResolutionStore.shared.lookup(bangumiID) {
            if let logo = cached.logoURL {
                applyTitleLogo(logo, aspect: cached.logoAspect, to: subjectID)
                if preheat { try? await environment.artworkCache.prefetchTitleLogo(logo) }
                return
            }
            // Fresh miss: do not hammer TMDB until TTL elapses.
            return
        }
        guard let tmdb = directTMDB else { return }
        let address = hubURLString
        let readIdentity = catalogReadIdentity
        do {
            if let picked = try await tmdb.titleLogo(mediaType: mediaType, mediaID: mediaID) {
                try Task.checkCancellation()
                guard address == hubURLString, readIdentity == catalogReadIdentity else { return }
                await TitleLogoResolutionStore.shared.recordHit(
                    subjectID: bangumiID,
                    logoPath: picked.path,
                    logoAspect: picked.aspect,
                    mediaType: mediaType,
                    mediaID: mediaID
                )
                if let url = URL(string: "https://image.tmdb.org/t/p/w500" + picked.path) {
                    applyTitleLogo(url, aspect: picked.aspect, to: subjectID)
                    persistCatalog()
                    if preheat { try? await environment.artworkCache.prefetchTitleLogo(url) }
                }
            } else {
                await TitleLogoResolutionStore.shared.recordMiss(
                    subjectID: bangumiID, mediaType: mediaType, mediaID: mediaID
                )
            }
        } catch {
            // Transport failure: leave prior logo / do not persist a miss.
        }
    }
    /// Reverse-maps a TMDB work to its Bangumi subject IDs, honoring an
    /// injected lookup in tests.
    func tmdbBangumiIDs(for hit: TMDBAnimeSearchHit) async -> [Int] {
        if let lookup = tmdbBangumiLookup {
            return await lookup(hit.mediaType, hit.mediaID)
        }
        return await PublicArtworkMap.shared.lookupBangumiIDs(
            mediaType: hit.mediaType,
            mediaID: hit.mediaID
        )
    }

    /// Creates (or enriches) a real `bgm-<id>` catalog subject from a TMDB anime
    /// search/discover hit so fallback results can be opened immediately with
    /// Chinese synopsis, poster, backdrop, year and rating.
    @discardableResult
    func subjectFromTMDBHit(_ hit: TMDBAnimeSearchHit, bgmID: Int) -> Subject {
        let id = "bgm-\(bgmID)"
        let overview = hit.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = hit.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let original = hit.originalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = title.isEmpty ? (original.isEmpty ? "TMDB \(hit.mediaID)" : original) : title
        let subject: Subject
        if var existing = catalogSubjects[id], existing.isRealCatalog {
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
                bgmSubjectId: bgmID,
                title: fallbackTitle,
                originalTitle: original.isEmpty ? fallbackTitle : original,
                tagline: "",
                synopsis: overview,
                year: hit.year,
                season: hit.mediaType == "movie" ? "剧场版" : "TV",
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
        if subject.isRealCatalog {
            catalogDB.upsertSubjects([subject], pinnedIDs: pinnedCatalogSubjectIDs)
        }
        if !overview.isEmpty {
            let existing = subjectEnrichments[id]
            let record = SubjectTMDBEnrichment(
                language: tmdbLanguage,
                mapRef: existing?.mapRef,
                tmdbMediaType: hit.mediaType,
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

    private func applyTMDBSearchFallback(
        query: String,
        remoteQuery: String,
        generation: Int,
        address: String,
        readIdentity: String
    ) async -> Bool {
        guard let tmdb = directTMDB else { return false }
        let language = tmdbLanguage
        guard let hits = try? await tmdb.searchAnime(query: remoteQuery, language: language),
              !hits.isEmpty else { return false }
        guard !Task.isCancelled,
              address == hubURLString,
              readIdentity == catalogReadIdentity,
              searchGeneration == generation,
              searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return false }
        var subjects: [Subject] = []
        var seen = Set<String>()
        for hit in hits {
            let ids = await tmdbBangumiIDs(for: hit)
            guard !Task.isCancelled,
                  address == hubURLString,
                  readIdentity == catalogReadIdentity,
                  searchGeneration == generation,
                  searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return false }
            let kind = hit.mediaType.lowercased() == "movie" ? "movie" : "tv"
            let tmdbSubjectID = "tmdb-\(kind)-\(hit.mediaID)"
            if ids.isEmpty {
                if let existingKey = subjectEnrichments.first(where: {
                    $0.value.tmdbID == hit.mediaID
                        && ($0.value.tmdbMediaType?.lowercased() ?? kind) == kind
                        && catalogSubjects[$0.key]?.isBangumiBacked == true
                })?.key, let bgmID = catalogSubjects[existingKey]?.bgmSubjectId, bgmID > 0 {
                    if seen.insert(existingKey).inserted {
                        let mapped = subjectFromTMDBHit(hit, bgmID: bgmID)
                        reconcileTMDBSubjectToBangumi(tmdbSubjectID: tmdbSubjectID, bgmID: bgmID)
                        subjects.append(mapped)
                    }
                } else {
                    let unmapped = subjectFromTMDBHitUnmapped(hit)
                    if seen.insert(unmapped.id).inserted {
                        subjects.append(unmapped)
                    }
                }
            } else {
                // One TMDB TV series can map to multiple Bangumi season IDs.
                // Prefer already-cached Bangumi subjects (which have distinct season
                // titles/years/episodes); on cold start without cached Bangumi entries,
                // emit only the primary Bangumi ID so the same TMDB hit is not duplicated.
                let cachedIDs = ids.filter { catalogSubjects["bgm-\($0)"]?.isRealCatalog == true }
                let selectedIDs = cachedIDs.isEmpty ? Array(ids.prefix(1)) : Array(cachedIDs.prefix(2))
                for bgmID in selectedIDs {
                    guard subjects.count < 24 else { break }
                    let id = "bgm-\(bgmID)"
                    guard seen.insert(id).inserted else { continue }
                    let mapped = subjectFromTMDBHit(hit, bgmID: bgmID)
                    reconcileTMDBSubjectToBangumi(tmdbSubjectID: tmdbSubjectID, bgmID: bgmID)
                    subjects.append(mapped)
                }
            }
            if subjects.count >= 24 { break }
        }
        guard !subjects.isEmpty else { return false }
        remoteSearchResults = subjects
        await rebuildRankedSearchResults(for: query, remote: subjects, generation: generation)
        guard !Task.isCancelled,
              address == hubURLString,
              readIdentity == catalogReadIdentity,
              searchGeneration == generation,
              searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return false }
        searchOffset = subjects.count
        searchTotal = subjects.count
        completedSearchQuery = query
        searchError = "Bangumi 搜索暂不可达 · 当前显示 TMDB 动漫搜索结果"
        if !rankedSearchResults.isEmpty { recordLiveSearchQuery(query) }
        return true
    }

    var hasMoreSearchResults: Bool {
        guard !usesFixtures else { return false }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, completedSearchQuery == query else { return false }
        return searchTotal > 0 && searchOffset < searchTotal
    }
    func searchCatalog(loadMore: Bool = false, revalidate: Bool = false, debounce: Bool = true) async {
        guard !usesFixtures else { return }
        if loadMore && isSearching { return }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let append = loadMore && completedSearchQuery == query
        if append && !revalidate && searchTotal > 0 && searchOffset >= searchTotal {
            return
        }
        searchGeneration += 1
        let generation = searchGeneration
        let address = hubURLString
        let readIdentity = catalogReadIdentity
        guard !query.isEmpty else {
            commitSearchTypingSession()
            remoteSearchResults = []; rankedSearchResults = []; searchExtraSubjectIDs = []
            searchError = nil; isSearching = false
            searchOffset = 0; searchTotal = 0; completedSearchQuery = ""
            return
        }
        // Width normalization only; Bangumi needs punctuation such as the
        // hyphen in K-ON!, and the local/seed matcher handles the rest.
        let remoteQuery = (query.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? query)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        isSearching = true
        defer { if searchGeneration == generation { isSearching = false } }
        do {
            if !append && debounce && !revalidate { try await Task.sleep(for: .milliseconds(350)) }
            try Task.checkCancellation()
            let offset = append ? searchOffset : 0
            let timing = DokiPerformance.signposter.beginInterval("Search request", id: DokiPerformance.signposter.makeSignpostID())
            defer { DokiPerformance.signposter.endInterval("Search request", timing) }
            let page = try await catalogClient.search(remoteQuery, offset: offset, force: revalidate)
            try Task.checkCancellation()
            guard address == hubURLString, readIdentity == catalogReadIdentity, searchGeneration == generation, searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
            mergeCatalog(page.data)
            let subjects = page.data.filter { $0.nsfw != true && ($0.type == nil || $0.type == 2) }.compactMap { catalogSubjects["bgm-\($0.id)"] }
            if append {
                var seen = Set(remoteSearchResults.map(\.id))
                let additions = subjects.filter { seen.insert($0.id).inserted }
                remoteSearchResults += additions
                // Keep loading-more append-only: do not move the first page
                // under the user's scroll position when page two arrives.
                var rankedIDs = Set(rankedSearchResults.map(\.id))
                for subject in additions where rankedIDs.insert(subject.id).inserted {
                    rankedSearchResults.append(subject)
                }
            } else {
                remoteSearchResults = subjects
                await rebuildRankedSearchResults(for: query, remote: subjects, generation: generation)
                guard searchGeneration == generation,
                      searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
            }
            searchOffset = offset + page.data.count
            // Some upstream indexes retain a stale total after their last page.
            searchTotal = page.data.isEmpty ? searchOffset : page.total
            searchError = nil; completedSearchQuery = query
            if !append && !rankedSearchResults.isEmpty { recordLiveSearchQuery(query) }
            noteBangumiRoute()
        } catch is CancellationError { } catch {
            syncBangumiCircuitState()
            guard address == hubURLString, readIdentity == catalogReadIdentity, searchGeneration == generation, searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
            if !append,
               await applyTMDBSearchFallback(
                   query: query,
                   remoteQuery: remoteQuery,
                   generation: generation,
                   address: address,
                   readIdentity: readIdentity
               ) {
                return
            }
            guard !Task.isCancelled,
                  address == hubURLString,
                  readIdentity == catalogReadIdentity,
                  searchGeneration == generation,
                  searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
            searchError = "搜索暂时不可用，软件会自动重试。"
        }
    }

    /// First-page merge: local cached aliases + the bundled bangumi-data seed +
    /// the upstream page, ordered by literal strength. Seed-only subjects fetch
    /// at most four details in parallel so the result can still render a card.
    private func rebuildRankedSearchResults(
        for query: String,
        remote: [Subject],
        generation: Int
    ) async {
        let snapshot = Array(catalogSubjects.values)
        let (localMatches, seedIDs) = await Task.detached(priority: .userInitiated) { () -> ([SubjectSearch.Match], [Int]) in
            let local = SubjectSearch.matches(query: query, subjects: snapshot, limit: 16)
            let seed = SubjectAliasSeed.shared?.exactIDs(for: query, limit: 8) ?? []
            return (local, seed)
        }.value
        guard searchGeneration == generation,
              searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }

        let seedIDSet = Set(seedIDs)
        let knownIDs = Set(snapshot.map(\.bgmSubjectId)).union(remote.map(\.bgmSubjectId))
        let missing = seedIDs.filter { !knownIDs.contains($0) }.prefix(4)
        if !missing.isEmpty {
            let client = catalogClient
            let fetchTask = Task { () -> [CatalogSubject] in
                await withTaskGroup(of: CatalogSubject?.self) { group in
                    for id in missing {
                        group.addTask { try? await client.subject(id) }
                    }
                    var entries: [CatalogSubject] = []
                    for await entry in group {
                        if let entry { entries.append(entry) }
                    }
                    return entries
                }
            }
            let timeout = Task {
                try? await Task.sleep(for: .seconds(4))
                fetchTask.cancel()
            }
            let fetched = await fetchTask.value
            timeout.cancel()
            guard searchGeneration == generation,
                  searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
            for entry in fetched {
                mergeCatalog(entry)
            }
        }

        var candidates: [SubjectSearch.Candidate] = []
        var sequence = 0
        var localIDs = Set<String>()
        let remoteIDs = Set(remote.map(\.id))
        var extraIDs = Set<String>()
        for match in localMatches {
            guard let subject = catalogSubjects[match.subject.id] else { continue }
            let tier = seedIDSet.contains(subject.bgmSubjectId) ? SubjectSearch.Tier.exact : match.tier
            candidates.append(.init(subject: subject, tier: tier, sequence: sequence))
            localIDs.insert(subject.id)
            if !remoteIDs.contains(subject.id) { extraIDs.insert(subject.id) }
            sequence += 1
        }
        for id in seedIDs where !localIDs.contains("bgm-\(id)") {
            guard let subject = catalogSubjects["bgm-\(id)"] else { continue }
            candidates.append(.init(subject: subject, tier: .exact, sequence: sequence))
            localIDs.insert(subject.id)
            if !remoteIDs.contains(subject.id) { extraIDs.insert(subject.id) }
            sequence += 1
        }
        for subject in remote {
            let tier = seedIDSet.contains(subject.bgmSubjectId)
                ? SubjectSearch.Tier.exact
                : SubjectSearch.tier(query: query, subject: subject)
            candidates.append(.init(subject: subject, tier: tier, sequence: sequence))
            sequence += 1
        }
        searchExtraSubjectIDs = extraIDs
        rankedSearchResults = SubjectSearch.ranked(candidates)
    }

    func noteBangumiRoute() {
        syncBangumiCircuitState()
        let status = bangumiRoutePolicy.currentStatus
        bangumiRouteLabel = status.active?.label ?? bangumiRoutePolicy.preferredRoute.label
        bangumiRouteLatencyMilliseconds = status.lastLatencyMilliseconds
        applyBangumiImageRoute()
        schedulePersistCatalog()
    }

    /// 模型和数据库恒定保存官方标准 `lain.bgm.tv` 图床地址；线路路由与主备竞速
    /// 100% 由 `ArtworkLoader` 传输层处理，不再因切线遍历改写模型引发全量重绘与缓存失效。
    /// 本方法仅在启动恢复后把历史残留的镜像 URL 归一回官方标准地址。
    func applyBangumiImageRoute() {
        guard !catalogSubjects.isEmpty else { return }
        let target = "lain.bgm.tv"
        guard appliedBangumiImageHost != target else { return }
        appliedBangumiImageHost = target
        let known = bangumiRoutePolicy.knownImageHosts
        var updates: [String: Subject] = [:]
        for (id, subject) in catalogSubjects {
            let poster = remapBangumiImage(subject.posterURL, to: target, known: known)
            let cardPoster = remapBangumiImage(subject.cardPosterURL, to: target, known: known)
            let backdrop = remapBangumiImage(subject.backdropURL, to: target, known: known)
            guard poster != subject.posterURL || cardPoster != subject.cardPosterURL || backdrop != subject.backdropURL else { continue }
            var updated = subject
            updated.posterURL = poster
            updated.cardPosterURL = cardPoster
            updated.backdropURL = backdrop
            updates[id] = updated
        }
        if !updates.isEmpty { catalogSubjects.merge(updates) { _, updated in updated } }
    }

    private func remapBangumiImage(_ url: URL?, to host: String, known: Set<String>) -> URL? {
        guard let url, let current = url.host?.lowercased(), known.contains(current), current != host,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.scheme = "https"
        parts.host = host
        parts.port = nil
        return parts.url ?? url
    }
}
