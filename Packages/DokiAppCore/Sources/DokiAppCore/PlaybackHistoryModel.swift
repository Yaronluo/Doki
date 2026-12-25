import Foundation
import DokiCore

@MainActor
public extension AppModel {
    /// All journal rows in newest-first order, enriched with whatever Bangumi
    /// catalog/episode objects and watched state are currently cached.
    var playbackHistoryItems: [PlaybackHistoryItem] {
        progress.recent.map { entry in
            let subject = subject(id: entry.subjectID)
            let episode = episode(id: entry.episodeID)
            let pending = entry.bgmEpisodeID.map { queueHasPendingEpisode($0) } ?? false
            let watched: Bool
            if let manual = manualWatchOverrides[entry.episodeID] {
                watched = manual
            } else if let remote = remoteEpisodeStates[entry.episodeID] {
                watched = remote
            } else {
                watched = !entry.subjectID.hasPrefix("bgm-") && entry.isWatched
            }
            let inCollection = accountCollectionTypes[entry.subjectID] != nil
                || followOverrides[entry.subjectID] != nil
                || usesFixtures
            return PlaybackHistoryItem(
                entry: entry,
                subject: subject,
                episode: episode,
                watched: watched,
                watchedPending: pending && watched,
                collectionTitle: inCollection ? subject?.followState.title : nil
            )
        }
    }

    /// History rows merged globally by subject (newest-first, one group per
    /// show) so binge-watching multiple episodes never clutters the timeline.
    var playbackHistoryGroups: [PlaybackHistoryGroup] {
        PlaybackHistoryGrouping.mergeBySubject(playbackHistoryItems)
    }

    var resumablePlaybackHistory: [PlaybackHistoryItem] {
        // One row per show, matching the Discover shelf. Without this a show
        // with several half-watched episodes would occupy the row repeatedly.
        var seen = Set<String>()
        return playbackHistoryItems.filter {
            $0.isResumable && seen.insert($0.entry.subjectID).inserted
        }
    }

    var playbackHistoryDays: [(day: Date, title: String, items: [PlaybackHistoryItem])] {
        PlaybackHistoryGrouping.days(playbackHistoryItems)
    }

    var playbackHistoryGroupedDays: [(day: Date, title: String, items: [PlaybackHistoryGroup])] {
        PlaybackHistoryGrouping.days(playbackHistoryGroups)
    }

    var playbackHistoryStatusText: String {
        if accountSessionExpired { return "Bangumi 登录已失效 · 本机记录仍可查看" }
        if !isBangumiSignedIn { return "本机记录 · 登录 Bangumi 后可同步收藏与已看" }
        if demoAccountID != nil { return "演示账号 · 不写入 Bangumi" }
        if historyRefreshing { return "正在同步 Bangumi 收藏与已看…" }
        if let error = historyError { return error }
        if let date = historyRefreshAt {
            let format = DateFormatter()
            format.locale = Locale(identifier: "zh_CN")
            format.dateFormat = "HH:mm"
            var text = "上次同步 " + format.string(from: date) + " · " + syncStatus
            if progressSyncConfig.isEnabled, progressSyncConfig.isConfigured {
                text += " · 进度：" + progressSyncStatusSummary
            }
            return text
        }
        return syncStatus
    }

    var playbackHistoryCountText: String {
        let items = playbackHistoryItems
        guard !items.isEmpty else { return "还没有播放记录" }
        let groups = PlaybackHistoryGrouping.mergeBySubject(items)
        if items.count > groups.count {
            return "\(groups.count) 部番剧 · 共 \(items.count) 话记录"
        }
        return "\(groups.count) 部番剧"
    }

    /// Wall identifier for one per-episode history row.
    static func historyRowID(_ item: PlaybackHistoryItem) -> String {
        "history-day-" + item.entry.episodeID
    }

    /// Wall identifier for one merged per-subject history card. Stable across
    /// episode switches and refreshes so returning from the player or a
    /// deletion restores focus on the same show.
    static func historyRowID(_ group: PlaybackHistoryGroup) -> String {
        "history-day-" + group.subjectID
    }

    /// The default focus of the history page: the most recent resumable show,
    /// otherwise the most recent show, otherwise the empty-state action. Sync
    /// and clear actions are never the default entry.
    var historyDefaultFocusID: String {
        let groups = playbackHistoryGroups
        if let current = historyFocusID,
           groups.contains(where: { Self.historyRowID($0) == current }) {
            return current
        }
        if let resumable = groups.first(where: \.isResumable) {
            return Self.historyRowID(resumable)
        }
        if let latest = groups.first {
            return Self.historyRowID(latest)
        }
        return "history-go-discover"
    }

    /// Play exactly the chapter the row is about. A finished row restarts its
    /// own episode; it never silently jumps to another chapter.
    func playPlaybackHistoryItem(_ item: PlaybackHistoryItem) {
        Task { await playHistory(item, next: false) }
    }

    /// Explicit "播放下一话" action. Only offered when a reliable next chapter
    /// exists, and it is a separate menu item rather than the row's default.
    func playHistoryNextEpisode(_ item: PlaybackHistoryItem) {
        Task { await playHistory(item, next: true) }
    }

    func historyNextEpisode(for item: PlaybackHistoryItem) -> Episode? {
        guard let subject = item.subject ?? subject(id: item.entry.subjectID) else { return nil }
        return PlaybackHistoryNavigation.nextEpisode(after: item, in: episodes(for: subject))
    }

    /// Resolves the 16:9 TMDB episode still URL for a playback history item
    /// (covering cached formal stills, provisional TMDB stills, and parsed
    /// `bgm-ep-<id>` fallback when `episode` or `bgmEpisodeID` is absent).
    func historyEpisodeStillURL(for item: PlaybackHistoryItem) -> URL? {
        if let episode = item.episode,
           let url = episodeStillURL(subjectID: item.entry.subjectID, episode: episode) {
            return url
        }
        if let bgmEpID = resolvedHistoryBGMEpisodeID(for: item),
           let url = episodeStillURL(subjectID: item.entry.subjectID, episodeID: bgmEpID) {
            return url
        }
        return provisionalEpisodeStills[item.entry.subjectID]?[item.entry.episodeID]
    }

    func resolvedHistoryBGMEpisodeID(for item: PlaybackHistoryItem) -> Int? {
        if let id = item.episode?.bgmEpisodeId, id > 0 { return id }
        if let id = item.entry.bgmEpisodeID, id > 0 { return id }
        if item.entry.episodeID.hasPrefix("bgm-ep-"),
           let parsed = Int(item.entry.episodeID.dropFirst("bgm-ep-".count)),
           parsed > 0 {
            return parsed
        }
        return nil
    }

    /// Plays a history row. `next: false` is the row's own chapter (resume or
    /// restart, never another episode); `next: true` is the explicit
    /// "播放下一话" action. Asynchronous so model tests can await the exact
    /// route instead of sleeping on the main queue.
    func playHistory(_ item: PlaybackHistoryItem, next: Bool = false) async {
        await playPlaybackHistoryItemNow(item, next: next)
    }

    private func playPlaybackHistoryItemNow(_ item: PlaybackHistoryItem, next: Bool) async {
        if let subject = item.subject ?? subject(id: item.entry.subjectID) {
            play(item, subject: subject, next: next)
            return
        }
        // The catalog cache may have been pruned while the lightweight history
        // snapshot survived. Fetch the subject once instead of leaving a row
        // that can never be played.
        guard let bgmSubjectID = item.entry.bgmSubjectID, bgmSubjectID > 0 else {
            showToast("条目资料尚未加载，请从追番或搜索进入")
            return
        }
        do {
            let detail = try await catalogClient.subject(bgmSubjectID)
            mergeCatalog(detail)
            let episodes = try await catalogClient.episodes(bgmSubjectID)
            let subjectID = "bgm-\(bgmSubjectID)"
            catalogEpisodes[subjectID] = episodes.map { $0.episode(subjectID: subjectID) }
            persistCatalog()
            guard let subject = subject(id: subjectID) else {
                showToast("条目资料暂时无法更新，请稍后重试")
                return
            }
            play(item, subject: subject, next: next)
        } catch is CancellationError {
        } catch {
            showToast("条目资料暂时无法更新，请稍后重试")
        }
    }

    private func play(_ item: PlaybackHistoryItem, subject: Subject, next: Bool) {
        let own = item.episode ?? episode(id: item.entry.episodeID)
        if next {
            guard let nextEpisode = PlaybackHistoryNavigation.nextEpisode(after: item, in: episodes(for: subject)) else {
                showToast("没有可靠的下一话")
                return
            }
            presentPlayer(for: subject, episode: nextEpisode, startAt: 0)
            return
        }
        guard let own else {
            showToast("当前没有可播放的章节")
            return
        }
        presentPlayer(for: subject, episode: own, startAt: item.primaryAction.startSeconds)
    }

    func setPlaybackHistoryWatched(_ item: PlaybackHistoryItem, watched: Bool) {
        manualWatchOverrides[item.entry.episodeID] = watched
        if canQueueBangumiWatch {
            if let episode = item.episode ?? episode(id: item.entry.episodeID) {
                enqueueWatch(episode, watched: watched)
            } else if let bgmEpisodeID = item.entry.bgmEpisodeID {
                enqueueWatch(
                    episodeID: item.entry.episodeID,
                    bgmEpisodeID: bgmEpisodeID,
                    subjectBGMID: item.entry.bgmSubjectID ?? 0,
                    watched: watched
                )
            }
            showToast(watched ? "已标记为已看（待同步 Bangumi）" : "已标记为未看（待同步 Bangumi）")
        } else {
            showToast(watched ? "已标记为已看（本机）" : "已标记为未看（本机）")
        }
    }

    func removePlaybackHistory(_ item: PlaybackHistoryItem, shared: Bool = true) {
        deletePlaybackHistory(episodeID: item.entry.episodeID, shared: shared)
    }

    func removePlaybackHistory(_ group: PlaybackHistoryGroup, shared: Bool = true) {
        deletePlaybackHistory(subjectID: group.subjectID, shared: shared)
    }

    var playbackHistoryEmptyMessage: String {
        if isBangumiSignedIn {
            if progressSyncConfig.isEnabled, progressSyncConfig.isConfigured {
                return "播放过的章节会出现在这里；播放进度与偏好已通过 SyncServer 跨端同步，Bangumi 同步收藏与已看。"
            }
            return "播放过的章节会出现在这里；本机位置保存在本机，Bangumi 保存收藏与已看状态。"
        }
        return "播放过的章节会出现在这里；本机位置保存在本机。登录 Bangumi 后可同步收藏与已看。"
    }
}
