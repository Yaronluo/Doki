import Foundation

public enum EpisodeSourceStatus: String, Sendable, CaseIterable, Equatable {
    case untested, checking, sampled, ready, played
    case noSearchResults, nameNeedsConfirmation, seasonConflict, episodeUnmapped
    case searchFailed, mediaFailed, ambiguous, failed, timedOut, rateLimited, unsupported, disabled

    public var group: Int {
        switch self {
        case .played, .ready, .sampled: 0
        case .untested, .checking, .nameNeedsConfirmation, .episodeUnmapped, .ambiguous, .timedOut, .rateLimited: 1
        case .noSearchResults, .seasonConflict, .searchFailed, .mediaFailed, .failed, .unsupported, .disabled: 2
        }
    }

    public var label: String {
        switch self {
        case .untested: "还没检查"
        case .checking: "正在检查"
        case .sampled: "可尝试播放"
        case .ready: "试播成功"
        case .played: "播放成功"
        case .noSearchResults: "没找到这部作品"
        case .nameNeedsConfirmation: "请确认是哪部作品"
        case .seasonConflict: "季数或版本不同"
        case .episodeUnmapped: "找不到对应集数"
        case .searchFailed: "找源失败"
        case .mediaFailed: "视频暂时播不了"
        case .ambiguous: "有同名作品，请确认"
        case .failed: "检查失败"
        case .timedOut: "检查超时，可重试"
        case .rateLimited: "站点繁忙，请稍后重试"
        case .unsupported: "暂不支持此线路"
        case .disabled: "已停用"
        }
    }

    public func userMessage(detail: String) -> String {
        guard group != 0 else { return label }
        if detail.contains("HTTP 403") { return "站点拒绝访问" }
        if detail.contains("HTTP 404") {
            return self == .mediaFailed ? "播放链接找不到" : "站点页面找不到"
        }
        if detail.contains("仅支持 iPhone / Mac") { return "仅支持 iPhone 和 Mac" }
        return label
    }
}

/// Per-episode, in-memory only: never persist temporary CDN URLs or cookies.
public struct EpisodeSourceCheck: Sendable {
    public let ruleID: String
    public var status: EpisodeSourceStatus
    public var reason: String
    public var probe: SourceMediaProbe?
    public var candidate: OnlinePlaybackCandidate?
    public var episodes: [OnlineSourceEpisode]
    /// Raw classified site pages retained even when no episode is playable.
    public var matches: [OnlinePlaybackMatch]
    public var checkedAt: Date
    public init(ruleID: String, status: EpisodeSourceStatus, reason: String = "", probe: SourceMediaProbe? = nil,
                candidate: OnlinePlaybackCandidate? = nil, episodes: [OnlineSourceEpisode] = [],
                matches: [OnlinePlaybackMatch] = [], checkedAt: Date = .now) {
        self.ruleID = ruleID; self.status = status; self.reason = reason; self.probe = probe
        self.candidate = candidate; self.episodes = episodes; self.matches = matches; self.checkedAt = checkedAt
    }
    public var summary: String {
        var parts: [String] = []
        if let height = probe?.height, height > 0 { parts.append("\(height)p") }
        let message = status.userMessage(detail: reason)
        if status.group == 1, let probe, probe.sampledBytes > 0 {
            parts.append("可试播，\(message)")
        } else {
            parts.append(message)
        }
        return parts.joined(separator: " · ")
    }
    public static func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.status.group != rhs.status.group { return lhs.status.group < rhs.status.group }
        if lhs.status == .played, rhs.status != .played { return true }
        if rhs.status == .played, lhs.status != .played { return false }
        return (lhs.probe?.height ?? 0) > (rhs.probe?.height ?? 0)
    }
}
