import Foundation
import DokiCore
import DokiDanmaku
import DokiPlayback

public extension AppModel {
    enum UpgradeKeys {
        static let playbackPreferences = "doki.playback.preferences.v1"
        static let sourceSelectionPreferences = "doki.source.selection-preferences.v1"
        static let subjectTrackPreferences = "doki.subject.track-preferences.v1"
        static let playbackDiagnostics = "doki.playback.diagnostics.v1"
        static let pureBlackDark = "doki.appearance.pure-black.v1"
        static let visualEffectsLevel = "doki.appearance.effects.v1"
        static let loadingAnimationStyle = "doki.appearance.loadingAnimationStyle.v1"
        static let customOnlineRules = "doki.sources.custom-rules.v1"
    }

    func restoreUpgradeState(decoder: JSONDecoder = JSONDecoder()) {
        if let data = defaults.data(forKey: UpgradeKeys.playbackPreferences),
           let stored = try? decoder.decode(PlaybackPreferences.self, from: data) {
            playbackPreferences = stored
        }
        if let data = defaults.data(forKey: UpgradeKeys.sourceSelectionPreferences),
           let stored = try? decoder.decode(SourceSelectionPreferences.self, from: data) {
            sourceSelectionPreferences = stored
        }
        if let data = defaults.data(forKey: UpgradeKeys.subjectTrackPreferences),
           let stored = try? decoder.decode([String: SubjectTrackPreference].self, from: data) {
            subjectTrackPreferences = stored
        }
        if let data = defaults.data(forKey: UpgradeKeys.playbackDiagnostics),
           let stored = try? decoder.decode([PlaybackDiagnosticEvent].self, from: data) {
            playbackDiagnostics = Array(stored.suffix(120))
        }
        pureBlackDark = defaults.bool(forKey: UpgradeKeys.pureBlackDark)
        if let raw = defaults.string(forKey: UpgradeKeys.visualEffectsLevel),
           let level = DokiVisualEffectsLevel.fromStoredRawValue(raw) {
            visualEffectsLevel = level
        }
        if let raw = defaults.string(forKey: UpgradeKeys.loadingAnimationStyle),
           let style = DokiLoadingAnimationStyle.fromStoredRawValue(raw) {
            loadingAnimationStyle = style
        }
        if let data = defaults.data(forKey: UpgradeKeys.customOnlineRules),
           let rules = try? decoder.decode([OnlineSourceRule].self, from: data) {
            customOnlineRules = rules
        }
    }

    func persistPlaybackPreferences() {
        if let data = try? JSONEncoder().encode(playbackPreferences) {
            defaults.set(data, forKey: UpgradeKeys.playbackPreferences)
        }
    }

    func persistSourceSelectionPreferences() {
        if let data = try? JSONEncoder().encode(sourceSelectionPreferences) {
            defaults.set(data, forKey: UpgradeKeys.sourceSelectionPreferences)
        }
    }

    func persistSubjectTrackPreferences() {
        if let data = try? JSONEncoder().encode(subjectTrackPreferences) {
            defaults.set(data, forKey: UpgradeKeys.subjectTrackPreferences)
        }
    }

    func persistCustomOnlineRules() {
        if let data = try? JSONEncoder().encode(customOnlineRules) {
            defaults.set(data, forKey: UpgradeKeys.customOnlineRules)
        }
        for rule in customOnlineRules {
            markPreferenceDirty(kind: .customSourceRule, recordKey: rule.id)
        }
        schedulePreferenceSync(reason: .mutation)
    }

    // MARK: - Playback Diagnostics (#35)

    func appendDiagnostic(
        stage: String,
        sourceName: String? = nil,
        subjectTitle: String = "",
        episodeNumber: Int = 0,
        usedProxy: Bool = false,
        adsRemovedCount: Int = 0,
        message: String,
        isError: Bool = false
    ) {
        let taggedStage = isError ? "\(stage):error" : stage
        let event = PlaybackDiagnosticEvent(
            timestamp: .now,
            subjectTitle: subjectTitle,
            episodeNumber: episodeNumber,
            sourceName: sourceName ?? "默认",
            stage: taggedStage,
            usedProxy: usedProxy,
            adsRemovedCount: adsRemovedCount,
            detail: message
        )
        playbackDiagnostics.append(event)
        if playbackDiagnostics.count > 120 {
            playbackDiagnostics.removeFirst(playbackDiagnostics.count - 120)
        }
        if let data = try? JSONEncoder().encode(playbackDiagnostics) {
            defaults.set(data, forKey: UpgradeKeys.playbackDiagnostics)
        }
    }

    func clearDiagnostics() {
        playbackDiagnostics.removeAll()
        defaults.removeObject(forKey: UpgradeKeys.playbackDiagnostics)
    }

    func exportDiagnosticsText() -> String {
        let formatter = ISO8601DateFormatter()
        let lines = playbackDiagnostics.map { item in
            let ts = formatter.string(from: item.timestamp)
            let isErr = item.stage.hasSuffix(":error")
            let src = item.sourceName.isEmpty ? "" : " [\(item.sourceName)]"
            let flag = isErr ? "ERROR" : "INFO"
            let cleanStage = item.stage.replacingOccurrences(of: ":error", with: "")
            return "\(ts) [\(flag)] [\(cleanStage)]\(src) \(item.detail)"
        }
        return lines.isEmpty ? "暂无诊断事件记录。" : lines.joined(separator: "\n")
    }

    // MARK: - Per-Subject Audio / Subtitle Memory (#12)

    func trackPreference(for subjectID: String) -> SubjectTrackPreference? {
        subjectTrackPreferences[subjectID]
    }

    func saveTrackPreference(
        subjectID: String,
        audioCode: String?,
        audioName: String?,
        subtitleCode: String?,
        subtitleName: String?,
        subtitlesDisabled: Bool
    ) {
        let pref = SubjectTrackPreference(
            audioLanguageCode: audioCode,
            audioDisplayName: audioName,
            subtitleLanguageCode: subtitleCode,
            subtitleDisplayName: subtitleName,
            preferSubtitlesDisabled: subtitlesDisabled,
            updatedAt: .now
        )
        guard !pref.isEmpty else { return }
        subjectTrackPreferences[subjectID] = pref
    }

    // MARK: - Preloaded HLS Playlists

    func recordPreloadedPlaylists(_ playlists: [URL: PreloadedHLSPlaylist], now: Date = .now) {
        preloadedPlaylistsCache = preloadedPlaylistsCache.filter { now.timeIntervalSince($0.value.fetchedAt) <= 30 }
        guard !playlists.isEmpty else { return }
        for (url, entry) in playlists {
            preloadedPlaylistsCache[url] = entry
        }
        if preloadedPlaylistsCache.count > 8 {
            let sorted = preloadedPlaylistsCache.sorted { $0.value.fetchedAt > $1.value.fetchedAt }
            preloadedPlaylistsCache = Dictionary(uniqueKeysWithValues: sorted.prefix(8).map { ($0.key, $0.value) })
        }
    }

    func takePreloadedPlaylists(for url: URL, now: Date = .now) -> [URL: PreloadedHLSPlaylist] {
        preloadedPlaylistsCache = preloadedPlaylistsCache.filter { now.timeIntervalSince($0.value.fetchedAt) <= 30 }
        guard preloadedPlaylistsCache[url] != nil else { return [:] }
        return preloadedPlaylistsCache
    }

    // MARK: - Next Episode Pre-Resolution (#4)

    func preResolveNextEpisode(after route: PlaybackRoute) {
        guard let subject = subject(id: route.subjectID),
              subject.isRealCatalog,
              let nextEpisode = nextDirectEpisode(after: route) else {
            return
        }
        if preResolvedNextRoute?.episodeID == nextEpisode.id,
           preResolvedNextRouteAt.map({ Date.now.timeIntervalSince($0) <= 300 }) ?? true {
            return
        }
        guard preResolvingEpisodeID != nextEpisode.id else { return }
        preResolvingEpisodeID = nextEpisode.id
        let remembered = manualMemories[subject.id]
        let binding = subjectSourceBindings[subject.id]
        let rules = activeOnlineRulesSorted
        let excluded = directPlaybackOrigins[route.id]?.excludedCandidates ?? []
        Task { [weak self] in
            guard let self else { return }
            defer {
                Task { @MainActor [weak self] in
                    if self?.preResolvingEpisodeID == nextEpisode.id {
                        self?.preResolvingEpisodeID = nil
                    }
                }
            }
            do {
                let result: OnlinePlaybackResult?
                if let remembered, !rules.isEmpty {
                    let replay = try await playbackCoordinator.replayManual(
                        remembered,
                        targetSort: nextEpisode.sort,
                        rules: rules,
                        excluding: excluded,
                        ignoreCooldown: false
                    )
                    if case let .hit(hit, _) = replay {
                        result = hit
                    } else {
                        result = nil
                    }
                } else if let binding,
                          let rule = rules.first(where: { $0.id == binding.binding.ruleID }) {
                    let episodes = try await onlineSource.episodes(binding.binding.subject, rule: rule)
                    let channels = ManualEpisodeLayout.channels(episodes)
                    let targetSort = binding.binding.episode.number.map { $0 + (nextEpisode.sort - binding.bgmSort) }
                    let sameChannel = channels.first(where: { $0.name == binding.binding.episode.channel })?.episodes ?? episodes
                    let matched = sameChannel.first { ep in
                        if let targetSort, let num = ep.number {
                            return abs(num - targetSort) < 0.0001
                        }
                        return ep.number == Double(nextEpisode.number) || ep.number == nextEpisode.sort
                    }
                    if let matched {
                        let resolved = try await onlineSource.resolve(matched, rule: rule)
                        let probed = try await onlineSource.probe(resolved)
                        result = OnlinePlaybackResult(
                            candidate: OnlinePlaybackCandidate(rule: rule, subject: binding.binding.subject, episode: matched),
                            asset: probed
                        )
                    } else {
                        result = nil
                    }
                } else {
                    result = nil
                }
                guard let result, !Task.isCancelled else { return }
                let preRoute = PlaybackRoute(
                    episodeID: nextEpisode.id,
                    subjectID: subject.id,
                    subjectTitle: subject.title,
                    episodeNumber: nextEpisode.number,
                    episodeTitle: nextEpisode.title,
                    sourceID: result.candidate.episode.id,
                    sourceDisplayName: result.candidate.rule.name,
                    startAtSeconds: 0,
                    durationSeconds: nextEpisode.durationSeconds,
                    mediaURL: result.asset.url
                ).withMedia(
                    userAgent: result.asset.userAgent,
                    headers: result.asset.headers,
                    mediaType: result.asset.mediaType,
                    requiresProxy: result.asset.requiresProxy
                )
                let preloaded = result.asset.preloadedPlaylists
                await MainActor.run {
                    self.recordPreloadedPlaylists(preloaded)
                    self.preResolvedNextRoute = (
                        episodeID: nextEpisode.id,
                        route: preRoute,
                        rule: result.candidate.rule,
                        sourceSubject: result.candidate.subject,
                        sourceEpisode: result.candidate.episode
                    )
                    self.preResolvedNextRouteAt = .now
                    self.appendDiagnostic(
                        stage: "pre-resolve",
                        sourceName: result.candidate.rule.name,
                        message: "已预解析第 \(nextEpisode.number) 话播放地址"
                    )
                }
            } catch {
                await MainActor.run {
                    self.appendDiagnostic(
                        stage: "pre-resolve",
                        message: "预解析第 \(nextEpisode.number) 话未命中：\(error.localizedDescription)"
                    )
                }
            }
        }
    }

    func consumePreResolvedNextEpisode(for episode: Episode, in subject: Subject) -> PlaybackRoute? {
        guard let cached = preResolvedNextRoute, cached.episodeID == episode.id,
              let mediaURL = cached.route.mediaURL else { return nil }
        if let resolvedAt = preResolvedNextRouteAt, Date.now.timeIntervalSince(resolvedAt) > 300 {
            preResolvedNextRoute = nil
            preResolvedNextRouteAt = nil
            return nil
        }
        preResolvedNextRoute = nil
        preResolvedNextRouteAt = nil
        let resume = savedResumeSeconds(for: episode)
        let route = PlaybackRoute(
            episodeID: episode.id,
            subjectID: subject.id,
            subjectTitle: subject.title,
            episodeNumber: episode.number,
            episodeTitle: episode.title,
            sourceID: cached.route.sourceID,
            sourceDisplayName: cached.route.sourceDisplayName,
            startAtSeconds: resume,
            durationSeconds: episode.durationSeconds,
            mediaURL: mediaURL
        ).withMedia(
            userAgent: cached.route.mediaUserAgent,
            headers: cached.route.mediaHeaders,
            mediaType: cached.route.mediaType,
            requiresProxy: cached.route.requiresMediaProxy
        )
        sourceBindings[episode.id] = DirectSourceBinding(
            ruleID: cached.rule.id,
            subject: cached.sourceSubject,
            episode: cached.sourceEpisode,
            bgmEpisodeID: episode.bgmEpisodeId,
            revision: (sourceBindings[episode.id]?.revision ?? 0) + 1,
            provenance: DirectSourceProvenance.auto.rawValue
        )
        if let binding = sourceBindings[episode.id] {
            subjectSourceBindings[subject.id] = .init(binding: binding, bgmSort: episode.sort)
        }
        directPlaybackOrigins[route.id] = .init(
            rule: cached.rule,
            episode: cached.sourceEpisode,
            candidate: .init(rule: cached.rule, subject: cached.sourceSubject, episode: cached.sourceEpisode),
            excludedCandidates: [],
            recoveryCount: 0
        )
        return route
    }

    // MARK: - Top Shelf Sync (#25)

    func refreshTopShelfSnapshot() {
        let continueItems: [TopShelfItem] = continueWatching.prefix(8).map { item in
            TopShelfItem(
                id: "continue-\(item.subject.id)",
                subjectID: item.subject.id,
                title: item.subject.title,
                subtitle: "继续观看 · 第 \(item.episode.number) 话",
                imageURL: item.subject.posterURL?.absoluteString,
                playEpisodeID: item.episode.id
            )
        }
        let todayItems: [TopShelfItem] = todayAvailable.prefix(8).map { entry in
            TopShelfItem(
                id: "today-\(entry.subject.id)",
                subjectID: entry.subject.id,
                title: entry.subject.title,
                subtitle: entry.airDate.formatted(date: .omitted, time: .shortened) + " 更新",
                imageURL: entry.subject.posterURL?.absoluteString,
                playEpisodeID: nil
            )
        }
        let popularItems: [TopShelfItem] = seasonPicks.prefix(8).map { subject in
            TopShelfItem(
                id: "pick-\(subject.id)",
                subjectID: subject.id,
                title: subject.title,
                subtitle: subject.rating.map { String(format: "评分 %.1f", $0) } ?? "本季推荐",
                imageURL: subject.posterURL?.absoluteString,
                playEpisodeID: nil
            )
        }
        var sections: [TopShelfSection] = []
        if !continueItems.isEmpty {
            sections.append(TopShelfSection(id: "continue", title: "继续观看", items: continueItems))
        }
        if !todayItems.isEmpty {
            sections.append(TopShelfSection(id: "today", title: "今日新番", items: todayItems))
        }
        if !popularItems.isEmpty {
            sections.append(TopShelfSection(id: "picks", title: "热门精选", items: popularItems))
        }
        environment.snapshotWriter.saveTopShelfSnapshot(TopShelfSnapshot(sections: sections))
    }

    // MARK: - Batch Episode Marking & Collection Editing (#21, #22)

    func markEpisodesWatchedUpTo(_ episode: Episode, in subject: Subject) {
        let all = episodes(for: subject).filter { $0.sort <= episode.sort }
        guard !all.isEmpty else { return }
        let targets = all.filter { !isWatched($0) }
        if !targets.isEmpty {
            markFollowActivity(subject.id)
            var nextWatch = manualWatchOverrides
            var nextProgress = progress
            var progressChanged = false
            var queuedSync = false
            let batchSubjectBGMID = subject.bgmSubjectId > 0
                ? subject.bgmSubjectId
                : (subject.id.hasPrefix("bgm-") ? Int(subject.id.dropFirst(4)) ?? 0 : 0)
            if canQueueBangumiWatch, let scope = activeAccountScope, batchSubjectBGMID > 0 {
                ensureCollectionForWatch(subjectBGMID: batchSubjectBGMID, scope: scope)
            }
            for item in targets {
                nextWatch[item.id] = true
                if item.subjectID.hasPrefix("bgm-") {
                    let bgmEpisodeID = item.bgmEpisodeId
                    let bgmSubjectID = batchSubjectBGMID
                    if canQueueBangumiWatch,
                       let scope = activeAccountScope,
                       bgmEpisodeID > 0,
                       bgmSubjectID > 0 {
                        syncQueue.enqueue(
                            scope: scope,
                            entity: "episode:\(bgmEpisodeID)",
                            value: 1,
                            parent: "subject:\(bgmSubjectID)"
                        )
                        queuedSync = true
                    }
                } else {
                    nextProgress.record(
                        subjectID: item.subjectID,
                        episodeID: item.id,
                        positionSeconds: item.durationSeconds,
                        durationSeconds: item.durationSeconds,
                        sourceID: selectedSourceID,
                        subjectTitle: subject.title,
                        episodeTitle: item.title,
                        episodeNumber: item.number,
                        episodeSort: item.sort,
                        posterURL: subject.posterURL,
                        bgmSubjectID: subject.bgmSubjectId,
                        bgmEpisodeID: item.bgmEpisodeId
                    )
                    progressChanged = true
                }
            }
            manualWatchOverrides = nextWatch
            if progressChanged { progress = nextProgress }
            flushPendingWrites()
            if queuedSync, let scope = activeAccountScope {
                evaluateAutoCompleteAfterWatch(subjectID: subject.id, bgmSubjectID: batchSubjectBGMID, scope: scope)
                persistSyncQueue()
                Task { await flushSyncIntents() }
            }
        }
        showToast("已将第 \(episode.number) 话及之前共 \(all.count) 话标为已看")
    }

    var collectionReviewScope: String {
        activeAccountScope ?? "device.default"
    }

    func hasCollection(for subject: Subject) -> Bool {
        followOverrides[subject.id] != nil || accountCollectionIDs.contains(subject.id)
            || (!subject.isRealCatalog && subject.followState != .planned)
    }

    func collectionEditorDraft(for subject: Subject) -> CollectionEditorDraft {
        let pending = collectionReviewIntent(for: subject)?.collectionEdits
        let stored = storedCollectionReview(for: subject.id)
        return CollectionEditorDraft(
            rate: pending?.rate ?? stored?.rate ?? accountCollectionRates[subject.id] ?? 0,
            tags: pending?.tags ?? stored?.tags ?? accountCollectionTags[subject.id] ?? [],
            comment: pending?.comment ?? stored?.comment ?? "",
            isPrivate: pending?.isPrivate ?? stored?.isPrivate ?? false
        )
    }

    func refreshCollectionEditorDraft(for subject: Subject) async -> CollectionEditorDraft? {
        guard subject.isRealCatalog, isBangumiSignedIn, demoAccountID == nil, let scope = activeAccountScope,
              let token = environment.credentialStore.bangumiToken else { return nil }
        let credentialRevision = bangumiCredentialRevision
        let entity = "subject:\(subject.bgmSubjectId)"
        let revisionKey = scope + "|" + entity
        let reviewRevision = syncQueue.revisions[revisionKey]
        guard let remote = try? await directAccount.collection(
            subjectID: subject.bgmSubjectId,
            username: activeBangumiUsername,
            token: token
        ),
              !Task.isCancelled, credentialRevision == bangumiCredentialRevision, scope == activeAccountScope,
              syncQueue.revisions[revisionKey] == reviewRevision else { return nil }
        accountCollectionIDs.insert(subject.id)
        accountCollectionTypes[subject.id] = remote.type
        accountCollectionRates[subject.id] = remote.rate.flatMap { $0 > 0 ? $0 : nil }
        accountCollectionTags[subject.id] = remote.tags
        cacheCollectionReview(remote, subjectID: subject.id)
        return collectionEditorDraft(for: subject)
    }

    @discardableResult
    func saveCollectionEditorDraft(_ draft: CollectionEditorDraft, original: CollectionEditorDraft, subject: Subject) -> Bool {
        guard hasCollection(for: subject), draft.validationError(comparedTo: original) == nil else { return false }
        let edits = draft.edits(comparedTo: original)
        guard !edits.isEmpty else { return true }
        let queued = enqueueCollection(subject, state: resolvedFollowState(for: subject.id), edits: edits, changeStatus: false)
        if !queued {
            storeCollectionReview(
                .init(rate: draft.rate, comment: draft.normalizedComment, tags: draft.tags, isPrivate: draft.isPrivate),
                subjectID: subject.id
            )
        }
        if let rate = edits.rate { accountCollectionRates[subject.id] = rate > 0 ? rate : nil }
        if let tags = edits.tags { accountCollectionTags[subject.id] = tags }
        showToast(queued ? "评价已保存 · 待同步 Bangumi" : "评价已保存到本机")
        return true
    }

    func collectionReviewSync(for subject: Subject) -> CollectionReviewSync? {
        if let pending = collectionReviewIntent(for: subject), pending.collectionEdits != nil {
            if !isBangumiSignedIn { return .signInRequired }
            if pending.blockedHTTPStatus != nil || directSyncFailures > 0 { return .failed }
            return .pending
        }
        guard storedCollectionReview(for: subject.id) != nil else { return nil }
        return subject.isRealCatalog && demoAccountID == nil && activeAccountScope?.hasPrefix("direct:") == true ? .synced : .local
    }

    func retryCollectionReviewSync(for subject: Subject) async {
        await retryFailedSync(entity: "subject:\(subject.bgmSubjectId)")
    }

    internal func cacheCollectionReview(_ detail: BangumiCollectionDetail, subjectID: String) {
        let next = CollectionEdits(
            rate: detail.rate ?? 0,
            comment: detail.comment ?? "",
            tags: detail.tags ?? [],
            isPrivate: detail.isPrivate ?? false
        )
        if storedCollectionReview(for: subjectID) == next { return }
        storeCollectionReview(next, subjectID: subjectID)
    }

    private func collectionReviewIntent(for subject: Subject) -> AccountIntent? {
        guard let scope = activeAccountScope else { return nil }
        return syncQueue.items.last { $0.scope == scope && $0.entity == "subject:\(subject.bgmSubjectId)" }
    }

    private func storedCollectionReview(for subjectID: String) -> CollectionEdits? {
        let key = "doki.collectionReview.v1.\(collectionReviewScope).\(subjectID)"
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(CollectionEdits.self, from: data)
    }

    private func storeCollectionReview(_ review: CollectionEdits, subjectID: String) {
        let key = "doki.collectionReview.v1.\(collectionReviewScope).\(subjectID)"
        if let data = try? JSONEncoder().encode(review) { defaults.set(data, forKey: key) }
    }

    // MARK: - Custom Source Rules (#15) & Backup v2 (#33)

    struct OnlineRuleImportReport: Sendable, Equatable {
        public let added: Int
        public let updated: Int
        public var total: Int { added + updated }
    }

    func importCustomOnlineRules(from data: Data) throws -> OnlineRuleImportReport {
        let imported = try SourceRuleCatalog.decodeCustomImport(data)
        guard !imported.isEmpty else { throw DirectServiceError("导入文件中没有有效的片源规则。") }
        var added = 0
        var updated = 0
        for rule in imported where rule.supported {
            if let index = customOnlineRules.firstIndex(where: { $0.id == rule.id }) {
                customOnlineRules[index] = rule
                updated += 1
            } else {
                customOnlineRules.append(rule)
                added += 1
            }
            if let index = onlineRules.firstIndex(where: { $0.id == rule.id }) {
                onlineRules[index] = rule
            } else {
                onlineRules.append(rule)
            }
        }
        persistCustomOnlineRules()
        return OnlineRuleImportReport(added: added, updated: updated)
    }

    /// Removes a user-imported rule only. Maintained catalog rules are not
    /// deletable here; they follow the bundled/subscribed catalog.
    func removeCustomOnlineRule(id: String) {
        guard let rule = customOnlineRules.first(where: { $0.id == id }) else { return }
        customOnlineRules.removeAll { $0.id == id }
        onlineRules.removeAll { $0.id == id }
        disabledOnlineRuleIDs.remove(id)
        proxyRequiredRuleIDs.remove(id)
        preferredOnlineRules.removeAll { $0 == id }
        defaults.set(preferredOnlineRules, forKey: "doki.source.preferred.v1")
        sourceSelectionPreferences.orderedRuleIDs.removeAll { $0 == id }
        sourceHealth.removeValue(forKey: id)
        markPreferenceDeleted(kind: .customSourceRule, recordKey: id)
        persistCustomOnlineRules()
        showToast("已删除自定义规则：\(rule.name)")
    }

    func moveOnlineRule(id: String, offset: Int) {
        var ids = orderedOnlineRuleIDs
        guard let index = ids.firstIndex(of: id) else { return }
        let target = max(0, min(ids.count - 1, index + offset))
        guard target != index else { return }
        ids.remove(at: index)
        ids.insert(id, at: target)
        sourceSelectionPreferences.orderedRuleIDs = ids
    }

    var orderedOnlineRuleIDs: [String] {
        let existing = onlineRules.map(\.id)
        let saved = sourceSelectionPreferences.orderedRuleIDs.filter { existing.contains($0) }
        let remaining = existing.filter { !saved.contains($0) }
        return saved + remaining
    }

    /// Display order must equal the order the coordinator consumes. The raw
    /// `onlineRules` array keeps the catalog order, so the settings list must
    /// not render it directly after a move.
    var orderedOnlineRules: [OnlineSourceRule] {
        let rank = Dictionary(
            uniqueKeysWithValues: orderedOnlineRuleIDs.enumerated().map { ($1, $0) }
        )
        return onlineRules.sorted { (rank[$0.id] ?? .max) < (rank[$1.id] ?? .max) }
    }

    var activeOnlineRulesSorted: [OnlineSourceRule] {
        let active = onlineRules.filter { $0.supported && !disabledOnlineRuleIDs.contains($0.id) }
        let order = orderedOnlineRuleIDs
        return active.sorted { lhs, rhs in
            let li = order.firstIndex(of: lhs.id) ?? Int.max
            let ri = order.firstIndex(of: rhs.id) ?? Int.max
            return li < ri
        }
    }

    func isMediaHostDemoted(_ host: String) -> Bool {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return false }
        return sourceSelectionPreferences.demotedMediaHosts.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized
        }
    }

    func toggleDemotedMediaHost(_ host: String) {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        if let index = sourceSelectionPreferences.demotedMediaHosts.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized
        }) {
            sourceSelectionPreferences.demotedMediaHosts.remove(at: index)
        } else {
            sourceSelectionPreferences.demotedMediaHosts.append(normalized)
        }
    }

    func resetDemotedMediaHosts() {
        sourceSelectionPreferences.demotedMediaHosts = []
    }

    /// Removes one demoted host without touching the other entries.
    func removeDemotedMediaHost(_ host: String) {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        sourceSelectionPreferences.demotedMediaHosts.removeAll {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized
        }
    }

    /// Restores the maintained catalog order. Explicit pinning and demotions
    /// are user intent and are intentionally left untouched; only the manual
    /// drag order is cleared so the next selection follows the catalog.
    func restoreDefaultOnlineRuleOrder() {
        sourceSelectionPreferences.orderedRuleIDs = []
        preferredOnlineRules = []
        defaults.set(preferredOnlineRules, forKey: "doki.source.preferred.v1")
    }

    struct BangumiRouteTestResult: Equatable, Sendable {
        public let succeeded: Bool
        public let routeLabel: String
        public let latencyMilliseconds: Int?
        public let summary: String
        public let stale: Bool

        public init(
            succeeded: Bool,
            routeLabel: String,
            latencyMilliseconds: Int?,
            summary: String,
            stale: Bool = false
        ) {
            self.succeeded = succeeded
            self.routeLabel = routeLabel
            self.latencyMilliseconds = latencyMilliseconds
            self.summary = summary
            self.stale = stale
        }
    }

    /// Reachability check for the settings page. Resets any stale cooldown or
    /// circuit state so manual testing always probes the user's primary route first.
    /// Captures `bangumiRouteRevision` so switching route mode or custom root mid-probe
    /// never lets a stale response overwrite the newer route state.
    ///
    /// To prevent Cloudflare CDN or relay archive caches from masking an upstream
    /// Bangumi origin outage, when signed in (or when the initial probe hit cache)
    /// a second dynamic uncached request verifies real origin reachability.
    func testBangumiRoute() async -> BangumiRouteTestResult {
        guard let url = URL(string: "https://api.bgm.tv/v0/subjects/2") else {
            return BangumiRouteTestResult(
                succeeded: false,
                routeLabel: bangumiRouteLabel,
                latencyMilliseconds: nil,
                summary: "api.bgm.tv · 地址无效"
            )
        }
        let revision = bangumiRouteRevision
        bangumiRoutePolicy.resetCircuit()
        bangumiRoutePolicy.resetTransport()
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(DokiClientIdentity.catalogUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("1", forHTTPHeaderField: "X-Doki-No-Cache")
        do {
            let response = try await bangumiRoutePolicy.send(request, retryable: true, bypassCircuit: true)
            guard !Task.isCancelled, bangumiRouteRevision == revision else {
                return BangumiRouteTestResult(
                    succeeded: false,
                    routeLabel: bangumiRouteLabel,
                    latencyMilliseconds: bangumiRouteLatencyMilliseconds,
                    summary: "",
                    stale: true
                )
            }
            let label = response.route.label
            bangumiRouteLabel = label
            guard (200...399).contains(response.statusCode) else {
                bangumiRouteLatencyMilliseconds = nil
                return BangumiRouteTestResult(
                    succeeded: false,
                    routeLabel: label,
                    latencyMilliseconds: nil,
                    summary: "\(label) · HTTP \(response.statusCode)"
                )
            }
            bangumiRouteLatencyMilliseconds = response.latencyMilliseconds

            let hitCache = Self.isCachedBangumiProbeResponse(response.headers)
            if isBangumiSignedIn, !usesFixtures, demoAccountID == nil,
               let token = environment.credentialStore.bangumiToken, !token.isEmpty,
               let meURL = URL(string: "https://api.bgm.tv/v0/me") {
                var meRequest = URLRequest(url: meURL)
                meRequest.timeoutInterval = 10
                meRequest.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                meRequest.setValue(DokiClientIdentity.bangumiUserAgent, forHTTPHeaderField: "User-Agent")
                meRequest.setValue("application/json", forHTTPHeaderField: "Accept")
                do {
                    let meResponse = try await bangumiRoutePolicy.send(
                        meRequest,
                        retryable: true,
                        requireMainSite: true,
                        bypassCircuit: true
                    )
                    guard !Task.isCancelled, bangumiRouteRevision == revision else {
                        return BangumiRouteTestResult(
                            succeeded: false,
                            routeLabel: bangumiRouteLabel,
                            latencyMilliseconds: bangumiRouteLatencyMilliseconds,
                            summary: "",
                            stale: true
                        )
                    }
                    if meResponse.statusCode == 401 {
                        return BangumiRouteTestResult(
                            succeeded: false,
                            routeLabel: label,
                            latencyMilliseconds: response.latencyMilliseconds,
                            summary: "\(label) · 公开目录可达（\(response.latencyMilliseconds) ms），但 Bangumi 登录已失效，请重新登录"
                        )
                    }
                    guard (200...299).contains(meResponse.statusCode) else {
                        return BangumiRouteTestResult(
                            succeeded: false,
                            routeLabel: label,
                            latencyMilliseconds: response.latencyMilliseconds,
                            summary: "\(label) · 公开目录可达（\(response.latencyMilliseconds) ms），但 Bangumi 源站同步异常（HTTP \(meResponse.statusCode)）"
                        )
                    }
                    let originLatency = meResponse.latencyMilliseconds
                    bangumiRouteLatencyMilliseconds = originLatency
                    return BangumiRouteTestResult(
                        succeeded: true,
                        routeLabel: label,
                        latencyMilliseconds: originLatency,
                        summary: "\(label) · \(originLatency) ms"
                    )
                } catch {
                    guard !Task.isCancelled, !(error is CancellationError), bangumiRouteRevision == revision else {
                        return BangumiRouteTestResult(
                            succeeded: false,
                            routeLabel: bangumiRouteLabel,
                            latencyMilliseconds: bangumiRouteLatencyMilliseconds,
                            summary: "",
                            stale: true
                        )
                    }
                    let reason = Self.briefBangumiSyncError(error)
                    return BangumiRouteTestResult(
                        succeeded: false,
                        routeLabel: label,
                        latencyMilliseconds: response.latencyMilliseconds,
                        summary: "\(label) · 仅目录缓存可达（\(response.latencyMilliseconds) ms），但 Bangumi 源站\(reason)，账号同步暂不可用"
                    )
                }
            } else if hitCache,
                      let originURL = URL(string: "https://api.bgm.tv/v0/subjects/2?_probe=\(Int(Date.now.timeIntervalSince1970))") {
                var originRequest = URLRequest(url: originURL)
                originRequest.timeoutInterval = 10
                originRequest.setValue(DokiClientIdentity.catalogUserAgent, forHTTPHeaderField: "User-Agent")
                originRequest.setValue("1", forHTTPHeaderField: "X-Doki-No-Cache")
                do {
                    let originResponse = try await bangumiRoutePolicy.send(originRequest, retryable: true, bypassCircuit: true)
                    guard !Task.isCancelled, bangumiRouteRevision == revision else {
                        return BangumiRouteTestResult(
                            succeeded: false,
                            routeLabel: bangumiRouteLabel,
                            latencyMilliseconds: bangumiRouteLatencyMilliseconds,
                            summary: "",
                            stale: true
                        )
                    }
                    guard (200...399).contains(originResponse.statusCode) else {
                        return BangumiRouteTestResult(
                            succeeded: false,
                            routeLabel: label,
                            latencyMilliseconds: response.latencyMilliseconds,
                            summary: "\(label) · 仅边缘缓存可达（\(response.latencyMilliseconds) ms），但 Bangumi 源站回源异常（HTTP \(originResponse.statusCode)）"
                        )
                    }
                    bangumiRouteLatencyMilliseconds = originResponse.latencyMilliseconds
                    return BangumiRouteTestResult(
                        succeeded: true,
                        routeLabel: label,
                        latencyMilliseconds: originResponse.latencyMilliseconds,
                        summary: "\(label) · \(originResponse.latencyMilliseconds) ms"
                    )
                } catch {
                    guard !Task.isCancelled, !(error is CancellationError), bangumiRouteRevision == revision else {
                        return BangumiRouteTestResult(
                            succeeded: false,
                            routeLabel: bangumiRouteLabel,
                            latencyMilliseconds: bangumiRouteLatencyMilliseconds,
                            summary: "",
                            stale: true
                        )
                    }
                    let reason = Self.briefBangumiSyncError(error)
                    return BangumiRouteTestResult(
                        succeeded: false,
                        routeLabel: label,
                        latencyMilliseconds: response.latencyMilliseconds,
                        summary: "\(label) · 仅边缘缓存可达（\(response.latencyMilliseconds) ms），但 Bangumi 源站回源\(reason)"
                    )
                }
            }

            return BangumiRouteTestResult(
                succeeded: true,
                routeLabel: label,
                latencyMilliseconds: response.latencyMilliseconds,
                summary: "\(label) · \(response.latencyMilliseconds) ms"
            )
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), bangumiRouteRevision == revision else {
                return BangumiRouteTestResult(
                    succeeded: false,
                    routeLabel: bangumiRouteLabel,
                    latencyMilliseconds: bangumiRouteLatencyMilliseconds,
                    summary: "",
                    stale: true
                )
            }
            let label = bangumiRoutePolicy.preferredRoute.label
            bangumiRouteLabel = label
            bangumiRouteLatencyMilliseconds = nil
            return BangumiRouteTestResult(
                succeeded: false,
                routeLabel: label,
                latencyMilliseconds: nil,
                summary: "\(label) · 失败：\(Self.briefBangumiSyncError(error))"
            )
        }
    }

    private static func isCachedBangumiProbeResponse(_ headers: [String: String]) -> Bool {
        let cfCache = headers["cf-cache-status"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if ["hit", "stale", "expired", "revalidated"].contains(cfCache) {
            return true
        }
        let dokiCache = headers["x-doki-cache"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if dokiCache.hasPrefix("hit") || dokiCache.hasPrefix("stale") {
            return true
        }
        let originSource = headers["x-doki-origin-source"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if originSource.hasPrefix("archive") {
            return true
        }
        return false
    }

    /// Reachability check returning a single-line summary string.
    func testBangumiRouteConnectivity() async -> String {
        await testBangumiRoute().summary
    }

    // MARK: - Navigation & Deep Links (#1, #25, #32)

    func openPlaybackHistoryManage() {
        if selectedTab == .profile {
            profilePath.append(.playbackHistoryManage)
        } else {
            settingsPath.append(.playbackHistoryManage)
        }
    }

    func openSourceSettings() {
        sourceSelection = nil
        selectedTab = .settings
        settingsPath = [.sourceSettings]
    }

    func handleDeepLink(_ url: URL) {
        guard let dest = DokiDeepLink.parse(url) else { return }
        switch dest {
        case let .subject(subjectID):
            openSubjectFromAnyTab(subjectID)
        case let .play(subjectID, episodeID):
            openSubjectFromAnyTab(subjectID)
            if let subject = subject(id: subjectID) {
                let ep = episodeID.flatMap { id in episodes(for: subject).first { $0.id == id } }
                    ?? nextEpisode(for: subject)
                if let ep {
                    presentPlayer(for: subject, episode: ep)
                }
            }
        case let .tab(tab):
            switch tab {
            case "discover": selectedTab = .discover
            case "calendar", "broadcast": selectedTab = .calendar
            case "catalog": selectedTab = .catalog
            case "search": selectedTab = .search
            case "profile", "my": selectedTab = .profile
            case "settings": selectedTab = .settings
            default: selectedTab = .discover
            }
        case let .subscribe(url, name):
            pendingDeepLinkSubscription = PendingSourceSubscription(url: url, suggestedName: name)
        }
    }

    /// Opens a subject detail on the active tab's NavigationStack without
    /// switching tabs or discarding that tab's existing stack, so Back returns
    /// to the exact search / broadcast / profile page the user came from.
    func openSubjectFromAnyTab(_ subjectID: String) {
        switch selectedTab {
        case .discover:
            discoverPath.append(.subject(subjectID))
        case .catalog:
            catalogPath.append(.subject(subjectID))
        case .calendar:
            calendarPath.append(.subject(subjectID))
        case .search:
            searchPath.append(.subject(subjectID))
        case .profile, .library:
            profilePath.append(.subject(subjectID))
        case .settings:
            selectedTab = .discover
            discoverPath.append(.subject(subjectID))
        }
    }

    func openTagSearch(_ tag: String) {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pushSubjectRoute(.tagBrowse(trimmed))
    }
}


public enum CollectionReviewSync: Equatable, Sendable {
    case local, pending, synced, failed, signInRequired

    public var label: String {
        switch self {
        case .local: "已保存在本机"
        case .pending: "待同步到 Bangumi"
        case .synced: "已同步至 Bangumi"
        case .failed: "同步失败，评价已保留"
        case .signInRequired: "重新登录 Bangumi 后同步"
        }
    }
}

public struct CollectionEditorDraft: Equatable, Sendable {
    public static let commentLimit = 380
    public static let tagLimit = 12

    public var rate: Int
    public var tagsText: String
    public var comment: String
    public var isPrivate: Bool

    init(rate: Int, tags: [String], comment: String, isPrivate: Bool) {
        self.rate = rate
        self.tagsText = tags.joined(separator: "，")
        self.comment = comment
        self.isPrivate = isPrivate
    }

    public var tags: [String] {
        var seen = Set<String>()
        return tagsText
            .split { $0 == "," || $0 == "，" || $0.isWhitespace }
            .map(String.init)
            .filter { seen.insert($0).inserted }
    }

    var normalizedComment: String { comment.trimmingCharacters(in: .whitespacesAndNewlines) }

    public func hasChanges(comparedTo original: Self) -> Bool {
        !edits(comparedTo: original).isEmpty
    }

    public func validationError(comparedTo original: Self) -> String? {
        if normalizedComment != original.normalizedComment, normalizedComment.count > Self.commentLimit {
            return "短评超出 \(normalizedComment.count - Self.commentLimit) 字"
        }
        if tags != original.tags, tags.count > Self.tagLimit {
            return "最多添加 \(Self.tagLimit) 个标签"
        }
        return nil
    }

    func edits(comparedTo original: Self) -> CollectionEdits {
        .init(rate: rate != original.rate ? rate : nil,
              comment: normalizedComment != original.normalizedComment ? normalizedComment : nil,
              tags: tags != original.tags ? tags : nil,
              isPrivate: isPrivate != original.isPrivate ? isPrivate : nil)
    }

    public mutating func refreshUneditedFields(from remote: Self, original: Self) {
        if rate == original.rate { rate = remote.rate }
        if tagsText == original.tagsText { tagsText = remote.tagsText }
        if comment == original.comment { comment = remote.comment }
        if isPrivate == original.isPrivate { isPrivate = remote.isPrivate }
    }

    public var commentCount: Int { normalizedComment.count }
}
