import XCTest
import SwiftUI
import UIKit
@testable import DokiiOS
import DokiCore
import DokiDanmaku
import DokiAppCore
import DokiPlayback
import DokiVideoEnhance

final class PlayModelTests: XCTestCase {
    @MainActor
    func testPresentPlayerSetsRouteForDemoLibrarySubject() {
        let suite = "com.doki.ios.play.\(UUID().uuidString)"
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
        model.presentPlayer(for: subject, episode: episode, startAt: 12)
        XCTAssertNotNil(model.playerRoute)
        XCTAssertEqual(model.playerRoute?.episodeID, episode.id)
        XCTAssertEqual(model.playerRoute?.startAtSeconds, 12)
        XCTAssertFalse(model.playerRoute?.isRealSourcePreview ?? true)
        model.dismissPlayer()
        XCTAssertNil(model.playerRoute)
    }

    func testHoldOnPictureSurvivesBuffering() {
        XCTAssertEqual(IOSPlayerCanvasGesture.dragMinimumDistance, 12)
        XCTAssertEqual(IOSPlayerCanvasGesture.holdAllowableMovement, 12)
        XCTAssertEqual(IOSPlayerCanvasGesture.holdMinimumDuration, 0.30, accuracy: 0.001)
        XCTAssertTrue(IOSPlayerCanvasGesture.maintainsHold(isPlaying: true, isBuffering: false, blocked: false))
        XCTAssertTrue(
            IOSPlayerCanvasGesture.maintainsHold(isPlaying: false, isBuffering: true, blocked: false),
            "buffering while the finger is still down keeps 2×"
        )
        XCTAssertFalse(IOSPlayerCanvasGesture.maintainsHold(isPlaying: false, isBuffering: false, blocked: false))
        XCTAssertFalse(IOSPlayerCanvasGesture.maintainsHold(isPlaying: true, isBuffering: false, blocked: true))
    }

    func testIOSPlayerCanvasGestureStateMachineAndDokiFeatures() {
        // 3-zone double tap: left 30% rewind, middle 40% play/pause, right 30% forward
        XCTAssertEqual(IOSPlayerCanvasGesture.doubleTapZone(x: 80, width: 400), .rewind)
        XCTAssertEqual(IOSPlayerCanvasGesture.doubleTapZone(x: 200, width: 400), .togglePlayPause)
        XCTAssertEqual(IOSPlayerCanvasGesture.doubleTapZone(x: 320, width: 400), .forward)

        // Portrait & landscape drag classification (no 30% middle deadzone)
        let portrait = CGSize(width: 402, height: 874)
        XCTAssertEqual(
            IOSPlayerCanvasGesture.classifyDrag(start: CGPoint(x: 180, y: 400), translation: CGSize(width: 4, height: -40), canvasSize: portrait),
            .brightness
        )
        XCTAssertEqual(
            IOSPlayerCanvasGesture.classifyDrag(start: CGPoint(x: 220, y: 400), translation: CGSize(width: 4, height: -40), canvasSize: portrait),
            .volume
        )
        XCTAssertEqual(
            IOSPlayerCanvasGesture.classifyDrag(start: CGPoint(x: 200, y: 400), translation: CGSize(width: 36, height: 10), canvasSize: portrait),
            .horizontalSeek
        )

        // Deadzone subtraction prevents jump on drag activation
        XCTAssertEqual(IOSPlayerCanvasGesture.effectiveAxisDelta(12), 0)
        XCTAssertEqual(IOSPlayerCanvasGesture.effectiveAxisDelta(-12), 0)
        XCTAssertEqual(IOSPlayerCanvasGesture.effectiveAxisDelta(22), 10)
        XCTAssertEqual(IOSPlayerCanvasGesture.effectiveAxisDelta(-22), -10)
        XCTAssertEqual(IOSPlayerCanvasGesture.horizontalSeekDelta(translationX: 12, canvasWidth: 800, duration: 1440), 0)

        // OP/ED intro end magnetic snap (±3s)
        let segments = [SkipSegment(kind: .intro, startTime: 30, endTime: 120, source: .theIntroDB)]
        let snapped = IOSPlayerCanvasGesture.snappedSeekTarget(rawTime: 118.2, segments: segments)
        XCTAssertTrue(snapped.snappedIntroEnd)
        XCTAssertEqual(snapped.time, 120, accuracy: 0.001)
        let unsnapped = IOSPlayerCanvasGesture.snappedSeekTarget(rawTime: 105, segments: segments)
        XCTAssertFalse(unsnapped.snappedIntroEnd)
        XCTAssertEqual(unsnapped.time, 105, accuracy: 0.001)

        // Hold fast-forward horizontal speed tiers
        XCTAssertEqual(IOSPlayerCanvasGesture.holdSpeed(baseSpeed: 2.0, horizontalOffset: -60), 1.5)
        XCTAssertEqual(IOSPlayerCanvasGesture.holdSpeed(baseSpeed: 2.0, horizontalOffset: 0), 2.0)
        XCTAssertEqual(IOSPlayerCanvasGesture.holdSpeed(baseSpeed: 2.0, horizontalOffset: 60), 3.0)

        // System edge exclusion
        XCTAssertTrue(IOSPlayerCanvasGesture.isInEdgeExclusionZone(point: CGPoint(x: 200, y: 12), bounds: portrait))
        XCTAssertTrue(IOSPlayerCanvasGesture.isInEdgeExclusionZone(point: CGPoint(x: 10, y: 400), bounds: portrait))
        XCTAssertFalse(IOSPlayerCanvasGesture.isInEdgeExclusionZone(point: CGPoint(x: 200, y: 400), bounds: portrait))
    }

    @MainActor
    func testWebKitSnifferRecognizesMediaURLs() {
        XCTAssertTrue(WebKitSourceSniffer.looksLikeMedia(
            url: URL(string: "https://cdn.example/a/index.m3u8")!,
            mime: nil
        ))
        XCTAssertTrue(WebKitSourceSniffer.looksLikeMedia(
            url: URL(string: "https://cdn.example/v.mp4")!,
            mime: "video/mp4"
        ))
        XCTAssertFalse(WebKitSourceSniffer.looksLikeMedia(
            url: URL(string: "https://example.com/page")!,
            mime: "text/html"
        ))
    }

    @MainActor
    func testIOSEnhanceMenuSplitCompareAndSettingsRender() throws {
        let suite = "com.doki.ios.enhance.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = VideoEnhancementStore(defaults: defaults)
        store.preset = .clarity
        let menu = PlayerEnhanceMenu(
            store: store,
            platform: .iOS,
            keepsMenuPresented: true,
            includeSplitCompare: true
        ).make()

        XCTAssertEqual(menu.identifier, UIMenu.Identifier("doki.player.enhance"))
        let presetSection = try XCTUnwrap(menu.children.compactMap { $0 as? UIMenu }.first { $0.title == "画质档位" })
        let upscaleAction = try XCTUnwrap(presetSection.children.compactMap { $0 as? UIAction }.first { $0.title == "动漫超分" })
        XCTAssertTrue(upscaleAction.subtitle?.contains("ArtCNN 2× 超分") == true)
        XCTAssertTrue(upscaleAction.subtitle?.contains("自动轻锐") == true)
        let compareSection = try XCTUnwrap(menu.children.compactMap { $0 as? UIMenu }.first { $0.title == "画面对比" })
        XCTAssertTrue(compareSection.children.contains(where: { $0.title == "左右分屏对比" }))

        // Render iPhone 17 (402x874) Settings & Split Compare Overlay in Light and Dark
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        let sharedStore = VideoEnhancementStore.shared
        let prevPreset = sharedStore.preset
        let prevHDR = sharedStore.sdrToHDR
        defer {
            sharedStore.preset = prevPreset
            sharedStore.sdrToHDR = prevHDR
        }
        sharedStore.preset = .clarity
        sharedStore.sdrToHDR = true

        for (name, style) in [("light", UIUserInterfaceStyle.light), ("dark", UIUserInterfaceStyle.dark)] {
            let vc = UIHostingController(rootView: NavigationStack {
                SharedSourceSettingsView(model: model)
                    .navigationTitle("片源与播放")
            })
            vc.overrideUserInterfaceStyle = style
            vc.view.frame = CGRect(x: 0, y: 0, width: 402, height: 2200)
            vc.view.layoutIfNeeded()
            let renderer = UIGraphicsImageRenderer(size: vc.view.bounds.size)
            let img = renderer.image { _ in
                vc.view.drawHierarchy(in: vc.view.bounds, afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(img.pngData())
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "ios-settings-enhance-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        // Render landscape split-screen comparison overlay on iPhone 17 (874x402)
        do {
            let overlay = ZStack {
                LinearGradient(
                    colors: [Color(red: 0.14, green: 0.18, blue: 0.28), Color(red: 0.08, green: 0.09, blue: 0.14)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VideoEnhanceCompareOverlay(
                    preset: .clarity,
                    isHoldingOriginal: false,
                    isSplitEnabled: true,
                    splitPosition: .constant(0.5),
                    reduceTransparency: false
                )
            }
            let vc = UIHostingController(rootView: overlay)
            vc.overrideUserInterfaceStyle = .dark
            vc.view.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
            vc.view.layoutIfNeeded()
            let renderer = UIGraphicsImageRenderer(size: vc.view.bounds.size)
            let img = renderer.image { _ in
                vc.view.drawHierarchy(in: vc.view.bounds, afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(img.pngData())
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "ios-player-enhance-split-landscape"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testIOSSmartSkipSeekBarRender() throws {
        let segments = [
            SkipSegment(kind: .intro, startTime: 30, endTime: 120, source: .theIntroDB),
            SkipSegment(kind: .outro, startTime: 1320, endTime: 1410, source: .aniSkip),
        ]
        let view = ZStack {
            Color(red: 0.08, green: 0.09, blue: 0.12)
            VStack {
                Spacer()
                IOSCinemaSeekBar(
                    currentTime: 65,
                    duration: 1440,
                    bufferedTime: 400,
                    skipSegments: segments,
                    isScrubbing: false,
                    onScrubBegan: { _ in },
                    onScrubChanged: { _ in },
                    onScrubEnded: { _ in },
                    leadingAccessory: { EmptyView() },
                    trailingAccessory: { EmptyView() }
                )
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
        }
        let vc = UIHostingController(rootView: view)
        vc.overrideUserInterfaceStyle = .dark
        vc.view.frame = CGRect(x: 0, y: 0, width: 874, height: 180)
        vc.view.layoutIfNeeded()
        let renderer = UIGraphicsImageRenderer(size: vc.view.bounds.size)
        let img = renderer.image { _ in
            vc.view.drawHierarchy(in: vc.view.bounds, afterScreenUpdates: true)
        }
        let data = try XCTUnwrap(img.pngData())
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = "ios-skip-seekbar-segments-dark"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testIOSNewEnhanceMenusHeatmapAndExternalSubtitle() throws {
        let suite = "com.doki.ios.enhance2.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = VideoEnhancementStore(defaults: defaults)
        store.isHDRDisplayAvailable = true
        store.sdrToHDR = true
        store.hdrStrength = .high
        store.debandingEnabled = true
        store.colorStyle = .animePop

        let menu = PlayerEnhanceMenu(
            store: store,
            platform: .iOS,
            keepsMenuPresented: true,
            includeSplitCompare: true
        ).make()
        let postSection = try XCTUnwrap(menu.children.compactMap { $0 as? UIMenu }.first { $0.identifier == .init("doki.player.enhance.post") })
        XCTAssertTrue(postSection.children.contains(where: { ($0 as? UIMenu)?.identifier == .init("doki.player.enhance.hdr") }))
        XCTAssertFalse(postSection.children.contains(where: { ($0 as? UIMenu)?.identifier == .init("doki.player.enhance.interp") }), "Frame interpolation must be removed")
        XCTAssertTrue(postSection.children.contains(where: { ($0 as? UIMenu)?.identifier == .init("doki.player.enhance.color") }))
        let debandMenu = try XCTUnwrap(postSection.children.compactMap { $0 as? UIMenu }.first { $0.identifier == .init("doki.player.enhance.deband") })
        XCTAssertEqual(debandMenu.children.count, DebandStrength.allCases.count)
        let advancedSection = try XCTUnwrap(menu.children.compactMap { $0 as? UIMenu }.first { $0.identifier == .init("doki.player.enhance.advanced") })
        XCTAssertFalse(advancedSection.children.contains(where: { ($0 as? UIMenu)?.identifier == .init("doki.player.enhance.engine") }), "Engine picker must be hidden for automatic routing")
        XCTAssertTrue(advancedSection.children.contains(where: { ($0 as? UIAction)?.identifier == .init("doki.player.enhance.antiring") }))
        XCTAssertTrue(advancedSection.children.contains(where: { ($0 as? UIAction)?.identifier == .init("doki.player.enhance.autocrop") }))

        // Render Nerd Stats overlay cleanly
        let nerdStatsVC = UIHostingController(rootView: PlayerNerdStatsOverlay(
            playerModel: PlayerViewModel(),
            enhanceStore: store,
            audioStore: AudioEnhancementStore(defaults: defaults),
            sourceName: "演示源"
        ))
        nerdStatsVC.overrideUserInterfaceStyle = .dark
        nerdStatsVC.view.frame = CGRect(x: 0, y: 0, width: 380, height: 180)
        nerdStatsVC.view.layoutIfNeeded()
        XCTAssertGreaterThan(nerdStatsVC.view.bounds.width, 0)

        // When display has no HDR headroom, HDR level actions must be honestly disabled.
        store.isHDRDisplayAvailable = false
        let sdrMenu = PlayerEnhanceMenu(store: store, platform: .iOS, keepsMenuPresented: true, includeSplitCompare: true).make()
        let sdrPost = try XCTUnwrap(sdrMenu.children.compactMap { $0 as? UIMenu }.first { $0.identifier == .init("doki.player.enhance.post") })
        let hdrMenu = try XCTUnwrap(sdrPost.children.compactMap { $0 as? UIMenu }.first { $0.identifier == .init("doki.player.enhance.hdr") })
        let highAction = try XCTUnwrap(hdrMenu.children.compactMap { $0 as? UIAction }.first { $0.identifier == .init("doki.player.enhance.hdr.high") })
        XCTAssertTrue(highAction.attributes.contains(.disabled))

        let curve = DanmakuEnergyCurve(
            bins: [0.08, 0.14, 0.35, 0.92, 1.0, 0.65, 0.22, 0.15, 0.55, 0.80, 0.30, 0.12],
            counts: [2, 4, 10, 28, 30, 19, 6, 4, 16, 24, 9, 3],
            duration: 1440,
            peakBinIndex: 4,
            peakTimeSeconds: 540,
            totalComments: 155
        )
        let seekView = ZStack {
            Color(red: 0.08, green: 0.09, blue: 0.12)
            VStack {
                Spacer()
                IOSCinemaSeekBar(
                    currentTime: 540,
                    duration: 1440,
                    bufferedTime: 900,
                    energyCurve: curve,
                    isScrubbing: false,
                    onScrubBegan: { _ in },
                    onScrubChanged: { _ in },
                    onScrubEnded: { _ in },
                    leadingAccessory: { EmptyView() },
                    trailingAccessory: { EmptyView() }
                )
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
        }
        let vc = UIHostingController(rootView: seekView)
        vc.overrideUserInterfaceStyle = .dark
        vc.view.frame = CGRect(x: 0, y: 0, width: 874, height: 180)
        vc.view.layoutIfNeeded()
        let renderer = UIGraphicsImageRenderer(size: vc.view.bounds.size)
        let img = renderer.image { _ in vc.view.drawHierarchy(in: vc.view.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(data: try XCTUnwrap(img.pngData()), uniformTypeIdentifier: "public.png")
        attachment.name = "ios-heatmap-seekbar-dark"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testIOSSourceSubscriptionsSettingsRender() throws {
        let suite = "com.doki.ios.sourcesub.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore(), platformID: "ios")
        )
        defer { model.contentStore.clear() }

        func capture(_ view: some View, dark: Bool, name: String) throws {
            let vc = UIHostingController(rootView: NavigationStack { view })
            vc.overrideUserInterfaceStyle = dark ? .dark : .light
            vc.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
            vc.view.layoutIfNeeded()
            let renderer = UIGraphicsImageRenderer(size: vc.view.bounds.size)
            let img = renderer.image { _ in vc.view.drawHierarchy(in: vc.view.bounds, afterScreenUpdates: true) }
            let attachment = XCTAttachment(data: try XCTUnwrap(img.pngData()), uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        try capture(SharedSourceSettingsView(model: model), dark: false, name: "ios-source-sub-empty-light")

        let sub = SourceSubscription(
            name: "Animeko 社区聚合",
            url: "https://community.example.com/css1.json?raw=1",
            enabled: true,
            isBuiltInDefault: true,
            lastUpdatedAt: .now,
            ruleCount: 18,
            skippedCount: 4,
            skippedSummary: "已跳过 4 条 BT/RSS 等非在线源"
        )
        model.sourceSubscriptions = [sub]
        try capture(SharedSourceSettingsView(model: model), dark: true, name: "ios-source-sub-populated-dark")
    }
}
