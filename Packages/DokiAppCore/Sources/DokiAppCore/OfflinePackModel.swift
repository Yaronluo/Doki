import Foundation
import DokiCore
import DokiDanmaku
import DokiPlayback

public extension AppModel {
    private static let offlinePackStoreKey = "doki.offline.store.root"

    /// Lazily created store under Application Support (or test override via defaults path).
    func offlinePackStore() -> OfflinePackStore {
        if let path = defaults.string(forKey: Self.offlinePackStoreKey), !path.isEmpty {
            return OfflinePackStore(rootURL: URL(fileURLWithPath: path, isDirectory: true))
        }
        return OfflinePackStore()
    }

    func configureOfflinePackStoreRoot(_ url: URL) {
        defaults.set(url.path, forKey: Self.offlinePackStoreKey)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        invalidateOfflinePackCache()
    }

    func invalidateOfflinePackCache() {
        cachedOfflinePacks = nil
        cachedOfflinePackRoot = nil
        cachedOfflineEpisodeIDs = []
    }

    private func cachedOfflinePackSnapshot() -> [OfflinePackManifest] {
        let rootKey = defaults.string(forKey: Self.offlinePackStoreKey) ?? ""
        if let cachedOfflinePacks, cachedOfflinePackRoot == rootKey {
            return cachedOfflinePacks
        }
        let packs = offlinePackStore().list()
        cachedOfflinePacks = packs
        cachedOfflinePackRoot = rootKey
        cachedOfflineEpisodeIDs = Set(packs.map(\.episodeID))
        return packs
    }

    func listedOfflinePacks() -> [OfflinePackManifest] {
        _ = offlinePackRevision
        return cachedOfflinePackSnapshot()
    }

    func isEpisodeOfflineDownloaded(_ episodeID: String) -> Bool {
        _ = offlinePackRevision
        _ = cachedOfflinePackSnapshot()
        return cachedOfflineEpisodeIDs.contains(episodeID)
    }

    @discardableResult
    func installDemoOfflinePack() throws -> OfflinePackManifest {
        guard let demoURL = demoMediaURL else {
            throw DirectServiceError("未找到 DemoMedia，无法安装离线演示包。")
        }
        let store = offlinePackStore()
        let manifest = try store.installDemoPack(demoMediaURL: demoURL)
        if let timeline = store.loadDanmakuTimeline(for: manifest) {
            offlinePackTimelines[manifest.episodeID] = timeline
        }
        invalidateOfflinePackCache()
        offlinePackRevision &+= 1
        showToast("已安装离线演示包")
        return manifest
    }

    /// Downloads an episode MP4 or de-advertised HLS stream along with its danmaku snapshot
    /// into Application Support.
    @discardableResult
    func downloadEpisodeOfflinePack(
        subject: Subject,
        episode: Episode,
        sourceAsset: DirectResolvedAsset? = nil,
        urlSession: URLSession = .shared,
        onProgress: (@MainActor @Sendable (Double) -> Void)? = nil
    ) async -> OfflinePackManifest? {
        guard !activeOfflineDownloads.contains(episode.id) else {
            showToast("该分集已在离线缓存队列中")
            return nil
        }
        activeOfflineDownloads.insert(episode.id)
        offlineDownloadProgress[episode.id] = 0.02
        onProgress?(0.02)
        defer {
            activeOfflineDownloads.remove(episode.id)
        }

        do {
            let asset: DirectResolvedAsset
            if let sourceAsset {
                asset = sourceAsset
            } else if usesFixtures, let demoURL = demoMediaURL {
                asset = DirectResolvedAsset(mediaID: episode.id, url: demoURL, mediaType: "mp4")
            } else {
                if onlineRules.isEmpty { await loadOnlineRules() }
                let activeRules = onlineRules.filter { $0.supported && isOnlineRuleEnabled($0.id) }
                let context = sourceMatchContext(for: subject, episode: episode)
                let result = try await playbackCoordinator.find(
                    titles: [subject.title, subject.originalTitle],
                    number: episode.sort,
                    rules: activeRules,
                    preferredRuleIDs: preferredOnlineRules,
                    health: sourceHealth,
                    context: context,
                    selectionPreferences: sourceSelectionPreferences
                )
                asset = result.asset
            }

            // Capture real danmaku when configured, or fall back to existing/fixture timeline.
            if timeline(for: episode) == nil, !usesFixtures, directDanmaku != nil {
                await searchRealDanmaku(episode, query: subject.title, autoConfirm: true)
                await loadRealDanmaku(episode)
            }
            let resolvedTimeline = timeline(for: episode)
                ?? (usesFixtures ? DanmakuFixture.demoTimeline : DanmakuTimeline(items: [], contentRevision: "empty"))

            let store = offlinePackStore()
            let reportProgress: @Sendable (Double) -> Void = { value in
                Task { @MainActor [weak self] in
                    self?.offlineDownloadProgress[episode.id] = value
                    onProgress?(value)
                }
            }

            let manifest: OfflinePackManifest
            let isHLS = asset.mediaType.lowercased() == "m3u8" || asset.url.pathExtension.lowercased() == "m3u8"
            if isHLS {
                manifest = try await store.installDownloadedHLSPack(
                    subjectID: subject.id,
                    episodeID: episode.id,
                    subjectTitle: subject.title,
                    episodeNumber: episode.number,
                    episodeSort: episode.sort,
                    episodeTitle: episode.title,
                    playlistURL: asset.url,
                    headers: asset.headers,
                    userAgent: asset.userAgent,
                    durationSeconds: episode.durationSeconds,
                    danmakuTimeline: resolvedTimeline,
                    hlsAdFilteringMode: playbackPreferences.hlsAdFilteringMode,
                    urlSession: urlSession,
                    onProgress: reportProgress
                )
            } else {
                manifest = try await store.installDownloadedMP4Pack(
                    subjectID: subject.id,
                    episodeID: episode.id,
                    subjectTitle: subject.title,
                    episodeNumber: episode.number,
                    episodeSort: episode.sort,
                    episodeTitle: episode.title,
                    sourceURL: asset.url,
                    headers: asset.headers,
                    userAgent: asset.userAgent,
                    durationSeconds: episode.durationSeconds,
                    danmakuTimeline: resolvedTimeline,
                    urlSession: urlSession,
                    onProgress: reportProgress
                )
            }

            if let savedTimeline = store.loadDanmakuTimeline(for: manifest) {
                offlinePackTimelines[manifest.episodeID] = savedTimeline
            }
            offlineDownloadProgress[episode.id] = 1.0
            onProgress?(1.0)
            invalidateOfflinePackCache()
            offlinePackRevision &+= 1
            showToast("已离线缓存：\(EpisodeDisplayFormatter.shortLabel(for: episode))")
            return manifest
        } catch is CancellationError {
            offlineDownloadProgress.removeValue(forKey: episode.id)
            showToast("已取消离线缓存：\(EpisodeDisplayFormatter.shortLabel(for: episode))")
            return nil
        } catch {
            offlineDownloadProgress.removeValue(forKey: episode.id)
            showToast("离线缓存失败：\((error as? any LocalizedError)?.errorDescription ?? error.localizedDescription)")
            return nil
        }
    }

    /// Starts a cancellable download for one episode and keeps the task handle
    /// so the settings/offline UI can cancel it.
    @discardableResult
    func startOfflineDownload(
        subject: Subject,
        episode: Episode,
        sourceAsset: DirectResolvedAsset? = nil
    ) -> Task<Void, Never> {
        if let existing = offlineDownloadTasks[episode.id] { return existing }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.downloadEpisodeOfflinePack(
                subject: subject,
                episode: episode,
                sourceAsset: sourceAsset
            )
            self.offlineDownloadTasks[episode.id] = nil
        }
        offlineDownloadTasks[episode.id] = task
        return task
    }

    func cancelOfflineDownload(episodeID: String) {
        offlineDownloadTasks[episodeID]?.cancel()
        offlineDownloadTasks[episodeID] = nil
        activeOfflineDownloads.remove(episodeID)
        offlineDownloadProgress.removeValue(forKey: episodeID)
    }

    func cancelAllOfflineDownloads() {
        offlineBatchTask?.cancel()
        offlineBatchTask = nil
        for task in offlineDownloadTasks.values { task.cancel() }
        offlineDownloadTasks.removeAll()
        activeOfflineDownloads.removeAll()
        offlineDownloadProgress.removeAll()
        showToast("已取消全部离线缓存")
    }

    /// Starts the "cache all unwatched episodes" batch. Cancelling the returned
    /// batch also cancels the episode currently downloading.
    @discardableResult
    func startOfflineDownloadsForUnwatched(for subject: Subject) -> Task<Void, Never>? {
        let targets = episodes(for: subject).filter { !isWatched($0) && !isEpisodeOfflineDownloaded($0.id) }
        guard !targets.isEmpty else {
            showToast("没有待缓存的未看分集")
            return nil
        }
        offlineBatchTask?.cancel()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            for episode in targets {
                if Task.isCancelled { break }
                let one = self.startOfflineDownload(subject: subject, episode: episode)
                await one.value
            }
            self.offlineBatchTask = nil
        }
        offlineBatchTask = task
        return task
    }

    func downloadAllUnwatchedOfflinePacks(for subject: Subject) async {
        let targets = episodes(for: subject).filter { !isWatched($0) && !isEpisodeOfflineDownloaded($0.id) }
        guard !targets.isEmpty else {
            showToast("没有待缓存的未看分集")
            return
        }
        for episode in targets {
            _ = await downloadEpisodeOfflinePack(subject: subject, episode: episode)
        }
    }

    func removeOfflinePack(id: String) throws {
        let store = offlinePackStore()
        if let manifest = store.loadManifest(packID: id) {
            offlinePackTimelines.removeValue(forKey: manifest.episodeID)
            offlineDownloadProgress.removeValue(forKey: manifest.episodeID)
        }
        try store.remove(packID: id)
        invalidateOfflinePackCache()
        offlinePackRevision &+= 1
    }

    func playOfflinePack(_ manifest: OfflinePackManifest) {
        let store = offlinePackStore()
        if let timeline = store.loadDanmakuTimeline(for: manifest) {
            offlinePackTimelines[manifest.episodeID] = timeline
            danmakuRevision &+= 1
        }
        playerRoute = store.playbackRoute(for: manifest)
        refreshTopShelfSnapshot()
    }

    func reloadOfflinePackTimelines() {
        invalidateOfflinePackCache()
        var next: [String: DanmakuTimeline] = [:]
        let store = offlinePackStore()
        for manifest in store.list() {
            if let timeline = store.loadDanmakuTimeline(for: manifest) {
                next[manifest.episodeID] = timeline
            }
        }
        offlinePackTimelines = next
    }
}
