import Foundation

/// Action recommended when playback freezes silently while trying to play.
public enum SilentStallAction: Equatable, Sendable {
    case none
    case attemptLightweightRecovery
    case offerBackupSourceSwitch
}

/// Detects silent playback freezes (playing state where media clock stops advancing for >= 6s
/// even when not scrubbing or paused) and coordinates a single automatic recovery before
/// surfacing a non-blocking backup-source prompt.
public struct SilentStallRescueTracker: Sendable {
    public let stallThresholdSeconds: TimeInterval
    private var lastObservedMediaTime: Double?
    private var frozenDuration: TimeInterval = 0
    private var attemptedRecovery = false
    private var offeredSwitch = false

    public init(stallThresholdSeconds: TimeInterval = 6.0) {
        self.stallThresholdSeconds = stallThresholdSeconds
    }

    public mutating func reset() {
        lastObservedMediaTime = nil
        frozenDuration = 0
        attemptedRecovery = false
        offeredSwitch = false
    }

    public mutating func recordProgress(
        mediaTime: Double,
        deltaWallSeconds: TimeInterval,
        isPlaying: Bool,
        isUserScrubbing: Bool,
        hasPresentedVideo: Bool
    ) -> SilentStallAction {
        guard isPlaying, !isUserScrubbing, hasPresentedVideo, mediaTime.isFinite, deltaWallSeconds > 0 else {
            frozenDuration = 0
            lastObservedMediaTime = mediaTime.isFinite ? mediaTime : nil
            return .none
        }

        if let prev = lastObservedMediaTime, abs(mediaTime - prev) < 0.05 {
            frozenDuration += deltaWallSeconds
        } else {
            lastObservedMediaTime = mediaTime
            frozenDuration = 0
            return .none
        }

        guard frozenDuration >= stallThresholdSeconds else {
            return .none
        }

        if !attemptedRecovery {
            attemptedRecovery = true
            frozenDuration = 0
            return .attemptLightweightRecovery
        }
        if !offeredSwitch {
            offeredSwitch = true
            return .offerBackupSourceSwitch
        }
        return .none
    }
}

/// Action recommended when audio/media clock keeps advancing while video rendering
/// appears frozen or heavily dropping frames (audio-playing video-freeze).
public enum VideoFreezeAction: Equatable, Sendable {
    case none
    /// Perform a lightweight forward-tolerant in-place micro-seek to flush VideoToolbox.
    case attemptVideoNudge
    /// Reload the current line with HLS ad-filtering disabled if segment splicing was active.
    case reloadWithoutAdFilter
    /// Surface the non-blocking backup source prompt after automatic recovery is exhausted.
    case offerBackupSourceSwitch
}

/// Detects "audio keeps playing while video freezes" (video-only stall) without false-positiving
/// on static anime frames. Uses three zero-intrusion complementary signals:
/// 1. Live `AVPlayerItemTrack.currentVideoFrameRate` dropping from healthy (>= 1 fps) to 0 fps
///    while the audio/media clock keeps advancing (catches silent VideoToolbox hangs even when
///    `numberOfDroppedVideoFrames` stays at 0).
/// 2. Sustained dropped-video-frame bursts from `AVPlayerItem.accessLog()` while the media clock
///    advances normally.
/// 3. Explicit external video frame stall reports (e.g. `VideoEnhancementSession` PTS watchdog).
public struct VideoFreezeRescueTracker: Sendable {
    public let freezeThresholdSeconds: TimeInterval
    public let recoveryCooldownSeconds: TimeInterval
    public let maxNudgeAttempts: Int

    private var lastObservedMediaTime: Double?
    private var lastObservedDroppedFrames: Int?
    private var hasObservedLiveVideoFPS = false
    private var zeroFPSSeconds: TimeInterval = 0
    private var lastDropEventAge: TimeInterval = 0
    private var accumulatedDropSeconds: TimeInterval = 0
    private var cooldownRemaining: TimeInterval = 0
    private var nudgeAttempts: Int = 0
    private var attemptedAdFilterFallback = false
    private var offeredSwitch = false

    public init(
        freezeThresholdSeconds: TimeInterval = 2.5,
        recoveryCooldownSeconds: TimeInterval = 20.0,
        maxNudgeAttempts: Int = 2
    ) {
        self.freezeThresholdSeconds = max(0.5, freezeThresholdSeconds)
        self.recoveryCooldownSeconds = max(1.0, recoveryCooldownSeconds)
        self.maxNudgeAttempts = max(1, maxNudgeAttempts)
    }

    public mutating func reset() {
        lastObservedMediaTime = nil
        lastObservedDroppedFrames = nil
        hasObservedLiveVideoFPS = false
        zeroFPSSeconds = 0
        lastDropEventAge = 0
        accumulatedDropSeconds = 0
        cooldownRemaining = 0
        nudgeAttempts = 0
        attemptedAdFilterFallback = false
        offeredSwitch = false
    }

    /// Resets active suspect accumulation after a user or system seek while keeping
    /// a brief grace cooldown so seek decoder warm-up never retriggers recovery.
    public mutating func noteSeek(graceSeconds: TimeInterval = 4.0) {
        lastObservedMediaTime = nil
        lastObservedDroppedFrames = nil
        zeroFPSSeconds = 0
        lastDropEventAge = 0
        accumulatedDropSeconds = 0
        cooldownRemaining = max(cooldownRemaining, graceSeconds)
    }

    public mutating func recordProgress(
        mediaTime: Double,
        deltaWallSeconds: TimeInterval,
        isPlaying: Bool,
        isUserScrubbing: Bool,
        hasPresentedVideo: Bool,
        droppedVideoFrames: Int,
        liveVideoFrameRate: Double? = nil,
        nominalFPS: Double = 24.0,
        hasErrorLogDelta: Bool = false,
        externalVideoFrameStalled: Bool = false,
        usedAdFilterRemoval: Bool = false
    ) -> VideoFreezeAction {
        guard deltaWallSeconds > 0 else { return .none }
        if cooldownRemaining > 0 {
            cooldownRemaining = max(0, cooldownRemaining - deltaWallSeconds)
        }
        guard isPlaying, !isUserScrubbing, hasPresentedVideo, mediaTime.isFinite else {
            zeroFPSSeconds = 0
            accumulatedDropSeconds = 0
            lastDropEventAge = 0
            lastObservedMediaTime = mediaTime.isFinite ? mediaTime : nil
            if droppedVideoFrames >= 0 {
                lastObservedDroppedFrames = droppedVideoFrames
            }
            return .none
        }

        if let liveFPS = liveVideoFrameRate, liveFPS.isFinite, liveFPS >= 1.0 {
            hasObservedLiveVideoFPS = true
            zeroFPSSeconds = 0
        }

        let previousTime = lastObservedMediaTime
        lastObservedMediaTime = mediaTime
        let mediaAdvanced = previousTime.map { mediaTime - $0 > 0.05 } ?? false

        let clampedDrops = max(0, droppedVideoFrames)
        let previousDrops = lastObservedDroppedFrames
        lastObservedDroppedFrames = clampedDrops
        let droppedDelta: Int
        if let previousDrops, clampedDrops >= previousDrops {
            droppedDelta = clampedDrops - previousDrops
        } else {
            droppedDelta = 0
        }

        guard mediaAdvanced else {
            // Clock itself stopped — handled by SilentStallRescueTracker / PlaybackStallEvaluator.
            zeroFPSSeconds = 0
            accumulatedDropSeconds = 0
            lastDropEventAge = 0
            return .none
        }

        if cooldownRemaining > 0 {
            zeroFPSSeconds = 0
            accumulatedDropSeconds = 0
            lastDropEventAge = 0
            return .none
        }

        // Signal 1: Live rendered video frame rate dropped to 0 fps after previously rendering normally.
        if hasObservedLiveVideoFPS, let liveFPS = liveVideoFrameRate, liveFPS.isFinite {
            if liveFPS < 0.5 {
                zeroFPSSeconds += deltaWallSeconds
            } else {
                zeroFPSSeconds = 0
            }
        } else {
            zeroFPSSeconds = 0
        }

        // Signal 2: Sustained dropped-frame burst from AVPlayerItem.accessLog().
        let fps = max(12.0, min(nominalFPS.isFinite ? nominalFPS : 24.0, 120.0))
        let sustainedDropBurst = droppedDelta >= max(8, Int((fps * 0.45 * max(deltaWallSeconds, 1.0)).rounded()))
            || (hasErrorLogDelta && droppedDelta >= 4)

        if droppedDelta > 0 {
            lastDropEventAge = 0
            if sustainedDropBurst || accumulatedDropSeconds > 0 {
                accumulatedDropSeconds += deltaWallSeconds
            }
        } else {
            lastDropEventAge += deltaWallSeconds
            // Keep brief continuity between 1.5s accessLog sample windows; reset once clean for >= 2.0s.
            if lastDropEventAge >= 2.0 {
                accumulatedDropSeconds = 0
            } else if accumulatedDropSeconds > 0 {
                accumulatedDropSeconds += deltaWallSeconds
            }
        }

        let triggered = externalVideoFrameStalled
            || zeroFPSSeconds >= freezeThresholdSeconds
            || accumulatedDropSeconds >= freezeThresholdSeconds
        guard triggered else {
            return .none
        }

        zeroFPSSeconds = 0
        accumulatedDropSeconds = 0
        lastDropEventAge = 0
        cooldownRemaining = recoveryCooldownSeconds

        if nudgeAttempts < maxNudgeAttempts {
            nudgeAttempts += 1
            return .attemptVideoNudge
        }
        if usedAdFilterRemoval && !attemptedAdFilterFallback {
            attemptedAdFilterFallback = true
            return .reloadWithoutAdFilter
        }
        if !offeredSwitch {
            offeredSwitch = true
            return .offerBackupSourceSwitch
        }
        return .none
    }
}
