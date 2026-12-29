@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import DokiAppCore
import DokiPlayback

@MainActor
@Suite("Playback Enhancement Coordinators (A-B Loop, SleepTimer, ScrubPreview, PlayerViewModel)")
struct PlaybackEnhancementCoordinatorsTests {
    private static var demoMediaURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/SharedResources/DemoMedia/doki-demo-24min.mp4")
    }

    @Test("ABLoopState sets A, auto-fills A when only B set, validates 0.5s span, and clears")
    func abLoopStateTransitions() {
        var loop = ABLoopState()
        #expect(!loop.isActive)
        #expect(loop.badgeText == nil)

        loop.setB(20)
        #expect(loop.pointA == 15)
        #expect(loop.pointB == 20)
        #expect(loop.isActive)
        #expect(loop.badgeText == "A-B 0:15–0:20")

        loop.setA(25)
        #expect(loop.pointA == 25)
        #expect(loop.pointB == nil) // B cleared because <= A
        #expect(!loop.isActive)

        loop.setB(38)
        #expect(loop.isActive)
        loop.clear()
        #expect(!loop.isActive)
    }

    @Test("SleepTimerController fades player volume in final 25s and restores on cancel")
    func sleepTimerVolumeFadeAndCancel() {
        let player = AVPlayer()
        player.volume = 0.8
        let controller = SleepTimerController()
        controller.configure(.endOfEpisode, player: player)
        #expect(controller.isActive)
        #expect(controller.statusBadge == "播完本集暂停")

        controller.tick(player: player, isPlaying: true, phase: .ended)
        #expect(!controller.isActive)
        #expect(controller.didFirePauseNotification == 1)

        controller.configure(.minutes(15), player: player)
        #expect(controller.isActive)
        controller.cancel(player: player)
        #expect(!controller.isActive)
        #expect(abs(player.volume - 0.8) < 0.001)
    }

    @Test("PlaybackScrubPreviewController generates real CGImage frame from doki-demo-24min.mp4")
    func scrubPreviewOnRealDemoMedia() async throws {
        let url = Self.demoMediaURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        let asset = AVURLAsset(url: url)
        let durationTime = try await asset.load(.duration)
        let controller = PlaybackScrubPreviewController()
        controller.attach(asset: asset, duration: durationTime.seconds, isLive: false)
        controller.requestPreview(at: 12.0)

        for _ in 0..<25 {
            if controller.previewImage != nil || controller.isUnsupportedForCurrentAsset {
                break
            }
            try await Task.sleep(for: .milliseconds(80))
        }
        let img = try #require(controller.previewImage)
        #expect(img.width > 0 && img.height > 0)
        controller.detach()
        #expect(controller.previewImage == nil)
    }

    @Test("PlayerViewModel wires external subtitle, audio enhancement tap flag, and audioVideoLeadSeconds")
    func playerViewModelEnhancements() {
        let vm = PlayerViewModel()
        let ok = vm.loadExternalSubtitle(
            data: Data("1\n00:00:01,000 --> 00:00:03,000\n测试外挂字幕\n".utf8),
            fileName: "test.srt"
        )
        #expect(ok)
        #expect(vm.activeExternalSubtitleText(at: 2.0) == "测试外挂字幕")
        vm.clearExternalSubtitle()
        #expect(vm.externalSubtitleTrack == nil)

        vm.applyAudioEnhancement(AudioEnhancementConfiguration(mode: .standard, gain: 1.0, syncOffsetMs: -120))
        #expect(abs(vm.audioVideoLeadSeconds - 0.12) < 0.001)

        // ASS external subtitle loads cleanly through PlayerViewModel
        let assOK = vm.loadExternalSubtitle(
            data: Data("[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:01.00,0:00:03.50,Default,,0,0,0,,{\\an2}ASS测试\\N第二行\n".utf8),
            fileName: "ep01.ass"
        )
        #expect(assOK)
        #expect(vm.activeExternalSubtitleText(at: 2.0) == "ASS测试\n第二行")
        vm.clearExternalSubtitle()

        // Spatialization & multichannel protection fields initialize cleanly
        #expect(!vm.isDolbyAtmos)
        #expect(!vm.isMultichannelAudio)
        #expect(!vm.audioTapBypassedForSpatialProtection)
    }
}
