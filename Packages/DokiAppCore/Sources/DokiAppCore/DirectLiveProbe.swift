#if DEBUG
import Foundation
import DokiCore

public extension AppModel {
    /// Opt-in read-only simulator verification. Never substitutes media for an unrelated subject.
    func prepareDirectLiveProbe() async {
        let qualityLive = ProcessInfo.processInfo.arguments.contains("--direct-quality-live") && ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1"
        let automaticLive = qualityLive || ProcessInfo.processInfo.arguments.contains("--direct-auto-live") && ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1"
        let detailOnly = ProcessInfo.processInfo.arguments.contains("--direct-live-select")
        let probeRuleID = ProcessInfo.processInfo.environment["DOKI_LIVE_SOURCE_ID"] ?? "doki-maintained-7sefun"
        let episodeArtwork = ProcessInfo.processInfo.arguments.contains("--direct-episode-art")
        let livePlay = ProcessInfo.processInfo.arguments.contains("--direct-live-play")
        let demoStartAt = ProcessInfo.processInfo.arguments.firstIndex(of: "--demo-start-at").flatMap { index in
            index + 1 < ProcessInfo.processInfo.arguments.count
                ? Double(ProcessInfo.processInfo.arguments[index + 1])
                : nil
        } ?? 0
        guard (automaticLive || episodeArtwork || detailOnly || livePlay), !usesFixtures else { return }
        do {
            let probeSubject = ProcessInfo.processInfo.environment["DOKI_PROBE_SUBJECT"].flatMap(Int.init)
            let subjectID = probeSubject ?? (episodeArtwork ? 554779 : 400602)
            let detail = try await catalogClient.subject(subjectID)
            let entries = try await catalogClient.episodes(subjectID)
            mergeCatalog(detail)
            let id = "bgm-\(subjectID)"
            catalogEpisodes[id] = entries.map { $0.episode(subjectID: id) }
            guard let subject = subject(id: id), let episode = catalogEpisodes[id]?.first(where: { $0.sort == 1 }) else { throw DirectServiceError("验收章节缺失") }
            if automaticLive {
                await loadOnlineRules()
                // Quality acceptance starts cold, with no station pin or old resume choice.
                preferredOnlineRules = qualityLive ? [] : onlineRules.filter { $0.stableID == probeRuleID }.map(\.id)
                manualMemories[subject.id] = nil
                subjectSourceBindings[subject.id] = nil
                for item in catalogEpisodes[id] ?? [] {
                    sourceBindings[item.id] = nil
                    progress.clear(episodeID: item.id)
                    manualWatchOverrides[item.id] = nil
                    remoteEpisodeStates[item.id] = nil
                }
                selectedTab = .discover; discoverPath = [.subject(id)]
                return
            }
            if detailOnly || episodeArtwork {
                selectedTab = .discover
                discoverPath = [.subject(id)]
                return
            }
            await loadOnlineRules()
            guard let rule = onlineRules.first(where: { $0.supported && $0.stableID == probeRuleID }) else { throw DirectServiceError("验收规则缺失") }
            let results = try await onlineSource.search("葬送的芙莉莲", rule: rule)
            guard let match = results.first(where: { $0.name == "葬送的芙莉莲" }) else { throw DirectServiceError("验收作品不匹配") }
            let episodes = try await onlineSource.episodes(match, rule: rule)
            guard let sourceEpisode = episodes.first(where: { $0.number == 1 }) else { throw DirectServiceError("验收片源章节缺失") }
            let asset = try await onlineSource.resolve(sourceEpisode, rule: rule)
            try Task.checkCancellation()
            if let client = directDanmaku {
                let candidates = try await client.candidates(subjectID: 400602, title: subject.title, episode: 1)
                let exact = candidates.filter { $0.animeTitle == "葬送的芙莉莲" || $0.animeTitle == "葬送のフリーレン" }
                if exact.count == 1 {
                    danmakuPreferences.enabled = true
                    danmakuMappings[episode.id] = .init(episodeID: episode.id, danmakuEpisodeID: exact[0].id,
                        title: exact[0].animeTitle + " · " + exact[0].episodeTitle, revision: 1, confirmed: true, provenance: "只读实网验收 · 作品与第1话校验")
                }
            }
            playerRoute = PlaybackRoute(episodeID: episode.id, subjectID: id, subjectTitle: subject.title, episodeNumber: 1,
                episodeTitle: episode.title, sourceID: sourceEpisode.id, sourceDisplayName: rule.name, startAtSeconds: demoStartAt,
                durationSeconds: episode.durationSeconds, mediaURL: asset.url)
            playerRoute?.mediaUserAgent = asset.userAgent
            playerRoute?.mediaHeaders = asset.headers
            if let id = playerRoute?.id { directPlaybackOrigins[id] = .init(rule: rule, episode: sourceEpisode) }
        } catch is CancellationError { } catch { showToast((error as? any LocalizedError)?.errorDescription ?? "直连验收暂时失败") }
    }
}
#endif
