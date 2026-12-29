import Foundation
import DokiCore

public extension AppModel {
    var storageNamespace: String {
        let key = "doki.storage.namespace.v1"
        if let existing = defaults.string(forKey: key), !existing.isEmpty { return existing }
        let created = UUID().uuidString
        defaults.set(created, forKey: key)
        return created
    }
    var contentStore: ContentSnapshotStore {
        if let store = storedContentStore { return store }
        let store = ContentSnapshotStore(namespace: storageNamespace)
        storedContentStore = store
        return store
    }
    var catalogDB: DokiCatalogDB {
        if let db = storedCatalogDB { return db }
        let db = DokiCatalogDB(namespace: storageNamespace)
        storedCatalogDB = db
        return db
    }
    var userDB: DokiUserDB {
        if let db = storedUserDB { return db }
        let db = DokiUserDB(namespace: storageNamespace)
        storedUserDB = db
        return db
    }
    func restoreSearchHistory() { searchHistory = defaults.stringArray(forKey: "doki.searchHistory.v1") ?? [] }
    func rememberSearch(_ text: String) {
        let value = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        guard !value.isEmpty else { return }
        searchHistoryPersistTask?.cancel()
        searchHistory.removeAll { $0 == value }; searchHistory.insert(value, at: 0)
        searchHistory = Array(searchHistory.prefix(20))
        defaults.set(searchHistory, forKey: "doki.searchHistory.v1")
        if !usesFixtures { markSearchHistoryPreferenceDirty() }
    }
    func recordLiveSearchQuery(_ text: String) {
        let value = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        guard !value.isEmpty else { return }
        let alreadyExisted = searchHistory.contains(value)
        if let provisional = activeSearchTypingHistoryEntry, provisional != value {
            searchHistory.removeAll { $0 == provisional }
        }
        searchHistory.removeAll { $0 == value }
        searchHistory.insert(value, at: 0)
        searchHistory = Array(searchHistory.prefix(20))
        activeSearchTypingHistoryEntry = alreadyExisted ? nil : value
        searchHistoryPersistTask?.cancel()
        searchHistoryPersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            self.defaults.set(self.searchHistory, forKey: "doki.searchHistory.v1")
        }
    }
    func commitSearchTypingSession() {
        activeSearchTypingHistoryEntry = nil
        if searchHistoryPersistTask != nil {
            searchHistoryPersistTask?.cancel()
            searchHistoryPersistTask = nil
            defaults.set(searchHistory, forKey: "doki.searchHistory.v1")
        }
    }
    func removeSearch(_ text: String?) {
        activeSearchTypingHistoryEntry = nil
        searchHistoryPersistTask?.cancel()
        searchHistoryPersistTask = nil
        if let text { searchHistory.removeAll { $0 == text } } else { searchHistory = [] }
        defaults.set(searchHistory, forKey: "doki.searchHistory.v1")
        if !usesFixtures {
            if searchHistory.isEmpty {
                markPreferenceDeleted(kind: .searchHistory, recordKey: "global")
                scheduleDebouncedPreferenceSync()
            } else {
                markSearchHistoryPreferenceDirty()
            }
        }
    }
    func refreshKey(_ resource: ContentResource, detailID: String? = nil) -> String {
        "doki.resource.v2|" + catalogReadIdentity + "|" + bangumiRouteMode.rawValue + "|" + bangumiCustomRoot + "|" + resource.rawValue + "|" + (detailID ?? (resource == .search ? searchQuery : ""))
    }
    private var visibleResources: [ContentResource] {
        switch selectedTab {
        case .discover: [.popular, .calendar, .recommendations]
        case .calendar: [.calendar]
        case .catalog: []
        case .library, .profile, .settings: [.account]
        case .search: searchQuery.isEmpty ? [] : [.search]
        }
    }
    var refreshNotice: String? {
        let failed = visibleResources.filter {
            $0 != .account && resourceFailures[refreshKey($0)] != nil
        }
        guard !failed.isEmpty else { return nil }
        let titles = failed.map { resource in
            switch resource {
            case .popular: "热播资料"
            case .calendar: "放送资料"
            case .recommendations: "推荐栏目"
            case .search: "搜索结果"
            case .detail: "条目资料"
            case .account: "账号资料"
            }
        }.joined(separator: "、")
        return "\(titles)暂时无法更新，将自动重试"
    }
    private func hasResource(_ resource: ContentResource, detailID: String?) -> Bool {
        switch resource {
        case .popular: !catalogPopular.isEmpty || pendingPopular != nil
        case .calendar: !catalogDays.isEmpty
        case .recommendations: !(pendingDiscoveryShelves ?? discoveryShelves).filter { $0.kind != .today }.isEmpty
        case .account: environment.credentialStore.bangumiToken == nil || accountStatus != nil
        case .search: completedSearchQuery == searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        case .detail: detailID.map { catalogEpisodes[$0] != nil } ?? false
        }
    }
    private func failedResource(_ resource: ContentResource, detailID: String?) -> Bool {
        switch resource {
        case .popular: popularError != nil
        case .calendar: catalogError != nil
        case .recommendations: discoveryError != nil
        case .account: accountError != nil
        case .search: searchError != nil
        case .detail: detailID.map { detailErrors[$0] != nil || creditErrors[$0] != nil } ?? false
        }
    }
    /// True while a lifecycle refresh for this resource is in flight (real network path).
    func isResourceRefreshing(_ resource: ContentResource, detailID: String? = nil) -> Bool {
        activeRefreshKeys.contains(refreshKey(resource, detailID: detailID))
    }
    func refreshResource(_ resource: ContentResource, detailID: String? = nil, force: Bool = false, now: Date = .now) async {
        guard !usesFixtures else { return }
        let source = catalogReadIdentity, key = refreshKey(resource, detailID: detailID)
        // A lifecycle check joins work already in flight; it never queues a second refresh.
        if let active = pageRefreshes[key] { await active.value; return }
        let previous = defaults.object(forKey: key) as? Date
        let recoveringFailure = resourceFailures[key] != nil || failedResource(resource, detailID: detailID)
        if !force, !recoveringFailure,
           hasResource(resource, detailID: detailID), resource.isFresh(previous, at: now) { return }
        if !force, let retry = resourceRetryAfter[key], retry > now { return }
        let revalidate = force || recoveringFailure
        let revision = UUID(); pageRefreshIDs[key] = revision
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let client = self.catalogClient
            let staleBefore = await client.staleReadCount(for: resource)
            await CatalogReadScope.$resource.withValue(resource) { @MainActor in
            switch resource {
            case .popular: await self.refreshPopular(revalidate: revalidate)
            case .calendar: await self.refreshCalendar(revalidate: revalidate)
            case .recommendations:
                // Give the already restored screen its first frame before enrichment work
                // on background/lifecycle refreshes; explicit force refreshes run immediately.
                if !force {
                    do { try await Task.sleep(for: .milliseconds(self.discoveryShelves.isEmpty ? 500 : 3000)) } catch { return }
                }
                await self.refreshDiscovery(force: true, publishImmediately: revalidate)
            case .account: await self.refreshAccount()
            case .search:
                await self.searchCatalog(revalidate: revalidate)
            case .detail:
                if let detailID { await self.loadDetail(detailID, force: revalidate) }
            }
            }
            guard source == self.catalogReadIdentity, !Task.isCancelled else { return }
            let stale = await client.staleReadCount(for: resource) > staleBefore
            if stale || self.failedResource(resource, detailID: detailID) {
                let count = (self.resourceFailures[key] ?? 0) + 1
                self.resourceFailures[key] = count
                self.resourceRetryAfter[key] = Date().addingTimeInterval(ContentResource.retryDelay(failures: count))
            } else {
                self.defaults.set(Date(), forKey: key)
                self.resourceFailures[key] = nil; self.resourceRetryAfter[key] = nil
            }
        }
        pageRefreshes[key] = task
        activeRefreshKeys.insert(key)
        await task.value
        if pageRefreshIDs[key] == revision {
            pageRefreshes[key] = nil
            pageRefreshIDs[key] = nil
            activeRefreshKeys.remove(key)
        }
    }
    func refreshCurrentPage(force: Bool = false, coldStart: Bool = false) async {
        let resources = visibleResources
        if coldStart {
            // Hero bandwidth first: finish popular/calendar before heavy enrichment.
            let primary = resources.filter { $0 != .recommendations }
            let deferred = resources.filter { $0 == .recommendations }
            await withTaskGroup(of: Void.self) { group in
                for resource in primary {
                    group.addTask { await self.refreshResource(resource, force: true) }
                }
            }
            await withTaskGroup(of: Void.self) { group in
                for resource in deferred {
                    group.addTask { await self.refreshResource(resource, force: force) }
                }
            }
            return
        }
        await withTaskGroup(of: Void.self) { group in
            for resource in resources {
                let revalidate = force
                group.addTask { await self.refreshResource(resource, force: revalidate) }
            }
        }
    }
    /// Connectivity restored: clear backoff on failed visible resources and force those only.
    /// Healthy fresh resources keep their TTL and are not fully revalidated.
    private func refreshAfterNetworkRecovery() async {
        let resources = visibleResources
        await withTaskGroup(of: Void.self) { group in
            for resource in resources {
                let key = refreshKey(resource)
                let failed = resourceFailures[key] != nil || failedResource(resource, detailID: nil)
                if failed {
                    resourceRetryAfter[key] = nil
                    group.addTask { await self.refreshResource(resource, force: true) }
                } else {
                    group.addTask { await self.refreshResource(resource, force: false) }
                }
            }
        }
    }
    func refreshAfterActivation(entering: Bool = true, recoveringNetwork: Bool = false) async {
        if isDiscoverFreshnessGating, !usesFixtures {
            armDiscoverFreshnessGateIfNeeded()
        }
        let coldStart = lifecycleRefreshSource != catalogReadIdentity
        lifecycleRefreshSource = catalogReadIdentity
        if coldStart, !usesFixtures {
            Task(priority: .utility) { await PublicArtworkMap.shared.warmUp() }
        }
        // Mark a genuine foreground entry; the personal rotation itself is
        // throttled in refreshPersonalDiscovery so tab switches and periodic
        // resource refreshes cannot reshuffle the seed rows.
        if entering {
            personalSeedNeedsRotate = true
        }
        if recoveringNetwork {
            discoveryCurationRetryAfter = nil
        }
        // Tab re-entry onto Discover with an empty stack is a safe publish point.
        // A stale browsingShelf flag from a previous visit must not block pending rows.
        if entering, selectedTab == .discover {
            if discoverPath.isEmpty { discoverBrowsingShelf = false }
            applyPendingDiscovery()
        }
        // Priority inversion fix: kick off SyncServer v2 pull + Bangumi outbox
        // immediately in parallel on foreground entry / network recovery so
        // "继续观看" reflects another device's playback before the user taps Play,
        // without blocking behind Discover/Calendar/Recommendations fetches.
        var activationSyncTask: Task<Void, Never>?
        if !usesFixtures && (entering || recoveringNetwork) {
            let shouldSyncServer = progressSyncConfig.isEnabled && progressSyncConfig.isConfigured && progressSyncUserKey != nil
            activationSyncTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let outboxTask = Task { @MainActor in await self.flushSyncIntents() }
                let serverTask = Task { @MainActor in
                    if shouldSyncServer {
                        await self.syncServerUnified(reason: .activation, suppressToast: true)
                    }
                }
                await outboxTask.value
                await serverTask.value
            }
        }
        if recoveringNetwork {
            await refreshAfterNetworkRecovery()
        } else {
            await refreshCurrentPage(coldStart: coldStart)
        }
        if selectedTab != .library && selectedTab != .profile && selectedTab != .settings {
            await refreshResource(.account, force: coldStart || recoveringNetwork)
        }
        if let activationSyncTask {
            await activationSyncTask.value
        } else {
            await flushSyncIntents()
        }
        if playerRoute == nil, case .subject(let id) = selectedNavigationPath.last {
            await refreshResource(.detail, detailID: id, force: recoveringNetwork)
        }
        updateDiscoveryToday()
        if !usesFixtures && (entering || recoveringNetwork) && playerRoute == nil {
            Task(priority: .utility) { [weak self] in
                guard let self else { return }
                await self.loadCalendarTimes(force: false)
                await self.verifyFollowedCalendarCompletion()
            }
        }
        if (entering || recoveringNetwork), playerRoute == nil, selectedTab == .discover || selectedTab == .profile {
            Task(priority: .utility) { [weak self] in await self?.refreshContinueWatchingChapters() }
        }
        if selectedTab == .discover, !usesFixtures {
            if entering, personalSeedNeedsRotate, personalRotationIsDue(), !personalInterestProfile().isEmpty {
                await refreshPersonalDiscovery(force: false)
            }
            if needsDiscoveryCurationRefresh() {
                await refreshDiscoveryCuration(includeExtended: false)
            }
        }
    }
    func nextAutomaticRefreshDelay(now: Date = .now) -> TimeInterval {
        var resources = visibleResources.map { ($0, Optional<String>.none) }
        if !resources.contains(where: { $0.0 == .account }) { resources.append((.account, nil)) }
        if playerRoute == nil, case .subject(let id) = selectedNavigationPath.last { resources.append((.detail, id)) }
        var dueDates = resources.map { resource, id -> Date in
            let key = refreshKey(resource, detailID: id)
            if let retry = resourceRetryAfter[key] { return retry }
            if let stamp = defaults.object(forKey: key) as? Date { return stamp.addingTimeInterval(resource.lifetime) }
            return now.addingTimeInterval(5)
        }
        if selectedTab == .discover, let curationDue = nextDiscoveryCurationRefreshDate(now: now) {
            dueDates.append(curationDue)
        }
        let due = dueDates.min() ?? now.addingTimeInterval(300)
        let midnight = DiscoveryPolicy.calendar.date(byAdding: .day, value: 1, to: DiscoveryPolicy.calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        let syncDelay = syncQueue.items.contains { $0.scope == activeAccountScope } ? max(5, directSyncRetryAfter.timeIntervalSince(now)) : 86400
        return max(5, min(due.timeIntervalSince(now), midnight.timeIntervalSince(now), syncDelay))
    }
    func inspectCache() async {
        artworkCacheBytes = await ResourceCache.artwork.size()
        catalogCacheBytes = await ResourceCache.catalog.size() + catalogDB.totalBytes()
    }
    func clearArtworkCache() async {
        environment.artworkCache.clearMemoryCache()
        await ResourceCache.artwork.clear(); await inspectCache()
        showToast("图片缓存已清理，观看记录和账号已保留")
    }
    func clearCatalogCache() async {
        clearDiscoverFreshnessGate()
        preparingDiscoveryPortraitIDs = []
        discoveryPortraitAttemptedIDs = []
        await ResourceCache.catalog.clear(); contentStore.clear(); catalogDB.clear(); cachedCatalogClient = nil
        defaults.removeObject(forKey: "doki.catalog.snapshot.v1")
        defaults.removeObject(forKey: "doki.discovery.snapshot.v1")
        subjectMetadataRefresh.removeAll()
        for task in subjectEnrichmentTasks.values { task.cancel() }
        subjectEnrichmentTasks.removeAll()
        subjectEnrichmentTokens.removeAll()
        subjectEnrichmentFailures.removeAll()
        subjectEnrichmentGate = SubjectEnrichmentConcurrencyGate(limit: 4)
        subjectEnrichments.removeAll()
        enrichingSynopsisSubjectIDs.removeAll()
        synopsisEnrichmentSettledIDs.removeAll()
        episodeListRefreshedAt.removeAll()
        calendarCompletionVerifiedAt.removeAll()
        for task in calendarCompletionTasks.values { task.cancel() }
        calendarCompletionTasks.removeAll()
        discoveryCurationUpdatedAt = nil
        discoveryCurationStudiosAt = nil
        discoveryCurationCreatorsAt = nil
        discoveryCurationLoadedSource = nil
        discoveryCurationFailures = 0
        discoveryCurationRetryAfter = nil
        await refreshCurrentPage(force: true); await inspectCache()
    }
    func setArtworkBudget(_ mb: Int) async {
        artworkBudgetMB = ArtworkCacheBudget.normalized(mb)
        defaults.set(artworkBudgetMB, forKey: "doki.artworkBudgetMB.v1")
        await ResourceCache.artwork.setBudget(artworkBudgetMB * 1024 * 1024); await inspectCache()
    }
}

/// Minimum interval between automatic personal-shelf rotations. A foreground
/// entry is the only trigger; periodic resource refreshes and tab switches are
/// not, so keep this window generous enough that the rows feel stable.
let personalRotationInterval: TimeInterval = 6 * 3600

extension AppModel {
    var personalRotationDefaultsKey: String {
        "doki.personalRotation.v1." + (accountScope ?? "local")
    }

    func personalRotationIsDue(now: Date = .now) -> Bool {
        guard let last = defaults.object(forKey: personalRotationDefaultsKey) as? Date else { return true }
        return now.timeIntervalSince(last) >= personalRotationInterval
    }

    func notePersonalRotation(at date: Date = .now) {
        defaults.set(date, forKey: personalRotationDefaultsKey)
    }
}
