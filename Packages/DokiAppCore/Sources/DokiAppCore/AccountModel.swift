import Foundation
import DokiCore

@MainActor
public extension AppModel {
    /// Signed-in identity requires a live token, a persisted profile, and no
    /// expired-session marker. Local UI access is broader: it may open before
    /// this background validation completes. A debug fixture is never a
    /// production login.
    var isBangumiSignedIn: Bool {
        #if DEBUG
        if demoAccountID != nil { return true }
        #endif
        guard environment.credentialStore.bangumiToken != nil, !accountSessionExpired else { return false }
        return accountScope != nil && cachedAccount != nil
    }

    var activeBangumiUsername: String? {
        accountStatus?.bangumi?.username ?? cachedAccount?.username
    }

    var historyAccountTitle: String {
        if let account = accountStatus?.bangumi {
            return account.nickname.isEmpty ? account.username : account.nickname
        }
        if let cachedAccount {
            return cachedAccount.nickname.isEmpty ? cachedAccount.username : cachedAccount.nickname
        }
        return "Bangumi 账号"
    }

    var historyEntryDetail: String {
        let count = profileLocalHistoryCount
        let cloudActive = progressSyncConfig.isEnabled && progressSyncConfig.isConfigured && progressSyncUserKey != nil
        if isBangumiSignedIn {
            if count == 0 {
                return cloudActive ? "已登录 · 云端同步已开启" : "已登录 · 还没有播放记录"
            }
            return cloudActive ? "已登录 · \(count) 部记录（已云端同步）" : "已登录 · 本机 \(count) 部记录"
        }
        return count == 0 ? "本机播放记录 · 登录后可同步 Bangumi" : "本机 \(count) 部记录 · 登录后可同步"
    }

    func importBangumiToken(_ input: String) async throws {
        let token = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.count >= 16, token.count <= 512,
              token.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            throw DirectServiceError("个人令牌格式无效。")
        }
        let generation = accountGeneration + 1
        accountGeneration = generation
        let profile = try await directAccount.profile(token: token)
        try Task.checkCancellation()
        guard accountGeneration == generation else { throw CancellationError() }
        try environment.credentialStore.save(Data(token.utf8), name: "bangumi")
        bangumiCredentialRevision &+= 1
        directAccountID = profile.id
        activateDirectAccountScope(profile.id)
        cachedAccount = CachedBangumiAccount(
            id: profile.id,
            username: profile.username,
            nickname: profile.nickname,
            avatar: profile.avatar?.large
        )
        persistCachedAccount()
        accountStatus = HubAccountStatus(
            paired: true,
            bangumi: .init(id: profile.id, username: profile.username,
                           nickname: profile.nickname, avatar: profile.avatar?.large),
            binding: "direct:\(profile.id)"
        )
        accountSessionExpired = false
        accountError = nil
        bangumiGuestMode = false
        Task { await flushSyncIntents() }
        await refreshAccount()
    }

    func logoutBangumi(showNotice: Bool = true, continueAsGuest: Bool = false) {
        bangumiGuestMode = continueAsGuest
        resetProtectedNavigation()
        accountGeneration += 1
        syncRetryTask?.cancel()
        syncRetryTask = nil
        environment.credentialStore.clear("bangumi")
        bangumiCredentialRevision &+= 1
        directAccountID = nil
        accountStatus = nil
        accountError = nil
        accountSessionExpired = false
        directSyncFailures = 0
        directSyncLastError = nil
        demoAccountID = nil
        cachedAccount = nil
        persistCachedAccount()
        // Clear the in-memory account overlays through the scope switch; the
        // per-account cache stays on disk so a later login does not refetch
        // every subject from scratch.
        if accountScope != nil {
            activateDirectAccountScope(nil)
        } else {
            loadScopedState(nil)
            syncAICompanionScopeIfLoaded()
        }
        syncStatus = "已退出 Bangumi；本机的播放记录仍保留"
        persistCatalog()
        if showNotice { showToast("已退出本机的 Bangumi 登录") }
    }

    /// Switch account overlays while keeping the anonymous device journal available.
    func activateDirectAccountScope(_ id: Int?) {
        let next = id.map { "direct:\($0)" }
        guard next != accountScope else {
            if let id { directAccountID = id }
            return
        }
        if let prior = accountScope { saveScopedState(prior) }
        accountScope = next
        directAccountID = id
        directSyncRetryAfter = .distantPast
        directSyncFailures = 0
        directSyncLastError = nil
        syncRetryTask?.cancel()
        syncRetryTask = nil
        updateHomeSyncStorageScope()
        migrateLegacySourceBindingsForPreferenceSyncIfNeeded()
        defaults.set(next ?? "local", forKey: "doki.account.localScope")
        loadScopedState(next)
        syncAICompanionScopeIfLoaded()
        seedExistingAIDataForPreferenceSyncIfNeeded()
        if id != nil {
            scheduleProgressSync(reason: .accountActivated)
            schedulePreferenceSync(reason: .accountActivated)
        }
    }

    #if DEBUG
    func installFixtureAccount(id: Int = 900001) {
        demoAccountID = id
        directAccountID = id
        cachedAccount = CachedBangumiAccount(id: id, username: "doki-test", nickname: "测试账号", avatar: nil)
        accountStatus = HubAccountStatus(paired: true,
                                         bangumi: .init(id: id, username: "doki-test", nickname: "测试账号", avatar: nil),
                                         binding: "direct:\(id)")
        accountSessionExpired = false
        defaults.set(id, forKey: "doki.fixture.account.v1")
        persistCachedAccount()
        activateDirectAccountScope(id)
    }
    #endif

    private func saveScopedState(_ scope: String) {
        defaults.set(manualWatchOverrides, forKey: "doki.watch.account." + scope)
        if let data = try? JSONEncoder().encode(followOverrides) {
            defaults.set(data, forKey: "doki.followScope.v2." + scope)
        }
        if let data = try? JSONEncoder().encode(followChangedAt) {
            defaults.set(data, forKey: "doki.followChangedAt.v1." + scope)
        }
        if let data = try? JSONEncoder().encode(collectionStateChangedAt) {
            defaults.set(data, forKey: "doki.collectionStateChangedAt.v1." + scope)
        }
        if let data = try? JSONEncoder().encode(manualWatchChangedAt) {
            defaults.set(data, forKey: "doki.manualWatchChangedAt.v1." + scope)
        }
        if let data = try? JSONEncoder().encode(remoteEpisodeStates) {
            defaults.set(data, forKey: "doki.remoteEpisodes.v2." + scope)
        }
        if let data = try? JSONEncoder().encode(remoteEpisodeStatesFetchedAt) {
            defaults.set(data, forKey: "doki.remoteFetchedAt.v2." + scope)
        }
        if let data = try? JSONEncoder().encode(accountCollectionTypes) {
            defaults.set(data, forKey: "doki.collections.v2." + scope)
        }
        if let data = try? JSONEncoder().encode(accountCollectionRates) {
            defaults.set(data, forKey: "doki.collectionRates.v1." + scope)
        }
        if let data = try? JSONEncoder().encode(accountCollectionTags) {
            defaults.set(data, forKey: "doki.collectionTags.v1." + scope)
        }
        if let data = try? JSONEncoder().encode(accountSubjectTags) {
            defaults.set(data, forKey: "doki.subjectTags.v1." + scope)
        }
        if let data = try? JSONEncoder().encode(accountSubjectMetaTags) {
            defaults.set(data, forKey: "doki.subjectMetaTags.v1." + scope)
        }
        if let data = try? JSONEncoder().encode(accountCollectionUpdatedAt) {
            defaults.set(data, forKey: "doki.collectionUpdatedAt.v1." + scope)
        }
        if let data = try? JSONEncoder().encode(accountCollectionEpStatus) {
            defaults.set(data, forKey: "doki.collectionEpStatus.v1." + scope)
        }
    }

    private func loadScopedState(_ scope: String?) {
        let decoder = JSONDecoder()
        personalDiscoveryGeneration &+= 1
        personalDiscoveryFingerprint = ""
        personalDisplayedSeedIDs = scope.flatMap { defaults.stringArray(forKey: "doki.displayedSeeds.v1." + $0) } ?? []
        personalSeedNeedsRotate = true
        guard let scope else {
            let wasHydrating = isHydrating
            isHydrating = true
            manualWatchOverrides = defaults.dictionary(forKey: Self.deviceWatchKey) as? [String: Bool] ?? [:]
            isHydrating = wasHydrating
            // The local/no-account session keeps the device history and
            // watched marks untouched; only the account overlays are cleared.
            if let data = defaults.data(forKey: "doki.follow-overrides.v1"),
               let stored = try? decoder.decode([String: Subject.FollowState].self, from: data) {
                followOverrides = stored
            } else {
                followOverrides = [:]
            }
            followChangedAt = defaults.data(forKey: "doki.followChangedAt.v1")
                .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
            collectionStateChangedAt = defaults.data(forKey: "doki.collectionStateChangedAt.v1")
                .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
            manualWatchChangedAt = defaults.data(forKey: "doki.manualWatchChangedAt.v1")
                .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
            remoteEpisodeStates = [:]
            remoteEpisodeStatesFetchedAt = [:]
            accountCollectionTypes = [:]
            accountCollectionRates = [:]
            accountCollectionTags = [:]
            accountSubjectTags = [:]
            accountSubjectMetaTags = [:]
            accountCollectionUpdatedAt = [:]
            accountCollectionEpStatus = [:]
            personalSeedHistory = []
            personalRowSalt = 0
            accountCollectionIDs = []
            accountCollectionHub = nil
            accountError = nil
            discoveryShelves.removeAll { $0.kind.isPersonal }
            pendingDiscoveryShelves?.removeAll { $0.kind.isPersonal }
            applyFollowOverrides()
            updateDiscoveryToday()
            persistDiscovery()
            return
        }
        isHydrating = true
        defer { isHydrating = false }
        if let data = defaults.data(forKey: "doki.followScope.v2." + scope),
           let stored = try? decoder.decode([String: Subject.FollowState].self, from: data) {
            followOverrides = stored
        } else if let data = defaults.data(forKey: "doki.followScope." + scope),
                  let stored = try? decoder.decode([String: Subject.FollowState].self, from: data) {
            followOverrides = stored
        } else {
            followOverrides = [:]
        }
        followChangedAt = defaults.data(forKey: "doki.followChangedAt.v1." + scope)
            .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
        collectionStateChangedAt = defaults.data(forKey: "doki.collectionStateChangedAt.v1." + scope)
            .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
        manualWatchChangedAt = defaults.data(forKey: "doki.manualWatchChangedAt.v1." + scope)
            .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
        var restoredWatch = defaults.dictionary(forKey: "doki.watch.account." + scope) as? [String: Bool] ?? [:]
        for intent in syncQueue.items where intent.scope == scope && intent.entity.hasPrefix("episode:") {
            restoredWatch["bgm-ep-" + intent.entity.dropFirst("episode:".count)] = intent.value == 1
        }
        manualWatchOverrides = restoredWatch
        remoteEpisodeStates = defaults.data(forKey: "doki.remoteEpisodes.v2." + scope)
            .flatMap { try? decoder.decode([String: Bool].self, from: $0) } ?? [:]
        remoteEpisodeStatesFetchedAt = defaults.data(forKey: "doki.remoteFetchedAt.v2." + scope)
            .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
        accountCollectionTypes = defaults.data(forKey: "doki.collections.v2." + scope)
            .flatMap { try? decoder.decode([String: Int].self, from: $0) } ?? [:]
        accountCollectionRates = defaults.data(forKey: "doki.collectionRates.v1." + scope)
            .flatMap { try? decoder.decode([String: Int].self, from: $0) } ?? [:]
        accountCollectionTags = defaults.data(forKey: "doki.collectionTags.v1." + scope)
            .flatMap { try? decoder.decode([String: [String]].self, from: $0) } ?? [:]
        accountSubjectTags = defaults.data(forKey: "doki.subjectTags.v1." + scope)
            .flatMap { try? decoder.decode([String: [CatalogSubject.Tag]].self, from: $0) } ?? [:]
        accountSubjectMetaTags = defaults.data(forKey: "doki.subjectMetaTags.v1." + scope)
            .flatMap { try? decoder.decode([String: [String]].self, from: $0) } ?? [:]
        accountCollectionUpdatedAt = defaults.data(forKey: "doki.collectionUpdatedAt.v1." + scope)
            .flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
        accountCollectionEpStatus = defaults.data(forKey: "doki.collectionEpStatus.v1." + scope)
            .flatMap { try? decoder.decode([String: Int].self, from: $0) } ?? [:]
        if !accountCollectionTypes.isEmpty {
            accountCollectionIDs = Set(accountCollectionTypes.keys)
        }
        accountCollectionHub = "direct:\(scope.replacingOccurrences(of: "direct:", with: ""))"
        accountError = nil
        discoveryShelves.removeAll { $0.kind.isPersonal }
        pendingDiscoveryShelves?.removeAll { $0.kind.isPersonal }
        applyFollowOverrides()
        applyAccountCollectionTypes()
        updateDiscoveryToday()
        persistDiscovery()
        defaults.removeObject(forKey: "doki.followScope." + scope)
    }

    func resolvedFollowState(for subjectID: String) -> Subject.FollowState {
        if let override = followOverrides[subjectID] { return override }
        if let type = accountCollectionTypes[subjectID] { return Self.followState(for: type) }
        return .planned
    }

    func applyAccountCollectionTypes() {
        for (id, type) in accountCollectionTypes {
            guard followOverrides[id] == nil, let subject = catalogSubjects[id] else { continue }
            catalogSubjects[id]?.followState = Self.followState(for: type)
        }
    }

    static func followState(for type: Int) -> Subject.FollowState {
        switch type {
        case 1: .planned
        case 2: .completed
        case 3: .watching
        case 4: .paused
        case 5: .dropped
        default: .planned
        }
    }

    static func collectionType(for state: Subject.FollowState) -> Int {
        switch state {
        case .planned: 1
        case .completed: 2
        case .watching: 3
        case .paused: 4
        case .dropped: 5
        }
    }

    func refreshAccount() async {
        if let active = accountRefreshTask {
            await active.value
            return
        }
        let token = UUID()
        accountRefreshTaskToken = token
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performRefreshAccount()
        }
        accountRefreshTask = task
        await task.value
        if accountRefreshTaskToken == token {
            accountRefreshTask = nil
            accountRefreshTaskToken = nil
        }
    }

    private func performRefreshAccount() async {
        guard !usesFixtures || authenticationFixtureEnabled || demoAccountID != nil else { return }
        if demoAccountID != nil { return }
        accountGeneration += 1
        let generation = accountGeneration
        guard let token = environment.credentialStore.bangumiToken else {
            accountStatus = nil
            directAccountID = nil
            accountCollectionIDs = []
            accountCollectionHub = nil
            accountCollectionTypes = [:]
            return
        }
        do {
            let profile = try await directAccount.profile(token: token)
            try Task.checkCancellation()
            guard accountGeneration == generation, environment.credentialStore.bangumiToken == token else { return }
            directAccountID = profile.id
            activateDirectAccountScope(profile.id)
            cachedAccount = CachedBangumiAccount(
                id: profile.id,
                username: profile.username,
                nickname: profile.nickname,
                avatar: profile.avatar?.large
            )
            persistCachedAccount()
            accountStatus = HubAccountStatus(
                paired: true,
                bangumi: .init(id: profile.id, username: profile.username,
                               nickname: profile.nickname, avatar: profile.avatar?.large),
                binding: "direct:\(profile.id)"
            )
            accountSessionExpired = false
            let revisions = syncQueue.revisions
            let entries = try await directAccount.collections(username: profile.username, token: token)
            try Task.checkCancellation()
            guard accountGeneration == generation, environment.credentialStore.bangumiToken == token else { return }
            let previousTypes = accountCollectionTypes
            let previousEpStatus = accountCollectionEpStatus
            let previousUpdatedAt = accountCollectionUpdatedAt
            var nextCollectionStateChangedAt = collectionStateChangedAt
            var ids = Set<String>()
            var types: [String: Int] = [:]
            var rates: [String: Int] = [:]
            var tags: [String: [String]] = [:]
            var subjectTags = accountSubjectTags
            var subjectMetaTags = accountSubjectMetaTags
            var updatedAt: [String: Date] = [:]
            var epStatus: [String: Int] = [:]
            var changedWatchingSubjects: [Subject] = []
            let isoWithFraction = ISO8601DateFormatter()
            isoWithFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let isoPlain = ISO8601DateFormatter()
            isoPlain.formatOptions = [.withInternetDateTime]
            for entry in entries {
                mergeCatalog(entry.subject)
                let id = "bgm-\(entry.subject_id)"
                ids.insert(id)
                types[id] = entry.type
                if let rate = entry.rate, rate > 0 { rates[id] = rate }
                tags[id] = entry.tags
                if let rawTags = entry.subject.tags, !rawTags.isEmpty {
                    subjectTags[id] = rawTags
                }
                if let rawMeta = entry.subject.meta_tags, !rawMeta.isEmpty {
                    subjectMetaTags[id] = rawMeta
                }
                var parsedDate: Date?
                if let rawDate = entry.updated_at,
                   let parsed = isoWithFraction.date(from: rawDate) ?? isoPlain.date(from: rawDate) {
                    updatedAt[id] = parsed
                    parsedDate = parsed
                }
                if let epCount = entry.ep_status {
                    epStatus[id] = max(0, epCount)
                }
                let entity = "subject:\(entry.subject_id)"
                let revisionKey = "direct:\(profile.id)|" + entity
                if revisions[revisionKey] != syncQueue.revisions[revisionKey] || hasPendingIntent(entity) {
                    types[id] = accountCollectionTypes[id] ?? types[id]
                    rates[id] = accountCollectionRates[id]
                    tags[id] = accountCollectionTags[id]
                } else {
                    if followOverrides[id] == nil {
                        catalogSubjects[id]?.followState = Self.followState(for: entry.type)
                    }
                    cacheCollectionReview(
                        BangumiCollectionDetail(
                            type: entry.type,
                            rate: entry.rate,
                            ep_status: entry.ep_status,
                            vol_status: nil,
                            comment: entry.comment,
                            isPrivate: entry.isPrivate,
                            tags: entry.tags
                        ),
                        subjectID: id
                    )
                }
                // Incremental episode-state delta detection: when a watching/paused
                // show's `ep_status` or `updated_at` advanced remotely (e.g. on web
                // or another device), refresh only those subjects' episode states!
                let epChanged = entry.ep_status != nil && previousEpStatus[id] != entry.ep_status
                let dateChanged = parsedDate != nil && previousUpdatedAt[id] != nil && previousUpdatedAt[id] != parsedDate
                if (entry.type == 3 || entry.type == 4), (epChanged || dateChanged),
                   let subject = catalogSubjects[id] {
                    changedWatchingSubjects.append(subject)
                }
                // Only record/advance `collectionStateChangedAt` on first sight
                // or when Bangumi collection `type` actually changed (so editing
                // a rating/comment/tag on a completed show never interrupts rewatch).
                if let parsedDate {
                    let prevType = previousTypes[id]
                    if prevType == nil {
                        if nextCollectionStateChangedAt[id] == nil {
                            nextCollectionStateChangedAt[id] = parsedDate
                        }
                    } else if prevType != entry.type {
                        nextCollectionStateChangedAt[id] = max(nextCollectionStateChangedAt[id] ?? .distantPast, parsedDate)
                    }
                }
            }
            accountCollectionIDs = ids
            accountCollectionTypes = types
            accountCollectionRates = rates
            accountCollectionTags = tags
            accountSubjectTags = subjectTags
            accountSubjectMetaTags = subjectMetaTags
            accountCollectionUpdatedAt = updatedAt
            if nextCollectionStateChangedAt != collectionStateChangedAt {
                collectionStateChangedAt = nextCollectionStateChangedAt
            }
            accountCollectionEpStatus = epStatus
            accountCollectionHub = "direct:\(profile.id)"
            accountError = nil
            applyFollowOverrides()
            persistCatalog()
            // Precisely sync episode states only for shows whose remote ep_status / updated_at changed.
            if !changedWatchingSubjects.isEmpty {
                let targets = Array(changedWatchingSubjects.prefix(12))
                Task(priority: .utility) { [weak self] in
                    guard let self else { return }
                    for target in targets {
                        if Task.isCancelled { break }
                        await self.loadAccountEpisodeStates(target, force: true)
                    }
                }
            }
            // Full collection page (all types) feeds InterestProfile; rebuild
            // only when the profile fingerprint changed, never as a rotation.
            Task { await refreshPersonalDiscovery(force: false) }
        } catch is CancellationError {
        } catch {
            guard accountGeneration == generation, environment.credentialStore.bangumiToken == token else { return }
            accountError = (error as? any LocalizedError)?.errorDescription ?? "账号暂时不可用，已保留本机记录"
            if (error as? DirectServiceError)?.status == 401 {
                accountSessionExpired = true
                accountStatus = nil
                directAccountID = nil
                syncStatus = "Bangumi 登录已失效；本机的播放记录仍保留"
            } else if accountStatus == nil, let cachedAccount {
                // Offline launch with a valid cached profile: keep the account
                // identity and local history visible, pause remote sync.
                accountStatus = HubAccountStatus(
                    paired: true,
                    bangumi: .init(id: cachedAccount.id, username: cachedAccount.username,
                                   nickname: cachedAccount.nickname, avatar: cachedAccount.avatar),
                    binding: "direct:\(cachedAccount.id)"
                )
            }
        }
    }

    func loadAccountEpisodeStates(_ subject: Subject, force: Bool = false) async {
        var shouldForce = force
        while true {
            guard !Task.isCancelled,
                  subject.isBangumiBacked,
                  isBangumiSignedIn, demoAccountID == nil,
                  let token = environment.credentialStore.bangumiToken,
                  let scope = accountScope else { return }
            if let active = episodeStateTasks[subject.id] {
                if shouldForce { episodeStateForcePending.insert(subject.id) }
                await active.value
                guard !Task.isCancelled else { return }
                if episodeStateForcePending.remove(subject.id) != nil {
                    shouldForce = true
                    continue
                }
                if shouldForce, let followUp = episodeStateTasks[subject.id] {
                    await followUp.value
                }
                return
            }
            if !shouldForce, let fetched = remoteEpisodeStatesFetchedAt[subject.id],
               Date.now.timeIntervalSince(fetched) < 600 { return }
            let taskToken = UUID()
            episodeStateTaskTokens[subject.id] = taskToken
            let task = Task { @MainActor [weak self] in
                guard let self else { return }
                defer {
                    if self.episodeStateTaskTokens[subject.id] == taskToken {
                        self.episodeStateTasks[subject.id] = nil
                        self.episodeStateTaskTokens[subject.id] = nil
                    }
                }
                await self.performLoadAccountEpisodeStates(subject, token: token, scope: scope)
            }
            episodeStateTasks[subject.id] = task
            await task.value
            guard !Task.isCancelled else { return }
            if episodeStateForcePending.remove(subject.id) != nil {
                shouldForce = true
                continue
            }
            return
        }
    }

    private func performLoadAccountEpisodeStates(_ subject: Subject, token: String, scope: String) async {
        let revisions = syncQueue.revisions
        do {
            let states = try await directAccount.episodeStates(subjectID: subject.bgmSubjectId, token: token)
            try Task.checkCancellation()
            guard accountScope == scope, environment.credentialStore.bangumiToken == token else { return }
            var nextStates = remoteEpisodeStates
            var statesChanged = false
            for (id, watched) in states {
                let entity = "episode:\(id)"
                guard !hasPendingIntent(entity),
                      revisions[scope + "|" + entity] == syncQueue.revisions[scope + "|" + entity] else { continue }
                let key = "bgm-ep-\(id)"
                if nextStates[key] != watched {
                    nextStates[key] = watched
                    statesChanged = true
                }
            }
            if statesChanged {
                remoteEpisodeStates = nextStates
            }
            remoteEpisodeStatesFetchedAt[subject.id] = .now
        } catch {
            guard accountScope == scope, environment.credentialStore.bangumiToken == token else { return }
            if (error as? DirectServiceError)?.status == 401 {
                accountSessionExpired = true
                accountStatus = nil
                directAccountID = nil
            }
            // Other failures keep successful optional status data.
        }
    }

    private func hasPendingIntent(_ entity: String) -> Bool {
        guard let scope = accountScope else { return false }
        return syncQueue.items.contains { $0.scope == scope && $0.entity == entity }
    }

    var guestBangumiImportCount: Int {
        let follows = guestFollowOverrides.filter { id, _ in id.hasPrefix("bgm-") }
        let episodes = guestWatchOverrides.filter { id, _ in id.hasPrefix("bgm-ep-") }
        return follows.count + episodes.count
    }

    /// Explicit import after the user confirms which Bangumi account receives it.
    func backfillLocalIntentsToBangumi() {
        guard isBangumiSignedIn, demoAccountID == nil, let scope = activeAccountScope else { return }
        var imported = 0
        var nextFollows = followOverrides
        var followsChanged = false
        for (id, state) in guestFollowOverrides where id.hasPrefix("bgm-") {
            guard let bgmID = Int(id.dropFirst(4)), bgmID > 0,
                  accountCollectionTypes[id] == nil, !hasPendingIntent("subject:\(bgmID)") else { continue }
            nextFollows[id] = state
            followsChanged = true
            syncQueue.enqueue(scope: scope, entity: "subject:\(bgmID)", value: Self.collectionType(for: state))
            imported += 1
        }
        if followsChanged { followOverrides = nextFollows }
        var nextWatch = manualWatchOverrides
        var watchChanged = false
        for (id, watched) in guestWatchOverrides where id.hasPrefix("bgm-ep-") {
            guard let bgmID = Int(id.dropFirst(7)), bgmID > 0, remoteEpisodeStates[id] == nil,
                  !hasPendingIntent("episode:\(bgmID)") else { continue }
            let localSubjectID = episode(id: id)?.subjectID ?? (deviceProgress ?? progress).position(for: id)?.subjectID
            guard let localSubjectID, localSubjectID.hasPrefix("bgm-"),
                  let bgmSubjectID = Int(localSubjectID.dropFirst(4)), bgmSubjectID > 0 else { continue }
            nextWatch[id] = watched
            watchChanged = true
            syncQueue.enqueue(scope: scope, entity: "episode:\(bgmID)", value: watched ? 1 : 0,
                              parent: "subject:\(bgmSubjectID)")
            imported += 1
        }
        if watchChanged { manualWatchOverrides = nextWatch }
        applyFollowOverrides()
        persistSyncQueue()
        showToast(imported > 0 ? "已加入 \(imported) 项 Bangumi 同步" : "没有需要导入的记录")
        Task { await flushSyncIntents() }
    }

    private var guestFollowOverrides: [String: Subject.FollowState] {
        defaults.data(forKey: "doki.follow-overrides.v1")
            .flatMap { try? JSONDecoder().decode([String: Subject.FollowState].self, from: $0) } ?? [:]
    }

    private var guestWatchOverrides: [String: Bool] {
        defaults.dictionary(forKey: Self.deviceWatchKey) as? [String: Bool] ?? [:]
    }

    /// Refresh Bangumi collection and episode states for the rows currently
    /// visible in history. Local rows never wait for this and are shown first.
    func refreshPlaybackHistory(force: Bool = false) async {
        guard isBangumiSignedIn else {
            // The local journal is always readable; only the Bangumi overlay
            // needs an account. A manual tap explains why nothing synced.
            if force { showToast("登录 Bangumi 后才能同步收藏与已看") }
            historyError = nil
            return
        }
        if usesFixtures || demoAccountID != nil {
            historyRefreshAt = .now
            historyError = nil
            return
        }
        if historyRefreshing {
            // Never silently drop an explicit "立即同步"; run again after the
            // in-flight pass finishes.
            if force { pendingForceHistory = true }
            return
        }
        var runForce = force
        while true {
            historyRefreshing = true
            historyError = nil
            let isFresh = historyRefreshAt.map { Date.now.timeIntervalSince($0) < 300 } ?? false
            if runForce {
                await retryFailedSync()
            } else {
                await flushSyncIntents()
            }
            if runForce || !isFresh || accountStatus == nil {
                await refreshAccount()
            }
            if accountSessionExpired {
                historyError = "Bangumi 登录已失效，请重新登录"
                historyRefreshing = false
                pendingForceHistory = false
                return
            }
            if progressSyncConfig.isEnabled, progressSyncConfig.isConfigured {
                await syncServerUnified(reason: runForce ? .manual : .activation, suppressToast: !runForce)
            }
            let subjects = Array(
                progress.recent
                    .prefix(8)
                    .compactMap { subject(id: $0.subjectID) }
                    .reduce(into: [String: Subject]()) { $0[$1.id] = $1 }
                    .values
            )
            // A handful of sequential requests is enough for the visible rows;
            // keeping this on the main actor avoids sending a non-Sendable view
            // model into a task group.
            for subject in subjects.prefix(8) {
                if Task.isCancelled { break }
                await loadAccountEpisodeStates(subject, force: runForce)
            }
            historyRefreshAt = .now
            if let error = accountError { historyError = error }
            historyRefreshing = false
            if pendingForceHistory {
                pendingForceHistory = false
                runForce = true
                continue
            }
            break
        }
    }

    func deletePlaybackHistory(episodeID: String, shared: Bool = true) {
        deviceProgress?.clear(episodeID: episodeID)
        progress.clear(episodeID: episodeID)
        let syncDeletion = canSyncHistoryDeletion && shared && !episodeID.hasPrefix("demo-")
        if syncDeletion {
            progressSyncState.markDeleted(episodeID: episodeID)
        } else if homeSyncStorageScope != nil {
            progressSyncState.hideLocally(episodeIDs: [episodeID])
        }
        flushPendingWritesWithoutSync()
        if syncDeletion { scheduleProgressSync(reason: .mutation) }
        let syncedNote = syncDeletion ? "，并将同步至服务端" : ""
        showToast("已删除播放记录\(syncedNote)，Bangumi 已看状态不受影响")
    }

    func deletePlaybackHistory(subjectID: String, shared: Bool = true) {
        var episodeIDs = Set<String>()
        for entry in progress.positions.values where entry.subjectID == subjectID {
            episodeIDs.insert(entry.episodeID)
        }
        if let deviceProgress {
            for entry in deviceProgress.positions.values where entry.subjectID == subjectID {
                episodeIDs.insert(entry.episodeID)
            }
        }
        guard !episodeIDs.isEmpty else { return }
        for episodeID in episodeIDs {
            deviceProgress?.clear(episodeID: episodeID)
            progress.clear(episodeID: episodeID)
        }
        let syncableIDs = episodeIDs.filter { !$0.hasPrefix("demo-") }
        let syncDeletion = canSyncHistoryDeletion && shared && !syncableIDs.isEmpty
        if syncDeletion {
            for episodeID in syncableIDs {
                progressSyncState.markDeleted(episodeID: episodeID)
            }
        } else if homeSyncStorageScope != nil {
            progressSyncState.hideLocally(episodeIDs: episodeIDs)
        }
        flushPendingWritesWithoutSync()
        if syncDeletion { scheduleProgressSync(reason: .mutation) }
        let syncedNote = syncDeletion ? "，并将同步至服务端" : ""
        let countLabel = episodeIDs.count > 1 ? " \(episodeIDs.count) 条" : ""
        showToast("已删除\(countLabel)播放记录\(syncedNote)，Bangumi 已看状态不受影响")
    }

    func clearPlaybackHistory(shared: Bool = true) {
        let count = progress.positions.count
        deviceProgress?.clearAll()
        progress.clearAll()
        let syncDeletion = canSyncHistoryDeletion && shared
        if syncDeletion {
            progressSyncState.markClearedAll()
        } else if homeSyncStorageScope != nil {
            progressSyncState.markClearedLocally()
        }
        flushPendingWritesWithoutSync()
        if syncDeletion { scheduleProgressSync(reason: .mutation) }
        let syncedNote = syncDeletion ? "，并将同步清空" : ""
        showToast("已清除 \(count) 条播放记录\(syncedNote)，Bangumi 已看状态不受影响")
    }

    /// Animeko-style full cloud re-download for Bangumi: flushes pending outbox,
    /// refreshes all collections, clears episode-state freshness timestamps, and
    /// refreshes episode watched states for all currently watching shows.
    func resyncAllBangumiData() async {
        guard isBangumiSignedIn else {
            showToast("请先登录 Bangumi 账号")
            return
        }
        guard !usesFixtures, demoAccountID == nil else {
            showToast("演示账号不支持从 Bangumi 重新拉取")
            return
        }
        isSyncingAll = true
        defer { isSyncingAll = false }
        await retryFailedSync()
        remoteEpisodeStatesFetchedAt.removeAll()
        await refreshAccount()
        if accountSessionExpired {
            showToast("Bangumi 登录已失效，请重新登录")
            return
        }
        let watching = allFollowedSubjects.filter { $0.followState == .watching }
        for subject in watching.prefix(30) {
            if Task.isCancelled { break }
            await loadAccountEpisodeStates(subject, force: true)
        }
        lastUnifiedSyncAt = .now
        if let error = accountError {
            showToast("重新拉取未完全成功：\(error)")
        } else {
            showToast("已从 Bangumi 重新拉取全部收藏与在看进度（\(watching.count) 部在看）")
        }
    }
}
