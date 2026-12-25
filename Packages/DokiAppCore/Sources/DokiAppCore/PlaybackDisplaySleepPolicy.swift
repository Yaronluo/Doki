import Foundation
import DokiPlayback

/// Platform-neutral wake policy for active video playback.
public enum PlaybackDisplaySleepMode: Equatable, Sendable {
    /// Playback is inactive or paused; normal display/system sleep is allowed.
    case none
    /// Keep the process/system awake for external playback (e.g. AirPlay),
    /// while allowing the local display to sleep normally.
    case preventSystemSleepOnly
    /// Keep the display awake during local video playback, buffering, seeking, or preparation.
    case preventDisplayAndSystemSleep
}

/// Pure policy shared by macOS/iOS/tvOS player surfaces so display-sleep
/// prevention follows playback state instead of staying permanently on.
public enum PlaybackDisplaySleepPolicy {
    /// Active playback intent that should keep the screen awake for the local viewer.
    public static func mode(
        phase: PlaybackPhase,
        playWhenReady: Bool = false,
        isExternalPlaybackActive: Bool = false
    ) -> PlaybackDisplaySleepMode {
        guard isActiveVideoSession(phase: phase, playWhenReady: playWhenReady) else {
            return .none
        }
        return isExternalPlaybackActive ? .preventSystemSleepOnly : .preventDisplayAndSystemSleep
    }

    /// Whether UIKit's app-wide idle timer should be disabled for local playback.
    /// Picture-in-Picture, backgrounding, and external playback intentionally
    /// allow the phone/TV to lock normally while media keeps running.
    public static func shouldDisableIdleTimer(
        phase: PlaybackPhase,
        playWhenReady: Bool = false,
        isExternalPlaybackActive: Bool = false,
        isPictureInPicture: Bool = false,
        isSceneActive: Bool = true
    ) -> Bool {
        guard isSceneActive, !isPictureInPicture, !isExternalPlaybackActive else {
            return false
        }
        return isActiveVideoSession(phase: phase, playWhenReady: playWhenReady)
    }

    private static func isActiveVideoSession(phase: PlaybackPhase, playWhenReady: Bool) -> Bool {
        switch phase {
        case .preparing, .playing, .seeking, .buffering:
            return true
        case .paused:
            return playWhenReady
        case .idle, .ended, .failed, .cancelled:
            return false
        }
    }
}

#if os(macOS)
/// Manages a macOS power assertion for a single player session.
protocol PlaybackDisplaySleepControlling: AnyObject, Sendable {
    var currentMode: PlaybackDisplaySleepMode { get }
    func apply(_ mode: PlaybackDisplaySleepMode)
    func release()
}

/// Thread-safe `ProcessInfo` activity holder so `PlayerViewModel.deinit` can
/// release a leaked assertion even if the view tree is torn down abruptly.
final class MacProcessDisplaySleepController: PlaybackDisplaySleepControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var activity: (any NSObjectProtocol)?
    private var mode: PlaybackDisplaySleepMode = .none

    var currentMode: PlaybackDisplaySleepMode {
        lock.lock()
        defer { lock.unlock() }
        return mode
    }

    func apply(_ newMode: PlaybackDisplaySleepMode) {
        lock.lock()
        defer { lock.unlock() }
        guard mode != newMode else { return }
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        mode = newMode
        switch newMode {
        case .none:
            break
        case .preventSystemSleepOnly:
            // AirPlay keeps streaming from this Mac; allow the local display
            // to sleep while preventing idle system sleep from interrupting it.
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated],
                reason: "Doki AirPlay 投屏播放"
            )
        case .preventDisplayAndSystemSleep:
            // AVPlayer defaults preventsDisplaySleepDuringVideoPlayback to NO on
            // macOS (SDK AVPlayer.h), and CoreMedia may drop its assertion during
            // buffering/seeking or floating-panel handoff. Hold an explicit
            // ProcessInfo activity so display idle sleep is always blocked.
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleDisplaySleepDisabled],
                reason: "Doki 视频播放中"
            )
        }
    }

    func release() {
        apply(.none)
    }

    deinit {
        release()
    }
}
#endif
