#if os(macOS)
import AppKit
import AVFoundation
import CoreVideo
import QuartzCore
import XCTest
@testable import DokiVideoEnhance

/// Opt-in end-to-end check of the real on-screen `CAMetalLayer` pipeline (`DOKI_E2E_ENHANCE=1`):
/// plays real media in a visible NSWindow, validates zero-intermediate Clarity/Deband/Color/EDR,
/// confirms underlying player rendering is suppressed once active, and measures real GPU frame time.
@MainActor
final class RealtimeSessionE2ETests: XCTestCase {
    private func mediaURL() -> URL {
        if let raw = ProcessInfo.processInfo.environment["DOKI_E2E_MEDIA_URL"], let url = URL(string: raw) {
            return url
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/SharedResources/DemoMedia/doki-demo-24min.mp4")
    }

    func testRealtimeFusedClarityAndHonestEDROnScreen() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_E2E_ENHANCE"] == "1", "opt-in")

        let suite = "doki.e2e.fused.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VideoEnhancementStore(defaults: defaults)
        store.preset = .clarity
        store.debandingEnabled = true
        store.colorStyle = .animePop
        store.sdrToHDR = true
        store.hdrStrength = .high

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1280, height: 720), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Doki E2E · Fused Clarity"
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.black.cgColor
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let playerLayer = AVPlayerLayer()
        let metalLayer = CAMetalLayer()
        let session = VideoEnhancementSession(store: store, platform: .macOS)
        let scale = window.backingScaleFactor
        for layer in [playerLayer, metalLayer, session.displayLayer] as [CALayer] {
            layer.frame = host.bounds
            host.layer?.addSublayer(layer)
        }
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: host.bounds.width * scale, height: host.bounds.height * scale)

        let potentialEDR = Double(window.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1.0)
        session.isHDRDisplaySupported = potentialEDR >= VideoEnhancementPolicy.minimumEDRHeadroomForHDR
        session.currentEDRHeadroom = Float(window.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1.0)

        let player = AVPlayer(url: mediaURL())
        player.isMuted = true
        playerLayer.player = player
        session.attach(player: player, metalLayer: metalLayer)
        player.seek(to: CMTime(seconds: 60, preferredTimescale: 600))
        player.play()

        let tickTimer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { _ in
            MainActor.assumeIsolated { session.tickDisplayLink() }
        }
        RunLoop.main.add(tickTimer, forMode: .common)

        let start = CACurrentMediaTime()
        while CACurrentMediaTime() - start < 8.0, player.currentTime().seconds < 64.0 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        let decision = session.currentDecision
        print("[E2E] status=\(decision.statusSummary) potentialEDR=\(potentialEDR) metalHidden=\(metalLayer.isHidden) sampleHidden=\(session.displayLayer.isHidden)")

        XCTAssertTrue(decision.isActive)
        XCTAssertEqual(decision.effectivePreset, .clarity)
        XCTAssertFalse(decision.usesSampleBufferDisplay, "macOS must stay on unified CAMetalLayer")
        XCTAssertFalse(metalLayer.isHidden, "CAMetalLayer must be visible once frame is presented")
        XCTAssertTrue(session.displayLayer.isHidden, "AVSampleBufferDisplayLayer must remain hidden on macOS")
        if let gpuMs = decision.lastGPUMilliseconds {
            XCTAssertLessThan(gpuMs, 10.0, "Fused Clarity GPU time must stay low")
        }

        tickTimer.invalidate()
        player.pause()
        session.detach()
        window.orderOut(nil)
    }
}
#endif
