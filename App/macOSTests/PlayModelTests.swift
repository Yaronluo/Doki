import XCTest
import AppKit
import AVFoundation
import QuartzCore
import SwiftUI
@testable import DokiMac
import DokiCore
import DokiUI
import DokiAppCore
import DokiDanmaku
import DokiPlayback
import DokiVideoEnhance

final class PlayModelTests: XCTestCase {
    @MainActor
    func testPresentPlayerAndLocalRouteIdentity() {
        let suite = "com.doki.mac.play.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        guard let subject = model.library.subjects.first(where: { !$0.isRealCatalog }),
              let episode = model.library.episodes(for: subject).first else {
            XCTFail("demo library should ship subjects")
            return
        }
        model.presentPlayer(for: subject, episode: episode)
        XCTAssertNotNil(model.playerRoute)
        XCTAssertEqual(DokiClientIdentity.defaultTokenName, "Doki Mac")

        let local = PlaybackRoute(
            episodeID: "local-1",
            subjectID: "local-file",
            subjectTitle: "Sample",
            episodeNumber: 1,
            episodeTitle: "clip.mp4",
            sourceID: "local-file",
            sourceDisplayName: "本地文件",
            startAtSeconds: 0,
            durationSeconds: 30,
            mediaURL: URL(fileURLWithPath: "/tmp/clip.mp4")
        )
        model.playerRoute = local
        XCTAssertTrue(model.playerRoute?.isRealSourcePreview == true)
        XCTAssertEqual(model.playerRoute?.sourceDisplayName, "本地文件")
    }

    @MainActor
    func testWebKitSnifferMediaHeuristic() {
        XCTAssertTrue(WebKitSourceSniffer.looksLikeMedia(
            url: URL(string: "https://x.test/play.m3u8?token=1")!,
            mime: "application/vnd.apple.mpegurl"
        ))
    }

    func testWebKitResolverGateHonorsCancellationWhileQueued() async {
        let adapter = WebKitMediaResolverAdapter()
        let first = Task {
            await adapter.resolve(pageURL: URL(string: "about:blank")!, timeoutSeconds: 8)
        }
        try? await Task.sleep(for: .milliseconds(80))
        let started = Date()
        let second = Task {
            await adapter.resolve(pageURL: URL(string: "about:blank")!, timeoutSeconds: 8)
        }
        try? await Task.sleep(for: .milliseconds(50))
        second.cancel()
        let secondResult = await second.value
        let elapsed = Date().timeIntervalSince(started)
        first.cancel()
        _ = await first.value
        XCTAssertNil(secondResult)
        XCTAssertLessThan(elapsed, 2.0, "Cancelled queued WebKit resolver must exit immediately instead of blocking behind the active sniff")
    }

    @MainActor
    func testLocalVideoFilenameParserAndFloatingCornerSnap() {
        let a = MacLocalVideoImporter.parseFilename("[Lilith-Raws] 葬送的芙莉莲 - 03 [Baha 1080p AVC].mkv")
        XCTAssertEqual(a.title, "葬送的芙莉莲")
        XCTAssertEqual(a.episode, 3)

        let b = MacLocalVideoImporter.parseFilename("Frieren.S01E12.1080p.WebRip.mp4")
        XCTAssertEqual(b.title, "Frieren")
        XCTAssertEqual(b.episode, 12)

        let c = MacLocalVideoImporter.parseFilename("测验番剧 第08话.flv")
        XCTAssertEqual(c.title, "测验番剧")
        XCTAssertEqual(c.episode, 8)

        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let nearTopRight = NSRect(x: 1440 - 480 - 15, y: 900 - 270 - 10, width: 480, height: 270)
        let snapped = MacFloatingPlayerController.snappedOrigin(frame: nearTopRight, visibleFrame: visible)
        XCTAssertEqual(snapped, NSPoint(x: 1440 - 480 - 12, y: 900 - 270 - 12))
    }

    @MainActor
    func testMacPlayerCinemaLogicRulesAndFormatting() {
        XCTAssertEqual(MacPlayerCinemaLogic.trafficLightLeadingInset(isFullScreen: false), 88)
        XCTAssertEqual(MacPlayerCinemaLogic.trafficLightLeadingInset(isFullScreen: true), 20)
        XCTAssertEqual(MacPlayerCinemaLogic.danmakuTopSafeInset(isFullScreen: false), 28)
        XCTAssertEqual(MacPlayerCinemaLogic.danmakuTopSafeInset(isFullScreen: true), 0)
        XCTAssertEqual(MacPlayerCinemaLogic.drawerWidth(for: 1120), 368)
        XCTAssertEqual(MacPlayerCinemaLogic.drawerWidth(for: 760), 320)

        XCTAssertEqual(MacPlayerCinemaLogic.formatTime(0), "0:00")
        XCTAssertEqual(MacPlayerCinemaLogic.formatTime(75), "1:15")
        XCTAssertEqual(MacPlayerCinemaLogic.formatTime(3665), "1:01:05")
        XCTAssertEqual(MacPlayerCinemaLogic.formatTime(.nan), "0:00")

        // Skip intro pill shows only during intro window with presented video and valid duration
        XCTAssertTrue(MacPlayerCinemaLogic.shouldShowSkipIntro(
            currentTime: 20, duration: 1440, skipSeconds: 85, dismissed: false, hasPresentedVideo: true
        ))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldShowSkipIntro(
            currentTime: 20, duration: 1440, skipSeconds: 85, dismissed: true, hasPresentedVideo: true
        ))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldShowSkipIntro(
            currentTime: 400, duration: 1440, skipSeconds: 85, dismissed: false, hasPresentedVideo: true
        ))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldShowSkipIntro(
            currentTime: 20, duration: 1440, skipSeconds: nil, dismissed: false, hasPresentedVideo: true
        ))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldShowSkipIntro(
            currentTime: 10, duration: 60, skipSeconds: 85, dismissed: false, hasPresentedVideo: true
        ))

        // Up next card shows in last 18 seconds or on ended
        XCTAssertTrue(MacPlayerCinemaLogic.shouldShowUpNext(
            currentTime: 1425, duration: 1440, phase: .playing, hasNextEpisode: true, dismissed: false
        ))
        XCTAssertTrue(MacPlayerCinemaLogic.shouldShowUpNext(
            currentTime: 1440, duration: 1440, phase: .ended, hasNextEpisode: true, dismissed: false
        ))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldShowUpNext(
            currentTime: 100, duration: 1440, phase: .playing, hasNextEpisode: true, dismissed: false
        ))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldShowUpNext(
            currentTime: 1430, duration: 1440, phase: .playing, hasNextEpisode: false, dismissed: false
        ))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldShowUpNext(
            currentTime: 1430, duration: 1440, phase: .playing, hasNextEpisode: true, dismissed: true
        ))

        // Pause icon / pause action stays active while buffering with playWhenReady = true
        XCTAssertTrue(MacPlayerCinemaLogic.shouldShowPauseControl(phase: .playing, playWhenReady: true))
        XCTAssertTrue(MacPlayerCinemaLogic.shouldShowPauseControl(phase: .buffering, playWhenReady: true))
        XCTAssertTrue(MacPlayerCinemaLogic.shouldShowPauseControl(phase: .seeking, playWhenReady: true))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldShowPauseControl(phase: .buffering, playWhenReady: false))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldShowPauseControl(phase: .paused, playWhenReady: false))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldShowPauseControl(phase: .ended, playWhenReady: true))

        // Mid-playback buffering must not force the full top/bottom HUD + traffic lights open
        XCTAssertFalse(MacPlayerCinemaLogic.shouldForceChromeVisible(phase: .playing))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldForceChromeVisible(phase: .seeking))
        XCTAssertFalse(MacPlayerCinemaLogic.shouldForceChromeVisible(phase: .buffering))
        XCTAssertTrue(MacPlayerCinemaLogic.shouldForceChromeVisible(phase: .paused))
        XCTAssertTrue(MacPlayerCinemaLogic.shouldForceChromeVisible(phase: .ended))
        XCTAssertTrue(MacPlayerCinemaLogic.shouldForceChromeVisible(phase: .failed))

        // Movie subtitle deduplication ("你的名字。" + "正片 · 你的名字" -> "正片")
        XCTAssertEqual(
            MacPlayerCinemaLogic.playerSubtitleLine(subjectTitle: "你的名字。", episodeLine: "正片 · 你的名字", isMovie: true),
            "正片"
        )
        XCTAssertEqual(
            MacPlayerCinemaLogic.playerSubtitleLine(subjectTitle: "你的名字。", episodeLine: "正片 · 导演剪辑版", isMovie: true),
            "正片 · 导演剪辑版"
        )
        XCTAssertEqual(
            MacPlayerCinemaLogic.playerSubtitleLine(subjectTitle: "葬送的芙莉莲", episodeLine: "第 1 话 · 冒险的终点", isMovie: false),
            "第 1 话 · 冒险的终点"
        )

        // Seek bar preview bubble & thumb clamping
        XCTAssertEqual(
            MacPlayerCinemaLogic.seekBarPreviewCenterX(targetX: 10, trackWidth: 800, hasThumbnail: false),
            36
        )
        XCTAssertEqual(
            MacPlayerCinemaLogic.seekBarPreviewCenterX(targetX: 10, trackWidth: 800, hasThumbnail: true),
            76
        )
        XCTAssertEqual(
            MacPlayerCinemaLogic.seekBarPreviewCenterX(targetX: 790, trackWidth: 800, hasThumbnail: false),
            764
        )
        XCTAssertEqual(
            MacPlayerCinemaLogic.seekBarThumbOffsetX(playedRatio: 0, trackWidth: 800, thumbDiameter: 16),
            0
        )
        XCTAssertEqual(
            MacPlayerCinemaLogic.seekBarThumbOffsetX(playedRatio: 1, trackWidth: 800, thumbDiameter: 16),
            784
        )
    }

    @MainActor
    func testMacPlayerFloatingIslandHUDRenderSnapshots() async throws {
        let suite = "com.doki.mac.hud.polish.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        model.danmakuPreferences.enabled = true

        let store = VideoEnhancementStore.shared
        let prevPreset = store.preset
        let prevHDR = store.sdrToHDR
        let prevSplit = store.compareSplitEnabled
        defer {
            store.preset = prevPreset
            store.sdrToHDR = prevHDR
            store.compareSplitEnabled = prevSplit
        }
        store.preset = .clarity
        store.sdrToHDR = true
        store.compareSplitEnabled = false

        let subject = try XCTUnwrap(model.library.subjects.first(where: { !$0.isRealCatalog }))
        let episode = try XCTUnwrap(model.library.episodes(for: subject).first)
        model.ensureFixtureDanmakuMapping(for: episode)
        let route = PlaybackRoute(
            subject: subject,
            episode: episode,
            sourceID: "demo-orange",
            startAtSeconds: 420
        )

        func capture(name: String, size: NSSize, reduceTransparency: Bool = false) async throws {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.backgroundColor = .black
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)

            // Composite a bright anime scene + centered Chinese subtitle behind the player HUD
            // so visual inspection verifies zero subtitle occlusion and crisp legibility.
            let content = ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.36, green: 0.56, blue: 0.78),
                        Color(red: 0.24, green: 0.30, blue: 0.42),
                        Color(red: 0.16, green: 0.20, blue: 0.28),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                MacPlayerScreen(model: model, route: route, debugForceControlsVisible: true)
                    .environment(\.dokiVisualEffectsLevel, reduceTransparency ? .minimal : .standard)
                    .environment(\.colorScheme, .dark)
            }
            .overlay(alignment: .bottom) {
                Text("我希望能建设出温暖人心的环境……")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 3, y: 1)
                    .padding(.bottom, 22)
                    .allowsHitTesting(false)
            }
            .frame(width: size.width, height: size.height)

            let host = NSHostingView(rootView: content)
            host.frame = NSRect(origin: .zero, size: size)
            window.contentView = host
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(350))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let targetView = window.contentView?.superview ?? host
            let bitmap = try XCTUnwrap(targetView.bitmapImageRepForCachingDisplay(in: targetView.bounds))
            targetView.cacheDisplay(in: targetView.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            if let outDir = ProcessInfo.processInfo.environment["DOKI_VISUAL_OUT"], !outDir.isEmpty {
                let dirURL = URL(fileURLWithPath: outDir, isDirectory: true)
                try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try? data.write(to: dirURL.appendingPathComponent("\(name).png"), options: .atomic)
            }
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        try await capture(name: "mac-player-hud-standard", size: NSSize(width: 1160, height: 654))
        try await capture(name: "mac-player-hud-compact", size: NSSize(width: 760, height: 460))
        try await capture(name: "mac-player-hud-reduce-transparency", size: NSSize(width: 1160, height: 654), reduceTransparency: true)
    }

    @MainActor
    func testMacPlayerNextEpisodeDoesNotInheritPreviousClock() {
        let previous = UUID()
        let next = UUID()

        // Next-episode switch: model.playerRoute is already the new route, but
        // the installed media is still the previous episode's.
        XCTAssertEqual(MacPlayerCinemaLogic.playbackStartPosition(
            routeID: next,
            loadedRouteID: previous,
            routeStartAt: 0,
            phase: .playing,
            livePosition: 617
        ), 0)
        XCTAssertEqual(MacPlayerCinemaLogic.playbackStartPosition(
            routeID: next,
            loadedRouteID: previous,
            routeStartAt: 240,
            phase: .cancelled,
            livePosition: 617
        ), 240)

        // Retrying/reloading the installed route still resumes the live clock.
        XCTAssertEqual(MacPlayerCinemaLogic.playbackStartPosition(
            routeID: next,
            loadedRouteID: next,
            routeStartAt: 0,
            phase: .playing,
            livePosition: 617
        ), 617)
        XCTAssertEqual(MacPlayerCinemaLogic.playbackStartPosition(
            routeID: next,
            loadedRouteID: next,
            routeStartAt: 120,
            phase: .idle,
            livePosition: 617
        ), 120)

        // Invalid resume values never leak into the player.
        XCTAssertEqual(MacPlayerCinemaLogic.playbackStartPosition(
            routeID: next,
            loadedRouteID: previous,
            routeStartAt: .nan,
            phase: .playing,
            livePosition: 617
        ), 0)
    }

    @MainActor
    func testMacPlayerCinemaScreensAndDanmakuMenuRenderCleanly() {
        let suite = "com.doki.mac.cinema.ui.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        guard let subject = model.library.subjects.first(where: { !$0.isRealCatalog }),
              let episode = model.library.episodes(for: subject).first else {
            XCTFail("demo library required")
            return
        }
        model.ensureFixtureDanmakuMapping(for: episode)

        // Verify offscreen rendering of Wait Overlay, Cinema HUD, Episodes Drawer, and Compact window
        let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: nil, autoStart: true)
        let route = PlaybackRoute(
            subject: subject,
            episode: episode,
            sourceID: "demo-orange",
            startAtSeconds: 12
        )

        let views: [(AnyView, NSSize)] = [
            (
                AnyView(MacPlaybackWaitOverlay(
                    model: model,
                    selection: selection,
                    subject: subject,
                    subjectTitle: subject.title,
                    episodeID: episode.id,
                    episodeLine: "第 1 话 · 测试",
                    isFirstFrameLoading: false,
                    statusText: "正在查找本集可用线路",
                    isFullScreen: false,
                    isDrawerOpen: false,
                    onCancel: {},
                    onRetryAuto: {},
                    onOpenManualSources: {},
                    onSwitchToAuto: {},
                    onEditKeyword: {}
                )),
                NSSize(width: 1120, height: 630)
            ),
            (
                AnyView(MacPlayerScreen(
                    model: model,
                    route: route,
                    debugInitialDrawer: .episodes,
                    debugForceControlsVisible: true
                )),
                NSSize(width: 1120, height: 630)
            ),
            (
                AnyView(MacPlayerScreen(
                    model: model,
                    route: route,
                    debugForceControlsVisible: true
                )),
                NSSize(width: 760, height: 460)
            ),
        ]

        for (view, size) in views {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.bounds.width, 0)
            XCTAssertGreaterThan(host.bounds.height, 0)
        }
    }

    @MainActor
    func testVideoEnhancementPlayerCompareAndSettingsRender() async throws {
        let suite = "com.doki.mac.enhance.ui.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true

        let store = VideoEnhancementStore.shared
        let prevPreset = store.preset
        let prevHDR = store.sdrToHDR
        let prevSplit = store.compareSplitEnabled
        let prevPos = store.splitPosition
        let prevHold = store.isHoldingOriginal
        defer {
            store.preset = prevPreset
            store.sdrToHDR = prevHDR
            store.compareSplitEnabled = prevSplit
            store.splitPosition = prevPos
            store.isHoldingOriginal = prevHold
        }

        store.preset = .clarity
        store.sdrToHDR = true
        store.compareSplitEnabled = true
        store.splitPosition = 0.52
        store.isHoldingOriginal = false

        let subject = try XCTUnwrap(model.library.subjects.first(where: { !$0.isRealCatalog }))
        let episode = try XCTUnwrap(model.library.episodes(for: subject).first)
        model.ensureFixtureDanmakuMapping(for: episode)
        let route = PlaybackRoute(subject: subject, episode: episode, sourceID: "demo-orange", startAtSeconds: 12)

        // 1) Mac cinema player with active super-resolution badge & split-screen divider
        do {
            let size = NSSize(width: 1120, height: 630)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            let root = MacPlayerScreen(model: model, route: route, debugForceControlsVisible: true)
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .dark)
            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(350))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-player-enhance-split-dark"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        // 2) Mac Settings -> 本机画质增强（超分）in Light & Dark
        for (name, scheme, appearanceName) in [
            ("light", ColorScheme.light, NSAppearance.Name.aqua),
            ("dark", ColorScheme.dark, NSAppearance.Name.darkAqua),
        ] {
            let size = NSSize(width: 680, height: 1520)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearanceName)
            let root = SharedSourceSettingsView(model: model)
                .formStyle(.grouped)
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, scheme)
            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(350))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-settings-enhance-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacSmartSkipSeekBarAndSettingsRender() async throws {
        let suite = "com.doki.mac.skip.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        XCTAssertEqual(model.playbackPreferences.introSkipMode, .autoCountdown)
        XCTAssertEqual(model.playbackPreferences.outroSkipMode, .autoNextCountdown)

        // Render MacCinemaSeekBar with highlighted OP & ED segments + floating skip prompt preview
        let segments = [
            SkipSegment(kind: .intro, startTime: 30, endTime: 120, source: .theIntroDB),
            SkipSegment(kind: .outro, startTime: 1320, endTime: 1410, source: .theIntroDB),
        ]
        let seekPreview = ZStack(alignment: .bottomTrailing) {
            Color(red: 0.08, green: 0.09, blue: 0.12)
            VStack(spacing: 16) {
                Spacer()
                HStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "forward.fill").font(.system(size: 11.5, weight: .bold))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("跳过片头 · 3s").font(.system(size: 13, weight: .semibold).monospacedDigit())
                            Text("TheIntroDB").font(.system(size: 10.5, weight: .medium)).opacity(0.66)
                        }
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.95), in: Capsule())
                }
                MacCinemaSeekBar(
                    currentTime: 62,
                    duration: 1440,
                    bufferedTime: 420,
                    skipSegments: segments,
                    reduceMotion: true,
                    reduceTransparency: false,
                    onScrubStateChanged: { _ in },
                    onCommitSeek: { _ in }
                )
            }
            .padding(24)
        }
        .frame(width: 960, height: 220)
        .environment(\.colorScheme, .dark)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        let view = NSHostingView(rootView: seekPreview)
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(250))
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = "mac-skip-seekbar-segments-dark"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func makeTestOnlineRule(id: String, name: String) throws -> OnlineSourceRule {
        let json = """
        {
          "stableID": "\(id)",
          "factoryId": "maccms-json-api",
          "version": 1,
          "arguments": {
            "name": "\(name)",
            "searchConfig": {
              "searchUrl": "https://\(id).example.test/api.php/provide/vod/?ac=detail&wd={keyword}&pg={page}",
              "subjectFormatId": "a",
              "channelFormatId": "index-grouped"
            }
          }
        }
        """
        return try JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8))
    }

    private func makeTestPlaybackMatch(
        rule: OnlineSourceRule,
        work: OnlineSourceSubject,
        episodes: [OnlineSourceEpisode],
        confidence: SourceMatchConfidence = .definite,
        reasons: [String] = [],
        isAmbiguous: Bool = false
    ) -> OnlinePlaybackMatch {
        let verdict = SourceTitleVerdict(
            confidence: confidence,
            reasons: reasons,
            matchedName: work.name,
            pageSeasons: [],
            ownSeasons: [],
            pagePart: nil,
            ownPart: nil
        )
        let mapping = SourceEpisodeMappingResult()
        return OnlinePlaybackMatch(
            rule: rule,
            subject: work,
            titleVerdict: verdict,
            episodeMapping: mapping,
            episodes: episodes,
            searchKeyword: work.name,
            isAmbiguous: isAmbiguous
        )
    }

    @MainActor
    func testMacSourceDrawerControllerNavigationAndChannelSelection() throws {
        let suite = "com.doki.mac.source.ctrl.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = false

        let ruleA = try makeTestOnlineRule(id: "site-alpha", name: "稀饭动漫")
        let ruleB = try makeTestOnlineRule(id: "site-beta", name: "次元城")
        model.onlineRules = [ruleA, ruleB]

        let subject = try XCTUnwrap(model.library.subjects.first(where: { !$0.isRealCatalog }))
        let episodes = model.library.episodes(for: subject)
        let ep1 = try XCTUnwrap(episodes.first)

        let work1 = OnlineSourceSubject(
            id: "work-s1",
            name: subject.title,
            url: URL(string: "https://site-alpha.example.test/vod/1")!,
            sourceID: ruleA.id
        )
        let work2 = OnlineSourceSubject(
            id: "work-s2",
            name: "\(subject.title) 剧场版",
            url: URL(string: "https://site-alpha.example.test/vod/2")!,
            sourceID: ruleA.id
        )
        let ch1Ep1 = OnlineSourceEpisode(
            id: "ch1-ep1", number: 1, title: "第01集", channel: "超清主线",
            url: URL(string: "https://site-alpha.example.test/play/1-1-1")!, channelID: "c1"
        )
        let ch1Ep2 = OnlineSourceEpisode(
            id: "ch1-ep2", number: 2, title: "第02集", channel: "超清主线",
            url: URL(string: "https://site-alpha.example.test/play/1-1-2")!, channelID: "c1"
        )
        let ch2Ep1 = OnlineSourceEpisode(
            id: "ch2-ep1", number: 1, title: "第01集", channel: "备用无删减",
            url: URL(string: "https://site-alpha.example.test/play/1-2-1")!, channelID: "c2"
        )
        let ch2Ep2 = OnlineSourceEpisode(
            id: "ch2-ep2", number: 2, title: "第02集", channel: "备用无删减",
            url: URL(string: "https://site-alpha.example.test/play/1-2-2")!, channelID: "c2"
        )
        let allSiteEpisodes = [ch1Ep1, ch1Ep2, ch2Ep1, ch2Ep2]

        model.sourceAuditKey = "\(subject.id)|\(ep1.id)|\(model.sourceRulesSignature)"
        model.episodeSourceChecks[ruleA.id] = EpisodeSourceCheck(
            ruleID: ruleA.id,
            status: .ready,
            candidate: OnlinePlaybackCandidate(rule: ruleA, subject: work1, episode: ch1Ep1),
            episodes: allSiteEpisodes,
            matches: [
                makeTestPlaybackMatch(rule: ruleA, work: work1, episodes: allSiteEpisodes, confidence: .definite),
                makeTestPlaybackMatch(rule: ruleA, work: work2, episodes: [], confidence: .probable, reasons: ["副标题为剧场版"], isAmbiguous: true),
            ]
        )

        let controller = MacSourceDrawerController()
        XCTAssertFalse(controller.isInSubPage)
        XCTAssertTrue(controller.continuePosition)

        // Opening an audited site jumps straight to the matched work and selects the channel playing ch2Ep1
        controller.openRule(ruleA, model: model, subject: subject, episode: ep1, currentSourceID: ch2Ep1.id)
        XCTAssertTrue(controller.isInSubPage)
        XCTAssertEqual(controller.selectedRule?.id, ruleA.id)
        XCTAssertEqual(controller.selectedWork?.id, work1.id)
        XCTAssertEqual(controller.works.count, 2)
        XCTAssertEqual(controller.episodes.count, 4)
        XCTAssertEqual(controller.selectedChannelID, "c2")

        // Quick episodes should surface both channels' matching episode 1
        let quick = controller.quickEpisodes(
            rule: ruleA, work: work1, allEpisodes: controller.episodes,
            model: model, subject: subject, episode: ep1
        )
        XCTAssertEqual(Set(quick.map(\.id)), Set([ch1Ep1.id, ch2Ep1.id]))

        // cancelResolve preserves the loaded work & episodes list
        controller.resolvingRuleID = ruleA.id
        controller.resolvingItemID = ch2Ep1.id
        controller.cancelResolve()
        XCTAssertNil(controller.resolvingRuleID)
        XCTAssertNil(controller.resolvingItemID)
        XCTAssertEqual(controller.selectedWork?.id, work1.id)
        XCTAssertEqual(controller.episodes.count, 4)

        // First Esc / Back steps up from work detail -> works list (since works.count > 1)
        controller.goBack()
        XCTAssertTrue(controller.isInSubPage)
        XCTAssertEqual(controller.selectedRule?.id, ruleA.id)
        XCTAssertNil(controller.selectedWork)
        XCTAssertTrue(controller.episodes.isEmpty)

        // Second Esc / Back steps up from works list -> root sites list
        controller.goBack()
        XCTAssertFalse(controller.isInSubPage)
        XCTAssertNil(controller.selectedRule)
        XCTAssertTrue(controller.works.isEmpty)

        // showWorksList also works when returning from single-work detail
        controller.selectedRule = ruleA
        controller.selectedWork = work1
        controller.works = [work1]
        controller.episodes = allSiteEpisodes
        controller.showWorksList()
        XCTAssertEqual(controller.selectedRule?.id, ruleA.id)
        XCTAssertNil(controller.selectedWork)
        XCTAssertTrue(controller.episodes.isEmpty)

        controller.reset()
        XCTAssertFalse(controller.isInSubPage)
        XCTAssertNil(controller.selectedChannelID)

        // Regression: a 1-episode placeholder in episodeSourceChecks (e.g. from fast-start /
        // binding playback) must NEVER suppress fetching sibling channels (like 简中 + 繁中),
        // and when retainedMatches has a fuller multi-channel list it must win over the 1-ep stub.
        model.episodeSourceChecks[ruleA.id] = EpisodeSourceCheck(
            ruleID: ruleA.id,
            status: .played,
            candidate: OnlinePlaybackCandidate(rule: ruleA, subject: work1, episode: ch1Ep1),
            episodes: [ch1Ep1],
            matches: [
                makeTestPlaybackMatch(rule: ruleA, work: work1, episodes: allSiteEpisodes, confidence: .definite),
            ]
        )
        let bestWithFullRetained = controller.bestCachedEpisodes(for: work1, in: ruleA, model: model, episode: ep1)
        XCTAssertEqual(bestWithFullRetained.count, 4)
        XCTAssertFalse(controller.shouldFetchFullEpisodes(cached: bestWithFullRetained, for: work1, in: ruleA, forceRefresh: false))
        XCTAssertTrue(controller.shouldFetchFullEpisodes(cached: [ch1Ep1], for: work1, in: ruleA, forceRefresh: false))
        XCTAssertTrue(controller.shouldFetchFullEpisodes(cached: [ch1Ep1, ch1Ep2], for: work1, in: ruleA, forceRefresh: false))
        XCTAssertTrue(controller.shouldFetchFullEpisodes(cached: bestWithFullRetained, for: work1, in: ruleA, forceRefresh: true))
    }

    @MainActor
    func testMacSourcePickerDrawerStatesAndMultiLevelRender() async throws {
        let suite = "com.doki.mac.source.ui.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = false

        let rule1 = try makeTestOnlineRule(id: "xifan", name: "稀饭动漫")
        let rule2 = try makeTestOnlineRule(id: "cyc", name: "次元城动漫")
        let rule3 = try makeTestOnlineRule(id: "girigiri", name: "Girigiri爱动漫")
        let rule4 = try makeTestOnlineRule(id: "agedm", name: "AGE动漫")
        model.onlineRules = [rule1, rule2, rule3, rule4]

        let subject = try XCTUnwrap(model.library.subjects.first(where: { !$0.isRealCatalog }))
        let ep = try XCTUnwrap(model.library.episodes(for: subject).first)

        let workMain = OnlineSourceSubject(
            id: "work-main",
            name: subject.title,
            url: URL(string: "https://xifan.example.test/v/101")!,
            sourceID: rule1.id
        )
        let workSeason2 = OnlineSourceSubject(
            id: "work-s2",
            name: "\(subject.title) 第二季（无修版）",
            url: URL(string: "https://xifan.example.test/v/102")!,
            sourceID: rule1.id
        )
        let workMovie = OnlineSourceSubject(
            id: "work-movie",
            name: "\(subject.title) 剧场版 总集篇",
            url: URL(string: "https://xifan.example.test/v/103")!,
            sourceID: rule1.id
        )

        var siteEpisodes: [OnlineSourceEpisode] = []
        for idx in 1...12 {
            siteEpisodes.append(OnlineSourceEpisode(
                id: "line1-ep\(idx)", number: Double(idx), title: String(format: "第%02d集", idx),
                channel: "蓝光主线", url: URL(string: "https://xifan.example.test/p/1-\(idx)")!, channelID: "line1"
            ))
        }
        for idx in 1...12 {
            siteEpisodes.append(OnlineSourceEpisode(
                id: "line2-ep\(idx)", number: Double(idx), title: String(format: "第%02d话", idx),
                channel: "备用高清", url: URL(string: "https://xifan.example.test/p/2-\(idx)")!, channelID: "line2"
            ))
        }
        for idx in 1...6 {
            siteEpisodes.append(OnlineSourceEpisode(
                id: "line3-ep\(idx)", number: Double(idx), title: "OVA \(idx)",
                channel: "特典线路", url: URL(string: "https://xifan.example.test/p/3-\(idx)")!, channelID: "line3"
            ))
        }

        let work2 = OnlineSourceSubject(
            id: "work-cyc",
            name: subject.title,
            url: URL(string: "https://cyc.example.test/v/201")!,
            sourceID: rule2.id
        )
        let cycEp1 = OnlineSourceEpisode(
            id: "cyc-ep1", number: 1, title: "第01集", channel: "高速线路",
            url: URL(string: "https://cyc.example.test/p/1")!, channelID: "cyc1"
        )

        model.sourceAuditKey = "\(subject.id)|\(ep.id)|\(model.sourceRulesSignature)"
        model.episodeSourceChecks[rule1.id] = EpisodeSourceCheck(
            ruleID: rule1.id,
            status: .ready,
            probe: SourceMediaProbe(width: 1920, height: 1080, sampledBytes: 120_000, mediaHost: "cdn.xifan.test"),
            candidate: OnlinePlaybackCandidate(rule: rule1, subject: workMain, episode: siteEpisodes[0]),
            episodes: siteEpisodes,
            matches: [
                makeTestPlaybackMatch(rule: rule1, work: workMain, episodes: siteEpisodes, confidence: .definite),
                makeTestPlaybackMatch(rule: rule1, work: workSeason2, episodes: [], confidence: .probable, reasons: ["标题包含第二季"], isAmbiguous: true),
                makeTestPlaybackMatch(rule: rule1, work: workMovie, episodes: [], confidence: .conflict, reasons: ["副标题为剧场版总集篇"], isAmbiguous: true),
            ]
        )
        model.episodeSourceChecks[rule2.id] = EpisodeSourceCheck(
            ruleID: rule2.id,
            status: .ready,
            probe: SourceMediaProbe(width: 1280, height: 720, sampledBytes: 96_000, mediaHost: "cdn.cyc.test"),
            candidate: OnlinePlaybackCandidate(rule: rule2, subject: work2, episode: cycEp1),
            episodes: [cycEp1]
        )
        model.episodeSourceChecks[rule3.id] = EpisodeSourceCheck(
            ruleID: rule3.id,
            status: .nameNeedsConfirmation,
            reason: "搜到多个相似季番，需手动确认"
        )
        model.episodeSourceChecks[rule4.id] = EpisodeSourceCheck(
            ruleID: rule4.id,
            status: .noSearchResults,
            reason: "默认番名未搜到结果"
        )
        let bindingPayload: [String: Any] = [
            "ruleID": rule1.id,
            "subject": try JSONSerialization.jsonObject(with: JSONEncoder().encode(workMain)),
            "episode": try JSONSerialization.jsonObject(with: JSONEncoder().encode(siteEpisodes[0])),
            "bgmEpisodeID": ep.bgmEpisodeId,
            "revision": 1,
            "provenance": "manual",
        ]
        model.sourceBindings[ep.id] = try JSONDecoder().decode(
            DirectSourceBinding.self,
            from: JSONSerialization.data(withJSONObject: bindingPayload)
        )

        func capture(
            name: String,
            size: NSSize,
            controller: MacSourceDrawerController,
            switchingTargetName: String? = nil,
            reduceTransparency: Bool = false
        ) async throws {
            let viewRoot = ZStack(alignment: .trailing) {
                LinearGradient(
                    colors: [Color(red: 0.08, green: 0.10, blue: 0.15), Color(red: 0.03, green: 0.03, blue: 0.05)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                MacPlayerSourcesDrawer(
                    model: model,
                    controller: controller,
                    subject: subject,
                    episode: ep,
                    currentSourceID: siteEpisodes[0].id,
                    currentSourceName: "稀饭动漫 · 蓝光主线",
                    currentResolutionText: "1080P",
                    currentSourceIsPlaying: true,
                    switchingTargetRuleID: nil,
                    switchingTargetName: switchingTargetName,
                    reduceTransparency: reduceTransparency,
                    onClose: {},
                    onSelectFallbackRule: { _ in },
                    onResolveStarted: { _, _ in },
                    onResolveFailed: { _, _ in },
                    onResolved: { _ in },
                    onCancelSwitch: {},
                    onApplySearchKeyword: { _ in }
                )
                .frame(width: size.width, height: size.height)
                .background(
                    reduceTransparency
                        ? Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.98)
                        : Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.92)
                )
            }
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)

            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            let host = NSHostingView(rootView: viewRoot)
            window.contentView = host
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(250))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            if let outDir = ProcessInfo.processInfo.environment["DOKI_VISUAL_OUT"], !outDir.isEmpty {
                let dirURL = URL(fileURLWithPath: outDir, isDirectory: true)
                try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try? data.write(to: dirURL.appendingPathComponent("\(name).png"), options: .atomic)
            }
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        // 1) Level 1 overview with current card, quick controls, one-click switch + detail button
        let ctrlOverview = MacSourceDrawerController()
        try await capture(
            name: "mac-source-drawer-level1-overview",
            size: NSSize(width: 368, height: 680),
            controller: ctrlOverview
        )

        // 2) Level 2 fine-grained channels + episode grid
        let ctrlChannels = MacSourceDrawerController()
        ctrlChannels.selectedRule = rule1
        ctrlChannels.selectedWork = workMain
        ctrlChannels.works = [workMain, workSeason2, workMovie]
        ctrlChannels.episodes = siteEpisodes
        ctrlChannels.selectedChannelID = "line1"
        try await capture(
            name: "mac-source-drawer-level2-channels",
            size: NSSize(width: 368, height: 680),
            controller: ctrlChannels
        )

        // 3) Level 2 candidate works list + error/retry banner
        let ctrlWorks = MacSourceDrawerController()
        ctrlWorks.selectedRule = rule1
        ctrlWorks.selectedWork = nil
        ctrlWorks.works = [workMain, workSeason2, workMovie]
        ctrlWorks.message = "上一条线路解析超时，请切换其他作品或线路重试。"
        try await capture(
            name: "mac-source-drawer-level2-works",
            size: NSSize(width: 368, height: 680),
            controller: ctrlWorks,
            switchingTargetName: "次元城动漫 · 第01集"
        )

        // 4) Compact 320pt width + reduce transparency + alternate channel selected
        let ctrlCompact = MacSourceDrawerController()
        ctrlCompact.selectedRule = rule1
        ctrlCompact.selectedWork = workMain
        ctrlCompact.works = [workMain, workSeason2]
        ctrlCompact.episodes = siteEpisodes
        ctrlCompact.selectedChannelID = "line2"
        ctrlCompact.continuePosition = false
        try await capture(
            name: "mac-source-drawer-compact-reduce-transparency",
            size: NSSize(width: 320, height: 600),
            controller: ctrlCompact,
            reduceTransparency: true
        )
    }

    @MainActor
    func testMacMetalHostConfiguresNativeEDRMetalLayerAndKeepsSampleLayerHidden() throws {
        let suite = "com.doki.mac.layer.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VideoEnhancementStore(defaults: defaults)
        store.preset = .clarity
        store.sdrToHDR = true
        store.hdrStrength = .high

        let session = VideoEnhancementSession(store: store, platform: .macOS)
        let host = MacMetalVideoOverlay.MetalHostNSView(session: session)
        host.frame = NSRect(x: 0, y: 0, width: 960, height: 540)
        host.layoutSubtreeIfNeeded()

        let player = AVPlayer()
        host.attach(player: player)
        host.syncEnhancementState(
            preset: .clarity,
            debandStrength: .medium,
            colorStyle: .animePop,
            sdrToHDR: true,
            hdrStrength: .high,
            hdrDynamicMetadataEnabled: true,
            hdrToneMappingForSDRDisplay: true,
            antiRingingEnabled: true,
            chromaMode: .highCovariance,
            autoCropLetterbox: false,
            fineTune: .neutral,
            compareSplitEnabled: false,
            splitPosition: 0.5,
            isHoldingOriginal: false,
            isVisible: true
        )
        // Simulate an external HDR display with >= 1.5 EDR headroom.
        session.isHDRDisplaySupported = true
        session.currentEDRHeadroom = 2.5

        let rootLayer = try XCTUnwrap(host.layer)
        XCTAssertFalse(rootLayer is CAMetalLayer, "Root host layer must be a neutral container CALayer")
        XCTAssertTrue(session.displayLayer.superlayer === rootLayer)
        XCTAssertFalse(rootLayer.isHidden)
        XCTAssertTrue(session.displayLayer.isHidden, "macOS uses native CAMetalLayer EDR, never AVSampleBufferDisplayLayer")
        XCTAssertTrue(session.currentDecision.usesEDRMetalLayer)
        XCTAssertFalse(session.currentDecision.usesSampleBufferDisplay)

        let metalSublayer = try XCTUnwrap(rootLayer.sublayers?.first(where: { $0 is CAMetalLayer }) as? CAMetalLayer)
        XCTAssertEqual(metalSublayer.frame, host.bounds)
        XCTAssertEqual(metalSublayer.pixelFormat, .rgba16Float, "Active EDR HDR must switch CAMetalLayer to 16-bit float")
        XCTAssertTrue(metalSublayer.wantsExtendedDynamicRangeContent)

        // Switching HDR off immediately reverts CAMetalLayer to low-bandwidth 8-bit sRGB.
        store.sdrToHDR = false
        _ = session.evaluateDecision()
        XCTAssertEqual(metalSublayer.pixelFormat, .bgr10a2Unorm)
        XCTAssertFalse(metalSublayer.wantsExtendedDynamicRangeContent)

        host.tearDown()
    }

    func testMacPlayerGestureLogicTrackpadWheelPinchAndTimers() {
        XCTAssertEqual(MacPlayerGestureLogic.holdFastForwardDelay, 0.28, accuracy: 0.001)
        XCTAssertEqual(MacPlayerGestureLogic.holdOriginalCompareDelay, 0.25, accuracy: 0.001)
        XCTAssertEqual(MacPlayerGestureLogic.doubleClickDisambiguationDelay, 0.22, accuracy: 0.001)

        // Trackpad 2-finger horizontal seek & vertical volume
        if case let .seekDelta(delta) = MacPlayerGestureLogic.classifyScroll(
            deltaX: 20, deltaY: 2, hasPreciseDeltas: true, isDrawerOpen: false, shiftPressed: false
        ) {
            XCTAssertGreaterThan(delta, 0)
        } else {
            XCTFail("expected horizontal trackpad seek")
        }

        if case let .volumeDelta(delta) = MacPlayerGestureLogic.classifyScroll(
            deltaX: 1, deltaY: 15, hasPreciseDeltas: true, isDrawerOpen: false, shiftPressed: false
        ) {
            XCTAssertGreaterThan(delta, 0)
        } else {
            XCTFail("expected vertical trackpad volume")
        }

        // Mouse wheel: plain = volume, Shift = seek
        if case let .volumeDelta(delta) = MacPlayerGestureLogic.classifyScroll(
            deltaX: 0, deltaY: 1, hasPreciseDeltas: false, isDrawerOpen: false, shiftPressed: false
        ) {
            XCTAssertEqual(delta, 0.04, accuracy: 0.001)
        } else {
            XCTFail("expected mouse wheel volume")
        }
        if case let .seekDelta(delta) = MacPlayerGestureLogic.classifyScroll(
            deltaX: 0, deltaY: 2, hasPreciseDeltas: false, isDrawerOpen: false, shiftPressed: true
        ) {
            XCTAssertEqual(delta, 4.0, accuracy: 0.001)
        } else {
            XCTFail("expected Shift+wheel seek")
        }

        // Open drawer: horizontal right swipe dismisses, vertical scroll passes through
        XCTAssertEqual(
            MacPlayerGestureLogic.classifyScroll(
                deltaX: 24, deltaY: 2, hasPreciseDeltas: true, isDrawerOpen: true, shiftPressed: false
            ),
            .dismissDrawer
        )
        XCTAssertEqual(
            MacPlayerGestureLogic.classifyScroll(
                deltaX: 0, deltaY: 24, hasPreciseDeltas: true, isDrawerOpen: true, shiftPressed: false
            ),
            .none
        )

        // Pinch fit/fill threshold
        XCTAssertNil(MacPlayerGestureLogic.pinchTargetFill(magnification: 0.05))
        XCTAssertEqual(MacPlayerGestureLogic.pinchTargetFill(magnification: 0.2), .fill)
        XCTAssertEqual(MacPlayerGestureLogic.pinchTargetFill(magnification: -0.2), .fit)
    }

    @MainActor
    func testMacSourceSubscriptionsSettingsRenderLightAndDark() async throws {
        let suite = "com.doki.mac.sourcesub.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore(), platformID: "macos")
        )
        defer { model.contentStore.clear() }

        func render(_ rootView: some View, size: NSSize, dark: Bool, name: String) async throws {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: rootView.frame(width: size.width, height: size.height).environment(\.colorScheme, dark ? .dark : .light))
            window.contentView = host
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(250))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        // 1. Empty zero-source state (Light)
        try await render(SharedSourceSettingsView(model: model), size: NSSize(width: 700, height: 680), dark: false, name: "mac-source-sub-empty-light")

        // 2. Populated multi-subscription state with skipped BT/RSS summary (Dark)
        let ruleA = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"stableID":"sub-site-1","factoryId":"web-selector","version":2,"arguments":{"name":"示例站点甲","searchConfig":{"searchUrl":"https://a.example/s/{keyword}","subjectFormatId":"a","channelFormatId":"index-grouped"}}}"#.utf8))
        let ruleB = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"stableID":"sub-site-2","factoryId":"maccms-json-api","version":1,"arguments":{"name":"示例站点乙","searchConfig":{"searchUrl":"https://b.example/api.php/provide/vod/?ac=detail&wd={keyword}"}}}"#.utf8))
        let sub1 = SourceSubscription(
            name: "我的聚合片源",
            url: "https://sources.example.com/doki-sources.json",
            enabled: true,
            isBuiltInDefault: true,
            lastUpdatedAt: .now,
            ruleCount: 20,
            skippedCount: 0
        )
        let sub2 = SourceSubscription(
            name: "Animeko 社区聚合",
            url: "https://community.example.com/css1.json?raw=1",
            enabled: true,
            lastUpdatedAt: .now,
            lastError: nil,
            ruleCount: 18,
            skippedCount: 5,
            skippedSummary: "已跳过 5 条 BT/RSS 等非在线源"
        )
        model.sourceSubscriptions = [sub1, sub2]
        model.subscriptionRulesByID = [sub1.id: [ruleA, ruleB], sub2.id: [ruleA]]
        model.onlineRules = [ruleA, ruleB]

        try await render(SharedSourceSettingsView(model: model), size: NSSize(width: 700, height: 760), dark: true, name: "mac-source-sub-populated-dark")
        try await render(SourceSubscriptionImportSheet(model: model), size: NSSize(width: 520, height: 480), dark: true, name: "mac-source-sub-sheet-dark")
    }
}

/// Opt-in real-HLS smoke test through the actual `MacMetalVideoOverlay` host.
/// Run with `DOKI_E2E_ENHANCE=1 DOKI_E2E_MEDIA_URL=<m3u8>`; skipped in normal suites.
@MainActor
final class MacEnhanceLiveTests: XCTestCase {
    func testRealHLSDeliversEnhancedFramesThroughMacHost() throws {
        let standardDefaults = UserDefaults.standard
        let enabled = ProcessInfo.processInfo.environment["DOKI_E2E_ENHANCE"] == "1"
            || standardDefaults.bool(forKey: "doki.e2e.enhance")
        try XCTSkipUnless(enabled, "opt-in")
        let raw = ProcessInfo.processInfo.environment["DOKI_E2E_MEDIA_URL"]
            ?? standardDefaults.string(forKey: "doki.e2e.mediaURL")
        guard let raw, let url = URL(string: raw) else {
            throw XCTSkip("DOKI_E2E_MEDIA_URL is required")
        }

        let suite = "com.doki.mac.enhance.live.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VideoEnhancementStore(defaults: defaults)
        store.preset = .clarity
        store.debandingEnabled = true
        store.colorStyle = .animePop
        store.sdrToHDR = true
        store.hdrStrength = .high

        let session = VideoEnhancementSession(store: store, platform: .macOS)
        let host = MacMetalVideoOverlay.MetalHostNSView(session: session)
        host.frame = NSRect(x: 0, y: 0, width: 960, height: 540)

        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 960, height: 540),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.title = "Doki Mac enhancement live test"
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let player = AVPlayer(url: url)
        player.isMuted = true
        host.attach(player: player)
        session.isViewVisible = true
        host.syncEnhancementState(
            preset: store.preset,
            debandStrength: store.debandStrength,
            colorStyle: store.colorStyle,
            sdrToHDR: store.sdrToHDR,
            hdrStrength: store.hdrStrength,
            hdrDynamicMetadataEnabled: store.hdrDynamicMetadataEnabled,
            hdrToneMappingForSDRDisplay: store.hdrToneMappingForSDRDisplay,
            antiRingingEnabled: store.antiRingingEnabled,
            chromaMode: store.chromaMode,
            autoCropLetterbox: store.autoCropLetterbox,
            fineTune: store.fineTune,
            compareSplitEnabled: false,
            splitPosition: 0.5,
            isHoldingOriginal: false,
            isVisible: true
        )
        player.play()

        let started = CACurrentMediaTime()
        while CACurrentMediaTime() - started < 30, player.currentTime().seconds < 1 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(3))

        XCTAssertGreaterThan(player.currentTime().seconds, 1, "real HLS must start playing")
        XCTAssertTrue(session.currentDecision.isActive)
        XCTAssertEqual(session.currentDecision.effectivePreset, .clarity)
        XCTAssertFalse(session.currentDecision.usesSampleBufferDisplay)
        XCTAssertTrue(session.displayLayer.isHidden)

        player.pause()
        session.detach()
        window.orderOut(nil)
    }
}
