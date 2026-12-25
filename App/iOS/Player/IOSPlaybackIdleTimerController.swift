#if os(iOS)
import Foundation
import DokiAppCore
import DokiPlayback
import UIKit

/// Mirrors active local video playback onto `UIApplication.shared.isIdleTimerDisabled`
/// so iPhone Auto-Lock cannot interrupt playback/buffering while still allowing
/// normal lock behavior when paused, backgrounded, in Picture in Picture, or AirPlaying.
@MainActor
@Observable
final class IOSPlaybackIdleTimerController {
    @ObservationIgnored private var isHoldingIdleTimer = false

    func sync(
        phase: PlaybackPhase,
        playWhenReady: Bool,
        isExternalPlaybackActive: Bool,
        isPictureInPicture: Bool,
        isSceneActive: Bool,
        isPlayerClosing: Bool
    ) {
        let shouldDisable = !isPlayerClosing && PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(
            phase: phase,
            playWhenReady: playWhenReady,
            isExternalPlaybackActive: isExternalPlaybackActive,
            isPictureInPicture: isPictureInPicture,
            isSceneActive: isSceneActive
        )
        setHoldingIdleTimer(shouldDisable)
    }

    func release() {
        setHoldingIdleTimer(false)
    }

    private func setHoldingIdleTimer(_ shouldDisable: Bool) {
        guard isHoldingIdleTimer != shouldDisable else { return }
        isHoldingIdleTimer = shouldDisable
        if UIApplication.shared.isIdleTimerDisabled != shouldDisable {
            UIApplication.shared.isIdleTimerDisabled = shouldDisable
        }
    }
}
#endif
