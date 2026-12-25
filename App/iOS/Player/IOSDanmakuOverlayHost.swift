#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit
import DokiDanmaku
import DokiAppCore

/// Hosts the shared UIKit `DanmakuOverlayView` with iPhone base font (14pt inline / 18pt landscape).
struct IOSDanmakuOverlayHost: UIViewRepresentable {
    let timeline: DanmakuTimeline
    let preferences: DanmakuPreferences
    let reduceMotion: Bool
    let isActive: Bool
    let isSeeking: Bool
    let playbackRate: Double
    let landscape: Bool
    let player: AVPlayer

    func makeUIView(context: Context) -> DanmakuOverlayView {
        let view = DanmakuOverlayView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: DanmakuOverlayView, context: Context) {
        uiView.connect(to: player, isSeeking: isSeeking)
        uiView.configure(
            timeline: timeline,
            preferences: preferences,
            baseFontSize: landscape ? 18 : 14,
            reduceMotion: reduceMotion,
            isActive: isActive && preferences.enabled,
            playbackRate: playbackRate,
            mediaTime: { [weak player] in player?.currentTime().seconds ?? .nan }
        )
    }

    static func dismantleUIView(_ uiView: DanmakuOverlayView, coordinator: Void) {
        uiView.disconnectPlayer()
    }
}

/// Maps the Core Animation scroll layer's local time to the AVPlayer item.
/// Duplicate player samples can be normal, so the compositor advances between
/// samples while the item's effective rate is positive.
struct IOSDanmakuMotionClock {
    private var anchor: (media: Double, host: Double)?
    private(set) var rate: Double = 0

    func mediaTime(at hostTime: Double) -> Double? {
        anchor.map { $0.media + (hostTime - $0.host) * rate }
    }

    mutating func synchronize(mediaTime: Double, hostTime: Double, rate: Double, force: Bool = false) -> Bool {
        let rate = rate.isFinite ? max(0, rate) : 0
        if let projected = self.mediaTime(at: hostTime), !force,
           abs(self.rate - rate) < 1e-3,
           abs(mediaTime - projected) <= 0.075 * max(1, rate) {
            return false
        }
        anchor = (mediaTime, hostTime)
        self.rate = rate
        return true
    }
}
#endif
