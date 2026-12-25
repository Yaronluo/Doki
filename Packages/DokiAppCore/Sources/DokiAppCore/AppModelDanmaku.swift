import Foundation
import DokiCore
import DokiDanmaku

@MainActor
public extension AppModel {
    // MARK: Danmaku

    func playerDanmakuSourcesAreDisabled(for episode: Episode?) -> Bool {
        let counts = episode.flatMap { timeline(for: $0) }?.sourceCounts ?? [:]
        let sources = counts.isEmpty ? DanmakuSource.known : Array(counts.keys)
        return sources.allSatisfy { !danmakuPreferences.isSourceEnabled($0) }
    }

    func isPlayerDanmakuEnabled(for episode: Episode?) -> Bool {
        let pending = episode.map { playerDanmakuEnableRequests.contains($0.id) } ?? false
        return danmakuPreferences.enabled && (pending || !playerDanmakuSourcesAreDisabled(for: episode))
    }

    /// An explicit player enable must not leave every available pool muted by
    /// saved settings. Keep partial source choices and all other preferences.
    func setPlayerDanmakuEnabled(_ enabled: Bool, for episode: Episode?) {
        danmakuPreferences.enabled = enabled
        guard enabled else {
            playerDanmakuEnableRequests.removeAll()
            return
        }
        guard let episode else { return }
        playerDanmakuEnableRequests.insert(episode.id)
        fulfillPlayerDanmakuEnable(for: episode)
    }

    func fulfillPlayerDanmakuEnable(for episode: Episode) {
        guard playerDanmakuEnableRequests.contains(episode.id),
              let timeline = timeline(for: episode), !timeline.sourceCounts.isEmpty else { return }
        playerDanmakuEnableRequests.remove(episode.id)
        guard danmakuPreferences.enabled, playerDanmakuSourcesAreDisabled(for: episode) else { return }
        var preferences = danmakuPreferences
        for source in timeline.sourceCounts.keys { preferences.setSourceEnabled(source, true) }
        danmakuPreferences = preferences
        danmakuRevision &+= 1
    }

    func setPlayerDanmakuSourceEnabled(_ source: DanmakuSource, _ enabled: Bool, for episode: Episode) {
        // A later explicit source choice supersedes an enable awaiting data.
        playerDanmakuEnableRequests.remove(episode.id)
        danmakuPreferences.setSourceEnabled(source, enabled)
    }

    nonisolated static func buildDanmakuTimeline(
        _ comments: [DirectDanmakuComment],
        revision: String,
        sourceConversion: DanmakuTextConversion? = nil
    ) async throws -> DanmakuTimeline {
        let task = Task.detached(priority: .userInitiated) {
            var items: [DanmakuItem] = []
            items.reserveCapacity(comments.count)
            for (index, comment) in comments.enumerated() {
                if index.isMultiple(of: 256) { try Task.checkCancellation() }
                if let item = DanmakuItem(id: comment.id, timeSeconds: comment.seconds,
                    mode: DanmakuMode(upstreamRawValue: comment.mode), colorRGB: comment.color,
                    text: comment.text, source: DanmakuSource(rawValue: comment.service.rawValue)) {
                    items.append(item)
                }
            }
            let timeline = DanmakuTimeline(
                items: items,
                contentRevision: revision,
                sourceConversion: sourceConversion
            )
            try Task.checkCancellation()
            return timeline
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
    }

    func mapping(for episodeID: String) -> DanmakuMapping? {
        danmakuMappings[episodeID]
    }

    func usesRealDanmaku(for episode: Episode) -> Bool {
        Subject.isCatalogSubjectID(episode.subjectID) || episode.subjectID.hasPrefix("local-")
    }

    func danmakuCandidates(for episode: Episode) -> [DanmakuCandidate] {
        if usesRealDanmaku(for: episode) { return realDanmakuCandidates[episode.id] ?? [] }
        let base = 923_450_000_000_000_000 + Int64(episode.number)
        let alternate = 823_450_000_000_000_000 + Int64(episode.number)
        let collection = 723_450_000_000_000_000 + Int64(episode.number)
        let subjectTitle = subject(id: episode.subjectID)?.title ?? "未知条目"
        let shortEp = EpisodeDisplayFormatter.shortLabel(for: episode)
        return [
            DanmakuCandidate(
                id: "candidate-\(episode.id)-primary",
                danmakuEpisodeID: String(base),
                title: "\(subjectTitle) · \(shortEp)",
                detail: "Bangumi 条目映射候选 · 演示 fixture",
                isRecommended: true,
                confidence: .definite
            ),
            DanmakuCandidate(
                id: "candidate-\(episode.id)-alternate",
                danmakuEpisodeID: String(alternate),
                title: "\(subjectTitle) \(shortEp)（其他版本）",
                detail: "标题搜索候选 · 需要人工确认",
                isRecommended: false,
                confidence: .probable
            ),
            DanmakuCandidate(
                id: "candidate-\(episode.id)-collection",
                danmakuEpisodeID: String(collection),
                title: "\(subjectTitle) TV 合集",
                detail: "章节范围不匹配，不建议使用",
                isRecommended: false,
                confidence: .conflict
            )
        ]
    }

    func confirmDanmaku(_ candidate: DanmakuCandidate, for episode: Episode) {
        let previous = danmakuMappings[episode.id]
        let nextRevision = (previous?.revision ?? 0) + 1
        let changedTarget = previous?.danmakuEpisodeID != candidate.danmakuEpisodeID
        if changedTarget {
            // The old timeline belongs to another danmaku library chapter. Do
            // not keep drawing it under the new mapping; if the new load fails,
            // the screen stays empty and the menu shows the concrete error.
            realTimelines[episode.id] = nil
            danmakuTimelineRevisions[episode.id] = nil
            danmakuErrors[episode.id] = nil
            danmakuRequests[episode.id] = nil
        }
        let isReal = usesRealDanmaku(for: episode)
        danmakuMappings[episode.id] = DanmakuMapping(
            episodeID: episode.id,
            danmakuEpisodeID: candidate.danmakuEpisodeID,
            title: candidate.title,
            revision: nextRevision,
            confirmed: true,
            provenance: isReal ? "手动确认 · 弹弹play真实候选" : "手动确认 · 演示候选",
            updatedAt: .now
        )
        danmakuRevision &+= 1
        if isReal, Subject.isCatalogSubjectID(episode.subjectID),
           let parsedNum = candidate.parsedEpisodeNumber,
           parsedNum.isFinite, parsedNum > 0,
           episode.sort.isFinite, abs(episode.sort.rounded() - episode.sort) < 0.0001 {
            let inferredAnimeID = candidate.animeID ?? Int64(candidate.danmakuEpisodeID).flatMap { $0 >= 10_000 ? Int($0 / 10_000) : nil }
            let bindingTitle = candidate.animeTitle ?? candidate.title.components(separatedBy: " · ").first ?? ""
            let binding = SubjectDanmakuBinding(
                animeID: inferredAnimeID,
                animeTitle: bindingTitle,
                episodeOffset: parsedNum - episode.sort,
                updatedAt: .now
            )
            if !binding.isEmpty {
                var pref = subjectTrackPreferences[episode.subjectID] ?? SubjectTrackPreference()
                pref.danmakuBinding = binding
                pref.updatedAt = .now
                subjectTrackPreferences[episode.subjectID] = pref
            }
        }
        if Subject.isCatalogSubjectID(episode.subjectID) {
            markPreferenceDirty(kind: .danmakuMapping, recordKey: episode.id)
            schedulePreferenceSync(reason: .mutation)
        }
        showToast("已保存弹幕匹配")
        if isReal { Task { await loadRealDanmaku(episode) } }
    }

    func clearDanmakuMapping(for episode: Episode) {
        danmakuMappings.removeValue(forKey: episode.id)
        realTimelines[episode.id] = nil
        danmakuTimelineRevisions[episode.id] = nil
        realDanmakuCandidates[episode.id] = nil
        danmakuErrors[episode.id] = nil
        danmakuRequests[episode.id] = nil
        danmakuLoading.remove(episode.id)
        danmakuRevision &+= 1
        if Subject.isCatalogSubjectID(episode.subjectID) {
            markPreferenceDeleted(kind: .danmakuMapping, recordKey: episode.id)
            schedulePreferenceSync(reason: .mutation)
        }
        showToast("已取消弹幕匹配")
    }

    /// The settings offset is the default for a new media line. A line that
    /// the user adjusted in the player keeps its own value, so switching
    /// sources or episodes cannot silently reuse the previous line's offset.
    func danmakuOffset(forSourceID sourceID: String?) -> Double {
        guard let sourceID else { return danmakuPreferences.offsetSeconds }
        return danmakuOffsets[sourceID]?.seconds ?? danmakuPreferences.offsetSeconds
    }

    func setDanmakuOffset(_ seconds: Double, forSourceID sourceID: String) {
        guard seconds.isFinite else { return }
        danmakuOffsets[sourceID] = DanmakuSourceOffset(
            seconds: min(max(seconds, -300), 300),
            updatedAt: .now
        )
        markPreferenceDirty(kind: .danmakuOffset, recordKey: sourceID)
        schedulePreferenceSync(reason: .mutation)
    }

    /// Detects when the matched dandanplay pool spans much longer than the current
    /// episode (e.g. an omnibus/collection match spreading comments across hours).
    func danmakuDurationWarning(for episode: Episode, videoDuration: Double? = nil) -> String? {
        guard let timeline = timeline(for: episode), !timeline.items.isEmpty else { return nil }
        let maxDanmakuTime = timeline.maxTimeSeconds
        let expectedDuration: Double?
        if let videoDuration, videoDuration.isFinite, videoDuration >= 300 {
            expectedDuration = videoDuration
        } else if episode.durationSeconds >= 300 {
            expectedDuration = Double(episode.durationSeconds)
        } else {
            expectedDuration = nil
        }
        guard let expected = expectedDuration else { return nil }
        if maxDanmakuTime > max(3600, expected * 1.65) {
            let minutes = Int((maxDanmakuTime / 60).rounded())
            return "弹幕时长（约 \(minutes) 分钟）远超当前集，可能匹配到了合集，建议切换候选"
        }
        return nil
    }

    /// Fixture library episodes only ship a mapping for ep-05 by default; the
    /// dual-end player needs any demo episode to resolve `DanmakuFixture`.
    func ensureFixtureDanmakuMapping(for episode: Episode) {
        guard usesFixtures, !Subject.isCatalogSubjectID(episode.subjectID) else { return }
        if danmakuMappings[episode.id]?.confirmed == true { return }
        let title = subject(id: episode.subjectID)?.title ?? "演示条目"
        danmakuMappings[episode.id] = DanmakuMapping(
            episodeID: episode.id,
            danmakuEpisodeID: "fixture-\(episode.id)",
            title: "\(title) · \(EpisodeDisplayFormatter.shortLabel(for: episode))",
            revision: 1,
            confirmed: true,
            provenance: "自造 fixture · 播放器自动确认"
        )
        danmakuRevision &+= 1
    }

    func timeline(for episode: Episode) -> DanmakuTimeline? {
        let isOfflinePlayback = playerRoute?.episodeID == episode.id
            && playerRoute?.sourceID == "offline-pack"
        let mapping = danmakuMappings[episode.id]
        if !isOfflinePlayback, mapping?.confirmed != true { return nil }

        if isOfflinePlayback, let offline = offlinePackTimelines[episode.id] {
            return offline
        }
        guard let mapping, mapping.confirmed else { return nil }
        if usesRealDanmaku(for: episode) {
            return danmakuTimelineRevisions[episode.id] == mapping.revision ? realTimelines[episode.id] : nil
        }
        #if DEBUG
        if usesFixtures, ProcessInfo.processInfo.arguments.contains("--demo-dense-danmaku") {
            return Self.denseDanmakuFixture
        }
        #endif
        return DanmakuFixture.demoTimeline
    }

    #if DEBUG
    /// Dual-end dense fixture: dense enough for overlay stress, small enough that
    /// first `timeline(for:)` on the main actor does not starve XCTest chrome queries.
    private static let denseDanmakuFixture = DanmakuTimeline(items: (0..<8_000).compactMap { index in
        DanmakuItem(id: String(index + 1), timeSeconds: Double(index) / 35, mode: index % 29 == 0 ? .top : .scroll,
                    colorRGB: index % 3 == 0 ? 0x8ce9ff : 0xffffff, text: "自造压力弹幕 \(index)",
                    source: DanmakuSource.known[index % DanmakuSource.known.count])
    }, contentRevision: "synthetic-stress-8000")
    #endif

    /// The status shown by the source menu. A fresh check for this episode
    /// always wins; only an unchecked episode may borrow the automatic search
    /// outcome for the same episode. A previous episode's "ready" must never
    /// make a line look playable for the current one.
    func effectiveSourceStatus(for rule: OnlineSourceRule, episode: Episode) -> EpisodeSourceStatus {
        let check = sourceCheck(for: rule, episode: episode)
        guard check.status == .untested else { return check.status }
        return sourceSearchOutcome(for: rule.id, episodeID: episode.id)?.status ?? check.status
    }

    func isDanmakuLoading(_ episode: Episode) -> Bool {
        danmakuLoading.contains(episode.id)
    }

    func isDanmakuMapped(_ episode: Episode) -> Bool {
        danmakuMappings[episode.id]?.confirmed == true
    }

    func refreshDanmakuCacheInfo() async {
        guard let cache = directDanmaku as? any DirectDanmakuCacheProviding else {
            danmakuCacheBytes = 0
            return
        }
        danmakuCacheBytes = await cache.cacheSize()
    }

    func clearDanmakuCache() async {
        guard let cache = directDanmaku as? any DirectDanmakuCacheProviding else {
            showToast("当前没有可清理的弹幕缓存")
            return
        }
        let bytes = await cache.cacheSize()
        guard bytes > 0 else {
            danmakuCacheBytes = 0
            showToast("当前没有可清理的弹幕缓存")
            return
        }
        await cache.clearCache()
        danmakuCacheBytes = 0
        showToast("已清理弹幕缓存")
    }

}
