import Foundation
import Observation
import DokiCore

private struct CollectionPreviewResult: Sendable {
    let id: String
    let entries: [CatalogSubject]
    /// False when the search threw (offline/429); those retry on the next visit.
    let answered: Bool
}

private struct PagedDiscoveryMatches: Sendable {
    var entries: [CatalogSubject]
    var answered: Bool
}

/// Walks Bangumi search pages until `target` matches, the catalog ends, or `maxPages` is spent.
/// The first thrown request stays unanswered so the caller can retry; a later failure keeps what already matched.
private func pagedDiscoveryMatches(
    client: CatalogClient,
    query: DiscoveryQuery,
    force: Bool = false,
    maxPages: Int,
    pageLimit: Int = 20,
    target: Int,
    filter: ([CatalogSubject]) -> [CatalogSubject]
) async -> PagedDiscoveryMatches {
    var matched: [CatalogSubject] = []
    var seen = Set<Int>()
    var offset = 0
    var answered = false
    for _ in 0..<max(1, maxPages) {
        let page: CatalogPage
        do {
            page = try await client.discoverySearch(query, offset: offset, limit: pageLimit, force: force)
        } catch {
            break
        }
        answered = true
        for item in filter(page.data) where seen.insert(item.id).inserted {
            matched.append(item)
            if matched.count >= target {
                return PagedDiscoveryMatches(entries: matched, answered: true)
            }
        }
        let covered = offset + page.data.count
        if page.data.isEmpty || covered >= max(page.total, page.data.count) {
            break
        }
        if covered <= offset { break }
        offset = covered
    }
    return PagedDiscoveryMatches(entries: matched, answered: answered)
}

public struct DiscoveryCurationSnapshot: Codable, Sendable {
    public let version: Int
    public let updatedAt: Date?
    public let studiosAt: Date?
    public let creatorsAt: Date?
    public let darkHorseIDs: [String]
    public let collectionItems: [String: [String]]
    public let studioItems: [String: [String]]
    public let rankingItems: [String: [String]]
    public let creatorAvatars: [Int: String]
    public let subjects: [String: Subject]
    public var source: String? = nil
}

public extension AppModel {
    private static let curationSnapshotKey = "discovery-curation-v1"
    static let discoveryCurationCoreLifetime: TimeInterval = 21_600
    static let discoveryCurationStudiosLifetime: TimeInterval = 86_400
    static let discoveryCurationCreatorsLifetime: TimeInterval = 604_800
    /// Session-only throttle for a collection search that answered with no
    /// qualifying entries; transport failures skip it and retry on re-entry.
    static let collectionPreviewAttemptLifetime: TimeInterval = 600

    func restoreDiscoveryCuration() {
        guard !usesFixtures,
              let data = contentStore.read(Self.curationSnapshotKey),
              let snapshot = try? JSONDecoder().decode(DiscoveryCurationSnapshot.self, from: data),
              snapshot.version == 1 else { return }
        if let snapshotSource = snapshot.source, snapshotSource != catalogReadIdentity {
            return
        }

        discoveryCurationLoadedSource = snapshot.source ?? catalogReadIdentity
        discoveryCurationUpdatedAt = snapshot.updatedAt
        discoveryCurationStudiosAt = snapshot.studiosAt
        discoveryCurationCreatorsAt = snapshot.creatorsAt
        curatedCollectionItems = snapshot.collectionItems
        curatedStudioItems = snapshot.studioItems
        curatedRankingItems = snapshot.rankingItems
        curatedCreatorAvatars = snapshot.creatorAvatars.compactMapValues { bangumiRoutePolicy.imageURL($0) }

        for (id, var subject) in snapshot.subjects where catalogSubjects[id] == nil {
            if subject.isRealCatalog {
                subject.followState = resolvedFollowState(for: id)
            } else if let state = followOverrides[id] {
                subject.followState = state
            }
            catalogSubjects[id] = subject
        }
        let freshnessDate = restoredCatalogSnapshotUpdatedAt ?? lastRefresh
        if !DiscoverFreshnessPolicy.isSnapshotFresh(freshnessDate, at: .now) {
            staleDarkHorseBackup = snapshot.darkHorseIDs
            curatedDarkHorseIDs = []
            isDiscoverFreshnessGating = true
        } else {
            staleDarkHorseBackup = nil
            curatedDarkHorseIDs = snapshot.darkHorseIDs
        }
    }

    func persistDiscoveryCuration() {
        guard !usesFixtures else { return }
        let persistedDarkHorseIDs = (isDiscoverFreshnessGating && curatedDarkHorseIDs.isEmpty)
            ? (staleDarkHorseBackup ?? [])
            : curatedDarkHorseIDs
        let ids = Set(
            persistedDarkHorseIDs
                + curatedCollectionItems.values.flatMap { $0 }
                + curatedStudioItems.values.flatMap { $0 }
                + curatedRankingItems.values.flatMap { $0 }
        )
        let snapshot = DiscoveryCurationSnapshot(
            version: 1,
            updatedAt: discoveryCurationUpdatedAt,
            studiosAt: discoveryCurationStudiosAt,
            creatorsAt: discoveryCurationCreatorsAt,
            darkHorseIDs: persistedDarkHorseIDs,
            collectionItems: curatedCollectionItems,
            studioItems: curatedStudioItems,
            rankingItems: curatedRankingItems,
            creatorAvatars: curatedCreatorAvatars.mapValues(\.absoluteString),
            subjects: catalogSubjects.filter { ids.contains($0.key) },
            source: discoveryCurationLoadedSource ?? catalogReadIdentity
        )
        contentStore.write(snapshot, key: Self.curationSnapshotKey)
    }

    private func discoveryCurationFreshness(at now: Date, source: String) -> (core: Bool, studios: Bool, creators: Bool) {
        let sameSource = discoveryCurationLoadedSource == nil || discoveryCurationLoadedSource == source
        let rankingsCovered = DiscoveryCuration.rankings.allSatisfy {
            !(curatedRankingItems[$0.id] ?? []).isEmpty
        }
        let featuredCovered = DiscoveryCuration.featuredCollections(at: now, limit: 6).allSatisfy {
            !(curatedCollectionItems[$0.id] ?? []).isEmpty
        }
        let coreFresh = sameSource
            && discoveryCurationUpdatedAt.map {
                let age = now.timeIntervalSince($0)
                return age >= 0 && age < Self.discoveryCurationCoreLifetime
            } == true
            && !curatedDarkHorseIDs.isEmpty
            && !curatedCollectionItems.isEmpty
            && rankingsCovered
            && featuredCovered
        let studiosFresh = sameSource
            && discoveryCurationStudiosAt.map {
                let age = now.timeIntervalSince($0)
                return age >= 0 && age < Self.discoveryCurationStudiosLifetime
            } == true
            && curatedStudioItems.count >= DiscoveryCuration.studios.count
        let creatorsFresh = sameSource
            && discoveryCurationCreatorsAt.map {
                let age = now.timeIntervalSince($0)
                return age >= 0 && age < Self.discoveryCurationCreatorsLifetime
            } == true
            && curatedCreatorAvatars.count >= DiscoveryCuration.creators.count
        return (coreFresh, studiosFresh, creatorsFresh)
    }

    func needsDiscoveryCurationRefresh(at now: Date = .now) -> Bool {
        guard !usesFixtures else { return false }
        if let retryAfter = discoveryCurationRetryAfter, retryAfter > now { return false }
        let fresh = discoveryCurationFreshness(at: now, source: catalogReadIdentity)
        return !fresh.core
    }

    func nextDiscoveryCurationRefreshDate(now: Date = .now) -> Date? {
        guard !usesFixtures else { return nil }
        if let retryAfter = discoveryCurationRetryAfter { return retryAfter }
        return discoveryCurationUpdatedAt?.addingTimeInterval(Self.discoveryCurationCoreLifetime)
    }

    func refreshDiscoveryCuration(force: Bool = false, includeExtended: Bool = true) async {
        if usesFixtures {
            installDiscoveryCurationFixtures()
            return
        }
        guard hubURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || configuredHubURL != nil else { return }

        if let active = discoveryCurationTask {
            let token = discoveryCurationTaskID
            let needsExtended = includeExtended && !discoveryCurationIncludesExtended
            await active.value
            if discoveryCurationTaskID == token {
                discoveryCurationTask = nil
                discoveryCurationTaskID = nil
            }
            guard needsExtended, !Task.isCancelled else { return }
            // An approaching lower shelf may have joined a core-only pass.
            if discoveryCurationTask != nil { return }
        }

        let now = Date.now
        if !force, let retryAfter = discoveryCurationRetryAfter, retryAfter > now {
            return
        }

        let source = catalogReadIdentity
        let freshness = discoveryCurationFreshness(at: now, source: source)
        let coreFresh = !force && freshness.core
        let recentlyAttempted = lastExtendedCurationAttempt.map {
            $0.source == source && now.timeIntervalSince($0.time) < 60
        } ?? false
        let loadExtended = includeExtended && (force || !recentlyAttempted)
        let studiosFresh = !loadExtended || (!force && freshness.studios)
        let creatorsFresh = !loadExtended || (!force && freshness.creators)

        if coreFresh && studiosFresh && creatorsFresh { return }

        let bypassCache = force || discoveryCurationFailures > 0
        discoveryCurationGeneration += 1
        let generation = discoveryCurationGeneration
        let taskToken = UUID()
        discoveryCurationTaskID = taskToken
        discoveryCurationIncludesExtended = loadExtended
        if loadExtended { lastExtendedCurationAttempt = (source, now) }
        let task = Task(priority: .utility) { @MainActor [weak self] in
            guard let self else { return }
            await self.performRefreshDiscoveryCuration(
                source: source,
                generation: generation,
                coreFresh: coreFresh,
                studiosFresh: studiosFresh,
                creatorsFresh: creatorsFresh,
                bypassCache: bypassCache,
                now: now
            )
        }
        discoveryCurationTask = task
        await task.value
        if discoveryCurationTaskID == taskToken {
            discoveryCurationTask = nil
            discoveryCurationTaskID = nil
        }
    }

    private func performRefreshDiscoveryCuration(
        source: String,
        generation: Int,
        coreFresh: Bool,
        studiosFresh: Bool,
        creatorsFresh: Bool,
        bypassCache: Bool,
        now: Date
    ) async {
        let client = catalogClient
        curationLoading = true
        defer {
            if generation == discoveryCurationGeneration {
                curationLoading = false
            }
        }

        if !coreFresh {
            let excluded = Set(catalogPopular.prefix(10))
            let featured = DiscoveryCuration.featuredCollections(at: now, limit: 6)
            var nextDarkHorses = curatedDarkHorseIDs
            var nextCollections = curatedCollectionItems
            var refreshedCollectionIDs = Set<String>()
            var nextRankings = curatedRankingItems
            var coreFetchedAny = false

            if let page = try? await client.discoverySearch(DiscoveryCuration.darkHorseQuery(at: now), offset: 0, limit: 30, force: bypassCache),
               !Task.isCancelled, generation == discoveryCurationGeneration, source == catalogReadIdentity {
                let picked = DiscoveryCuration.filterDarkHorses(page.data, excluding: excluded, at: now, limit: 10)
                if !picked.isEmpty {
                    mergeCatalog(picked)
                    nextDarkHorses = picked.map { "bgm-\($0.id)" }
                    if curatedDarkHorseIDs.isEmpty { curatedDarkHorseIDs = nextDarkHorses }
                    coreFetchedAny = true
                }
            }

            for start in stride(from: 0, to: featured.count, by: 2) {
                let batch = Array(featured.dropFirst(start).prefix(2))
                let results = await withTaskGroup(of: (String, [CatalogSubject]).self) { group in
                    for collection in batch {
                        group.addTask {
                            let pages = collection.wantsExtraPages ? 5 : 1
                            let outcome = await pagedDiscoveryMatches(
                                client: client,
                                query: collection.query,
                                force: bypassCache,
                                maxPages: pages,
                                target: 12
                            ) { page in
                                DiscoveryCuration.previewEntries(page, for: collection, limit: 12)
                            }
                            let entries = collection.minimumTagCount == nil
                                ? outcome.entries
                                : DiscoveryCuration.previewEntries(outcome.entries, for: collection, limit: 12)
                            return (collection.id, entries)
                        }
                    }
                    var collected: [(String, [CatalogSubject])] = []
                    for await pair in group { collected.append(pair) }
                    return collected
                }
                guard !Task.isCancelled, generation == discoveryCurationGeneration, source == catalogReadIdentity else { return }
                mergeCatalog(results.flatMap(\.1))
                for (id, entries) in results where !entries.isEmpty {
                    nextCollections[id] = entries.map { "bgm-\($0.id)" }
                    refreshedCollectionIDs.insert(id)
                    coreFetchedAny = true
                }
            }

            let rankings = DiscoveryCuration.rankings
            for start in stride(from: 0, to: rankings.count, by: 2) {
                let batch = Array(rankings.dropFirst(start).prefix(2))
                let results = await withTaskGroup(of: (String, [CatalogSubject]).self) { group in
                    for ranking in batch {
                        group.addTask {
                            let outcome = await pagedDiscoveryMatches(
                                client: client,
                                query: ranking.query(at: now),
                                force: bypassCache,
                                maxPages: ranking.needsWiderScan ? 4 : 1,
                                target: 15
                            ) { page in
                                DiscoveryCuration.rankingEntries(page, for: ranking, limit: 15)
                            }
                            return (ranking.id, outcome.entries)
                        }
                    }
                    var collected: [(String, [CatalogSubject])] = []
                    for await pair in group { collected.append(pair) }
                    return collected
                }
                guard !Task.isCancelled, generation == discoveryCurationGeneration, source == catalogReadIdentity else { return }
                mergeCatalog(results.flatMap(\.1))
                for (id, entries) in results where !entries.isEmpty {
                    nextRankings[id] = entries.map { "bgm-\($0.id)" }
                    coreFetchedAny = true
                }
            }

            guard !Task.isCancelled, generation == discoveryCurationGeneration, source == catalogReadIdentity else { return }
            if coreFetchedAny {
                curatedDarkHorseIDs = nextDarkHorses
                // Commit only this pass's collections. The「全部策展特辑」page may
                // fill other cards' previews while the refresh is in flight; a
                // whole-dictionary assignment would revert them to the copy
                // taken at the start of this refresh.
                for id in refreshedCollectionIDs {
                    curatedCollectionItems[id] = nextCollections[id]
                }
                curatedRankingItems = nextRankings
                discoveryCurationUpdatedAt = .now
                discoveryCurationLoadedSource = source
                discoveryCurationFailures = 0
                discoveryCurationRetryAfter = nil
                persistDiscoveryCuration()
                persistCatalog()
            } else {
                discoveryCurationFailures += 1
                discoveryCurationRetryAfter = Date().addingTimeInterval(
                    ContentResource.retryDelay(failures: discoveryCurationFailures)
                )
            }
        }

        if !studiosFresh {
            let studios = DiscoveryCuration.studios
            var nextStudios = curatedStudioItems
            var studiosFetchedAny = false
            for start in stride(from: 0, to: studios.count, by: 2) {
                let batch = Array(studios.dropFirst(start).prefix(2))
                let results = await withTaskGroup(of: (String, [CatalogSubject]).self) { group in
                    for studio in batch {
                        group.addTask {
                            let page = try? await client.discoverySearch(studio.query(sort: .score, at: now), offset: 0, limit: 8, force: bypassCache)
                            let valid = (page?.data ?? []).filter { $0.type == 2 && $0.nsfw != true && $0.id > 0 }
                            return (studio.id, Array(valid.prefix(6)))
                        }
                    }
                    var collected: [(String, [CatalogSubject])] = []
                    for await pair in group { collected.append(pair) }
                    return collected
                }
                guard !Task.isCancelled, generation == discoveryCurationGeneration, source == catalogReadIdentity else { return }
                mergeCatalog(results.flatMap(\.1))
                for (id, entries) in results where !entries.isEmpty {
                    nextStudios[id] = entries.map { "bgm-\($0.id)" }
                    studiosFetchedAny = true
                }
            }
            guard !Task.isCancelled, generation == discoveryCurationGeneration, source == catalogReadIdentity else { return }
            if studiosFetchedAny {
                curatedStudioItems = nextStudios
                discoveryCurationStudiosAt = .now
                discoveryCurationLoadedSource = source
                if coreFresh {
                    discoveryCurationFailures = 0
                    discoveryCurationRetryAfter = nil
                }
                persistDiscoveryCuration()
                persistCatalog()
            } else if coreFresh {
                discoveryCurationFailures += 1
                discoveryCurationRetryAfter = Date().addingTimeInterval(
                    ContentResource.retryDelay(failures: discoveryCurationFailures)
                )
            }
        }

        if !creatorsFresh {
            let creators = DiscoveryCuration.creators
            var nextAvatars = curatedCreatorAvatars
            var creatorsFetchedAny = false
            for start in stride(from: 0, to: creators.count, by: 3) {
                let batch = Array(creators.dropFirst(start).prefix(3))
                let results = await withTaskGroup(of: (Int, URL?, Bool).self) { group in
                    for creator in batch {
                        group.addTask {
                            let detail = try? await client.personDetail(creator.personID, character: false, force: bypassCache)
                            let raw = detail?.images?.large ?? detail?.images?.medium ?? detail?.images?.small ?? creator.defaultAvatarURL
                            return (creator.personID, raw.flatMap { URL(string: $0) }, detail != nil)
                        }
                    }
                    var collected: [(Int, URL?, Bool)] = []
                    for await entry in group { collected.append(entry) }
                    return collected
                }
                guard !Task.isCancelled, generation == discoveryCurationGeneration, source == catalogReadIdentity else { return }
                for (id, url, fetched) in results {
                    if let url {
                        nextAvatars[id] = bangumiRoutePolicy.imageURL(url.absoluteString) ?? url
                    }
                    if fetched { creatorsFetchedAny = true }
                }
            }
            guard !Task.isCancelled, generation == discoveryCurationGeneration, source == catalogReadIdentity else { return }
            if creatorsFetchedAny {
                curatedCreatorAvatars = nextAvatars
                discoveryCurationCreatorsAt = .now
                discoveryCurationLoadedSource = source
                if coreFresh && studiosFresh {
                    discoveryCurationFailures = 0
                    discoveryCurationRetryAfter = nil
                }
                persistDiscoveryCuration()
            } else if coreFresh && studiosFresh {
                discoveryCurationFailures += 1
                discoveryCurationRetryAfter = Date().addingTimeInterval(
                    ContentResource.retryDelay(failures: discoveryCurationFailures)
                )
            }
        }
    }

    func installDiscoveryCurationFixtures() {
        let pool = library.subjects.isEmpty ? library.seasonPicks : library.subjects
        guard !pool.isEmpty else { return }
        for subject in pool where catalogSubjects[subject.id] == nil {
            catalogSubjects[subject.id] = subject
        }

        func rotatedIDs(offset: Int, count: Int) -> [String] {
            (0..<count).map { index in
                pool[(offset + index) % pool.count].id
            }
        }

        if curatedDarkHorseIDs.isEmpty {
            curatedDarkHorseIDs = rotatedIDs(offset: 1, count: min(8, pool.count))
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--demo-dark-horse-artwork") {
                let ids = ["demo-subject-12", "demo-subject-02", "demo-subject-07"]
                curatedDarkHorseIDs = ids.filter { catalogSubjects[$0] != nil }
            }
            #endif
        }
        if curatedCollectionItems.isEmpty {
            for (idx, collection) in DiscoveryCuration.allCollections(at: .now).enumerated() {
                curatedCollectionItems[collection.id] = rotatedIDs(offset: idx, count: min(10, pool.count))
            }
        }
        if curatedStudioItems.isEmpty {
            for (idx, studio) in DiscoveryCuration.studios.enumerated() {
                curatedStudioItems[studio.id] = rotatedIDs(offset: idx * 2, count: min(6, pool.count))
            }
        }
        if curatedRankingItems.isEmpty {
            for (idx, ranking) in DiscoveryCuration.rankings.enumerated() {
                curatedRankingItems[ranking.id] = rotatedIDs(offset: idx * 3, count: min(15, pool.count))
            }
        }
        if personalShelfPeekIDs.isEmpty, let first = pool.last {
            for kind in PersonalDiscovery.personalKinds {
                personalShelfPeekIDs[kind] = first.id
            }
        }
    }

    // MARK: - Collection Card Previews

    /// The scheduling refresh only warms the featured row, so
    /// every other「全部策展特辑」card used to render a bare tint block. Opening
    /// that page fills each missing card with one bounded search of its own
    /// rule; results land in `curatedCollectionItems` so the banner backdrop
    /// and poster stack are real entries the collection detail page would show.
    func loadCollectionPreviewsIfNeeded() async {
        guard !usesFixtures else { return }
        guard hubURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || configuredHubURL != nil else { return }
        if let active = collectionPreviewTask {
            await active.value
            return
        }

        let now = Date.now
        let pending = DiscoveryCuration.allCollections(at: now).filter { collection in
            guard (curatedCollectionItems[collection.id] ?? []).count < 3 else { return false }
            guard let attempted = collectionPreviewAttempts[collection.id] else { return true }
            return now.timeIntervalSince(attempted) >= Self.collectionPreviewAttemptLifetime
        }
        guard !pending.isEmpty else { return }

        let source = catalogReadIdentity
        let token = UUID()
        collectionPreviewTaskID = token
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.fetchCollectionPreviews(pending, source: source)
        }
        collectionPreviewTask = task
        await task.value
        if collectionPreviewTaskID == token {
            collectionPreviewTask = nil
            collectionPreviewTaskID = nil
        }
    }

    private func fetchCollectionPreviews(_ collections: [DiscoveryEditorialCollection], source: String) async {
        let client = catalogClient
        var fetchedAny = false
        for start in stride(from: 0, to: collections.count, by: 3) {
            let batch = Array(collections.dropFirst(start).prefix(3))
            let results = await withTaskGroup(of: CollectionPreviewResult.self) { group in
                for collection in batch {
                    group.addTask {
                        let outcome = await pagedDiscoveryMatches(
                            client: client,
                            query: collection.query,
                            maxPages: collection.wantsExtraPages ? 5 : 1,
                            target: 6
                        ) { page in
                            DiscoveryCuration.previewEntries(page, for: collection, limit: 6)
                        }
                        let entries = collection.minimumTagCount == nil
                            ? outcome.entries
                            : DiscoveryCuration.previewEntries(outcome.entries, for: collection, limit: 6)
                        return CollectionPreviewResult(id: collection.id, entries: entries, answered: outcome.answered)
                    }
                }
                var collected: [CollectionPreviewResult] = []
                for await result in group { collected.append(result) }
                return collected
            }
            guard source == catalogReadIdentity else { return }
            mergeCatalog(results.filter(\.answered).flatMap(\.entries))
            for result in results {
                // A transport failure retries on the next visit (the client's
                // cache backs off); an answered search with no qualifying
                // entries is throttled so re-entry does not hammer it.
                guard result.answered else { continue }
                collectionPreviewAttempts[result.id] = .now
                guard !result.entries.isEmpty else { continue }
                var seen = Set<String>()
                curatedCollectionItems[result.id] = result.entries
                    .map { "bgm-\($0.id)" }
                    .filter { seen.insert($0).inserted }
                fetchedAny = true
            }
        }
        guard fetchedAny else { return }
        discoveryCurationLoadedSource = discoveryCurationLoadedSource ?? source
        persistDiscoveryCuration()
        persistCatalog()
    }

    // MARK: - Section View Models

    var discoverSchedule: (title: String, isPersonal: Bool, items: [DiscoveryScheduleItem]) {
        var days: [Int: [Subject]] = [:]
        if usesFixtures {
            for subject in library.subjects {
                let day = (1...7).contains(subject.weekday) ? subject.weekday : DiscoveryPolicy.calendar.component(.weekday, from: .now)
                days[day, default: []].append(subject)
            }
            if days.isEmpty {
                let today = DiscoveryPolicy.calendar.component(.weekday, from: .now)
                days[today] = library.seasonPicks
            }
        } else {
            for (weekday, ids) in catalogDays {
                days[weekday] = ids.compactMap { subject(id: $0) }
            }
        }
        // Personal schedule follows active "在看" entries only; "想看" is
        // surfaced separately via `discoverWishAlerts`.
        let followed = Set(allFollowedSubjects.filter { calendarIsFollowed($0) }.map(\.id))
        let now = Date.now
        let cal = DiscoveryPolicy.calendar
        let todayWeekday = cal.component(.weekday, from: now)
        let tomorrowDate = cal.date(byAdding: .day, value: 1, to: now) ?? now
        let tomorrowWeekday = cal.component(.weekday, from: tomorrowDate)
        var times: [String: String] = [:]
        var sortMinutes: [String: Int] = [:]

        // Process tomorrow first so today's slot wins if a subject ever appears in both.
        let orderedWeekdays = [tomorrowWeekday, todayWeekday]
        for weekday in orderedWeekdays {
            guard let list = days[weekday] else { continue }
            // `catalogDays` uses Apple weekday (1=Sun..7=Sat); `BgmlistAiring` uses ISO (1=Mon..7=Sun).
            let bgmWeekday = ((weekday + 5) % 7) + 1
            for subject in list {
                if let airing = calendarAirings[subject.bgmSubjectId] {
                    let clock = airing.shortLabel(for: bgmWeekday)
                    if !clock.isEmpty {
                        times[subject.id] = clock
                        sortMinutes[subject.id] = airing.sortMinutes(for: bgmWeekday)
                    }
                } else if !subject.broadcastTime.isEmpty && subject.broadcastTime != "时间未公布" {
                    times[subject.id] = subject.broadcastTime
                }
            }
        }
        return DiscoveryCuration.buildScheduleItems(
            days: days,
            followedIDs: followed,
            times: times,
            sortMinutes: sortMinutes,
            now: now
        )
    }

    var discoverWishAlerts: [DiscoveryWishAlert] {
        let wished = allFollowedSubjects.filter { resolvedFollowState(for: $0.id) == .planned }
        let today = DiscoveryPolicy.calendar.component(.weekday, from: .now)
        let todayIDs = Set(usesFixtures ? library.todayEntries.map(\.subject.id) : (catalogDays[today] ?? []))
        let seasonStart = DiscoveryPolicy.quarter(.now).start
        return DiscoveryCuration.buildWishAlerts(wishSubjects: wished, todayCalendarIDs: todayIDs, seasonStart: seasonStart, at: .now)
    }

    var discoverDarkHorses: [Subject] {
        let resolved = curatedDarkHorseIDs.compactMap { subject(id: $0) ?? catalogSubjects[$0] }
        if !resolved.isEmpty { return resolved }
        if usesFixtures { return Array(library.subjects.dropFirst(1).prefix(8)) }
        return []
    }

    var discoverEditorialCollections: [(collection: DiscoveryEditorialCollection, subjects: [Subject])] {
        let featured = DiscoveryCuration.featuredCollections(at: .now, limit: 6)
        let fallbackPool = Array((popularSubjects + seasonPicks + library.subjects).prefix(6))
        return featured.compactMap { collection in
            let ids = curatedCollectionItems[collection.id] ?? []
            let subjects = ids.compactMap { subject(id: $0) ?? catalogSubjects[$0] }
            let resolved = subjects.isEmpty && usesFixtures ? fallbackPool : subjects
            guard !resolved.isEmpty else { return nil }
            return (collection, resolved)
        }
    }

    var discoverStudios: [(studio: DiscoveryStudio, subjects: [Subject])] {
        DiscoveryCuration.studios.compactMap { studio in
            let ids = curatedStudioItems[studio.id] ?? []
            let subjects = ids.compactMap { subject(id: $0) ?? catalogSubjects[$0] }
            guard !subjects.isEmpty else { return nil }
            return (studio, subjects)
        }
    }

    var discoverRankings: [(ranking: DiscoveryRanking, subjects: [Subject])] {
        DiscoveryCuration.rankings.compactMap { ranking in
            let ids = curatedRankingItems[ranking.id] ?? []
            let subjects = ids.compactMap { subject(id: $0) ?? catalogSubjects[$0] }
            guard !subjects.isEmpty else { return nil }
            return (ranking, subjects)
        }
    }

    var discoverGenres: [(genre: DiscoveryGenreEntry, posters: [URL])] {
        let libraryCount = library.subjects.count
        if let cached = cachedDiscoverGenres,
           cached.catalogVersion == catalogSubjectsMutationVersion,
           cached.libraryCount == libraryCount,
           cached.usesFixtures == usesFixtures {
            return cached.value
        }
        let loaded = Array(catalogSubjects.values) + library.subjects
        let result = DiscoveryCuration.genres.map { genre in
            let posters = DiscoveryCuration.genrePosterURLs(for: genre.tag, from: loaded, limit: 3)
            return (genre, posters)
        }
        cachedDiscoverGenres = (catalogSubjectsMutationVersion, libraryCount, usesFixtures, result)
        return result
    }

    var discoverCreators: [(creator: DiscoveryCreator, avatarURL: URL?)] {
        DiscoveryCuration.creators.map { creator in
            if usesFixtures {
                return (creator, nil)
            }
            let raw = curatedCreatorAvatars[creator.personID]?.absoluteString ?? creator.defaultAvatarURL
            let routed = raw.flatMap { bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
            return (creator, routed)
        }
    }

    /// Personal shelves rendered in Layer 3 (deduped against Hero/Schedule; paired with honest public fallbacks).
    var discoverPersonalShelves: [DiscoveryShelf] {
        let home = discoveryHomepage
        var rows: [DiscoveryShelf] = []
        let hasPersonal = !personalInterestProfile().isEmpty || usesFixtures
        if !hasPersonal {
            for kind in [DiscoveryKind.season, .completed] {
                guard let shelf = home.first(where: { $0.kind == kind }), !shelf.picks.isEmpty else { continue }
                let displayTitle = kind == .season ? "本季口碑新番" : "近期高分完结"
                rows.append(DiscoveryShelf(kind: shelf.kind, title: displayTitle, day: shelf.day, picks: shelf.picks))
            }
            return rows
        }

        for kind in [DiscoveryKind.seedForYou, .seedForYouB] {
            guard let shelf = home.first(where: { $0.kind == kind }), !shelf.picks.isEmpty else { continue }
            rows.append(shelf)
        }

        if let seasonTaste = home.first(where: { $0.kind == .seasonTaste }), !seasonTaste.picks.isEmpty {
            let displayTitle = seasonTaste.title == "本季新番" ? "本季口碑新番" : "本季与你合拍"
            rows.append(DiscoveryShelf(kind: seasonTaste.kind, title: displayTitle, day: seasonTaste.day, picks: seasonTaste.picks))
        } else if let publicSeason = home.first(where: { $0.kind == .season }), !publicSeason.picks.isEmpty {
            rows.append(DiscoveryShelf(kind: publicSeason.kind, title: "本季口碑新番", day: publicSeason.day, picks: publicSeason.picks))
        }

        if let binge = home.first(where: { $0.kind == .forYouHighRated }), !binge.picks.isEmpty {
            let displayTitle = binge.title == "高分经典" ? "近期高分完结" : "一口气刷完 · 你的菜"
            rows.append(DiscoveryShelf(kind: binge.kind, title: displayTitle, day: binge.day, picks: binge.picks))
        } else if let publicCompleted = home.first(where: { $0.kind == .completed }), !publicCompleted.picks.isEmpty {
            rows.append(DiscoveryShelf(kind: publicCompleted.kind, title: "近期高分完结", day: publicCompleted.day, picks: publicCompleted.picks))
        }
        return rows
    }

    var discoverChangeTasteShelf: DiscoveryShelf? {
        let home = discoveryHomepage
        return home.first { $0.kind == .changeTaste } ?? home.first { $0.kind == .overlooked }
    }

    func fullPersonalShelf(for kind: DiscoveryKind) -> DiscoveryShelf? {
        discoveryShelves.first { $0.kind == kind }
    }

    func personalShelfHasMore(_ kind: DiscoveryKind) -> Bool {
        guard kind.isPersonal else { return true }
        guard kind != .todayForYou else { return false }
        guard let full = fullPersonalShelf(for: kind) else { return false }
        let fullIDs = Set(full.picks.compactMap { (subject(id: $0.subjectID) ?? catalogSubjects[$0.subjectID])?.id })
        let displayed = discoveryHomepage.first { $0.kind == kind }?
            .picks.compactMap { (subject(id: $0.subjectID) ?? catalogSubjects[$0.subjectID])?.id } ?? []
        return fullIDs.count > Set(displayed).count
    }

    func discoveryPeekSubject(for kind: DiscoveryKind) -> Subject? {
        guard personalShelfHasMore(kind), let id = personalShelfPeekIDs[kind] else { return nil }
        return subject(id: id) ?? catalogSubjects[id]
    }

    func openCatalogWithGenre(
        _ tag: String,
        form: CatalogLibraryForm? = nil,
        sort: CatalogLibrarySort = .heat
    ) {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let resolvedSort: CatalogLibrarySort = sort == .latest ? .heat : sort
        catalogPath = []
        catalogBrowser.apply(CatalogLibraryQuery(form: form, tag: trimmed, sort: resolvedSort))
        selectedTab = .catalog
    }

    func openCatalogWithYear(
        _ year: Int,
        season: CatalogLibrarySeason? = nil,
        sort: CatalogLibrarySort = .heat
    ) {
        guard CatalogLibraryQuery.validYears.contains(year) else { return }
        catalogPath = []
        catalogBrowser.apply(CatalogLibraryQuery(year: year, season: season, sort: sort))
        selectedTab = .catalog
    }

    func openQuickExplore(_ item: SearchQuickExploreItem) {
        switch item.action {
        case .year(let year):
            openCatalogWithYear(year)
        case .tag(let tag):
            openTagSearch(tag)
        }
    }

    func openSearchBrowseShortcut(_ shortcut: SearchBrowseShortcut) {
        switch shortcut.action {
        case .year(let year, let season):
            openCatalogWithYear(year, season: season)
        case .tag(let tag):
            openTagSearch(tag)
        }
    }

    func pickDiscoveryRandomBox(excluding lastID: String? = nil) -> DiscoveryRandomPick? {
        let poolIDs = discoveryHomepage.flatMap(\.picks).map(\.subjectID)
            + curatedDarkHorseIDs
            + curatedCollectionItems.values.flatMap { $0 }
            + catalogPopular
            + catalogPicks
        var pool = Array(Set(poolIDs)).compactMap { subject(id: $0) ?? catalogSubjects[$0] }
        if pool.isEmpty, usesFixtures {
            pool = library.subjects
        }
        let owned = Set(followOverrides.keys).union(accountCollectionIDs)
        return DiscoveryCuration.pickRandomBox(pool: pool, excluded: owned, lastID: lastID)
    }

    func setDiscoverySectionVisible(_ section: DiscoverySectionID, _ visible: Bool) {
        discoverySectionLayout.setVisible(section, visible)
        guard !usesFixtures else { return }
        if let data = try? JSONEncoder().encode(discoverySectionLayout) {
            defaults.set(data, forKey: "doki.discover.layout.v1")
        }
    }

    func resetDiscoveryLayout() {
        discoverySectionLayout.reset()
        guard !usesFixtures else { return }
        defaults.removeObject(forKey: "doki.discover.layout.v1")
    }
}

/// Shared secondary destination browser for curated collections, studios, rankings, dark horses, and personal shelves.
@MainActor
@Observable
public final class DiscoveryDestinationBrowseModel {
    public enum Destination: Hashable, Sendable {
        case collection(String)
        case studio(String)
        case ranking(String)
        case darkHorses
        case personalShelf(String)
    }

    public let destination: Destination
    public private(set) var title: String
    public private(set) var subtitle: String
    public private(set) var accentHex: String
    public private(set) var rawSubjects: [Subject] = []
    public private(set) var isLoading = false
    public private(set) var hasMore = true
    public private(set) var hasLoadedPage = false
    public private(set) var error: String?

    public var studioSort: DiscoveryStudioSort = .score
    public var hideFollowed: Bool = false

    public var showsSortMenu: Bool {
        if case .studio = destination { return true }
        return false
    }

    public var showsRankBadges: Bool {
        if case .ranking = destination { return true }
        return false
    }

    public var displayedSubjects: [Subject] {
        guard hideFollowed else { return rawSubjects }
        return rawSubjects.filter { subject in
            app.followOverrides[subject.id] == nil && !app.accountCollectionIDs.contains(subject.id)
        }
    }

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var offset = 0
    @ObservationIgnored private var seenIDs = Set<String>()
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var totalAvailable: Int?

    public init(app: AppModel, destination: Destination) {
        self.app = app
        self.destination = destination

        switch destination {
        case .collection(let id):
            let col = DiscoveryCuration.collection(id: id)
            self.title = col?.title ?? "策展特辑"
            self.subtitle = col?.subtitle ?? ""
            self.accentHex = col?.accentHex ?? "FB7299"
            let initialIDs = app.curatedCollectionItems[id] ?? []
            self.rawSubjects = initialIDs.compactMap { app.subject(id: $0) ?? app.catalogSubjects[$0] }
        case .studio(let id):
            let studio = DiscoveryCuration.studio(id: id)
            self.title = studio?.name ?? "动画厂牌"
            self.subtitle = studio?.tagline ?? ""
            self.accentHex = studio?.accentHex ?? "3B82F6"
            let initialIDs = app.curatedStudioItems[id] ?? []
            self.rawSubjects = initialIDs.compactMap { app.subject(id: $0) ?? app.catalogSubjects[$0] }
        case .ranking(let id):
            let ranking = DiscoveryCuration.ranking(id: id)
            self.title = ranking?.title ?? "殿堂榜单"
            self.subtitle = ranking?.subtitle ?? ""
            self.accentHex = ranking?.accentHex ?? "F59E0B"
            let initialIDs = app.curatedRankingItems[id] ?? []
            self.rawSubjects = initialIDs.compactMap { app.subject(id: $0) ?? app.catalogSubjects[$0] }
        case .darkHorses:
            self.title = "本周口碑黑马"
            self.subtitle = "近半年开播、评分 7.4+ 的高口碑热作"
            self.accentHex = "10B981"
            self.rawSubjects = app.discoverDarkHorses
        case .personalShelf(let rawKind):
            let kind = DiscoveryKind(rawValue: rawKind) ?? .seedForYou
            let displayShelf = app.discoverPersonalShelves.first { $0.kind == kind }
                ?? (app.discoverChangeTasteShelf?.kind == kind ? app.discoverChangeTasteShelf : nil)
                ?? app.discoveryHomepage.first { $0.kind == kind }
            let fullShelf = app.fullPersonalShelf(for: kind) ?? displayShelf
            self.title = displayShelf?.title ?? fullShelf?.title ?? kind.title
            self.subtitle = "根据你的收藏与口味推荐"
            self.accentHex = "FB7299"
            self.rawSubjects = fullShelf?.picks.compactMap { app.subject(id: $0.subjectID) ?? app.catalogSubjects[$0.subjectID] } ?? []
            self.hasMore = false
            self.hasLoadedPage = true
        }

        var unique: [Subject] = []
        var uniqueIDs = Set<String>()
        for subject in rawSubjects where uniqueIDs.insert(subject.id).inserted {
            unique.append(subject)
        }
        self.rawSubjects = unique
        self.seenIDs = uniqueIDs
    }

    public func updateStudioSort(_ next: DiscoveryStudioSort) async {
        guard case .studio = destination, studioSort != next else { return }
        studioSort = next
        await reload()
    }

    public func reload() async {
        hasLoadedPage = false
        generation += 1
        offset = 0
        totalAvailable = nil
        error = nil
        if case .personalShelf = destination {
            hasMore = false
            return
        }
        hasMore = true
        rawSubjects = []
        seenIDs = []
        await loadMore()
    }

    public func loadInitialIfNeeded() async {
        guard !hasLoadedPage, hasMore, !isLoading else { return }
        await loadMore()
    }

    public func nearing(_ subjectID: String, columns: Int = 6) {
        let displayed = displayedSubjects
        let visibleCount = GridRowAlignment.visibleCount(
            totalCount: displayed.count,
            columns: columns,
            hasMore: hasMore
        )
        guard hasMore, !isLoading, error == nil,
              let idx = displayed.firstIndex(where: { $0.id == subjectID }),
              idx >= max(0, visibleCount - max(columns * 2, 6)) else { return }
        Task { await loadMore() }
    }

    public func loadMore() async {
        guard !isLoading, hasMore else { return }
        if app.usesFixtures {
            loadFixtures()
            return
        }
        guard let query = currentQuery() else {
            hasMore = false
            return
        }
        let token = generation
        isLoading = true
        error = nil
        defer {
            if token == generation { isLoading = false }
        }
        do {
            let limit = 24
            let page = try await app.catalogClient.discoverySearch(query, offset: offset, limit: limit)
            try Task.checkCancellation()
            guard token == generation else { return }
            hasLoadedPage = true
            offset += page.data.count
            let total = min(1000, max(0, page.total))
            totalAvailable = total
            hasMore = !page.data.isEmpty && offset < total

            let filtered = filterEntries(page.data)
            for entry in filtered {
                app.mergeCatalog(entry)
            }
            let appended = filtered.compactMap { entry -> Subject? in
                let id = "bgm-\(entry.id)"
                guard seenIDs.insert(id).inserted else { return nil }
                return app.catalogSubjects[id]
            }
            rawSubjects.append(contentsOf: appended)
        } catch is CancellationError {
        } catch {
            guard token == generation else { return }
            self.error = "暂时无法继续加载，请重试。"
        }
    }

    private func loadFixtures() {
        hasLoadedPage = true
        let pool = app.library.subjects.isEmpty ? app.library.seasonPicks : app.library.subjects
        guard !pool.isEmpty else { hasMore = false; return }
        var combined: [Subject] = rawSubjects
        var seen = Set(combined.map(\.id))
        for item in pool where seen.insert(item.id).inserted {
            combined.append(item)
        }
        if case .studio = destination, studioSort == .score {
            combined.sort { ($0.rating ?? 0) > ($1.rating ?? 0) }
        } else if case .studio = destination, studioSort == .latest {
            combined.sort { ($0.year, $0.id) > ($1.year, $1.id) }
        }
        rawSubjects = combined
        seenIDs = Set(combined.map(\.id))
        hasMore = false
    }

    private func currentQuery() -> DiscoveryQuery? {
        let now = Date.now
        switch destination {
        case .collection(let id):
            return DiscoveryCuration.collection(id: id, at: now)?.query
        case .studio(let id):
            return DiscoveryCuration.studio(id: id)?.query(sort: studioSort, at: now)
        case .ranking(let id):
            return DiscoveryCuration.ranking(id: id)?.query(at: now)
        case .darkHorses:
            return DiscoveryCuration.darkHorseQuery(at: now)
        case .personalShelf:
            return nil
        }
    }

    private func filterEntries(_ entries: [CatalogSubject]) -> [CatalogSubject] {
        let valid = entries.filter { $0.type == 2 && $0.nsfw != true && $0.id > 0 }
        switch destination {
        case .collection(let id):
            guard let collection = DiscoveryCuration.collection(id: id) else { return valid }
            return DiscoveryCuration.previewEntries(valid, for: collection, limit: valid.count)
        case .ranking(let id):
            guard let ranking = DiscoveryCuration.ranking(id: id) else { return valid }
            return DiscoveryCuration.rankingEntries(valid, for: ranking, limit: valid.count)
        default:
            return valid
        }
    }
}
