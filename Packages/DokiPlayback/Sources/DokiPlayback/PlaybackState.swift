import Foundation
import DokiCore

public enum PlaybackPhase: String, Codable, Hashable, Sendable {
    case idle
    case preparing
    case playing
    case paused
    case seeking
    case buffering
    case ended
    case failed
    case cancelled

    public var isActive: Bool {
        switch self {
        case .preparing, .playing, .paused, .seeking, .buffering: true
        default: false
        }
    }
}

public enum PlaybackFailureStage: String, Codable, Hashable, Sendable {
    case resolving
    case preparing
    case firstFrame
    case playback
    case expiredAsset
    case wrongEpisode

    public var title: String {
        switch self {
        case .resolving: "寻找片源"
        case .preparing: "准备播放"
        case .firstFrame: "等待首帧"
        case .playback: "播放中"
        case .expiredAsset: "地址过期"
        case .wrongEpisode: "章节不符"
        }
    }
}

public struct PlaybackFailure: Error, Codable, Hashable, Sendable, LocalizedError {
    public let stage: PlaybackFailureStage
    public let message: String
    public let retryable: Bool

    public init(stage: PlaybackFailureStage, message: String, retryable: Bool) {
        self.stage = stage
        self.message = message
        self.retryable = retryable
    }

    public var errorDescription: String? { message }
}

public enum PlaybackRecoveryAction: Equatable, Sendable {
    case reconnect, switchSource, confirmEpisode, retry

    public init(failure: PlaybackFailure?, hasAlternateSources: Bool) {
        switch failure?.stage {
        case .expiredAsset: self = .reconnect
        case .wrongEpisode where hasAlternateSources: self = .confirmEpisode
        case .playback, .firstFrame, .resolving, .preparing:
            self = hasAlternateSources && failure?.retryable == true ? .switchSource : .retry
        default: self = .retry
        }
    }

    public var title: String {
        switch self {
        case .reconnect: "重新连接"
        case .switchSource: "换一条可用线路"
        case .confirmEpisode: "确认集数"
        case .retry: "重试播放"
        }
    }

    public var symbol: String {
        switch self {
        case .switchSource: "arrow.triangle.2.circlepath"
        case .confirmEpisode: "list.number"
        default: "arrow.clockwise"
        }
    }
}

/// Small, testable state machine. The AVKit adapter still owns the actual
/// AVPlayer; this type only rejects stale/invalid UI transitions.
public struct PlaybackStateMachine: Sendable {
    public private(set) var phase: PlaybackPhase = .idle
    public private(set) var lastFailure: PlaybackFailure?

    public init() {}

    public mutating func begin() {
        phase = .preparing
        lastFailure = nil
    }

    @discardableResult
    public mutating func transition(to next: PlaybackPhase) -> Bool {
        guard Self.allowed(from: phase, to: next) else { return false }
        phase = next
        if next != .failed { lastFailure = nil }
        return true
    }

    public mutating func fail(_ failure: PlaybackFailure) {
        phase = .failed
        lastFailure = failure
    }

    public mutating func reset() {
        phase = .idle
        lastFailure = nil
    }

    public static func allowed(from current: PlaybackPhase, to next: PlaybackPhase) -> Bool {
        if current == next { return true }
        switch current {
        case .idle:
            return [.preparing, .cancelled].contains(next)
        case .preparing:
            return [.playing, .paused, .buffering, .failed, .cancelled].contains(next)
        case .playing:
            return [.paused, .seeking, .buffering, .ended, .failed, .cancelled].contains(next)
        case .paused:
            return [.playing, .seeking, .ended, .failed, .cancelled].contains(next)
        case .seeking:
            return [.playing, .paused, .buffering, .ended, .failed, .cancelled].contains(next)
        case .buffering:
            return [.playing, .paused, .seeking, .ended, .failed, .cancelled].contains(next)
        case .ended:
            return [.preparing, .seeking, .playing, .cancelled].contains(next)
        case .failed:
            return [.preparing, .cancelled].contains(next)
        case .cancelled:
            return [.preparing].contains(next)
        }
    }
}

public enum PlaybackTiming {
    /// Initial interaction budget before the UI must offer a recovery action.
    /// Large progressive MP4s with the moov atom at the end may need more than
    /// 15 seconds to answer the first range requests.
    public static let resolveBudgetSeconds: TimeInterval = 20
    /// First-frame observation budget after a playable URL is known.
    public static let firstFrameBudgetSeconds: TimeInterval = 10
    /// Progress writes while playing; a checkpoint is still written on exit.
    public static let periodicCheckpointSeconds: TimeInterval = 5

    public static func clampedSeek(
        _ requested: Double,
        duration: Double
    ) -> Double {
        guard requested.isFinite, duration.isFinite, duration > 0 else { return 0 }
        let margin = min(0.5, duration * 0.01)
        return min(max(requested, 0), max(0, duration - margin))
    }

    /// Resolve a requested resume position against the duration of the media
    /// that actually loaded. A saved position from a longer cut (or a different
    /// episode's source) must not seek straight to the end and trigger the
    /// ended overlay; that case starts from the beginning instead.
    public static func validResumePosition(requested: Double, duration: Double) -> Double {
        guard requested.isFinite, requested > 0 else { return 0 }
        guard duration.isFinite, duration > 0 else { return 0 }
        let clamped = clampedSeek(requested, duration: duration)
        if PlaybackProgressPolicy.isNearEnd(position: clamped, duration: duration) { return 0 }
        return clamped
    }
}

/// Sanitized single-session playback timeline entry for diagnostics & export.
public struct PlaybackDiagnosticEvent: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let subjectTitle: String
    public let episodeNumber: Int
    public let sourceName: String
    public let stage: String
    public let startupMilliseconds: Int?
    public let stalls: Int
    public let stalledSeconds: Double
    public let usedProxy: Bool
    public let adsRemovedCount: Int
    public let detail: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = .now,
        subjectTitle: String,
        episodeNumber: Int,
        sourceName: String,
        stage: String,
        startupMilliseconds: Int? = nil,
        stalls: Int = 0,
        stalledSeconds: Double = 0,
        usedProxy: Bool = false,
        adsRemovedCount: Int = 0,
        detail: String = ""
    ) {
        self.id = id
        self.timestamp = timestamp
        self.subjectTitle = subjectTitle
        self.episodeNumber = episodeNumber
        self.sourceName = sourceName
        self.stage = stage
        self.startupMilliseconds = startupMilliseconds
        self.stalls = stalls
        self.stalledSeconds = stalledSeconds
        self.usedProxy = usedProxy
        self.adsRemovedCount = adsRemovedCount
        self.detail = detail
    }
}

/// How detected intro / recap segments behave during playback.
public enum IntroSkipMode: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case manualButton
    case autoCountdown
    case autoImmediate

    public var title: String {
        switch self {
        case .off: "关闭"
        case .manualButton: "仅显示跳过按钮"
        case .autoCountdown: "自动跳过（3 秒倒计时）"
        case .autoImmediate: "立即自动跳过"
        }
    }

    public var detail: String {
        switch self {
        case .off: "不显示也不自动跳过片头或前情提要"
        case .manualButton: "进入片头区间时在角落弹出按钮，手动点击跳过"
        case .autoCountdown: "默认推荐：进入片头 3 秒后自动跳过，期间可一键取消"
        case .autoImmediate: "进入片头立刻跳过，5 秒内可一键撤销"
        }
    }
}

/// How detected outro / ending credits behave during playback.
public enum OutroSkipMode: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case manualButton
    case autoNextCountdown

    public var title: String {
        switch self {
        case .off: "关闭"
        case .manualButton: "仅显示按钮"
        case .autoNextCountdown: "自动跳过（5 秒倒计时）"
        }
    }

    public var detail: String {
        switch self {
        case .off: "不检测片尾区间"
        case .manualButton: "进入片尾时仅弹出下一话或跳至彩蛋按钮"
        case .autoNextCountdown: "默认推荐：片尾 5 秒后自动切下一话（有彩蛋时改跳彩蛋），期间可取消"
        }
    }
}

/// User-configurable playback & buffer options persisted on device.
public struct PlaybackPreferences: Codable, Hashable, Sendable {
    public var opEdSkipSeconds: Int
    public var introSkipMode: IntroSkipMode
    public var outroSkipMode: OutroSkipMode
    public var smartSkipCommunityEnabled: Bool
    public var smartSkipDanmakuEnabled: Bool
    public var rememberPlaybackSpeed: Bool
    public var defaultPlaybackSpeed: Double
    public var holdFastForwardSpeed: Double
    public var doubleTapSeekSeconds: Int
    public var matchContentFrameRate: Bool
    public var matchDynamicRangeHDROnly: Bool
    public var showDanmakuEnergyCurve: Bool
    public var autoPlayNext: Bool
    public var hlsAdFilteringMode: HLSAdFilteringMode
    public var parallelRangeMP4: Bool

    public init(
        opEdSkipSeconds: Int = 85,
        introSkipMode: IntroSkipMode = .autoCountdown,
        outroSkipMode: OutroSkipMode = .autoNextCountdown,
        smartSkipCommunityEnabled: Bool = true,
        smartSkipDanmakuEnabled: Bool = true,
        rememberPlaybackSpeed: Bool = true,
        defaultPlaybackSpeed: Double = 1.0,
        holdFastForwardSpeed: Double = 2.0,
        doubleTapSeekSeconds: Int = 10,
        matchContentFrameRate: Bool = true,
        matchDynamicRangeHDROnly: Bool = false,
        showDanmakuEnergyCurve: Bool = true,
        autoPlayNext: Bool = false,
        hlsAdFilteringMode: HLSAdFilteringMode = .smart,
        parallelRangeMP4: Bool = true
    ) {
        self.opEdSkipSeconds = opEdSkipSeconds
        self.introSkipMode = introSkipMode
        self.outroSkipMode = outroSkipMode
        self.smartSkipCommunityEnabled = smartSkipCommunityEnabled
        self.smartSkipDanmakuEnabled = smartSkipDanmakuEnabled
        self.rememberPlaybackSpeed = rememberPlaybackSpeed
        self.defaultPlaybackSpeed = defaultPlaybackSpeed
        self.holdFastForwardSpeed = holdFastForwardSpeed
        self.doubleTapSeekSeconds = doubleTapSeekSeconds
        self.matchContentFrameRate = matchContentFrameRate
        self.matchDynamicRangeHDROnly = matchDynamicRangeHDROnly
        self.showDanmakuEnergyCurve = showDanmakuEnergyCurve
        self.autoPlayNext = autoPlayNext
        self.hlsAdFilteringMode = hlsAdFilteringMode
        self.parallelRangeMP4 = parallelRangeMP4
    }

    private enum CodingKeys: String, CodingKey {
        case opEdSkipSeconds, introSkipMode, outroSkipMode
        case smartSkipCommunityEnabled, smartSkipDanmakuEnabled
        case rememberPlaybackSpeed, defaultPlaybackSpeed
        case holdFastForwardSpeed, doubleTapSeekSeconds
        case matchContentFrameRate, matchDynamicRangeHDROnly, showDanmakuEnergyCurve, autoPlayNext
        case hlsAdFilteringMode, parallelRangeMP4
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        opEdSkipSeconds = try c.decodeIfPresent(Int.self, forKey: .opEdSkipSeconds) ?? 85
        introSkipMode = try c.decodeIfPresent(IntroSkipMode.self, forKey: .introSkipMode) ?? .autoCountdown
        outroSkipMode = try c.decodeIfPresent(OutroSkipMode.self, forKey: .outroSkipMode) ?? .autoNextCountdown
        smartSkipCommunityEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartSkipCommunityEnabled) ?? true
        smartSkipDanmakuEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartSkipDanmakuEnabled) ?? true
        rememberPlaybackSpeed = try c.decodeIfPresent(Bool.self, forKey: .rememberPlaybackSpeed) ?? true
        defaultPlaybackSpeed = try c.decodeIfPresent(Double.self, forKey: .defaultPlaybackSpeed) ?? 1.0
        holdFastForwardSpeed = try c.decodeIfPresent(Double.self, forKey: .holdFastForwardSpeed) ?? 2.0
        doubleTapSeekSeconds = try c.decodeIfPresent(Int.self, forKey: .doubleTapSeekSeconds) ?? 10
        matchContentFrameRate = try c.decodeIfPresent(Bool.self, forKey: .matchContentFrameRate) ?? true
        matchDynamicRangeHDROnly = try c.decodeIfPresent(Bool.self, forKey: .matchDynamicRangeHDROnly) ?? false
        showDanmakuEnergyCurve = try c.decodeIfPresent(Bool.self, forKey: .showDanmakuEnergyCurve) ?? true
        autoPlayNext = try c.decodeIfPresent(Bool.self, forKey: .autoPlayNext) ?? false
        hlsAdFilteringMode = try c.decodeIfPresent(HLSAdFilteringMode.self, forKey: .hlsAdFilteringMode) ?? .smart
        parallelRangeMP4 = try c.decodeIfPresent(Bool.self, forKey: .parallelRangeMP4) ?? true
    }

    /// Seconds to jump for the manual skip-intro control. Zero disables the
    /// entry point on every platform instead of leaving a no-op action.
    public var skipIntroSeconds: Int? {
        opEdSkipSeconds > 0 ? opEdSkipSeconds : nil
    }

    /// Fallback manual intro jump seconds honoring `introSkipMode`.
    public var effectiveManualSkipIntroSeconds: Int? {
        guard introSkipMode != .off else { return nil }
        return skipIntroSeconds
    }

    /// Returns a copy of preferences with a per-subject skip policy override applied.
    public func applyingSubjectSkipPolicy(_ policy: SubjectSkipPolicy) -> PlaybackPreferences {
        var copy = self
        switch policy {
        case .inheritGlobal:
            break
        case .autoCountdown:
            copy.introSkipMode = .autoCountdown
            copy.outroSkipMode = .autoNextCountdown
        case .manualOnly:
            copy.introSkipMode = .manualButton
            copy.outroSkipMode = .manualButton
        case .manualDurationOnly:
            copy.introSkipMode = .manualButton
            copy.outroSkipMode = .off
        case .disabled:
            copy.introSkipMode = .off
            copy.outroSkipMode = .off
        }
        return copy
    }

    /// Speed a freshly opened player starts at. With memory off the player
    /// always starts at 1× and never overwrites the user's configured speed.
    public var initialPlaybackSpeed: Double {
        rememberPlaybackSpeed ? defaultPlaybackSpeed : 1.0
    }

    public func normalized() -> PlaybackPreferences {
        var copy = self
        copy.opEdSkipSeconds = min(max(opEdSkipSeconds, 0), 180)
        copy.defaultPlaybackSpeed = defaultPlaybackSpeed.isFinite
            ? min(max(defaultPlaybackSpeed, 0.5), 2.0) : 1.0
        copy.holdFastForwardSpeed = [1.5, 2.0].contains(holdFastForwardSpeed) ? holdFastForwardSpeed : 2.0
        return copy
    }
}
