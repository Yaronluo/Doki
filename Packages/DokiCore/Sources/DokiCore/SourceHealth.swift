import Foundation

/// Lightweight per-source reliability used for ordering and a short circuit
/// breaker. It is not a guarantee about a source; it only keeps known-dead
/// sources from being retried first on every episode.
public struct SourceHealth: Codable, Sendable, Equatable {
    public var attempts: Int
    public var successes: Int
    public var failures: Int
    public var consecutiveFailures: Int
    public var lastSuccessAt: Date?
    public var lastFailureAt: Date?
    public var circuitOpenUntil: Date?

    public var searchSuccesses: Int? = nil
    public var episodeSuccesses: Int? = nil
    public var resolutionSuccesses: Int? = nil
    public var probeSuccesses: Int? = nil
    public var stageFailures: [String: Int]? = nil
    public var lastFailureStage: String? = nil
    public var lastProbe: SourceMediaProbe? = nil
    public var sustainedPlaybacks: Int? = nil
    public var lastPlaybackID: UUID? = nil
    public var lastStartupSeconds: Double? = nil
    public var lastPlayedSeconds: Double? = nil
    public var lastStalls: Int? = nil
    public var lastStalledSeconds: Double? = nil
    public var lastHeight: Int? = nil
    public var lastObservedBitrate: Double? = nil
    private var countedPlaybackSuccess: Bool? = nil
    private var countedSustained: Bool? = nil
    private var countedPlaybackFailure: Bool? = nil

    public init(
        attempts: Int = 0,
        successes: Int = 0,
        failures: Int = 0,
        consecutiveFailures: Int = 0,
        lastSuccessAt: Date? = nil,
        lastFailureAt: Date? = nil,
        circuitOpenUntil: Date? = nil
    ) {
        self.attempts = attempts
        self.successes = successes
        self.failures = failures
        self.consecutiveFailures = consecutiveFailures
        self.lastSuccessAt = lastSuccessAt
        self.lastFailureAt = lastFailureAt
        self.circuitOpenUntil = circuitOpenUntil
    }

    /// Laplace-smoothed success rate, 0...1. Unknown sources start at 0.5.
    public var score: Double {
        Double(successes + 1) / Double(attempts + 2)
    }

    public var isCircuitOpen: Bool {
        guard let circuitOpenUntil else { return false }
        return circuitOpenUntil > .now
    }

    public mutating func recordSuccess(now: Date = .now) {
        attempts += 1
        successes += 1
        consecutiveFailures = 0
        lastSuccessAt = now
        circuitOpenUntil = nil
    }

    public mutating func recordFailure(now: Date = .now) {
        attempts += 1
        failures += 1
        consecutiveFailures += 1
        lastFailureAt = now
        if consecutiveFailures >= 2 {
            circuitOpenUntil = now.addingTimeInterval(600)
        }
    }
    public mutating func recordStage(_ stage: SourceAttemptStage, success: Bool, probe: SourceMediaProbe? = nil) {
        if success {
            switch stage {
            case .search: searchSuccesses = (searchSuccesses ?? 0) + 1
            case .episodes: episodeSuccesses = (episodeSuccesses ?? 0) + 1
            case .resolution: resolutionSuccesses = (resolutionSuccesses ?? 0) + 1
            case .probe:
                probeSuccesses = (probeSuccesses ?? 0) + 1
                lastProbe = probe
                consecutiveFailures = 0
                circuitOpenUntil = nil
            }
        } else {
            stageFailures = stageFailures ?? [:]
            stageFailures?[stage.rawValue, default: 0] += 1
            lastFailureStage = stage.rawValue
            recordFailure()
        }
    }

    public mutating func recordPlayback(_ report: SourcePlaybackReport) {
        if lastPlaybackID != report.sessionID {
            lastPlaybackID = report.sessionID
            countedPlaybackSuccess = false; countedSustained = false; countedPlaybackFailure = false
            lastPlayedSeconds = 0
        }
        if let startup = report.startupSeconds, startup.isFinite, startup >= 0 {
            lastStartupSeconds = startup
        }
        lastPlayedSeconds = max(lastPlayedSeconds ?? 0, report.playedSeconds)
        lastStalls = report.stalls; lastStalledSeconds = report.stalledSeconds
        if report.height > 0 { lastHeight = report.height }
        if let bitrate = report.observedBitrate, bitrate.isFinite, bitrate > 0 { lastObservedBitrate = bitrate }
        if report.playedSeconds >= 1, countedPlaybackSuccess != true {
            recordSuccess(); countedPlaybackSuccess = true
        }
        if report.playedSeconds >= 30, countedSustained != true {
            sustainedPlaybacks = (sustainedPlaybacks ?? 0) + 1; countedSustained = true
        }
        if let failure = report.failureStage, countedPlaybackFailure != true {
            lastFailureStage = failure
            stageFailures = stageFailures ?? [:]; stageFailures?[failure, default: 0] += 1
            recordFailure(); countedPlaybackFailure = true
        }
    }

    /// Reliability dominates resolution. Unknown sources retain exploration priority.
    public func qualityScore(now: Date = .now) -> Double {
        let latest = [lastSuccessAt, lastFailureAt].compactMap { $0 }.max()
        let fresh = latest.map { now.timeIntervalSince($0) < 7 * 86400 } ?? false
        let reliability = fresh ? score : 0.5
        let startup = min(15, fresh ? (lastStartupSeconds ?? 5) : 5) / 15
        let stalls = fresh ? min(1, (lastStalledSeconds ?? 0) / max(1, lastPlayedSeconds ?? 1)) : 0
        let resolution = min(2160, Double(lastHeight ?? lastProbe?.height ?? 0)) / 2160
        let sustained = min(3, Double(sustainedPlaybacks ?? 0)) / 3
        return reliability * 65 + sustained * 10 + resolution * 10 - startup * 10 - stalls * 35
    }

    public var qualitySummary: String {
        if isCircuitOpen { return "暂时冷却 · 可手动尝试" }
        if let failure = lastFailureAt, failure > (lastSuccessAt ?? .distantPast), let stage = lastFailureStage {
            let names = ["search": "搜索", "episodes": "选集", "resolution": "解析", "probe": "媒体探测", "preparing": "视频准备", "firstFrame": "起播", "playback": "播放", "wrongEpisode": "章节核对"]
            return "上次\(names[stage] ?? "播放")失败 · 可重试"
        }
        if successes > 0 {
            var parts = [(sustainedPlaybacks ?? 0) > 0 ? "已持续播放" : "已起播"]
            if let height = lastHeight, height > 0 { parts.append("\(height)p") }
            if let startup = lastStartupSeconds { parts.append(String(format: "起播 %.1f 秒", startup)) }
            if let stalls = lastStalls, stalls > 0 { parts.append("卡顿 \(stalls) 次") }
            return parts.joined(separator: " · ")
        }
        if (probeSuccesses ?? 0) > 0 { return "媒体抽样通过 · 实播待验证" }
        if (resolutionSuccesses ?? 0) > 0 { return "已解析 · 实播待验证" }
        if let stage = lastFailureStage {
            let names = ["search": "搜索", "episodes": "选集", "resolution": "解析", "probe": "媒体探测", "preparing": "视频准备", "firstFrame": "起播", "playback": "播放", "wrongEpisode": "章节核对"]
            return "上次\(names[stage] ?? "播放")失败 · 可重试"
        }
        return "尚无实播记录"
    }

}
