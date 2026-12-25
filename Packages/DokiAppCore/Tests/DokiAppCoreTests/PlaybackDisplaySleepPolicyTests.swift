@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import DokiAppCore
import DokiPlayback

#if os(macOS)
private final class RecordingDisplaySleepController: PlaybackDisplaySleepControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var mode: PlaybackDisplaySleepMode = .none
    private var history: [PlaybackDisplaySleepMode] = []

    var currentMode: PlaybackDisplaySleepMode {
        lock.lock()
        defer { lock.unlock() }
        return mode
    }

    var recordedModes: [PlaybackDisplaySleepMode] {
        lock.lock()
        defer { lock.unlock() }
        return history
    }

    func apply(_ newMode: PlaybackDisplaySleepMode) {
        lock.lock()
        defer { lock.unlock() }
        mode = newMode
        history.append(newMode)
    }

    func release() {
        apply(.none)
    }
}
#endif

@MainActor
@Suite("Playback Display Sleep Policy")
struct PlaybackDisplaySleepPolicyTests {
    private static var demoMediaURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/SharedResources/DemoMedia/doki-demo-24min.mp4")
    }

    @Test("Active playback phases request display wake; idle, paused, ended, failed, and cancelled release")
    func modeTransitionsAcrossPlaybackPhases() {
        for phase in [PlaybackPhase.preparing, .playing, .seeking, .buffering] {
            #expect(PlaybackDisplaySleepPolicy.mode(phase: phase) == .preventDisplayAndSystemSleep)
            #expect(
                PlaybackDisplaySleepPolicy.mode(phase: phase, isExternalPlaybackActive: true)
                    == .preventSystemSleepOnly
            )
        }
        for phase in [PlaybackPhase.idle, .ended, .failed, .cancelled] {
            #expect(PlaybackDisplaySleepPolicy.mode(phase: phase) == .none)
            #expect(PlaybackDisplaySleepPolicy.mode(phase: phase, isExternalPlaybackActive: true) == .none)
        }
        #expect(PlaybackDisplaySleepPolicy.mode(phase: .paused, playWhenReady: false) == .none)
        #expect(PlaybackDisplaySleepPolicy.mode(phase: .paused, playWhenReady: true) == .preventDisplayAndSystemSleep)
        #expect(
            PlaybackDisplaySleepPolicy.mode(phase: .paused, playWhenReady: true, isExternalPlaybackActive: true)
                == .preventSystemSleepOnly
        )
    }

    @Test("Mobile idle timer disables only for foreground local playback and excludes PiP/background/AirPlay")
    func mobileIdleTimerPolicy() {
        #expect(PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .playing))
        #expect(PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .preparing))
        #expect(PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .buffering))
        #expect(PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .seeking))
        #expect(PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .paused, playWhenReady: true))
        #expect(!PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .paused))
        #expect(!PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .idle))
        #expect(!PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .ended))
        #expect(!PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .failed))
        #expect(!PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .cancelled))
        #expect(!PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .playing, isPictureInPicture: true))
        #expect(!PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .playing, isSceneActive: false))
        #expect(!PlaybackDisplaySleepPolicy.shouldDisableIdleTimer(phase: .playing, isExternalPlaybackActive: true))
    }

    @Test("AVPlayer enables display-sleep prevention across platforms")
    func avPlayerPreventsDisplaySleepByDefault() {
        let vm = PlayerViewModel()
        #expect(vm.player.preventsDisplaySleepDuringVideoPlayback)
    }

    #if os(macOS)
    @Test("macOS PlayerViewModel holds display wake through playback and releases on pause/stop")
    func macPlayerViewModelDisplaySleepLifecycle() async throws {
        let url = Self.demoMediaURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        let recorder = RecordingDisplaySleepController()
        let vm = PlayerViewModel(displaySleepController: recorder)
        defer { vm.stop(reason: .close) }

        #expect(vm.appliedDisplaySleepMode == .none)

        vm.load(
            url: url,
            startAt: 0,
            durationHint: 60,
            onCheckpoint: { _, _, _ in }
        )
        #expect(vm.phase == .preparing)
        #expect(vm.appliedDisplaySleepMode == .preventDisplayAndSystemSleep)

        let deadline = ContinuousClock.now + .seconds(5)
        while vm.phase != .playing, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        #expect(vm.phase == .playing)
        #expect(vm.appliedDisplaySleepMode == .preventDisplayAndSystemSleep)

        vm.pause()
        #expect(vm.phase == .paused)
        #expect(vm.appliedDisplaySleepMode == .none)

        vm.play()
        #expect(vm.appliedDisplaySleepMode == .preventDisplayAndSystemSleep)
        #expect(recorder.recordedModes.contains(.preventDisplayAndSystemSleep))

        vm.stop(reason: .close)
        #expect(vm.phase == .cancelled)
        #expect(vm.appliedDisplaySleepMode == .none)
    }

    @Test("macOS ProcessInfo controller creates and releases a live PreventUserIdleDisplaySleep assertion")
    func macProcessControllerAssertionLifecycle() throws {
        let pidMarker = "pid \(ProcessInfo.processInfo.processIdentifier)("
        let controller = MacProcessDisplaySleepController()
        controller.apply(.preventDisplayAndSystemSleep)
        #expect(controller.currentMode == .preventDisplayAndSystemSleep)

        let activeLines = try Self.pmsetAssertionLines(for: pidMarker)
        #expect(activeLines.contains { $0.contains("PreventUserIdleDisplaySleep") })
        #expect(activeLines.contains { $0.contains("PreventUserIdleSystemSleep") })

        controller.apply(.preventSystemSleepOnly)
        #expect(controller.currentMode == .preventSystemSleepOnly)
        let airPlayLines = try Self.pmsetAssertionLines(for: pidMarker)
        #expect(!airPlayLines.contains { $0.contains("PreventUserIdleDisplaySleep") })
        #expect(airPlayLines.contains { $0.contains("PreventUserIdleSystemSleep") })

        controller.release()
        #expect(controller.currentMode == .none)
        let releasedLines = try Self.pmsetAssertionLines(for: pidMarker)
        #expect(releasedLines.isEmpty)
    }

    private static func pmsetAssertionLines(for pidMarker: String) throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "assertions"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return output.split(separator: "\n").map(String.init).filter { $0.contains(pidMarker) }
    }
    #endif
}
