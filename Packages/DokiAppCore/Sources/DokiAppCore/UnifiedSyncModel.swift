import Foundation
import DokiCore

public enum UnifiedSyncTrigger: Sendable {
    case manual
    case activation
    case networkRecovery
    case background
}

/// Unified sync engine coordinating Bangumi tracking (Layer 1) and SyncServer
/// v2 progress + preferences (Layers 2 & 3) behind a single mental model.
@MainActor
public extension AppModel {
    /// Combined sync status shown in Settings root rows and Sync Center overview.
    var unifiedSyncOverviewValue: String {
        if isSyncingAll || progressSyncInFlight || preferenceSyncInFlight || syncBusy {
            return "正在同步…"
        }
        let bangumiFailed = bangumiFailedSyncCount
        if bangumiFailed > 0 {
            return "Bangumi \(bangumiFailed) 项待处理"
        }
        let bangumiPending = bangumiPendingSyncCount
        if bangumiPending > 0 && (directSyncFailures > 0 || directSyncLastError != nil) {
            return "Bangumi 同步失败（\(bangumiPending) 项待重试）"
        }
        if accountError != nil {
            return "Bangumi 同步异常"
        }
        if bangumiPending > 0 {
            return "Bangumi \(bangumiPending) 项待同步"
        }
        if progressSyncConfig.isEnabled, progressSyncConfig.isConfigured {
            if progressSyncState.lastError != nil || preferenceSyncState.lastError != nil {
                return "云端同步异常"
            }
            if progressSyncUserKey == nil {
                return "需登录 Bangumi"
            }
            return "已开启"
        }
        return isBangumiSignedIn ? "仅 Bangumi" : "未登录"
    }

    /// Unified one-tap sync invoked by every "立即同步" button across all platforms.
    /// Runs Bangumi outbox + Bangumi collections/incremental episodes AND SyncServer
    /// unified v2 progress+preferences in parallel, then reports one clear summary.
    func syncAll(trigger: UnifiedSyncTrigger = .manual) async {
        guard !usesFixtures else {
            if trigger == .manual { showToast("演示模式下不执行远端同步") }
            return
        }
        if let active = unifiedSyncTask, trigger != .manual {
            await active.value
            return
        }
        if trigger == .manual, !isBangumiSignedIn {
            showToast("请先登录 Bangumi 账号后再同步")
            return
        }

        isSyncingAll = true
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isSyncingAll = false }

            // Flush any pending debounced preference edits immediately.
            self.preferenceDebounceTask?.cancel()
            self.preferenceDebounceTask = nil

            let runSyncServer = self.progressSyncConfig.isEnabled
                && self.progressSyncConfig.isConfigured
                && self.progressSyncUserKey != nil

            // Run Bangumi sync and SyncServer v2 sync in parallel!
            let bangumiTask = Task { @MainActor in
                if trigger == .manual {
                    await self.retryFailedSync()
                } else {
                    await self.flushSyncIntents()
                }
                if self.isBangumiSignedIn && trigger != .background {
                    await self.refreshAccount()
                }
            }

            let serverTask = Task { @MainActor in
                if runSyncServer {
                    let syncReason: ProgressSyncTrigger = switch trigger {
                    case .manual: .manual
                    case .activation, .networkRecovery: .activation
                    case .background: .flush
                    }
                    await self.syncServerUnified(reason: syncReason, suppressToast: true)
                }
            }

            await bangumiTask.value
            await serverTask.value

            self.lastUnifiedSyncAt = .now
            let bgmFailed = self.bangumiFailedSyncCount
            let bgmPending = self.bangumiPendingSyncCount
            let bgmWriteErr = self.directSyncLastError
            let bgmErr = self.accountError
            let serverErr = runSyncServer ? (self.progressSyncState.lastError ?? self.preferenceSyncState.lastError) : nil

            var parts: [String] = []
            if self.isBangumiSignedIn {
                if let bgmErr {
                    parts.append("Bangumi 失败：\(bgmErr)")
                } else if bgmFailed > 0 {
                    parts.append("Bangumi \(bgmFailed) 项被拒绝")
                } else if bgmPending > 0 {
                    if let bgmWriteErr, !bgmWriteErr.isEmpty {
                        parts.append("Bangumi 仍有 \(bgmPending) 项未同步（\(bgmWriteErr)）")
                    } else {
                        parts.append("Bangumi 仍有 \(bgmPending) 项待同步")
                    }
                } else {
                    parts.append("Bangumi 已同步")
                }
            }
            if runSyncServer {
                if let serverErr {
                    parts.append("云端同步失败：\(serverErr)")
                } else {
                    parts.append("云端进度与偏好已更新")
                }
            }
            let summary = parts.isEmpty ? "本机数据已是最新" : parts.joined(separator: " · ")
            self.unifiedSyncSummaryText = summary
            if trigger == .manual {
                self.showToast(summary)
            }
            self.unifiedSyncTask = nil
        }
        unifiedSyncTask = task
        await task.value
    }

    /// Single-RTT unified SyncServer push & pull via `/v2/sync` (gracefully falls
    /// back to `/v1/sync/progress` + `/v1/sync/preferences` on older v1-v3 servers).
    func syncServerUnified(
        reason: ProgressSyncTrigger = .manual,
        suppressToast: Bool = false
    ) async {
        guard !usesFixtures else { return }
        guard progressSyncConfig.isEnabled, progressSyncConfig.isConfigured else {
            if reason == .manual && !suppressToast {
                showToast("请先开启并配置同步服务器")
            }
            return
        }
        guard let userKey = progressSyncUserKey else {
            if reason == .manual && !suppressToast {
                showToast("登录 Bangumi 账号后才能同步")
            }
            return
        }
        updateHomeSyncStorageScope()
        while true {
            if let active = unifiedServerSyncTask {
                pendingProgressSyncFollowUp = true
                pendingPreferenceSyncFollowUp = true
                await active.value
                return
            }
            if let activeProgress = progressSyncRunTask {
                pendingProgressSyncFollowUp = true
                await activeProgress.value
                continue
            }
            break
        }
        if progressSyncInFlight || preferenceSyncInFlight {
            pendingProgressSyncFollowUp = true
            pendingPreferenceSyncFollowUp = true
            return
        }

        progressSyncInFlight = true
        preferenceSyncInFlight = true
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performSyncServerUnified(
                userKey: userKey,
                reason: reason,
                suppressToast: suppressToast
            )
            self.unifiedServerSyncTask = nil
        }
        unifiedServerSyncTask = task
        await task.value
    }

    private func performSyncServerUnified(
        userKey: String,
        reason: ProgressSyncTrigger,
        suppressToast: Bool
    ) async {

        let revision = homeSyncConfigurationRevision
        let accountRevision = bangumiCredentialRevision
        func requestIsCurrent() -> Bool {
            homeSyncConfigurationRevision == revision
                && bangumiCredentialRevision == accountRevision
                && progressSyncUserKey == userKey
        }

        var currentReason = reason
        var conflictRetries = 0
        var prefPaginationRounds = 0
        while true {
            progressSyncInFlight = true
            preferenceSyncInFlight = true
            let config = progressSyncConfig
            let token = savedProgressSyncToken()
            let sharedServerID = progressSyncState.serverID ?? preferenceSyncState.serverID
            if progressSyncState.serverID == nil { progressSyncState.serverID = sharedServerID }
            if preferenceSyncState.serverID == nil { preferenceSyncState.serverID = sharedServerID }
            let didPrepareManualFullPull: Bool
            if currentReason == .manual,
               syncCategories.syncProgress,
               progressSyncState.shouldFullPullOnManualSync(localIsEmpty: progress.positions.isEmpty) {
                progressSyncState.prepareManualFullPull(userKey: userKey)
                didPrepareManualFullPull = true
            } else {
                didPrepareManualFullPull = false
            }

            seedExistingAIDataForPreferenceSyncIfNeeded()
            let progSnap: ProgressSyncMerger.PushSnapshot? = syncCategories.syncProgress
                ? ProgressSyncMerger.makePushSnapshot(userKey: userKey, book: progress, state: progressSyncState)
                : nil
            let prefSnap = PreferenceSyncMerger.makePushSnapshot(
                userKey: userKey,
                state: preferenceSyncState,
                allLocal: collectLocalPreferenceEntries(),
                excludeKinds: excludedPreferenceSyncKinds(),
                maxEntries: 500
            )

            do {
                let unified = try await progressSyncClient.syncV2(
                    configuration: config,
                    token: token,
                    userKey: userKey,
                    progressSnapshot: progSnap,
                    preferenceSnapshot: prefSnap
                )
                guard requestIsCurrent() else { break }
                guard unified.userKey == userKey else { throw ProgressSyncError.badResponse(200) }

                var pulledProgressCount = 0
                var pulledPrefCount = 0
                var pendingConflictMessage: String?

                if let progSnap, let progResp = unified.progress {
                    var mergedBook = progress
                    var nextState = progressSyncState
                    ProgressSyncMerger.applyResponse(
                        userKey: userKey,
                        snapshot: progSnap,
                        response: progResp,
                        book: &mergedBook,
                        state: &nextState
                    )
                    if didPrepareManualFullPull {
                        nextState.localClearNeedsFullPull = nil
                    }
                    progress = mergedBook
                    progressSyncState = nextState
                    if let sid = nextState.serverID {
                        userDB.saveCursor(
                            scope: homeSyncStorageScope ?? "device",
                            serverID: sid,
                            domain: "progress",
                            seq: nextState.lastServerSeqByUser[userKey] ?? 0,
                            clearBeforeMs: nextState.lastClearBeforeByUser[userKey].map(ProgressSyncMerger.milliseconds(from:)),
                            lastSyncedAt: nextState.lastSyncedAt
                        )
                    }
                    persistProgressSyncState()
                    flushPendingWritesWithoutSync()
                    pulledProgressCount = progResp.entries.count

                    let conflictCount = progResp.conflicts?.count ?? 0
                    if conflictCount > 0 {
                        if conflictRetries < 2, !progressSyncState.dirtyEpisodeIDs.isEmpty {
                            conflictRetries += 1
                            pendingProgressSyncFollowUp = true
                            pendingConflictMessage = "进度同步冲突，正在重试"
                        } else {
                            progressSyncState.lastError = "进度同步冲突，仍有 \(progressSyncState.dirtyEpisodeIDs.count) 项待重试"
                            persistProgressSyncState()
                        }
                    }

                    let hydratedTargets = progResp.entries.compactMap { $0.toPlaybackPosition() }
                    if !hydratedTargets.isEmpty {
                        Task(priority: .utility) { [weak self] in
                            await self?.hydrateSyncedSubjectsIfNeeded(for: hydratedTargets)
                            await self?.reconcileWatchedStatesFromSyncedProgress(hydratedTargets)
                        }
                    }
                }

                if let prefResp = unified.preferences {
                    applyPreferenceSyncResponse(userKey: userKey, snapshot: prefSnap, response: prefResp)
                    pulledPrefCount = prefResp.entries.count
                    if prefResp.hasMore == true, prefPaginationRounds < 10 {
                        prefPaginationRounds += 1
                        pendingPreferenceSyncFollowUp = true
                    }
                }

                if currentReason == .manual && !suppressToast && unified.preferences?.hasMore != true {
                    let err = progressSyncState.lastError ?? preferenceSyncState.lastError
                    showToast(err ?? pendingConflictMessage
                              ?? "已同步（拉取 \(pulledProgressCount) 条进度 · \(pulledPrefCount) 项偏好）")
                }
            } catch is CancellationError {
                progressSyncInFlight = false
                preferenceSyncInFlight = false
                pendingProgressSyncFollowUp = false
                pendingPreferenceSyncFollowUp = false
                return
            } catch {
                guard requestIsCurrent() else { break }
                let message = (error as? any LocalizedError)?.errorDescription ?? "云端同步失败"
                progressSyncState.lastError = message
                preferenceSyncState.lastError = message
                persistProgressSyncState()
                persistPreferenceSyncState()
                if currentReason == .manual && !suppressToast {
                    showToast(message)
                }
            }

            progressSyncInFlight = false
            preferenceSyncInFlight = false
            if pendingProgressSyncFollowUp || pendingPreferenceSyncFollowUp {
                pendingProgressSyncFollowUp = false
                pendingPreferenceSyncFollowUp = false
                currentReason = .mutation
                continue
            }
            break
        }
        if progressSyncInFlight || preferenceSyncInFlight {
            progressSyncInFlight = false
            preferenceSyncInFlight = false
            pendingProgressSyncFollowUp = false
            pendingPreferenceSyncFollowUp = false
        }
    }

    /// Lightweight read-only micro-pull (`GET /v2/sync`) run concurrently during
    /// playback preparation with an 800ms cap so cross-device handoff always
    /// resumes from the freshest timestamp without blocking video start.
    func prePlayMicroSync(timeoutMilliseconds: Int = 800) async {
        guard !usesFixtures,
              (syncCategories.syncProgress || syncCategories.syncSources),
              progressSyncConfig.isEnabled,
              progressSyncConfig.isConfigured,
              let userKey = progressSyncUserKey,
              !progressSyncInFlight else { return }

        let config = progressSyncConfig
        let token = savedProgressSyncToken()
        let progressSince = syncCategories.syncProgress
            ? (progressSyncState.lastServerSeqByUser[userKey] ?? 0)
            : nil
        let preferencesSince = syncCategories.syncSources
            ? (preferenceSyncState.lastServerSeqByUser[userKey] ?? 0)
            : nil
        let expectedServerID = progressSyncState.serverID ?? preferenceSyncState.serverID
        let client = progressSyncClient
        let revision = homeSyncConfigurationRevision

        let excludedKinds = excludedPreferenceSyncKinds()
        let fetchTask = Task<UnifiedSyncResponseDTO?, Never> {
            try? await client.pullV2(
                configuration: config,
                token: token,
                userKey: userKey,
                progressSinceSeq: progressSince,
                preferencesSinceSeq: preferencesSince,
                expectedServerID: expectedServerID,
                excludePreferenceKinds: excludedKinds
            )
        }
        let timeoutTask = Task {
            try? await Task.sleep(for: .milliseconds(timeoutMilliseconds))
            fetchTask.cancel()
        }
        let response = await fetchTask.value
        timeoutTask.cancel()

        guard let response,
              homeSyncConfigurationRevision == revision,
              progressSyncUserKey == userKey else {
            return
        }
        let hasProgress = response.progress.map {
            !$0.entries.isEmpty || !$0.deletions.isEmpty || $0.clearBeforeMs != nil
        } ?? false
        let hasPreferences = response.preferences.map {
            !$0.entries.isEmpty || !$0.deletions.isEmpty
        } ?? false
        guard hasProgress || hasPreferences else { return }

        if let progResp = response.progress, let progressSince {
            let emptySnapshot = ProgressSyncMerger.PushSnapshot(
                sinceSeq: progressSince,
                entries: [],
                deletions: [],
                clearBefore: nil
            )
            var mergedBook = progress
            var nextState = progressSyncState
            ProgressSyncMerger.applyResponse(
                userKey: userKey,
                snapshot: emptySnapshot,
                response: progResp,
                book: &mergedBook,
                state: &nextState
            )
            progress = mergedBook
            progressSyncState = nextState
            persistProgressSyncState()
            flushPendingWritesWithoutSync()
        }

        if let prefResp = response.preferences, let preferencesSince {
            let emptySnapshot = PreferenceSyncMerger.PushSnapshot(
                sinceSeq: preferencesSince,
                entries: [],
                deletions: [],
                editedAtByKey: preferenceSyncState.editedAtByKey ?? [:],
                serverID: preferenceSyncState.serverID
            )
            applyPreferenceSyncResponse(userKey: userKey, snapshot: emptySnapshot, response: prefResp)
        }
    }

    /// Wraps background-transition sync inside the platform's OS background-task
    /// grace window (e.g. `UIApplication.beginBackgroundTask` on iOS/tvOS).
    func flushForBackgroundTransition() {
        guard !usesFixtures else { return }
        environment.backgroundTaskRunner.run(name: "doki.sync.background") { [weak self] in
            guard let self else { return }
            await self.syncAll(trigger: .background)
        }
    }
}
