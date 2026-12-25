import Foundation

/// A retained site page with its title verdict and episode mapping. It is
/// intentionally separate from `OnlinePlaybackCandidate`: only a definite title
/// plus an exact episode may become playable automatically.
public struct OnlinePlaybackMatch: Sendable, Identifiable {
    public let rule: OnlineSourceRule
    public let subject: OnlineSourceSubject
    public let titleVerdict: SourceTitleVerdict
    public let episodeMapping: SourceEpisodeMappingResult
    public let episodes: [OnlineSourceEpisode]
    public let searchKeyword: String
    public let isAmbiguous: Bool
    public let pageAttempted: Bool
    public let pageError: String?

    public init(rule: OnlineSourceRule, subject: OnlineSourceSubject, titleVerdict: SourceTitleVerdict,
                episodeMapping: SourceEpisodeMappingResult, episodes: [OnlineSourceEpisode],
                searchKeyword: String, isAmbiguous: Bool = false, pageError: String? = nil, pageAttempted: Bool = true) {
        self.rule = rule
        self.subject = subject
        self.titleVerdict = titleVerdict
        self.episodeMapping = episodeMapping
        self.episodes = episodes
        self.searchKeyword = searchKeyword
        self.isAmbiguous = isAmbiguous
        self.pageAttempted = pageAttempted
        self.pageError = pageError
    }

    public var id: String { rule.id + "|" + subject.id }
    public var confidence: SourceMatchConfidence { titleVerdict.confidence }
    public var exactEpisodes: [OnlineSourceEpisode] { episodeMapping.exact.map(\.episode) }
    public var suggestedEpisodes: [OnlineSourceEpisode] { episodeMapping.probable.map(\.episode) }

    public var doubt: String {
        if !pageAttempted { return "列表尚未加载，可手动打开作品" }
        if isAmbiguous { return "站内存在多个同名作品，请选择正确条目" }
        if let pageError { return "章节页读取失败：\(pageError)" }
        if let first = titleVerdict.reasons.first, !first.isEmpty { return first }
        if let first = episodeMapping.reasons.first, !first.isEmpty { return first }
        return "需要人工确认"
    }

    public var status: EpisodeSourceStatus {
        if !pageAttempted { return .untested }
        if pageError != nil { return .searchFailed }
        if isAmbiguous { return .ambiguous }
        switch titleVerdict.confidence {
        case .conflict: return .seasonConflict
        case .probable: return .nameNeedsConfirmation
        case .definite:
            return episodeMapping.exact.isEmpty ? .episodeUnmapped : .ready
        }
    }
}

/// One source's search result, independent from whether its media could be
/// probed. This keeps "no result", "needs confirmation", "wrong season",
/// "episode not mapped", "page failed" and "media failed" distinguishable.
public struct SourceSearchOutcome: Sendable, Equatable {
    public let ruleID: String
    public let ruleName: String
    public let status: EpisodeSourceStatus
    public let detail: String
    public let searchResultCount: Int
    public let matchCount: Int
    public let keywordCount: Int
    /// The query that produced the first definite page; remembered for the
    /// next episode on the same subject and source.
    public let matchedKeyword: String?

    public init(ruleID: String, ruleName: String, status: EpisodeSourceStatus, detail: String = "",
                searchResultCount: Int = 0, matchCount: Int = 0, keywordCount: Int = 0,
                matchedKeyword: String? = nil) {
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.status = status
        self.detail = detail
        self.searchResultCount = searchResultCount
        self.matchCount = matchCount
        self.keywordCount = keywordCount
        self.matchedKeyword = matchedKeyword
    }

    public var summary: String {
        status.userMessage(detail: detail)
    }
}

public struct OnlinePlaybackFailure: LocalizedError, Sendable {
    public let outcomes: [SourceSearchOutcome]
    public init(outcomes: [SourceSearchOutcome]) { self.outcomes = outcomes }

    public var errorDescription: String? {
        guard !outcomes.isEmpty else {
            return "没有可查询的片源，请先在设置中启用片源。"
        }
        let order: [EpisodeSourceStatus] = [
            .noSearchResults, .nameNeedsConfirmation, .ambiguous, .seasonConflict,
            .episodeUnmapped, .searchFailed, .mediaFailed, .failed, .timedOut, .rateLimited, .unsupported, .disabled,
        ]
        let counts = Dictionary(grouping: outcomes, by: \.status).mapValues(\.count)
        let parts = order.compactMap { status -> String? in
            guard let count = counts[status], count > 0 else { return nil }
            return "\(status.label) \(count)"
        }
        let allMedia = outcomes.allSatisfy { $0.status == .mediaFailed }
        var lines: [String] = []
        if allMedia {
            lines.append("已找到确定匹配，但媒体解析或试播失败。")
        } else {
            lines.append("没有可自动播放的确定匹配。")
        }
        if !parts.isEmpty { lines.append(parts.joined(separator: " · ")) }
        lines.append("可在片源菜单中手动选择作品、线路和章节，或修改搜索词。")
        return lines.joined(separator: "\n")
    }
}
