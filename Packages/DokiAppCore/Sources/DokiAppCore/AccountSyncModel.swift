import Foundation
import DokiCore

public struct BangumiPendingIntentDisplay: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let isBlocked: Bool

    public init(id: String, title: String, detail: String, isBlocked: Bool) {
        self.id = id
        self.title = title
        self.detail = detail
        self.isBlocked = isBlocked
    }
}

@MainActor
public extension AppModel {
    func restoreSyncQueue() {
        if let data = defaults.data(forKey: "doki.sync.queue.v1"),
           let queue = try? JSONDecoder().decode(AccountIntentQueue.self, from: data) {
            syncQueue = queue
        }
        let pendingCount = activeAccountScope != nil ? bangumiPendingSyncCount : syncQueue.items.count
        syncStatus = pendingCount == 0 ? "无待同步" : "\(pendingCount) 项待同步"
    }

    func persistSyncQueue() {
        if let data = try? JSONEncoder().encode(syncQueue) {
            defaults.set(data, forKey: "doki.sync.queue.v1")
        }
    }

    /// The persistence scope of the active account. It is intentionally
    /// separate from `isBangumiSignedIn`: tests and fixture accounts can switch
    /// scopes without a Keychain token, while network writes still require one.
    var activeAccountScope: String? { accountScope }

    @discardableResult
    func enqueueCollection(_ subject: Subject, state: Subject.FollowState, edits: CollectionEdits? = nil, changeStatus: Bool = true) -> Bool {
        guard subject.isBangumiBacked, demoAccountID == nil, let scope = activeAccountScope,
              isBangumiSignedIn || scope.hasPrefix("direct:") else { return false }
        markFollowActivity(subject.id)
        let type: Int = switch state {
        case .planned: 1
        case .completed: 2
        case .watching: 3
        case .paused: 4
        case .dropped: 5
        }
        syncQueue.enqueue(scope: scope, entity: "subject:\(subject.bgmSubjectId)", value: type,
                          collectionEdits: edits, changeCollectionStatus: changeStatus)
        persistSyncQueue()
        Task { await flushSyncIntents() }
        return true
    }

    var canQueueBangumiWatch: Bool {
        !usesFixtures && demoAccountID == nil && activeAccountScope?.hasPrefix("direct:") == true
    }

    func enqueueWatch(_ episode: Episode, watched: Bool) {
        recordSyncedWatchedEpisode(episode, watched: watched)
        guard !episode.isProvisional, episode.bgmEpisodeId > 0 else { return }
        let subjectID = subject(id: episode.subjectID)?.bgmSubjectId
            ?? (episode.subjectID.hasPrefix("bgm-") ? Int(episode.subjectID.dropFirst(4)) : nil)
        enqueueWatch(episodeID: episode.id, bgmEpisodeID: episode.bgmEpisodeId,
                     subjectBGMID: subjectID ?? 0, watched: watched)
    }

    /// Persist watch intent even if the known account's token needs renewal.
    /// The scope and live credential are checked separately when sending.
    /// When `watched == true`, automatically ensures the subject is collected /
    /// promoted to "在看" according to `bangumiSyncPolicy` so Bangumi never
    /// rejects the episode write with HTTP 400.
    func enqueueWatch(episodeID: String, bgmEpisodeID: Int, subjectBGMID: Int, watched: Bool) {
        guard canQueueBangumiWatch, let scope = activeAccountScope, bgmEpisodeID > 0 else { return }
        if subjectBGMID > 0 { markFollowActivity("bgm-\(subjectBGMID)") }
        let parent = subjectBGMID > 0 ? "subject:\(subjectBGMID)" : nil
        if watched, subjectBGMID > 0 {
            ensureCollectionForWatch(subjectBGMID: subjectBGMID, scope: scope)
        }
        syncQueue.enqueue(scope: scope, entity: "episode:\(bgmEpisodeID)",
                          value: watched ? 1 : 0, parent: parent)
        persistSyncQueue()
        if watched, subjectBGMID > 0 {
            evaluateAutoCompleteAfterWatch(subjectID: "bgm-\(subjectBGMID)", bgmSubjectID: subjectBGMID, scope: scope)
        }
        if accountSessionExpired {
            syncStatus = "Bangumi 登录已失效；重新登录同一账号后补传已看进度"
        } else {
            updateBangumiSyncStatus(scope: scope)
        }
        Task { await flushSyncIntents() }
    }

    /// Ensures a confirmed-uncollected or planned/paused subject transitions to `.watching`
    /// before writing watched episodes, matching Animeko's tracking semantics.
    /// When the account's collection list has not yet been fetched (e.g., offline before first sync),
    /// skips proactive collection creation so an unknown remote status (such as "看过") is never
    /// overwritten — if Bangumi later returns HTTP 400, `flushSyncIntents` self-heals automatically.
    func ensureCollectionForWatch(subjectBGMID: Int, scope: String) {
        guard subjectBGMID > 0 else { return }
        let localID = "bgm-\(subjectBGMID)"
        let entity = "subject:\(subjectBGMID)"
        let hasPendingSubject = syncQueue.items.contains { $0.scope == scope && $0.entity == entity }
        let currentType = followOverrides[localID].map(Self.collectionType(for:)) ?? accountCollectionTypes[localID]
        if currentType == nil {
            let collectionsKnown = !accountCollectionTypes.isEmpty || accountStatus?.bangumi != nil
            guard collectionsKnown, bangumiSyncPolicy.autoCollectOnWatch, !hasPendingSubject else { return }
            followOverrides[localID] = .watching
            catalogSubjects[localID]?.followState = .watching
            markFollowActivity(localID)
            accountCollectionIDs.insert(localID)
            syncQueue.enqueue(scope: scope, entity: entity, value: 3, autoGenerated: true)
            persistSyncQueue()
        } else if (currentType == 1 || currentType == 4), bangumiSyncPolicy.autoAdvanceToWatching {
            // Planned (1) or Paused (4) -> Watching (3)
            followOverrides[localID] = .watching
            catalogSubjects[localID]?.followState = .watching
            markFollowActivity(localID)
            syncQueue.enqueue(scope: scope, entity: entity, value: 3, autoGenerated: true)
            persistSyncQueue()
        }
    }

    /// Promotes a currently `.watching` finished subject to `.completed` once
    /// every aired main episode is watched (guarded against rewatches of already
    /// `.completed` shows or still-airing series).
    func evaluateAutoCompleteAfterWatch(subjectID: String, bgmSubjectID: Int, scope: String) {
        guard bangumiSyncPolicy.autoCompleteWhenAllWatched,
              bgmSubjectID > 0,
              resolvedFollowState(for: subjectID) == .watching,
              let subject = subject(id: subjectID),
              subject.isRealCatalog,
              subject.totalEpisodes > 0 else { return }
        let chapters = episodes(for: subject).filter { !$0.isProvisional }
        guard chapters.count >= subject.totalEpisodes else { return }
        let now = Date.now
        let allAiredAndWatched = chapters.allSatisfy { ep in
            let aired = ep.airDate.map { DiscoveryPolicy.calendar.startOfDay(for: $0) <= DiscoveryPolicy.calendar.startOfDay(for: now) } ?? (ep.availability == .available)
            let watched = manualWatchOverrides[ep.id] ?? remoteEpisodeStates[ep.id] ?? false
            return aired && watched
        }
        guard allAiredAndWatched else { return }
        followOverrides[subjectID] = .completed
        catalogSubjects[subjectID]?.followState = .completed
        markFollowActivity(subjectID)
        syncQueue.enqueue(scope: scope, entity: "subject:\(bgmSubjectID)", value: 2, autoGenerated: true)
        persistSyncQueue()
        showToast("《\(subject.title)》已看完，已自动标记为「看过」")
    }

    func discardSyncIntent(id: String) {
        syncQueue.discard(id: id)
        persistSyncQueue()
        if let scope = activeAccountScope {
            updateBangumiSyncStatus(scope: scope)
        }
    }

    func discardAllFailedSyncIntents() {
        guard let scope = activeAccountScope else { return }
        syncQueue.discardBlocked(scope: scope)
        persistSyncQueue()
        updateBangumiSyncStatus(scope: scope)
    }

    func queueHasPendingEpisode(_ bgmEpisodeID: Int) -> Bool {
        guard let scope = activeAccountScope else { return false }
        return syncQueue.items.contains { $0.scope == scope && $0.entity == "episode:\(bgmEpisodeID)" }
    }

    var bangumiPendingIntents: [AccountIntent] {
        guard let scope = activeAccountScope else { return [] }
        return syncQueue.items.filter { $0.scope == scope }
    }

    var bangumiPendingSyncCount: Int {
        bangumiPendingIntents.count
    }

    var bangumiFailedSyncCount: Int {
        bangumiPendingIntents.filter { $0.blockedHTTPStatus != nil }.count
    }

    /// True when the active account's outbox has either 4xx-blocked intents or
    /// pending intents whose last delivery attempt failed (timeout, 5xx, network).
    var bangumiHasSyncFailure: Bool {
        bangumiFailedSyncCount > 0
            || (bangumiPendingSyncCount > 0 && (directSyncFailures > 0 || directSyncLastError != nil))
    }

    /// True when any Bangumi sync surface (session, write outbox, or account pull) needs attention.
    var bangumiHasAnySyncIssue: Bool {
        accountSessionExpired || bangumiHasSyncFailure || accountError != nil
    }

    /// Combined SyncServer summary for rows labeled "跨端进度与偏好", surfacing
    /// either progress or preference errors so preference failures are never hidden.
    var crossDeviceSyncStatusSummary: String {
        if !progressSyncConfig.isConfigured {
            return "未配置服务器地址"
        }
        if !progressSyncConfig.isEnabled {
            return "已停用"
        }
        if progressSyncUserKey == nil {
            return "请先登录 Bangumi 账号"
        }
        if progressSyncInFlight || preferenceSyncInFlight {
            return "正在同步进度与偏好…"
        }
        if let error = progressSyncState.lastError, !error.isEmpty {
            return error
        }
        if let error = preferenceSyncState.lastError, !error.isEmpty {
            return error.contains("偏好") ? error : "偏好同步异常：\(error)"
        }
        let pending = progressSyncPendingCount + preferenceSyncPendingCount
        let latestDate = [progressSyncState.lastSyncedAt, preferenceSyncState.lastSyncedAt]
            .compactMap { $0 }
            .max()
        if let date = latestDate {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "M月d日 HH:mm"
            if pending > 0 {
                return "上次同步 \(formatter.string(from: date)) · 待传 \(pending) 项"
            }
            return "上次同步 \(formatter.string(from: date))"
        }
        return pending > 0 ? "尚未同步 · 待传 \(pending) 项" : "已就绪，等待首次同步"
    }

    /// Human-readable rows describing each pending Bangumi write intent for the active account.
    var bangumiPendingIntentDisplays: [BangumiPendingIntentDisplay] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return bangumiPendingIntents.map { item in
            let title = describePendingIntentTitle(item)
            var detailParts: [String] = []
            if let status = item.blockedHTTPStatus {
                if let msg = item.failureMessage, !msg.isEmpty {
                    detailParts.append("HTTP \(status)：\(msg)")
                } else {
                    detailParts.append("被 Bangumi 拒绝（HTTP \(status)）")
                }
            } else if let err = directSyncLastError, !err.isEmpty {
                detailParts.append("上次写回失败：\(err)")
            } else {
                detailParts.append("等待同步")
            }
            if let created = item.createdAt {
                detailParts.append(formatter.string(from: created))
            }
            return BangumiPendingIntentDisplay(
                id: item.id,
                title: title,
                detail: detailParts.joined(separator: " · "),
                isBlocked: item.blockedHTTPStatus != nil
            )
        }
    }

    private func describePendingIntentTitle(_ item: AccountIntent) -> String {
        let parts = item.entity.split(separator: ":")
        guard parts.count == 2, let rawID = Int(parts[1]) else {
            return item.entity
        }
        if parts[0] == "episode" {
            let epLocalID = "bgm-ep-\(rawID)"
            let parentBGMID = item.parent.flatMap(subjectID(from:))
            let subjectLocalID = parentBGMID.map { "bgm-\($0)" } ?? episode(id: epLocalID)?.subjectID
            let subjectTitle = subjectLocalID.flatMap { subject(id: $0)?.title }
            let ep = episode(id: epLocalID)
            let epLabel: String
            if let ep {
                if ep.sort.isFinite, abs(ep.sort.rounded() - ep.sort) > 0.0001 {
                    epLabel = "第 \(String(format: "%g", ep.sort)) 集"
                } else {
                    epLabel = "第 \(ep.number) 集"
                }
            } else {
                epLabel = "分集 #\(rawID)"
            }
            let action = item.value == 1 ? "标记已看" : "取消已看"
            if let subjectTitle, !subjectTitle.isEmpty {
                return "《\(subjectTitle)》\(epLabel) · \(action)"
            }
            if let parentBGMID {
                return "条目 #\(parentBGMID) · \(epLabel) · \(action)"
            }
            return "\(epLabel) · \(action)"
        }
        if parts[0] == "subject" {
            let subjectTitle = subject(id: "bgm-\(rawID)")?.title
            let name = subjectTitle.map { "《\($0)》" } ?? "条目 #\(rawID)"
            if item.collectionStatusUnchanged == true {
                return "\(name) · 更新评分/短评"
            }
            let stateLabel: String = switch item.value {
            case 1: "想看"
            case 2: "看过"
            case 3: "在看"
            case 4: "搁置"
            case 5: "抛弃"
            default: "收藏状态"
            }
            return "\(name) · 标记为「\(stateLabel)」"
        }
        return item.entity
    }

    static func briefBangumiSyncError(_ error: any Error) -> String {
        if let service = error as? DirectServiceError {
            if let status = service.status {
                if status == 401 { return "登录已失效" }
                if status == 429 { return "请求额度受限" }
                if status >= 500 { return "Bangumi 服务异常 HTTP \(status)" }
                return "HTTP \(status)"
            }
            switch service.kind {
            case .timeout: return "请求超时"
            case .dns: return "域名解析失败"
            case .network: return "网络连接失败"
            case .redirect: return "重定向异常"
            case .format: return "响应格式异常"
            case .policy, .unsupported, .http:
                return service.message.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut: return "请求超时"
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                 .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed:
                return "网络连接失败"
            default:
                return "网络异常"
            }
        }
        let desc = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
        return desc.isEmpty ? "未知错误" : desc
    }

    func flushSyncIntents() async {
        guard !syncBusy, let scope = activeAccountScope, isBangumiSignedIn,
              demoAccountID == nil, let token = environment.credentialStore.bangumiToken,
              !accountSessionExpired, Date.now >= directSyncRetryAfter else { return }
        let credentialRevision = bangumiCredentialRevision
        func currentSession() -> Bool {
            accountScope == scope && bangumiCredentialRevision == credentialRevision
                && environment.credentialStore.bangumiToken == token
        }

        let pending = syncQueue.items.filter { $0.scope == scope }
        var latestByEntity: [String: AccountIntent] = [:]
        for item in pending { latestByEntity[item.entity] = item }
        let effective = pending.filter { latestByEntity[$0.entity]?.id == $0.id }
        let superseded = Set(pending.filter { latestByEntity[$0.entity]?.id != $0.id }.map(\.id))
        if !superseded.isEmpty {
            syncQueue.items.removeAll { superseded.contains($0.id) }
            persistSyncQueue()
        }
        let ready = effective.filter { $0.blockedHTTPStatus == nil }
        guard !ready.isEmpty else {
            updateBangumiSyncStatus(scope: scope)
            return
        }
        let readyIDs = Set(ready.map(\.id))
        syncBusy = true
        defer {
            syncBusy = false
            if !currentSession() || syncQueue.items.contains(where: {
                $0.scope == scope && $0.blockedHTTPStatus == nil && !readyIDs.contains($0.id)
            }) {
                Task { await flushSyncIntents() }
            }
        }

        do {
            // Process explicit collection changes before their episode writes.
            for item in ready where item.entity.hasPrefix("subject:") {
                guard currentSession() else { return }
                guard isLatestIntent(item) else { continue }
                do {
                    let detail = try await directAccount.sendIntent(item, username: activeBangumiUsername, token: token)
                    guard currentSession() else { return }
                    acknowledge(item, collection: detail)
                } catch let error as DirectServiceError {
                    guard currentSession() else { return }
                    if handleFlushFailure(error) { return }
                    guard let status = error.status, [400, 403, 404, 409, 422].contains(status) else { throw error }
                    blockIntent(item, status: status)
                }
            }

            let episodeItems = ready.filter { $0.entity.hasPrefix("episode:") }
            for group in episodeGroups(episodeItems) {
                guard currentSession() else { return }
                let current = group.filter(isLatestIntent)
                guard let first = current.first else { continue }
                let ids = current.compactMap { Int($0.entity.dropFirst("episode:".count)) }
                do {
                    if let parentID = first.parent.flatMap(subjectID(from:)), !ids.isEmpty {
                        try await directAccount.setEpisodeWatched(
                            subjectID: parentID, episodeIDs: ids, watched: first.value == 1, token: token
                        )
                    } else {
                        for item in current {
                            guard currentSession() else { return }
                            guard isLatestIntent(item) else { continue }
                            _ = try await directAccount.sendIntent(item, username: activeBangumiUsername, token: token)
                            guard currentSession() else { return }
                            acknowledge(item)
                        }
                        continue
                    }
                    guard currentSession() else { return }
                    for item in current { acknowledge(item) }
                } catch let error as DirectServiceError {
                    guard currentSession() else { return }
                    if handleFlushFailure(error) { return }
                    // HTTP 400 self-healing: when marking episodes watched on a subject
                    // that wasn't collected yet on Bangumi, auto-collect as "在看" and retry once.
                    // Never auto-collect for unwatch (value == 0) or 404.
                    if error.status == 400,
                       first.value == 1,
                       bangumiSyncPolicy.autoCollectOnWatch,
                       let parentID = first.parent.flatMap(subjectID(from:)),
                       !ids.isEmpty {
                        do {
                            try await directAccount.updateCollection(subjectID: parentID, type: 3, username: activeBangumiUsername, token: token)
                            guard currentSession() else { return }
                            let localID = "bgm-\(parentID)"
                            accountCollectionTypes[localID] = 3
                            accountCollectionIDs.insert(localID)
                            catalogSubjects[localID]?.followState = .watching
                            try await directAccount.setEpisodeWatched(
                                subjectID: parentID, episodeIDs: ids, watched: true, token: token
                            )
                            guard currentSession() else { return }
                            for item in current { acknowledge(item) }
                            continue
                        } catch let healError as DirectServiceError {
                            guard currentSession() else { return }
                            if handleFlushFailure(healError) { return }
                            let status = healError.status ?? 400
                            for item in current { blockIntent(item, status: status, message: healError.localizedDescription) }
                            continue
                        }
                    }
                    guard let status = error.status, [400, 403, 404, 409, 422].contains(status) else { throw error }
                    // A 404 does not authorize changing the parent collection.
                    for item in current { blockIntent(item, status: status, message: error.localizedDescription) }
                }
            }

            directSyncFailures = 0
            directSyncLastError = nil
            directSyncRetryAfter = .distantPast
            syncRetryTask?.cancel()
            syncRetryTask = nil
            updateBangumiSyncStatus(scope: scope)
        } catch is CancellationError {
        } catch {
            guard currentSession() else { return }
            directSyncFailures += 1
            let reason = Self.briefBangumiSyncError(error)
            directSyncLastError = reason
            let delay = min(300, 5 * pow(2, Double(max(0, directSyncFailures - 1))))
            directSyncRetryAfter = .now.addingTimeInterval(delay)
            syncStatus = "同步失败（\(reason)），本机操作已保留，将自动重试。"
            scheduleSyncRetry(after: delay)
        }
    }

    private func handleFlushFailure(_ error: DirectServiceError) -> Bool {
        if error.status == 401 {
            accountSessionExpired = true
            accountStatus = nil
            directAccountID = nil
            directSyncLastError = nil
            syncStatus = "Bangumi 登录已失效；本机操作已保留，请重新登录"
            return true
        }
        if error.status == 429 {
            let delay = 60.0
            directSyncRetryAfter = .now.addingTimeInterval(delay)
            directSyncLastError = "请求额度受限"
            syncStatus = "Bangumi 请求额度受限，\(Int(delay)) 秒后重试"
            scheduleSyncRetry(after: delay)
            return true
        }
        return false
    }

    private func isLatestIntent(_ item: AccountIntent) -> Bool {
        syncQueue.items.last { $0.scope == item.scope && $0.entity == item.entity }?.id == item.id
    }

    private func acknowledge(_ item: AccountIntent, collection: BangumiCollectionDetail? = nil) {
        guard syncQueue.items.contains(where: { $0.id == item.id }) else { return }
        let isLatest = isLatestIntent(item)
        let revision = String((Int64(item.expectedRevision) ?? 0) + 1)
        syncQueue.acknowledge(item, revision: revision)
        persistSyncQueue()
        defaults.set(Date.now, forKey: "doki.bangumi.lastWrite." + item.scope)
        guard isLatest else { return }
        if item.entity.hasPrefix("episode:"),
           let bgmEpisodeID = Int(item.entity.dropFirst("episode:".count)) {
            let localID = "bgm-ep-\(bgmEpisodeID)"
            let watched = item.value == 1
            if manualWatchOverrides[localID] == watched {
                manualWatchOverrides.removeValue(forKey: localID)
            }
            remoteEpisodeStates[localID] = watched
        } else if item.entity.hasPrefix("subject:"),
                  let bgmSubjectID = Int(item.entity.dropFirst("subject:".count)) {
            let localID = "bgm-\(bgmSubjectID)"
            let type = collection?.type ?? item.value
            followOverrides.removeValue(forKey: localID)
            accountCollectionTypes[localID] = type
            accountCollectionIDs.insert(localID)
            // A parent explicitly collected in Doki can unblock its earlier
            // episode writes. Keep unrelated rejections in the queue.
            for index in syncQueue.items.indices
            where syncQueue.items[index].scope == item.scope
                && syncQueue.items[index].parent == item.entity
                && syncQueue.items[index].blockedHTTPStatus == 400 {
                syncQueue.items[index].blockedHTTPStatus = nil
            }
            persistSyncQueue()
            catalogSubjects[localID]?.followState = AppModel.followState(for: type)
            if let collection {
                accountCollectionRates[localID] = collection.rate.flatMap { $0 > 0 ? $0 : nil }
                accountCollectionTags[localID] = collection.tags
                cacheCollectionReview(collection, subjectID: localID)
            }
        }
    }

    private func blockIntent(_ item: AccountIntent, status: Int, message: String? = nil) {
        guard let index = syncQueue.items.firstIndex(where: { $0.id == item.id }) else { return }
        syncQueue.items[index].blockedHTTPStatus = status
        syncQueue.items[index].failureMessage = message
        persistSyncQueue()
    }

    private func updateBangumiSyncStatus(scope: String) {
        let pending = syncQueue.items.filter { $0.scope == scope }
        let blocked = pending.compactMap(\.blockedHTTPStatus)
        if let status = blocked.last {
            let uncollected = pending.contains { item in
                guard item.blockedHTTPStatus == 400, item.entity.hasPrefix("episode:"),
                      let parentID = item.parent.flatMap(subjectID(from:)) else { return false }
                return accountCollectionTypes["bgm-\(parentID)"] == nil
            }
            syncStatus = uncollected
                ? "分集写回被拒绝。若作品尚未收藏，请先收藏，再点「立即同步」"
                : "\(blocked.count) 项被 Bangumi 拒绝（HTTP \(status)），操作仍保留"
        } else if !pending.isEmpty {
            if let reason = directSyncLastError, !reason.isEmpty {
                syncStatus = "同步失败（\(reason)），\(pending.count) 项待重试"
            } else {
                syncStatus = "\(pending.count) 项待同步到 Bangumi"
            }
        } else {
            directSyncLastError = nil
            directSyncFailures = 0
            if let date = defaults.object(forKey: "doki.bangumi.lastWrite." + scope) as? Date {
                syncStatus = "上次写回 " + date.formatted(.dateTime.month().day().hour().minute())
            } else {
                syncStatus = "无待同步操作"
            }
        }
    }

    private func subjectID(from entity: String) -> Int? {
        let parts = entity.split(separator: ":")
        guard parts.count == 2 else { return nil }
        return Int(parts[1])
    }

    private func episodeGroups(_ items: [AccountIntent]) -> [[AccountIntent]] {
        var groups: [[AccountIntent]] = []
        for item in items {
            if let first = groups.last?.first, first.parent != nil, first.parent == item.parent, first.value == item.value {
                groups[groups.count - 1].append(item)
            } else {
                groups.append([item])
            }
        }
        return groups
    }

    func reconfirmOldAuthorizationIntents() { showToast("旧 Hub 或其他账号的操作已隔离，请在当前账号重新操作。") }
    func retryFailedSync(entity: String? = nil) async {
        syncRetryTask?.cancel()
        syncRetryTask = nil
        directSyncRetryAfter = .distantPast
        for index in syncQueue.items.indices where syncQueue.items[index].scope == activeAccountScope
            && (entity == nil || syncQueue.items[index].entity == entity) {
            syncQueue.items[index].blockedHTTPStatus = nil
        }
        persistSyncQueue()
        await flushSyncIntents()
    }

    private func scheduleSyncRetry(after delay: TimeInterval) {
        syncRetryTask?.cancel()
        syncRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.flushSyncIntents()
        }
    }
    func retryConflictedIntents() { Task { await retryFailedSync() } }
    func discardConflictedIntents() async { await flushSyncIntents() }
}
