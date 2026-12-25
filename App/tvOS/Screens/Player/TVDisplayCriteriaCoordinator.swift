#if os(tvOS)
import AVFoundation
import AVKit
import CoreMedia
import Foundation
import UIKit
import DokiVideoEnhance

/// Coordinates tvOS display refresh rate & HDR criteria when SDR→HLG or 50/59.94/60 Hz
/// frame interpolation is active, avoiding mismatched 24 Hz HDMI locks during 60 fps interpolation
/// and re-syncing audio/video cleanly after an HDMI mode switch finishes.
@MainActor
final class TVDisplayCriteriaCoordinator {
    private weak var playerViewController: AVPlayerViewController?
    private weak var player: AVPlayer?
    private var lastAppliedCriteriaKey: String = ""
    nonisolated(unsafe) private var modeSwitchEndObserver: (any NSObjectProtocol)?

    init() {
        modeSwitchEndObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.AVDisplayManagerModeSwitchEnd,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.resyncPlaybackAfterDisplaySwitch()
            }
        }
    }

    deinit {
        if let modeSwitchEndObserver {
            NotificationCenter.default.removeObserver(modeSwitchEndObserver)
        }
    }

    func update(
        controller: AVPlayerViewController,
        player: AVPlayer,
        matchContentFrameRate: Bool,
        matchDynamicRangeHDROnly: Bool,
        isSourceHDR: Bool,
        enhancementRequest: (rate: Double, format: CMFormatDescription)?
    ) {
        self.playerViewController = controller
        self.player = player

        // If smart frame interpolation or SDR->HLG is active, drive explicit display criteria with the
        // exact live `CMFormatDescription` from `VideoEnhancementSession` so tvOS switches to 50/59.94/60 Hz + HLG.
        if let req = enhancementRequest, matchContentFrameRate {
            controller.appliesPreferredDisplayCriteriaAutomatically = false
            let key = String(format: "%.3f|%@", req.rate, String(describing: req.format))
            if key != lastAppliedCriteriaKey {
                lastAppliedCriteriaKey = key
                controller.viewIfLoaded?.window?.avDisplayManager.preferredDisplayCriteria = AVDisplayCriteria(
                    refreshRate: Float(req.rate),
                    formatDescription: req.format
                )
            }
            return
        }

        lastAppliedCriteriaKey = ""
        controller.viewIfLoaded?.window?.avDisplayManager.preferredDisplayCriteria = nil
        if matchDynamicRangeHDROnly {
            // Match dynamic range only for HDR assets; SDR playback keeps the
            // current display mode. `isSourceHDR` is detected by the session
            // from the item's format descriptions / HDR video characteristic.
            let hasHDRTrack = AVPlayer.eligibleForHDRPlayback
                && player.currentItem?.asset != nil
                && isSourceHDR
            controller.appliesPreferredDisplayCriteriaAutomatically = matchContentFrameRate && hasHDRTrack
        } else {
            controller.appliesPreferredDisplayCriteriaAutomatically = matchContentFrameRate
        }
    }

    func teardown(controller: AVPlayerViewController?) {
        lastAppliedCriteriaKey = ""
        controller?.viewIfLoaded?.window?.avDisplayManager.preferredDisplayCriteria = nil
    }

    private func resyncPlaybackAfterDisplaySwitch() {
        guard let player, player.timeControlStatus == .playing else { return }
        let current = player.currentTime()
        guard current.isValid, current.isNumeric else { return }
        player.seek(to: current, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
#endif
