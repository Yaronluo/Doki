import Foundation
import DokiCore
import DokiDanmaku
import DokiPlayback

@MainActor
public extension AppModel {
    private static let preferenceSyncStateKey = "doki.preferenceSync.state.v1"
    private static let globalRecordKey = "global"

    var preferenceSyncPendingCount: Int {
        preferenceSyncState.dirtyKeys.count + preferenceSyncState.pendingDeletions.count
    }

    var preferenceSyncStatusSummary: String {
        if !progressSyncConfig.isConfigured {
            return "未配置服务器地址"
        }
        if !progressSyncConfig.isEnabled {
            return "已停用"
        }
        if progressSyncUserKey == nil {
            return "请先登录 Bangumi 账号"
        }
        if preferenceSyncInFlight {
            return "正在同步选源、弹幕与习惯…"
        }
        if let error = preferenceSyncState.lastError, !error.isEmpty {
            return error
        }
        if let date = preferenceSyncState.lastSyncedAt {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "M月d日 HH:mm"
            let pending = preferenceSyncPendingCount
            if pending > 0 {
                return "上次同步 \(formatter.string(from: date)) · 待传 \(pending) 项"
            }
            return "上次同步 \(formatter.string(from: date))"
        }
        let pending = preferenceSyncPendingCount
        return pending > 0 ? "尚未同步 · 待传 \(pending) 项" : "已就绪，等待首次同步"
    }

    func restorePreferenceSyncPersistence() {
        guard !usesFixtures else {
            preferenceSyncState = PreferenceSyncState()
            return
        }
        if let data = defaults.data(forKey: Self.preferenceSyncStateKey),
           let stored = try? JSONDecoder().decode(PreferenceSyncState.self, from: data) {
            preferenceSyncState = stored
        } else {
            preferenceSyncState = PreferenceSyncState()
        }
    }

    func persistPreferenceSyncState() {
        guard !usesFixtures else { return }
        if let data = try? JSONEncoder().encode(preferenceSyncState) {
            let key = homeSyncStorageScope.map { "doki.account.preference-state.v1." + $0 } ?? Self.preferenceSyncStateKey
            defaults.set(data, forKey: key)
            userDB.saveBlob(data, scope: homeSyncStorageScope ?? "device", bucket: "sync", key: "preference_state")
        }
    }

    func persistHomePreferenceValues(scope: String?) {
        let snapshot = HomePreferenceValues(
            manualMemories: manualMemories,
            subjectSourceBindings: subjectSourceBindings,
            danmakuMappings: danmakuMappings,
            danmakuOffsets: danmakuOffsets,
            blocklist: .init(blockedKeywords: danmakuPreferences.blockedKeywords, regexRules: danmakuPreferences.regexRules),
            customRules: customOnlineRules,
            sourceSubscriptions: sourceSubscriptions.map(\.syncPayload),
            disabledRuleIDs: Array(disabledOnlineRuleIDs).sorted(),
            sourceSelection: sourceSelectionPreferences,
            rememberManualSelection: rememberManualSelection,
            playbackPreferences: playbackPreferences,
            bangumiSyncPolicy: bangumiSyncPolicy,
            subjectTrackPreferences: subjectTrackPreferences,
            hiddenContinueWatching: hiddenContinueWatching,
            searchHistory: searchHistory,
            syncedCollectionRecords: syncedCollectionRecords,
            syncedWatchedRecords: syncedWatchedRecords
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            let scopeName = scope ?? "device"
            defaults.set(data, forKey: "doki.account.preference-values.v1." + scopeName)
            if !usesFixtures {
                userDB.saveBlob(data, scope: scopeName, bucket: "sync", key: "preference_values")
            }
        }
    }

    @discardableResult
    func restoreHomePreferenceValues(scope: String?) -> Bool {
        let scopeName = scope ?? "device"
        let decoder = JSONDecoder()
        let saved: HomePreferenceValues? =
            (usesFixtures ? nil : userDB.loadCodable(HomePreferenceValues.self, scope: scopeName, bucket: "sync", key: "preference_values"))
            ?? defaults.data(forKey: "doki.account.preference-values.v1." + scopeName)
                .flatMap { try? decoder.decode(HomePreferenceValues.self, from: $0) }
            ?? defaults.data(forKey: "doki.home.preference-values." + scopeName)
                .flatMap { try? decoder.decode(HomePreferenceValues.self, from: $0) }
        guard saved != nil || scope == "new-account" else { return false }
        applyingRemotePreferences = true
        manualMemories = saved?.manualMemories ?? [:]
        if let bindings = saved?.subjectSourceBindings {
            subjectSourceBindings = bindings
        }
        danmakuMappings = saved?.danmakuMappings ?? [:]
        danmakuOffsets = saved?.danmakuOffsets ?? [:]
        var settings = danmakuPreferences
        settings.blockedKeywords = saved?.blocklist.blockedKeywords ?? []
        settings.regexRules = saved?.blocklist.regexRules ?? []
        danmakuPreferences = settings
        customOnlineRules = saved?.customRules ?? []
        if let savedSubs = saved?.sourceSubscriptions, !savedSubs.isEmpty {
            let existingByID = Dictionary(uniqueKeysWithValues: sourceSubscriptions.map { ($0.id, $0) })
            var mergedSubs: [SourceSubscription] = []
            for payload in savedSubs {
                guard let validURL = SourceSubscriptionURL.canonicalString(payload.url) else { continue }
                if var existing = existingByID[payload.id] {
                    existing.name = payload.name
                    existing.url = validURL
                    existing.enabled = payload.enabled
                    existing.autoUpdate = payload.autoUpdate
                    mergedSubs.append(existing)
                } else {
                    mergedSubs.append(SourceSubscription(
                        id: payload.id,
                        name: payload.name,
                        url: validURL,
                        enabled: payload.enabled,
                        autoUpdate: payload.autoUpdate,
                        isBuiltInDefault: validURL == activeBuiltInConfig.defaultSourceSubscriptionURL,
                        addedAt: payload.addedAt
                    ))
                }
            }
            sourceSubscriptions = mergedSubs
            persistSourceSubscriptions(syncRemote: false)
        }
        if let disabled = saved?.disabledRuleIDs {
            disabledOnlineRuleIDs = Set(disabled)
        }
        if let sourceSelection = saved?.sourceSelection {
            sourceSelectionPreferences = sourceSelection
        }
        if let remember = saved?.rememberManualSelection {
            rememberManualSelection = remember
        }
        if let playback = saved?.playbackPreferences {
            playbackPreferences = playback
        }
        if let policy = saved?.bangumiSyncPolicy {
            bangumiSyncPolicy = policy
        }
        if let tracks = saved?.subjectTrackPreferences {
            subjectTrackPreferences = tracks
        }
        if let hidden = saved?.hiddenContinueWatching {
            hiddenContinueWatching = hidden
        }
        if let history = saved?.searchHistory {
            searchHistory = history
        }
        if let syncedCollections = saved?.syncedCollectionRecords {
            syncedCollectionRecords = syncedCollections
            for (subjectID, rec) in syncedCollections where followOverrides[subjectID] == nil {
                followOverrides[subjectID] = rec.state
            }
        }
        if let syncedWatched = saved?.syncedWatchedRecords {
            syncedWatchedRecords = syncedWatched
            for (epID, rec) in syncedWatched where manualWatchOverrides[epID] == nil {
                manualWatchOverrides[epID] = rec.watched
            }
        }
        danmakuRevision &+= 1
        installMaintainedSources()
        applyingRemotePreferences = false
        syncBlocklistKeySnapshot()
        return saved != nil
    }

    func markPreferenceDirty(kind: PreferenceSyncKind, recordKey: String, at date: Date = .now) {
        preferenceSyncState.markRecorded(kind: kind, recordKey: recordKey, at: date)
        persistPreferenceSyncState()
        if !usesFixtures { persistHomePreferenceValues(scope: homeSyncStorageScope) }
    }

    func markPreferenceDeleted(kind: PreferenceSyncKind, recordKey: String) {
        preferenceSyncState.markDeleted(kind: kind, recordKey: recordKey)
        persistPreferenceSyncState()
        if !usesFixtures { persistHomePreferenceValues(scope: homeSyncStorageScope) }
    }

    // MARK: - Fine-Grained Dirty Tracking Helpers

    func currentBlocklistItems() -> [String: BlocklistItemPayload] {
        var result: [String: BlocklistItemPayload] = [:]
        for keyword in danmakuPreferences.blockedKeywords {
            let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let item = BlocklistItemPayload(kind: .keyword, pattern: trimmed)
            result[item.recordKey] = item
        }
        for rule in danmakuPreferences.regexRules {
            let trimmed = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let item = BlocklistItemPayload(
                kind: .regex,
                pattern: trimmed,
                name: rule.name,
                enabled: rule.enabled
            )
            result[item.recordKey] = item
        }
        return result
    }

    func syncBlocklistKeySnapshot() {
        lastKnownBlocklistKeys = Set(currentBlocklistItems().keys)
    }

    func reconcileBlocklistItemChanges() {
        let current = currentBlocklistItems()
        let newKeys = Set(current.keys)
        let removed = lastKnownBlocklistKeys.subtracting(newKeys)
        let addedOrChanged = newKeys.subtracting(lastKnownBlocklistKeys)
        for key in addedOrChanged {
            markPreferenceDirty(kind: .blocklistItem, recordKey: key)
        }
        for key in removed {
            markPreferenceDeleted(kind: .blocklistItem, recordKey: key)
        }
        // Also catch regex enabled/caseInsensitive flag toggles on existing patterns.
        if addedOrChanged.isEmpty && removed.isEmpty {
            for (key, item) in current where item.kind == .regex {
                markPreferenceDirty(kind: .blocklistItem, recordKey: key)
            }
        }
        lastKnownBlocklistKeys = newKeys
        scheduleDebouncedPreferenceSync()
    }

    func markBlocklistPreferenceDirty() {
        reconcileBlocklistItemChanges()
    }

    nonisolated static func danmakuLogicChanged(from old: DanmakuPreferences, to new: DanmakuPreferences) -> Bool {
        old.showsColor != new.showsColor
            || old.offsetSeconds != new.offsetSeconds
            || old.showsScroll != new.showsScroll
            || old.showsTop != new.showsTop
            || old.showsBottom != new.showsBottom
            || old.textConversion != new.textConversion
            || old.sourcePreferences != new.sourcePreferences
            || old.deduplicateBurst != new.deduplicateBurst
    }

    func markDanmakuLogicPreferenceDirty() {
        markPreferenceDirty(kind: .danmakuLogic, recordKey: Self.globalRecordKey)
        scheduleDebouncedPreferenceSync()
    }

    func markSourcePolicyPreferenceDirty() {
        markPreferenceDirty(kind: .sourcePolicy, recordKey: Self.globalRecordKey)
        scheduleDebouncedPreferenceSync()
    }

    func markPlaybackBehaviorPreferenceDirty() {
        markPreferenceDirty(kind: .playbackBehavior, recordKey: Self.globalRecordKey)
        scheduleDebouncedPreferenceSync()
    }

    func reconcileSubjectTrackChanges(
        oldValue: [String: SubjectTrackPreference],
        newValue: [String: SubjectTrackPreference]
    ) {
        var changed = false
        for (subjectID, pref) in newValue where oldValue[subjectID] != pref {
            markPreferenceDirty(kind: .subjectTrack, recordKey: subjectID)
            changed = true
        }
        for subjectID in oldValue.keys where newValue[subjectID] == nil {
            markPreferenceDeleted(kind: .subjectTrack, recordKey: subjectID)
            changed = true
        }
        if changed { scheduleDebouncedPreferenceSync() }
    }

    func markHiddenContinueDirty(subjectID: String) {
        markPreferenceDirty(kind: .hiddenContinue, recordKey: subjectID)
        scheduleDebouncedPreferenceSync()
    }

    func markSearchHistoryPreferenceDirty() {
        markPreferenceDirty(kind: .searchHistory, recordKey: Self.globalRecordKey)
        scheduleDebouncedPreferenceSync()
    }

    func markCustomSourceRuleDirty(ruleID: String) {
        markPreferenceDirty(kind: .customSourceRule, recordKey: ruleID)
        scheduleDebouncedPreferenceSync()
    }

    func markManualMemoryDirty(subjectID: String) {
        markPreferenceDirty(kind: .manualMemory, recordKey: subjectID)
        scheduleDebouncedPreferenceSync()
    }

    /// Coalesces rapid preference edits (e.g. reordering sources, adjusting offset,
    /// adding multiple keywords) over 1.5s into a single network round-trip.
    func scheduleDebouncedPreferenceSync() {
        guard !usesFixtures,
              progressSyncConfig.isEnabled,
              progressSyncConfig.isConfigured,
              progressSyncUserKey != nil else { return }
        preferenceDebounceTask?.cancel()
        preferenceDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let self else { return }
            self.schedulePreferenceSync(reason: .mutation)
        }
    }

    func schedulePreferenceSync(reason: ProgressSyncTrigger) {
        guard !usesFixtures,
              progressSyncConfig.isEnabled,
              progressSyncConfig.isConfigured,
              progressSyncUserKey != nil else {
            return
        }
        if preferenceSyncInFlight {
            pendingPreferenceSyncFollowUp = true
            return
        }
        preferenceSyncTask?.cancel()
        preferenceSyncTask = Task { [weak self] in
            await self?.syncPreferences(reason: reason)
        }
    }

    func syncPreferences(reason: ProgressSyncTrigger = .manual) async {
        guard !usesFixtures else { return }
        guard progressSyncConfig.isEnabled, progressSyncConfig.isConfigured else {
            if reason == .manual {
                showToast("请先开启并配置同步服务器")
            }
            return
        }
        guard let userKey = progressSyncUserKey else {
            if reason == .manual {
                showToast("登录 Bangumi 账号后才能同步偏好")
            }
            return
        }
        updateHomeSyncStorageScope()
        if preferenceSyncInFlight {
            pendingPreferenceSyncFollowUp = true
            return
        }

        let revision = homeSyncConfigurationRevision
        let accountRevision = bangumiCredentialRevision
        func requestIsCurrent() -> Bool {
            homeSyncConfigurationRevision == revision && bangumiCredentialRevision == accountRevision
                && progressSyncUserKey == userKey
        }
        var currentReason = reason
        var pageCount = 0
        while true {
            preferenceSyncInFlight = true
            let config = progressSyncConfig
            let token = savedProgressSyncToken()
            if preferenceSyncState.serverID == nil { preferenceSyncState.serverID = progressSyncState.serverID }
            seedExistingAIDataForPreferenceSyncIfNeeded()
            let snapshot = PreferenceSyncMerger.makePushSnapshot(
                userKey: userKey,
                state: preferenceSyncState,
                allLocal: collectLocalPreferenceEntries(),
                excludeKinds: excludedPreferenceSyncKinds(),
                maxEntries: 500
            )
            do {
                let response = try await preferenceSyncClient.sync(
                    configuration: config,
                    token: token,
                    userKey: userKey,
                    snapshot: snapshot
                )
                guard requestIsCurrent() else { break }
                guard response.userKey == userKey else { throw ProgressSyncError.badResponse(200) }
                applyPreferenceSyncResponse(userKey: userKey, snapshot: snapshot, response: response)
                if response.hasMore == true, pageCount < 10 {
                    pageCount += 1
                    pendingPreferenceSyncFollowUp = true
                }
                if currentReason == .manual && response.hasMore != true {
                    showToast(preferenceSyncState.lastError ?? "已同步选源、弹幕与偏好（拉取 \(response.entries.count) 条更新）")
                }
            } catch is CancellationError {
                preferenceSyncInFlight = false
                pendingPreferenceSyncFollowUp = false
                return
            } catch {
                guard requestIsCurrent() else { break }
                let message = (error as? ProgressSyncError) == .badResponse(404)
                    ? "服务器尚未启用偏好同步，请升级 SyncServer"
                    : (error as? any LocalizedError)?.errorDescription ?? "偏好同步失败"
                preferenceSyncState.lastError = message
                persistPreferenceSyncState()
                if currentReason == .manual {
                    showToast(message)
                }
            }
            preferenceSyncInFlight = false
            if pendingPreferenceSyncFollowUp {
                pendingPreferenceSyncFollowUp = false
                currentReason = .mutation
                continue
            }
            break
        }
        if preferenceSyncInFlight {
            preferenceSyncInFlight = false
            pendingPreferenceSyncFollowUp = false
            schedulePreferenceSync(reason: .accountActivated)
        }
    }

    func applyPreferenceSyncResponse(
        userKey: String,
        snapshot: PreferenceSyncMerger.PushSnapshot,
        response: PreferenceSyncResponseDTO
    ) {
        var nextState = preferenceSyncState
        PreferenceSyncMerger.applyResponse(
            userKey: userKey,
            snapshot: snapshot,
            response: response,
            state: &nextState,
            applyEntry: { [weak self] kind, key, payload, date in
                self?.applyRemotePreference(kind: kind, recordKey: key, payload: payload, updatedAt: date)
            },
            applyDeletion: { [weak self] kind, key, _ in
                self?.applyRemotePreferenceDeletion(kind: kind, recordKey: key)
            }
        )
        preferenceSyncState = nextState
        if !syncCategories.syncAIAPIKeys, let remoteSlots = response.remoteAPIKeyAccounts {
            syncRemoteAPIKeyAccountsFromServer(remoteSlots)
        }
        if let serverID = nextState.serverID {
            userDB.saveCursor(
                scope: homeSyncStorageScope ?? "device",
                serverID: serverID,
                domain: "preferences",
                seq: nextState.lastServerSeqByUser[userKey] ?? 0,
                lastSyncedAt: nextState.lastSyncedAt
            )
        }
        persistPreferenceSyncState()
        persistHomePreferenceValues(scope: homeSyncStorageScope)
        if preferRemoteAIAPIKeysOnNextPull {
            preferRemoteAIAPIKeysOnNextPull = false
        }
    }

    func collectLocalPreferenceEntries() -> [PreferenceSyncMerger.LocalEntry] {
        var entries: [PreferenceSyncMerger.LocalEntry] = []

        if syncCategories.syncSources {
            for (subjectID, memory) in manualMemories {
                guard let payload = try? AnyCodableJSON.encode(memory) else { continue }
                entries.append(.init(
                    kind: .manualMemory,
                    recordKey: subjectID,
                    payload: payload,
                    updatedAt: max(memory.updatedAt, preferenceEditDate(kind: .manualMemory, key: subjectID))
                ))
            }
            // Last-used line per subject. Stored under the existing
            // `source_policy` kind with a `binding:` key so older clients and
            // SyncServer deployments keep working without a schema change.
            let orderedBindings = subjectSourceBindings
                .map { subjectID, memory -> (String, DirectSubjectSourceBinding, Date) in
                    let fallback = progress.latestPosition(forSubject: subjectID)?.updatedAt
                        ?? Date(timeIntervalSince1970: 1)
                    let date = max(memory.updatedAt ?? memory.binding.updatedAt ?? fallback,
                                   preferenceEditDate(kind: .sourcePolicy,
                                                      key: AppModel.sourceBindingRecordKey(subjectID: subjectID)))
                    return (subjectID, memory, date)
                }
                .sorted { $0.2 > $1.2 }
                .prefix(200)
            for (subjectID, memory, date) in orderedBindings {
                var payloadValue = memory
                payloadValue.updatedAt = date
                payloadValue.binding.updatedAt = date
                guard let payload = try? AnyCodableJSON.encode(payloadValue) else { continue }
                entries.append(.init(
                    kind: .sourcePolicy,
                    recordKey: AppModel.sourceBindingRecordKey(subjectID: subjectID),
                    payload: payload,
                    updatedAt: date
                ))
            }
            for rule in customOnlineRules {
                guard let payload = try? AnyCodableJSON.encode(rule) else { continue }
                entries.append(.init(
                    kind: .customSourceRule,
                    recordKey: rule.id,
                    payload: payload,
                    updatedAt: preferenceEditDate(kind: .customSourceRule, key: rule.id)
                ))
            }
            for sub in sourceSubscriptions {
                guard let payload = try? AnyCodableJSON.encode(sub.syncPayload) else { continue }
                entries.append(.init(
                    kind: .sourceSubscription,
                    recordKey: sub.id,
                    payload: payload,
                    updatedAt: preferenceEditDate(kind: .sourceSubscription, key: sub.id)
                ))
            }
            if let sourcePolicyPayload = try? AnyCodableJSON.encode(
                SourcePolicySyncPayload(
                    disabledRuleIDs: Array(disabledOnlineRuleIDs).sorted(),
                    sourceSelection: sourceSelectionPreferences,
                    rememberManualSelection: rememberManualSelection
                )
            ) {
                entries.append(.init(
                    kind: .sourcePolicy,
                    recordKey: Self.globalRecordKey,
                    payload: sourcePolicyPayload,
                    updatedAt: preferenceEditDate(kind: .sourcePolicy, key: Self.globalRecordKey)
                ))
            }
        }

        if syncCategories.syncDanmaku {
            for (episodeID, mapping) in danmakuMappings {
                guard let payload = try? AnyCodableJSON.encode(mapping) else { continue }
                entries.append(.init(
                    kind: .danmakuMapping,
                    recordKey: episodeID,
                    payload: payload,
                    updatedAt: max(mapping.updatedAt, preferenceEditDate(kind: .danmakuMapping, key: episodeID))
                ))
            }
            for (sourceID, offset) in danmakuOffsets {
                guard let payload = try? AnyCodableJSON.encode(OffsetPreferencePayload(seconds: offset.seconds)) else { continue }
                entries.append(.init(
                    kind: .danmakuOffset,
                    recordKey: sourceID,
                    payload: payload,
                    updatedAt: max(offset.updatedAt, preferenceEditDate(kind: .danmakuOffset, key: sourceID))
                ))
            }
            // Per-item OR-Set blocklist entries (conflict-free union across devices).
            for (key, item) in currentBlocklistItems() {
                guard let payload = try? AnyCodableJSON.encode(item) else { continue }
                entries.append(.init(
                    kind: .blocklistItem,
                    recordKey: key,
                    payload: payload,
                    updatedAt: preferenceEditDate(kind: .blocklistItem, key: key)
                ))
            }
            if let logicPayload = try? AnyCodableJSON.encode(
                DanmakuLogicSyncPayload(from: danmakuPreferences)
            ) {
                entries.append(.init(
                    kind: .danmakuLogic,
                    recordKey: Self.globalRecordKey,
                    payload: logicPayload,
                    updatedAt: preferenceEditDate(kind: .danmakuLogic, key: Self.globalRecordKey)
                ))
            }
        }

        if syncCategories.syncBehavior {
            if let behaviorPayload = try? AnyCodableJSON.encode(
                PlaybackBehaviorSyncPayload(
                    playback: playbackPreferences,
                    bangumiSyncPolicy: bangumiSyncPolicy
                )
            ) {
                entries.append(.init(
                    kind: .playbackBehavior,
                    recordKey: Self.globalRecordKey,
                    payload: behaviorPayload,
                    updatedAt: preferenceEditDate(kind: .playbackBehavior, key: Self.globalRecordKey)
                ))
            }
            for (subjectID, pref) in subjectTrackPreferences {
                guard let payload = try? AnyCodableJSON.encode(pref) else { continue }
                entries.append(.init(
                    kind: .subjectTrack,
                    recordKey: subjectID,
                    payload: payload,
                    updatedAt: max(pref.updatedAt, preferenceEditDate(kind: .subjectTrack, key: subjectID))
                ))
            }
        }

        if syncCategories.syncProgress {
            for (subjectID, hiddenAt) in hiddenContinueWatching {
                let payloadObj = HiddenContinueSyncPayload(hiddenAtMs: ProgressSyncMerger.milliseconds(from: hiddenAt))
                guard let payload = try? AnyCodableJSON.encode(payloadObj) else { continue }
                entries.append(.init(
                    kind: .hiddenContinue,
                    recordKey: subjectID,
                    payload: payload,
                    updatedAt: max(hiddenAt, preferenceEditDate(kind: .hiddenContinue, key: subjectID))
                ))
            }
            var collectionRecords = syncedCollectionRecords
            for (subjectID, state) in followOverrides where Subject.isCatalogSubjectID(subjectID) && collectionRecords[subjectID] == nil {
                let known = catalogSubjects[subjectID]
                collectionRecords[subjectID] = SyncedCollectionStatePayload(
                    subjectID: subjectID,
                    state: state,
                    rate: accountCollectionRates[subjectID],
                    bgmSubjectID: (known?.bgmSubjectId ?? 0) > 0 ? known?.bgmSubjectId : nil,
                    title: known?.title,
                    posterURL: known?.posterURL?.absoluteString,
                    updatedAt: preferenceEditDate(kind: .collectionState, key: subjectID)
                )
            }
            for (subjectID, record) in collectionRecords {
                guard let payload = try? AnyCodableJSON.encode(record) else { continue }
                entries.append(.init(
                    kind: .collectionState,
                    recordKey: subjectID,
                    payload: payload,
                    updatedAt: max(record.updatedAt, preferenceEditDate(kind: .collectionState, key: subjectID))
                ))
            }
            for (episodeID, record) in syncedWatchedRecords {
                guard let payload = try? AnyCodableJSON.encode(record) else { continue }
                entries.append(.init(
                    kind: .watchedEpisode,
                    recordKey: episodeID,
                    payload: payload,
                    updatedAt: max(record.updatedAt, preferenceEditDate(kind: .watchedEpisode, key: episodeID))
                ))
            }
        }

        if syncCategories.syncSearchHistory, !searchHistory.isEmpty {
            let stamp = preferenceEditDate(kind: .searchHistory, key: Self.globalRecordKey)
            if let payload = try? AnyCodableJSON.encode(SearchHistorySyncPayload(queries: searchHistory)) {
                entries.append(.init(
                    kind: .searchHistory,
                    recordKey: Self.globalRecordKey,
                    payload: payload,
                    updatedAt: stamp
                ))
            }
        }

        entries.append(contentsOf: collectLocalAIPreferenceEntries(editDateProvider: preferenceEditDate))

        return entries
    }

    private func preferenceEditDate(kind: PreferenceSyncKind, key: String) -> Date {
        let storageKey = PreferenceSyncRecordKey(kind: kind, recordKey: key).storageKey
        return preferenceSyncState.editedAtByKey?[storageKey]
            ?? (preferenceSyncState.dirtyKeys.contains(storageKey) ? .now : Date(timeIntervalSince1970: 1))
    }

    func applyRemotePreference(
        kind: PreferenceSyncKind,
        recordKey: String,
        payload: AnyCodableJSON,
        updatedAt: Date
    ) {
        if kind == .aiAPIKey && !syncCategories.syncAIAPIKeys {
            // Do NOT read or persist the secret when opt-in API key sync is disabled;
            // track only the non-secret slot name so AI Settings can show/hide the import banner accurately.
            recordRemoteAIAPIKeyAccount(recordKey)
            return
        }
        guard syncCategories.allows(kind) else { return }
        switch kind {
        case .manualMemory:
            guard let memory = try? payload.decode(ManualSourceMemory.self) else { return }
            if let local = manualMemories[recordKey], local.updatedAt > updatedAt { return }
            manualMemories[recordKey] = memory

        case .danmakuMapping:
            guard var mapping = try? payload.decode(DanmakuMapping.self) else { return }
            if let local = danmakuMappings[recordKey], local.updatedAt > updatedAt { return }
            mapping.updatedAt = updatedAt
            danmakuMappings[recordKey] = mapping
            danmakuRevision &+= 1

        case .danmakuOffset:
            let seconds = (payload.dictionary?["seconds"] as? Double)
                ?? (payload.dictionary?["seconds"] as? NSNumber)?.doubleValue
            guard let seconds, seconds.isFinite else { return }
            if let local = danmakuOffsets[recordKey], local.updatedAt > updatedAt { return }
            danmakuOffsets[recordKey] = DanmakuSourceOffset(seconds: seconds, updatedAt: updatedAt)

        case .blocklist:
            // Backwards-compatible union merge for legacy v1-v3 full-blob blocklist entries.
            guard let remote = try? payload.decode(BlocklistPreferencePayload.self) else { return }
            applyingRemotePreferences = true
            var prefs = danmakuPreferences
            var seenKW = Set(prefs.blockedKeywords.map { $0.lowercased() })
            for kw in remote.blockedKeywords where seenKW.insert(kw.lowercased()).inserted {
                prefs.blockedKeywords.append(kw)
            }
            var seenRegex = Set(prefs.regexRules.map(\.pattern))
            for rule in remote.regexRules where seenRegex.insert(rule.pattern).inserted {
                prefs.regexRules.append(rule)
            }
            danmakuPreferences = prefs.normalized()
            applyingRemotePreferences = false
            syncBlocklistKeySnapshot()

        case .blocklistItem:
            guard let item = try? payload.decode(BlocklistItemPayload.self) else { return }
            applyingRemotePreferences = true
            var prefs = danmakuPreferences
            switch item.kind {
            case .keyword:
                let normalized = item.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
                if !normalized.isEmpty,
                   !prefs.blockedKeywords.contains(where: { $0.caseInsensitiveCompare(normalized) == .orderedSame }) {
                    prefs.blockedKeywords.append(normalized)
                }
            case .regex:
                let normalized = item.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
                if !normalized.isEmpty {
                    if let idx = prefs.regexRules.firstIndex(where: { $0.pattern == normalized }) {
                        prefs.regexRules[idx].enabled = item.enabled
                        if !item.name.isEmpty { prefs.regexRules[idx].name = item.name }
                    } else {
                        prefs.regexRules.append(
                            DanmakuRegexRule(
                                name: item.name.isEmpty ? normalized : item.name,
                                pattern: normalized,
                                enabled: item.enabled
                            )
                        )
                    }
                }
            }
            danmakuPreferences = prefs.normalized()
            applyingRemotePreferences = false
            syncBlocklistKeySnapshot()

        case .customSourceRule:
            guard let rule = try? payload.decode(OnlineSourceRule.self), rule.supported else { return }
            applyingRemotePreferences = true
            if let index = customOnlineRules.firstIndex(where: { $0.id == recordKey }) {
                customOnlineRules[index] = rule
            } else {
                customOnlineRules.append(rule)
            }
            if let data = try? JSONEncoder().encode(customOnlineRules) {
                defaults.set(data, forKey: UpgradeKeys.customOnlineRules)
            }
            installMaintainedSources()
            applyingRemotePreferences = false

        case .sourceSubscription:
            guard let remote = try? payload.decode(SourceSubscriptionSyncPayload.self),
                  let canonicalURL = SourceSubscriptionURL.canonicalString(remote.url) else { return }
            applyingRemotePreferences = true
            var needsFetch = false
            if let index = sourceSubscriptions.firstIndex(where: { $0.id == recordKey || $0.url == canonicalURL }) {
                let urlChanged = sourceSubscriptions[index].url != canonicalURL
                sourceSubscriptions[index].name = remote.name
                sourceSubscriptions[index].url = canonicalURL
                sourceSubscriptions[index].enabled = remote.enabled
                sourceSubscriptions[index].autoUpdate = remote.autoUpdate
                needsFetch = urlChanged || contentStore.read(Self.subscriptionCacheKey(sourceSubscriptions[index].id)) == nil
            } else {
                let created = SourceSubscription(
                    id: recordKey,
                    name: remote.name,
                    url: canonicalURL,
                    enabled: remote.enabled,
                    autoUpdate: remote.autoUpdate,
                    isBuiltInDefault: canonicalURL == activeBuiltInConfig.defaultSourceSubscriptionURL,
                    addedAt: remote.addedAt
                )
                sourceSubscriptions.append(created)
                needsFetch = remote.enabled
            }
            persistSourceSubscriptions(syncRemote: false)
            rebuildEffectiveOnlineRules()
            applyingRemotePreferences = false
            if needsFetch, !usesFixtures {
                let subID = recordKey
                Task { @MainActor [weak self] in
                    _ = try? await self?.refreshSourceSubscription(id: subID)
                }
            }

        case .sourcePolicy:
            if let subjectID = AppModel.sourceBindingSubjectID(recordKey: recordKey) {
                guard var remote = try? payload.decode(DirectSubjectSourceBinding.self) else { return }
                let remoteDate = max(remote.updatedAt ?? updatedAt, updatedAt)
                if let local = subjectSourceBindings[subjectID],
                   (local.updatedAt ?? .distantPast) > remoteDate {
                    return
                }
                remote.updatedAt = remoteDate
                remote.binding.updatedAt = remoteDate
                subjectSourceBindings[subjectID] = remote
                let episodeID = "bgm-ep-\(remote.binding.bgmEpisodeID)"
                if let local = sourceBindings[episodeID],
                   (local.updatedAt ?? .distantPast) <= remoteDate {
                    sourceBindings[episodeID] = remote.binding
                } else if sourceBindings[episodeID] == nil {
                    sourceBindings[episodeID] = remote.binding
                }
                return
            }
            guard let remote = try? payload.decode(SourcePolicySyncPayload.self) else { return }
            applyingRemotePreferences = true
            disabledOnlineRuleIDs = Set(remote.disabledRuleIDs)
            sourceSelectionPreferences = remote.sourceSelection
            rememberManualSelection = remote.rememberManualSelection
            applyingRemotePreferences = false

        case .playbackBehavior:
            guard let remote = try? payload.decode(PlaybackBehaviorSyncPayload.self) else { return }
            applyingRemotePreferences = true
            playbackPreferences = remote.playback
            if let policy = remote.bangumiSyncPolicy {
                bangumiSyncPolicy = policy
            }
            applyingRemotePreferences = false

        case .danmakuLogic:
            guard let remote = try? payload.decode(DanmakuLogicSyncPayload.self) else { return }
            applyingRemotePreferences = true
            var prefs = danmakuPreferences
            remote.apply(to: &prefs)
            danmakuPreferences = prefs.normalized()
            danmakuRevision &+= 1
            applyingRemotePreferences = false

        case .subjectTrack:
            guard let remote = try? payload.decode(SubjectTrackPreference.self) else { return }
            if let local = subjectTrackPreferences[recordKey], local.updatedAt > updatedAt { return }
            applyingRemotePreferences = true
            subjectTrackPreferences[recordKey] = remote
            applyingRemotePreferences = false

        case .hiddenContinue:
            guard let remote = try? payload.decode(HiddenContinueSyncPayload.self) else { return }
            let remoteDate = ProgressSyncMerger.date(fromMilliseconds: remote.hiddenAtMs)
            if let local = hiddenContinueWatching[recordKey], local >= remoteDate { return }
            hiddenContinueWatching[recordKey] = remoteDate
            if !usesFixtures {
                defaults.set(hiddenContinueWatching, forKey: Self.hiddenContinueWatchingKey)
            }

        case .searchHistory:
            guard let remote = try? payload.decode(SearchHistorySyncPayload.self) else { return }
            // Merge remote queries ahead of local while preserving uniqueness, capped at 20.
            var seen = Set<String>()
            var merged: [String] = []
            for q in remote.queries + searchHistory {
                let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                    merged.append(trimmed)
                }
                if merged.count >= 20 { break }
            }
            searchHistory = merged
            defaults.set(searchHistory, forKey: "doki.searchHistory.v1")

        case .collectionState:
            guard var remote = try? payload.decode(SyncedCollectionStatePayload.self) else { return }
            let effectiveDate = max(remote.updatedAt, updatedAt)
            if let local = syncedCollectionRecords[recordKey], local.updatedAt > effectiveDate { return }
            remote.updatedAt = effectiveDate
            syncedCollectionRecords[recordKey] = remote
            followOverrides[recordKey] = remote.state
            if let rate = remote.rate, rate > 0 {
                accountCollectionRates[recordKey] = rate
            }
            if catalogSubjects[recordKey] != nil {
                catalogSubjects[recordKey]?.followState = remote.state
            } else if Subject.isCatalogSubjectID(recordKey), let title = remote.title, !title.isEmpty {
                let poster = remote.posterURL.flatMap(URL.init(string:))
                let bgmID = remote.bgmSubjectID ?? (recordKey.hasPrefix("bgm-") ? Int(recordKey.dropFirst(4)) ?? 0 : 0)
                catalogSubjects[recordKey] = Subject(
                    id: recordKey,
                    bgmSubjectId: bgmID,
                    title: title,
                    originalTitle: title,
                    tagline: "",
                    synopsis: "暂无简介",
                    year: 0,
                    season: "动画",
                    genres: [],
                    posterAsset: nil,
                    backdropAsset: nil,
                    accentHex: "8BB8C8",
                    rating: nil,
                    totalEpisodes: 0,
                    weekday: 0,
                    broadcastTime: "",
                    followState: remote.state,
                    updateState: .available,
                    isSeasonPick: false,
                    posterURL: poster,
                    cardPosterURL: poster
                )
            }
            schedulePersistCatalog()

        case .watchedEpisode:
            guard var remote = try? payload.decode(SyncedWatchedEpisodePayload.self) else { return }
            let effectiveDate = max(remote.updatedAt, updatedAt)
            if let local = syncedWatchedRecords[recordKey], local.updatedAt > effectiveDate { return }
            remote.updatedAt = effectiveDate
            syncedWatchedRecords[recordKey] = remote
            manualWatchOverrides[recordKey] = remote.watched

        case .aiSettings, .aiPersona, .aiMemory, .aiTranslation, .aiMessage, .aiTimelineMeta, .aiAPIKey:
            applyRemoteAIPreference(kind: kind, recordKey: recordKey, payload: payload, updatedAt: updatedAt)
        }
    }

    func applyRemotePreferenceDeletion(kind: PreferenceSyncKind, recordKey: String) {
        if kind == .aiAPIKey && !syncCategories.syncAIAPIKeys {
            // Server deleted a remote API key slot: keep local Keychain untouched and clear stale banner state.
            removeRemoteAIAPIKeyAccount(recordKey)
            return
        }
        guard syncCategories.allows(kind) else { return }
        switch kind {
        case .manualMemory:
            manualMemories[recordKey] = nil
        case .danmakuMapping:
            danmakuMappings.removeValue(forKey: recordKey)
            danmakuRevision &+= 1
        case .danmakuOffset:
            danmakuOffsets.removeValue(forKey: recordKey)
        case .blocklist:
            applyingRemotePreferences = true
            var prefs = danmakuPreferences
            prefs.blockedKeywords = []
            prefs.regexRules = []
            danmakuPreferences = prefs
            applyingRemotePreferences = false
            syncBlocklistKeySnapshot()
        case .blocklistItem:
            applyingRemotePreferences = true
            var prefs = danmakuPreferences
            prefs.blockedKeywords.removeAll { kw in
                BlocklistItemPayload(kind: .keyword, pattern: kw).recordKey == recordKey
            }
            prefs.regexRules.removeAll { rule in
                BlocklistItemPayload(kind: .regex, pattern: rule.pattern).recordKey == recordKey
            }
            danmakuPreferences = prefs.normalized()
            applyingRemotePreferences = false
            syncBlocklistKeySnapshot()
        case .customSourceRule:
            applyingRemotePreferences = true
            customOnlineRules.removeAll { $0.id == recordKey }
            if let data = try? JSONEncoder().encode(customOnlineRules) {
                defaults.set(data, forKey: UpgradeKeys.customOnlineRules)
            }
            installMaintainedSources()
            applyingRemotePreferences = false
        case .sourceSubscription:
            applyingRemotePreferences = true
            removeSourceSubscription(id: recordKey)
            applyingRemotePreferences = false
        case .sourcePolicy:
            guard let subjectID = AppModel.sourceBindingSubjectID(recordKey: recordKey) else { break }
            if let removed = subjectSourceBindings[subjectID]?.binding {
                let episodeIDs = sourceBindings.compactMap { episodeID, binding in
                    binding.ruleID == removed.ruleID && binding.subject.url == removed.subject.url
                        ? episodeID : nil
                }
                for episodeID in episodeIDs {
                    sourceBindings[episodeID] = nil
                }
            }
            subjectSourceBindings[subjectID] = nil
        case .playbackBehavior, .danmakuLogic:
            break
        case .subjectTrack:
            applyingRemotePreferences = true
            subjectTrackPreferences.removeValue(forKey: recordKey)
            applyingRemotePreferences = false
        case .hiddenContinue:
            hiddenContinueWatching.removeValue(forKey: recordKey)
            if !usesFixtures {
                defaults.set(hiddenContinueWatching, forKey: Self.hiddenContinueWatchingKey)
            }
        case .searchHistory:
            searchHistory = []
            defaults.set(searchHistory, forKey: "doki.searchHistory.v1")
        case .collectionState:
            syncedCollectionRecords.removeValue(forKey: recordKey)
            followOverrides.removeValue(forKey: recordKey)
        case .watchedEpisode:
            syncedWatchedRecords.removeValue(forKey: recordKey)
            manualWatchOverrides.removeValue(forKey: recordKey)

        case .aiSettings, .aiPersona, .aiMemory, .aiTranslation, .aiMessage, .aiTimelineMeta, .aiAPIKey:
            applyRemoteAIPreferenceDeletion(kind: kind, recordKey: recordKey)
        }
    }
}

private struct HomePreferenceValues: Codable {
    var manualMemories: [String: ManualSourceMemory]
    var subjectSourceBindings: [String: DirectSubjectSourceBinding]?
    var danmakuMappings: [String: DanmakuMapping]
    var danmakuOffsets: [String: DanmakuSourceOffset]
    var blocklist: BlocklistPreferencePayload
    var customRules: [OnlineSourceRule]
    var sourceSubscriptions: [SourceSubscriptionSyncPayload]?
    var disabledRuleIDs: [String]?
    var sourceSelection: SourceSelectionPreferences?
    var rememberManualSelection: Bool?
    var playbackPreferences: PlaybackPreferences?
    var bangumiSyncPolicy: BangumiSyncPolicy?
    var subjectTrackPreferences: [String: SubjectTrackPreference]?
    var hiddenContinueWatching: [String: Date]?
    var searchHistory: [String]?
    var syncedCollectionRecords: [String: SyncedCollectionStatePayload]?
    var syncedWatchedRecords: [String: SyncedWatchedEpisodePayload]?
}

private struct BlocklistPreferencePayload: Codable, Sendable {
    var blockedKeywords: [String]
    var regexRules: [DanmakuRegexRule]
}

private struct OffsetPreferencePayload: Codable, Sendable {
    var seconds: Double
}

private struct SourcePolicySyncPayload: Codable, Sendable {
    var disabledRuleIDs: [String]
    var sourceSelection: SourceSelectionPreferences
    var rememberManualSelection: Bool
}

private struct PlaybackBehaviorSyncPayload: Codable, Sendable {
    var playback: PlaybackPreferences
    var bangumiSyncPolicy: BangumiSyncPolicy?
}

private struct DanmakuLogicSyncPayload: Codable, Sendable {
    var showsColor: Bool
    var offsetSeconds: Double
    var showsScroll: Bool
    var showsTop: Bool
    var showsBottom: Bool
    var textConversion: DanmakuTextConversion
    var sourcePreferences: [String: DanmakuSourcePreference]
    var deduplicateBurst: Bool

    init(from prefs: DanmakuPreferences) {
        self.showsColor = prefs.showsColor
        self.offsetSeconds = prefs.offsetSeconds
        self.showsScroll = prefs.showsScroll
        self.showsTop = prefs.showsTop
        self.showsBottom = prefs.showsBottom
        self.textConversion = prefs.textConversion
        self.sourcePreferences = prefs.sourcePreferences
        self.deduplicateBurst = prefs.deduplicateBurst
    }

    func apply(to prefs: inout DanmakuPreferences) {
        prefs.showsColor = showsColor
        prefs.offsetSeconds = offsetSeconds
        prefs.showsScroll = showsScroll
        prefs.showsTop = showsTop
        prefs.showsBottom = showsBottom
        prefs.textConversion = textConversion
        prefs.sourcePreferences = sourcePreferences
        prefs.deduplicateBurst = deduplicateBurst
    }
}

private struct HiddenContinueSyncPayload: Codable, Sendable {
    var hiddenAtMs: Int64
}

private struct SearchHistorySyncPayload: Codable, Sendable {
    var queries: [String]
}
