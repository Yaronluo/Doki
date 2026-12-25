#if os(tvOS)
import Foundation
import DokiAppCore
import DokiPlayback
import UIKit

/// Mirrors active local video playback onto `UIApplication.shared.isIdleTimerDisabled`
/// so the Apple TV screen saver cannot take over during preparation, buffering,
/// seeking, or playback while still returning to normal idle-screen behavior when
/// paused, ended, failed, or closed.
@MainActor
@Observable
final class TVPlaybackIdleTimerController {
    @ObservationIgnored private var isHoldingIdleTimer = false

    func sync(
        phase: PlaybackPhase,
        playWhenReady: Bool,
        isExternalPlaybackActive: Bool,
        isSceneActive: Bool
    ) {
        let shouldDisable = PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(
            phase: phase,
            playWhenReady: playWhenReady,
            isExternalPlaybackActive: isExternalPlaybackActive,
            isPictureInPicture: false,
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
