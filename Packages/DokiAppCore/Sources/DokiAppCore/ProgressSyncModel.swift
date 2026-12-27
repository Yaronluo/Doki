import Foundation
import DokiCore

public enum ProgressSyncTrigger: Sendable {
    case activation
    case accountActivated
    case periodic
    case playbackEvent
    case mutation
    case flush
    case manual
}

@MainActor
public extension AppModel {
    private static let progressSyncConfigKey = "doki.progressSync.config.v1"
    private static let progressSyncStateKey = "doki.progressSync.state.v1"
    private static let progressSyncTokenCredentialName = "progressSyncToken"

    var progressSyncBangumiID: Int? {
        guard !usesFixtures, demoAccountID == nil, !accountSessionExpired else { return nil }
        guard environment.credentialStore.bangumiToken != nil else { return nil }
        let id = directAccountID ?? cachedAccount?.id ?? accountStatus?.bangumi?.id
        guard let id, id > 0 else { return nil }
        return id
    }

    var progressSyncUserKey: String? {
        progressSyncBangumiID.map(ProgressSyncMerger.userKey(bangumiAccountID:))
    }

    var hasSavedProgressSyncToken: Bool {
        environment.credentialStore.read(Self.progressSyncTokenCredentialName)
            .flatMap { String(data: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty == false
    }

    /// The server compiled into a personal/friends build. Only expose it when a
    /// matching token is also present; otherwise a "use built-in" button would
    /// silently produce an unauthenticated configuration.
    var builtInProgressSyncServerURL: String? {
        guard let url = activeBuiltInConfig.progressSyncServerURL,
              activeBuiltInConfig.progressSyncToken != nil,
              !url.isEmpty else { return nil }
        return url
    }

    var progressSyncOverviewValue: String {
        guard progressSyncConfig.isConfigured else { return "未配置" }
        guard progressSyncConfig.isEnabled else { return "已停用" }
        guard progressSyncUserKey != nil else { return "需登录 Bangumi" }
        if progressSyncState.lastError != nil { return "同步异常" }
        return "已开启"
    }

    var canSyncHistoryDeletion: Bool {
        progressSyncUserKey != nil && progressSyncConfig.isEnabled && progressSyncConfig.isConfigured
    }

    func importDeviceHistoryForHomeSync() {
        guard canSyncHistoryDeletion, let deviceProgress else { return }
        let before = progress
        progress.merge(deviceProgress)
        for record in progress.positions.values where before.position(for: record.episodeID) != record {
            progressSyncState.markRecorded(episodeID: record.episodeID)
        }
        flushPendingWritesWithoutSync()
        scheduleProgressSync(reason: .mutation)
        showToast("已将本机观看记录加入当前账号的同步")
    }

    var canImportDeviceHistoryForHomeSync: Bool {
        canSyncHistoryDeletion && deviceProgress?.isEmpty == false
    }

    #if DEBUG
    func importPrivateServiceConfigurationIfPresent() {
        guard !usesFixtures, let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let directory = cache.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.doki.private", isDirectory: true)
        let file = directory.appendingPathComponent(".doki-private-services.json")
        guard let data = try? Data(contentsOf: file) else { return }
        struct Provisioning: Decodable {
            let tmdb: String
            let dandanID: String
            let dandanSecret: String
            let serverURL: String
            let token: String
        }
        let reportURL = directory.appendingPathComponent("doki-private-service-status.json")
        do {
            try FileManager.default.removeItem(at: file)
            guard data.count <= 16384 else { throw DirectServiceError("本机服务配置文件过大。") }
            let config = try JSONDecoder().decode(Provisioning.self, from: data)
            guard !config.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DirectServiceError("本机同步配置缺少口令。")
            }
            try saveTMDBToken(config.tmdb)
            try saveDanmakuCredentials(appID: config.dandanID, secret: config.dandanSecret)
            try saveProgressSyncConfiguration(enabled: true, serverURL: config.serverURL,
                                              fallbackServerURL: progressSyncConfig.fallbackServerURL, tokenInput: config.token)
        } catch {
            progressSyncCheckWarning = true
            progressSyncCheckMessage = "本机服务配置未能导入。"
            try? JSONEncoder().encode(["configuration": "failed"]).write(to: reportURL, options: .atomic)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            var report = ["configuration": "saved"]
            if let directTMDB {
                do { try await directTMDB.verify(); report["tmdb"] = "verified" }
                catch { report["tmdb"] = "request_failed" }
            }
            if serviceCredentials.hasDanmaku {
                let client = DirectDanmakuClient(appID: serviceCredentials.dandanID, secret: serviceCredentials.dandanSecret)
                do { _ = try await client.verifyConnection(); report["danmaku"] = "verified" }
                catch { report["danmaku"] = "request_failed" }
            }
            if let token = savedProgressSyncToken() {
                do {
                    let health = try await progressSyncClient.checkHealth(configuration: progressSyncConfig, token: token)
                    report["syncServer"] = health.ok && health.version >= 2 ? "verified" : "unsupported"
                } catch {
                    report["syncServer"] = "request_failed"
                }
            }
            if let token = environment.credentialStore.bangumiToken {
                do { _ = try await directAccount.profile(token: token); report["bangumi"] = "verified" }
                catch { report["bangumi"] = "request_failed" }
            } else {
                report["bangumi"] = "sign_in_required"
            }
            try? JSONEncoder().encode(report).write(to: reportURL, options: .atomic)
        }
    }
    #endif

    var progressSyncPendingCount: Int {
        progressSyncState.dirtyEpisodeIDs.count
            + progressSyncState.pendingDeletions.count
            + (progressSyncState.pendingClearBefore != nil ? 1 : 0)
    }

    var progressSyncStatusSummary: String {
        if !progressSyncConfig.isConfigured {
            return "未配置服务器地址"
        }
        if !progressSyncConfig.isEnabled {
            return "已停用"
        }
        if progressSyncUserKey == nil {
            return "请先登录 Bangumi 账号"
        }
        if progressSyncInFlight {
            return "正在同步进度与历史…"
        }
        if let error = progressSyncState.lastError, !error.isEmpty {
            return error
        }
        if let date = progressSyncState.lastSyncedAt {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "M月d日 HH:mm"
            let pending = progressSyncPendingCount
            if pending > 0 {
                return "上次同步 \(formatter.string(from: date)) · 待传 \(pending) 项"
            }
            return "上次同步 \(formatter.string(from: date))"
        }
        let pending = progressSyncPendingCount
        return pending > 0 ? "尚未同步 · 待传 \(pending) 项" : "已就绪，等待首次同步"
    }

    func restoreProgressSyncPersistence() {
        guard !usesFixtures else {
            progressSyncConfig = ProgressSyncConfiguration()
            progressSyncState = ProgressSyncState()
            return
        }
        let decoder = JSONDecoder()
        if let data = defaults.data(forKey: Self.progressSyncConfigKey),
           let stored = try? decoder.decode(ProgressSyncConfiguration.self, from: data) {
            progressSyncConfig = stored
        } else if let builtInURL = activeBuiltInConfig.progressSyncServerURL,
                  activeBuiltInConfig.progressSyncToken != nil {
            progressSyncConfig = ProgressSyncConfiguration(
                isEnabled: true,
                serverURL: builtInURL,
                fallbackServerURL: ""
            )
        } else {
            progressSyncConfig = ProgressSyncConfiguration()
        }
        if let data = defaults.data(forKey: Self.progressSyncStateKey),
           let stored = try? decoder.decode(ProgressSyncState.self, from: data) {
            progressSyncState = stored
        } else {
            progressSyncState = ProgressSyncState()
        }
    }

    func persistProgressSyncConfig() {
        guard !usesFixtures else { return }
        if let data = try? JSONEncoder().encode(progressSyncConfig) {
            defaults.set(data, forKey: Self.progressSyncConfigKey)
        }
    }

    func persistProgressSyncState() {
        guard !usesFixtures else { return }
        if let data = try? JSONEncoder().encode(progressSyncState) {
            let scopeKey = homeSyncStorageScope.map { "doki.account.progress-state.v1." + $0 } ?? Self.progressSyncStateKey
            defaults.set(data, forKey: scopeKey)
            userDB.saveBlob(data, scope: homeSyncStorageScope ?? "device", bucket: "sync", key: "progress_state")
        }
    }

    /// Local-First account-scoped storage switch.
    ///
    /// Partition key is strictly the Bangumi user identity (`"bgm:<id>"`), NEVER
    /// the SyncServer URL. Enabling/disabling sync or changing server domains
    /// preserves 100% of local playback history and preferences without wiping.
    func updateHomeSyncStorageScope() {
        guard !usesFixtures else { return }
        let scope = progressSyncUserKey
        let previous = homeSyncStorageScope
        guard scope != previous else { return }
        let decoder = JSONDecoder()
        let previousBook = progress
        let previousProgressState = progressSyncState
        let previousPreferenceState = preferenceSyncState
        if previous == nil { deviceProgress = progress }
        persistHomePreferenceValues(scope: previous)
        flushPendingWritesWithoutSync()
        homeSyncStorageScope = scope
        homeSyncConfigurationRevision &+= 1
        guard let scope else {
            progress = deviceProgress ?? userDB.loadProgressBook(scope: "device") ?? ProgressBook()
            deviceProgress = nil
            progressSyncState = ProgressSyncState()
            preferenceSyncState = PreferenceSyncState()
            restoreHomePreferenceValues(scope: nil)
            syncBlocklistKeySnapshot()
            return
        }

        // Seamless one-time migration from legacy `user|serverURL` storage keys.
        let legacyEndpoint = progressSyncConfig.primaryURL ?? progressSyncConfig.fallbackURL
        let legacyScopeKey = legacyEndpoint.map { scope + "|" + $0.absoluteString }

        let legacyOwner = previousProgressState.lastSyncedUserKey
        let canMigrateUnscoped = previous == nil && legacyOwner == scope
            && defaults.object(forKey: "doki.home.legacy-migrated") == nil

        let dbBook = userDB.loadProgressBook(scope: scope)
        let accountBook = defaults.data(forKey: "doki.account.progress.v1." + scope)
            .flatMap { try? decoder.decode(ProgressBook.self, from: $0) }
        let legacyBook = legacyScopeKey.flatMap {
            defaults.data(forKey: "doki.home.progress." + $0)
                .flatMap { try? decoder.decode(ProgressBook.self, from: $0) }
        }
        progress = dbBook ?? accountBook ?? legacyBook ?? (canMigrateUnscoped ? previousBook : ProgressBook())

        let dbProgressState = userDB.loadCodable(ProgressSyncState.self, scope: scope, bucket: "sync", key: "progress_state")
        let accountProgressState = defaults.data(forKey: "doki.account.progress-state.v1." + scope)
            .flatMap { try? decoder.decode(ProgressSyncState.self, from: $0) }
        let legacyProgressState = legacyScopeKey.flatMap {
            defaults.data(forKey: "doki.home.progress-state." + $0)
                .flatMap { try? decoder.decode(ProgressSyncState.self, from: $0) }
        }
        progressSyncState = dbProgressState ?? accountProgressState ?? legacyProgressState
            ?? (canMigrateUnscoped ? previousProgressState : ProgressSyncState())

        let dbPrefState = userDB.loadCodable(PreferenceSyncState.self, scope: scope, bucket: "sync", key: "preference_state")
        let accountPrefState = defaults.data(forKey: "doki.account.preference-state.v1." + scope)
            .flatMap { try? decoder.decode(PreferenceSyncState.self, from: $0) }
        let legacyPrefState = legacyScopeKey.flatMap {
            defaults.data(forKey: "doki.home.preference-state." + $0)
                .flatMap { try? decoder.decode(PreferenceSyncState.self, from: $0) }
        }
        preferenceSyncState = dbPrefState ?? accountPrefState ?? legacyPrefState
            ?? (canMigrateUnscoped ? previousPreferenceState : PreferenceSyncState())

        // Restore preferences: account-scoped > legacy url-scoped > preserve current device preferences
        // instead of wiping them empty on first login/enable!
        if !restoreHomePreferenceValues(scope: scope) {
            if let legacyScopeKey, restoreHomePreferenceValues(scope: legacyScopeKey) {
                // Migrated from legacy URL-scoped preference store.
            } else if previous != nil {
                // Switching between two distinct Bangumi accounts: start clean for an unseen account.
                restoreHomePreferenceValues(scope: "new-account")
            }
            // If transitioning from guest/device (`previous == nil`) into a brand-new account scope,
            // preserve existing device preferences so nothing vanishes unexpectedly.
        }
        if canMigrateUnscoped { defaults.set(true, forKey: "doki.home.legacy-migrated") }
        syncBlocklistKeySnapshot()
        flushPendingWritesWithoutSync()
        persistPreferenceSyncState()
        persistHomePreferenceValues(scope: scope)
    }

    func saveProgressSyncConfiguration(
        enabled: Bool,
        serverURL: String,
        fallbackServerURL: String,
        tokenInput: String? = nil,
        clearToken: Bool = false
    ) throws {
        let normalizedPrimary = ProgressSyncConfiguration.normalizeURLString(serverURL)
        let normalizedFallback = ProgressSyncConfiguration.normalizeURLString(fallbackServerURL)
        if !normalizedPrimary.isEmpty,
           ProgressSyncConfiguration.validatedBaseURL(normalizedPrimary) == nil {
            throw DirectServiceError("主同步服务器地址无效，请填写如 http://192.168.1.10:8790 的地址。")
        }
        if !normalizedFallback.isEmpty,
           ProgressSyncConfiguration.validatedBaseURL(normalizedFallback) == nil {
            throw DirectServiceError("备用同步服务器地址无效，请填写如 http://192.168.1.10:8790 的地址。")
        }
        if enabled, normalizedPrimary.isEmpty, normalizedFallback.isEmpty {
            throw DirectServiceError("启用同步前请先填写服务器地址。")
        }

        if clearToken {
            environment.credentialStore.clear(Self.progressSyncTokenCredentialName)
        } else if let tokenInput {
            let trimmedToken = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedToken.isEmpty {
                try environment.credentialStore.save(Data(trimmedToken.utf8), name: Self.progressSyncTokenCredentialName)
            }
        }

        let previousPrimary = progressSyncConfig.serverURL
        let serverURLChanged = !previousPrimary.isEmpty && !normalizedPrimary.isEmpty && previousPrimary != normalizedPrimary

        progressSyncConfig = ProgressSyncConfiguration(
            isEnabled: enabled,
            serverURL: normalizedPrimary,
            fallbackServerURL: normalizedFallback
        )
        homeSyncConfigurationRevision &+= 1
        updateHomeSyncStorageScope()
        if serverURLChanged {
            // Switching server domain: keep 100% of local progress & preferences intact,
            // only reset remote cursor & serverID so the new server merges cleanly.
            progressSyncState.serverID = nil
            progressSyncState.lastServerSeqByUser.removeAll()
            preferenceSyncState.serverID = nil
            preferenceSyncState.lastServerSeqByUser.removeAll()
            clearRemoteAIAPIKeyAccounts()
            // Security guardrail: never silently upload local API keys to a newly configured server URL.
            if syncCategories.syncAIAPIKeys {
                syncCategories.syncAIAPIKeys = false
                showToast("已更换同步服务器，AI API Key 同步已自动关闭，确认新服务器可信后可重新开启")
            }
        }
        persistProgressSyncConfig()
        progressSyncState.lastError = nil
        preferenceSyncState.lastError = nil
        persistProgressSyncState()
        persistPreferenceSyncState()
        progressSyncCheckMessage = nil
        progressSyncCheckWarning = false
        serviceConfigurationRevision += 1
        if progressSyncConfig.isEnabled, progressSyncConfig.isConfigured {
            Task { await syncServerUnified(reason: .manual) }
        }
    }

    func savedProgressSyncToken(forServerURL serverURL: String? = nil) -> String? {
        if let stored = environment.credentialStore.read(Self.progressSyncTokenCredentialName)
            .flatMap({ String(data: $0, encoding: .utf8) })?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty {
            return stored
        }
        let targetURL = serverURL.map(ProgressSyncConfiguration.normalizeURLString)
            ?? progressSyncConfig.serverURL
        guard let builtInURL = activeBuiltInConfig.progressSyncServerURL,
              let builtInToken = activeBuiltInConfig.progressSyncToken,
              targetURL == builtInURL else {
            return nil
        }
        return builtInToken
    }

    func checkProgressSyncConnection(draftPrimary: String? = nil, draftFallback: String? = nil, draftToken: String? = nil) async {
        let primary = draftPrimary.map(ProgressSyncConfiguration.normalizeURLString) ?? progressSyncConfig.serverURL
        let fallback = draftFallback.map(ProgressSyncConfiguration.normalizeURLString) ?? progressSyncConfig.fallbackServerURL
        let candidateConfig = ProgressSyncConfiguration(isEnabled: true, serverURL: primary, fallbackServerURL: fallback)
        guard candidateConfig.isConfigured else {
            progressSyncCheckWarning = true
            progressSyncCheckMessage = "请先填写有效的服务器地址。"
            return
        }
        let tokenToUse: String?
        if let draftToken, !draftToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            tokenToUse = draftToken.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            tokenToUse = savedProgressSyncToken(forServerURL: primary)
        }

        progressSyncChecking = true
        progressSyncCheckWarning = false
        progressSyncCheckMessage = nil
        defer { progressSyncChecking = false }

        do {
            let health = try await progressSyncClient.checkHealth(configuration: candidateConfig, token: tokenToUse)
            progressSyncCheckWarning = !health.ok || health.version < 2
            if !health.ok {
                progressSyncCheckMessage = "服务器返回未就绪状态。"
            } else if health.version < 2 {
                progressSyncCheckMessage = "播放进度可同步。偏好同步需要升级 SyncServer。"
            } else {
                progressSyncCheckMessage = "连接正常（协议 v\(health.version) · 已存 \(health.records) 条记录）"
            }
        } catch is CancellationError {
        } catch {
            progressSyncCheckWarning = true
            progressSyncCheckMessage = (error as? any LocalizedError)?.errorDescription ?? "无法连接同步服务器。"
        }
    }

    func scheduleProgressSync(reason: ProgressSyncTrigger) {
        guard !usesFixtures,
              progressSyncConfig.isEnabled,
              progressSyncConfig.isConfigured,
              progressSyncUserKey != nil else {
            return
        }
        let now = Date.now
        switch reason {
        case .periodic:
            if let last = lastPeriodicProgressPushAt, now.timeIntervalSince(last) < 20 {
                return
            }
            lastPeriodicProgressPushAt = now
        case .activation:
            if progressSyncPendingCount == 0,
               let last = lastActivationProgressSyncAt,
               now.timeIntervalSince(last) < 10 {
                return
            }
            lastActivationProgressSyncAt = now
        case .accountActivated, .playbackEvent, .mutation, .flush, .manual:
            break
        }

        if progressSyncInFlight {
            pendingProgressSyncFollowUp = true
            return
        }
        progressSyncTask?.cancel()
        progressSyncTask = Task { [weak self] in
            await self?.syncPlaybackProgress(reason: reason)
        }
    }

    func syncPlaybackProgress(reason: ProgressSyncTrigger = .manual) async {
        guard !usesFixtures else { return }
        guard progressSyncConfig.isEnabled, progressSyncConfig.isConfigured else {
            if reason == .manual {
                showToast("请先在「设置 → 服务与连接 → 进度同步」开启并配置服务器")
            }
            return
        }
        guard let userKey = progressSyncUserKey else {
            if reason == .manual {
                showToast("登录 Bangumi 账号后才能按账号同步播放进度")
            }
            return
        }
        updateHomeSyncStorageScope()
        while true {
            if let activeUnified = unifiedServerSyncTask {
                pendingProgressSyncFollowUp = true
                await activeUnified.value
                return
            }
            if let activeRun = progressSyncRunTask {
                pendingProgressSyncFollowUp = true
                await activeRun.value
                return
            }
            break
        }
        if progressSyncInFlight {
            pendingProgressSyncFollowUp = true
            return
        }

        progressSyncInFlight = true
        let runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performSyncPlaybackProgress(userKey: userKey, reason: reason)
            self.progressSyncRunTask = nil
        }
        progressSyncRunTask = runTask
        await runTask.value
    }

    private func performSyncPlaybackProgress(userKey: String, reason: ProgressSyncTrigger) async {
        let revision = homeSyncConfigurationRevision
        let accountRevision = bangumiCredentialRevision
        func requestIsCurrent() -> Bool {
            homeSyncConfigurationRevision == revision && bangumiCredentialRevision == accountRevision
                && progressSyncUserKey == userKey
        }
        var currentReason = reason
        var conflictRetries = 0
        while true {
            progressSyncInFlight = true
            let config = progressSyncConfig
            let token = savedProgressSyncToken()
            if progressSyncState.serverID == nil { progressSyncState.serverID = preferenceSyncState.serverID }
            let didPrepareManualFullPull: Bool
            if currentReason == .manual,
               progressSyncState.shouldFullPullOnManualSync(localIsEmpty: progress.positions.isEmpty) {
                progressSyncState.prepareManualFullPull(userKey: userKey)
                didPrepareManualFullPull = true
            } else {
                didPrepareManualFullPull = false
            }
            let snapshot = ProgressSyncMerger.makePushSnapshot(
                userKey: userKey,
                book: progress,
                state: progressSyncState
            )
            do {
                let response = try await progressSyncClient.sync(
                    configuration: config,
                    token: token,
                    userKey: userKey,
                    snapshot: snapshot
                )
                guard requestIsCurrent() else { break }
                guard response.userKey == userKey else { throw ProgressSyncError.badResponse(200) }
                var mergedBook = progress
                var nextState = progressSyncState
                ProgressSyncMerger.applyResponse(
                    userKey: userKey,
                    snapshot: snapshot,
                    response: response,
                    book: &mergedBook,
                    state: &nextState
                )
                if didPrepareManualFullPull {
                    nextState.localClearNeedsFullPull = nil
                }
                progress = mergedBook
                progressSyncState = nextState
                persistProgressSyncState()
                flushPendingWritesWithoutSync()

                let conflictCount = response.conflicts?.count ?? 0
                if conflictCount > 0 {
                    if conflictRetries < 2, !progressSyncState.dirtyEpisodeIDs.isEmpty {
                        conflictRetries += 1
                        pendingProgressSyncFollowUp = true
                    } else {
                        progressSyncState.lastError = "进度同步冲突，仍有 \(progressSyncState.dirtyEpisodeIDs.count) 项待重试"
                        persistProgressSyncState()
                    }
                }
                let hydratedTargets = response.entries.compactMap { $0.toPlaybackPosition() }
                if !hydratedTargets.isEmpty {
                    Task(priority: .utility) { [weak self] in
                        await self?.hydrateSyncedSubjectsIfNeeded(for: hydratedTargets)
                        await self?.reconcileWatchedStatesFromSyncedProgress(hydratedTargets)
                    }
                }
                if currentReason == .manual {
                    let message = progressSyncState.lastError
                        ?? (conflictCount > 0 ? "进度同步冲突，正在重试" : nil)
                        ?? "已同步进度与历史（拉取 \(response.entries.count) 条更新）"
                    showToast(message)
                }
            } catch is CancellationError {
                progressSyncInFlight = false
                pendingProgressSyncFollowUp = false
                return
            } catch {
                guard requestIsCurrent() else { break }
                let message = (error as? any LocalizedError)?.errorDescription ?? "进度同步失败"
                progressSyncState.lastError = message
                persistProgressSyncState()
                if currentReason == .manual {
                    showToast(message)
                }
            }
            progressSyncInFlight = false
            if pendingProgressSyncFollowUp {
                pendingProgressSyncFollowUp = false
                currentReason = .mutation
                continue
            }
            break
        }
        if progressSyncInFlight {
            progressSyncInFlight = false
            pendingProgressSyncFollowUp = false
            scheduleProgressSync(reason: .accountActivated)
        }
    }

    func hydrateSyncedSubjectsIfNeeded(for entries: [PlaybackPosition]) async {
        var missingSubjectIDs: [Int] = []
        var seen = Set<Int>()
        for entry in entries {
            guard let bgmID = entry.bgmSubjectID, bgmID > 0 else { continue }
            let subjectID = "bgm-\(bgmID)"
            let needsSubject = catalogSubjects[subjectID] == nil
            let needsEpisodes = catalogEpisodes[subjectID] == nil
            if (needsSubject || needsEpisodes), seen.insert(bgmID).inserted {
                missingSubjectIDs.append(bgmID)
            }
            if missingSubjectIDs.count >= 5 { break }
        }
        guard !missingSubjectIDs.isEmpty else { return }
        var changed = false
        for bgmID in missingSubjectIDs {
            if Task.isCancelled { return }
            let subjectID = "bgm-\(bgmID)"
            if catalogSubjects[subjectID] == nil,
               let detail = try? await catalogClient.subject(bgmID) {
                mergeCatalog(detail)
                changed = true
            }
            if catalogEpisodes[subjectID] == nil,
               let episodes = try? await catalogClient.episodes(bgmID) {
                catalogEpisodes[subjectID] = episodes.map { $0.episode(subjectID: subjectID) }
                changed = true
            }
        }
        if changed {
            rebuildEpisodeIndex()
            persistCatalog()
        }
    }

    /// When SyncServer pulls playback entries that crossed the watched threshold
    /// on another device, refresh Bangumi episode states for those subjects so
    /// the local watched overlay catches up without waiting for the 10-min TTL.
    func reconcileWatchedStatesFromSyncedProgress(_ entries: [PlaybackPosition]) async {
        guard isBangumiSignedIn, demoAccountID == nil else { return }
        var targets: [Subject] = []
        var seen = Set<String>()
        for entry in entries where entry.isWatched && remoteEpisodeStates[entry.episodeID] != true {
            guard seen.insert(entry.subjectID).inserted,
                  let subject = subject(id: entry.subjectID),
                  subject.isRealCatalog else { continue }
            targets.append(subject)
            if targets.count >= 6 { break }
        }
        for target in targets {
            if Task.isCancelled { break }
            await loadAccountEpisodeStates(target, force: true)
        }
    }
}
