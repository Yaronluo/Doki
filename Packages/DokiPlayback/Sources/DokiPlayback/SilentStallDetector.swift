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
