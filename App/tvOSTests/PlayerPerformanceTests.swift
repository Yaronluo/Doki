import XCTest
import AVKit
import DokiCore
import DokiDanmaku
@testable import Doki
@testable import DokiAppCore

@MainActor
final class PlayerPerformanceTests: XCTestCase {
    func testDenseDanmakuMenuConstructionCost() throws {
        let app = AppModel(defaults: UserDefaults(suiteName: "doki.perf.\(UUID().uuidString)")!)
        defer { app.contentStore.clear() }
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"Synthetic performance fixture"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-42", bgmEpisodeId: 42, subjectID: subject.id, number: 1, sort: 1,
                              title: "Synthetic episode", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        app.catalogSubjects[subject.id] = subject
        app.danmakuMappings[episode.id] = .init(episodeID: episode.id, danmakuEpisodeID: "42", title: "Synthetic", revision: 1, confirmed: true, provenance: "fixture")
        let items = (0..<50_000).compactMap { index in
            DanmakuItem(id: String(index + 1), timeSeconds: Double(index) / 40, mode: .scroll,
                        colorRGB: 0xffffff, text: "自造性能弹幕 \(index)", source: DanmakuSource.known[index % 6])
        }
        app.realTimelines[episode.id] = DanmakuTimeline(items: items, contentRevision: "perf")
        app.danmakuTimelineRevisions[episode.id] = 1
        let builder = PlayerDanmakuMenu(model: app, episode: episode, offsetSeconds: 0, setOffset: { _ in },
                                       onRefresh: {}, onSearchCandidates: {}, onChanged: {})
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<60 { XCTAssertFalse(builder.make().children.isEmpty) }
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        print("PLAYER_PERF menu_builds=60 comments=50000 total_ms=\(elapsed * 1000) mean_ms=\(elapsed * 1000 / 60)")
    }
}

extension PlayerPerformanceTests {
    func testDanmakuDisplayLinkUsesCommonRunLoopModeAndAdvancesInTrackingMode() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let overlay = DanmakuOverlayView(frame: window.bounds)
        window.addSubview(overlay)
        window.isHidden = false
        defer {
            overlay.removeFromSuperview()
            window.isHidden = true
        }
        XCTAssertEqual(
            overlay.displayLinkRunLoopModeForTesting,
            .common,
            "Danmaku ticks must use .common so danmaku keeps advancing while UIMenu scrolls in .tracking mode"
        )
        let timeline = DanmakuTimeline(items: [
            DanmakuItem(id: "1", timeSeconds: 1.0, mode: .scroll, colorRGB: 0xffffff, text: "工具栏与弹窗打开时依然流动")
        ].compactMap { $0 }, contentRevision: "toolbar-visibility")
        let start = CACurrentMediaTime()
        overlay.configure(
            timeline: timeline,
            preferences: DanmakuPreferences(enabled: true, density: .dense),
            reduceMotion: false,
            isActive: true,
            playbackRate: 1,
            mediaTime: { 1.2 + (CACurrentMediaTime() - start) }
        )
        XCTAssertFalse(overlay.isHidden)
        XCTAssertGreaterThan(overlay.visibleCommentCountForTesting, 0)
        XCTAssertEqual(overlay.visibleSpriteBitmapCountForTesting, overlay.visibleCommentCountForTesting,
                       "Every visible danmaku sprite must have a rasterized bitmap instead of async UILabel text")
        let initialX = try XCTUnwrap(overlay.firstVisibleSpriteMinXForTesting)

        let deadline = Date().addingTimeInterval(0.35)
        while Date() < deadline {
            RunLoop.main.run(mode: .tracking, before: Date().addingTimeInterval(0.05))
        }
        let trackedX = try XCTUnwrap(overlay.firstVisibleSpriteMinXForTesting)
        XCTAssertLessThan(trackedX, initialX, "Scrolling danmaku must continue advancing while RunLoop is in .tracking mode")

        overlay.setTransportChromeVisible(true)
        XCTAssertFalse(overlay.isHidden, "Opening the bottom transport bar must not hide the danmaku overlay")
        XCTAssertTrue(overlay.isTransportChromeVisible)
        XCTAssertGreaterThan(overlay.visibleCommentCountForTesting, 0, "Visible danmaku labels must stay rendered when transport bar opens")
        overlay.setTransportChromeVisible(false)
        XCTAssertFalse(overlay.isHidden)
        XCTAssertFalse(overlay.isTransportChromeVisible)
        XCTAssertGreaterThan(overlay.visibleCommentCountForTesting, 0)
    }

    func testTransportChromeVisibilityKeepsDanmakuOverlayVisibleAndUpdating() throws {
        let timeline = DanmakuTimeline(items: [
            DanmakuItem(id: "1", timeSeconds: 1.0, mode: .scroll, colorRGB: 0xffffff, text: "第一条测试弹幕"),
            DanmakuItem(id: "2", timeSeconds: 1.5, mode: .top, colorRGB: 0x8ce9ff, text: "顶部固定弹幕")
        ].compactMap { $0 }, contentRevision: "chrome-live-update")
        var currentPreferences = DanmakuPreferences(enabled: true, density: .dense)
        var bridge = PlayerViewControllerRepresentable(
            player: AVPlayer(),
            danmakuOverlay: PlayerDanmakuOverlayConfiguration(
                timeline: timeline,
                preferences: currentPreferences,
                reduceMotion: false,
                isActive: true,
                playbackRate: 1,
                mediaTime: { 1.6 }
            )
        )
        let controller = AVPlayerViewController()
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        controller.contentOverlayView?.frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let coordinator = PlayerViewControllerRepresentable.Coordinator()

        bridge.updateDanmakuOverlay(controller, coordinator: coordinator)
        let overlay = try XCTUnwrap(coordinator.danmakuOverlayView)
        XCTAssertFalse(overlay.isHidden)
        XCTAssertEqual(overlay.visibleCommentCountForTesting, 2)

        // Simulate opening the bottom transport bar.
        coordinator.transportChrome.isVisible = true
        overlay.setTransportChromeVisible(true)
        bridge.updateDanmakuOverlay(controller, coordinator: coordinator)
        XCTAssertTrue(overlay.isTransportChromeVisible)
        XCTAssertFalse(overlay.isHidden, "Bottom toolbar must not hide danmaku")
        XCTAssertEqual(overlay.visibleCommentCountForTesting, 2)

        // Changing danmaku preferences while the bottom toolbar/menu is open must take effect immediately.
        currentPreferences.showsTop = false
        bridge.danmakuOverlay = PlayerDanmakuOverlayConfiguration(
            timeline: timeline,
            preferences: currentPreferences,
            reduceMotion: false,
            isActive: true,
            playbackRate: 1,
            mediaTime: { 1.6 }
        )
        bridge.updateDanmakuOverlay(controller, coordinator: coordinator)
        XCTAssertFalse(overlay.isHidden)
        XCTAssertEqual(overlay.visibleCommentCountForTesting, 1, "Preference update must apply while transport bar is visible")

        // Closing the bottom transport bar preserves the visible danmaku.
        coordinator.transportChrome.isVisible = false
        overlay.setTransportChromeVisible(false)
        bridge.updateDanmakuOverlay(controller, coordinator: coordinator)
        XCTAssertFalse(overlay.isTransportChromeVisible)
        XCTAssertFalse(overlay.isHidden)
        XCTAssertEqual(overlay.visibleCommentCountForTesting, 1)
    }

    func testTransportMenusUpdateWhileTransportBarVisible() {
        var menuTitle = "弹幕 · 开"
        var signature = "menus-1"
        var bridge = PlayerViewControllerRepresentable(
            player: AVPlayer(),
            menuContext: "episode-1",
            transportMenuBuilder: {
                [UIMenu(title: menuTitle, children: [UIAction(title: "启用弹幕") { _ in }])]
            },
            transportMenuSignature: signature
        )
        let coordinator = PlayerViewControllerRepresentable.Coordinator()
        let controller = AVPlayerViewController()
        bridge.updateActions(controller, coordinator: coordinator)
        XCTAssertEqual(controller.transportBarCustomMenuItems.map(\.title), ["弹幕 · 开"])
        coordinator.transportChrome.isVisible = true
        // Toggling a menu item while the transport bar is visible must refresh
        // the native menu immediately, not wait for the bar to hide.
        menuTitle = "弹幕 · 关"
        signature = "menus-2"
        bridge.transportMenuSignature = signature
        bridge.transportMenuBuilder = {
            [UIMenu(title: menuTitle, children: [UIAction(title: "启用弹幕") { _ in }])]
        }
        bridge.updateActions(controller, coordinator: coordinator)
        XCTAssertEqual(controller.transportBarCustomMenuItems.map(\.title), ["弹幕 · 关"])
    }

    func testPlaybackTicksDoNotRebuildUnchangedTransportActions() {
        var buildCount = 0
        var bridge = PlayerViewControllerRepresentable(
            player: AVPlayer(),
            menuContext: "episode-1",
            transportMenuBuilder: {
                buildCount += 1
                return [UIAction(title: "下一集") { _ in }]
            },
            transportMenuSignature: "menus-1"
        )
        let coordinator = PlayerViewControllerRepresentable.Coordinator()
        let controller = AVPlayerViewController()
        bridge.updateActions(controller, coordinator: coordinator)
        let initialAction = controller.transportBarCustomMenuItems.first as? UIAction
        for _ in 0..<60 { bridge.updateActions(controller, coordinator: coordinator) }
        XCTAssertEqual(buildCount, 1)
        XCTAssertTrue((controller.transportBarCustomMenuItems.first as? UIAction) === initialAction,
                      "Repeated playback ticks must retain toolbar menu identity")
        bridge.transportMenuSignature = "menus-2"
        bridge.updateActions(controller, coordinator: coordinator)
        XCTAssertEqual(buildCount, 2)
    }

    func testPlayerInfoHostDoesNotRetainItsCoordinator() {
        let bridge = PlayerViewControllerRepresentable(player: AVPlayer(),
            episodeInfo: PlayerEpisodeInfoSnapshot(id: "fixture", subjectTitle: "Synthetic", episodeLine: "1",
                synopsis: "Synthetic", workSynopsis: "", metadata: "", artworkAsset: nil, artworkURL: nil,
                accentHex: "FFFFFF", totalEpisodes: 1, nextSubtitle: nil, canNext: false))
        let controller = AVPlayerViewController()
        weak var reference: PlayerViewControllerRepresentable.Coordinator?
        autoreleasepool {
            let coordinator = PlayerViewControllerRepresentable.Coordinator()
            reference = coordinator
            // Exercise the same closure ownership as a built transport menu.
            bridge.updateActions(controller, coordinator: coordinator)
            bridge.updateInfoPanel(controller, coordinator: coordinator)
        }
        XCTAssertNil(reference, "AVKit actions must not keep a dismissed coordinator alive")
    }

    func testPausedSeekNearTheTailDoesNotInventPlaybackCompletion() async throws {
        let app = AppModel(defaults: UserDefaults(suiteName: "doki.tail.\(UUID().uuidString)")!)
        let url = try XCTUnwrap(app.demoMediaURL)
        let player = PlayerViewModel()
        defer { player.stop() }
        var reasons: [PlaybackCheckpointReason] = []
        player.load(url: url, startAt: 0, durationHint: 1440) { _, _, reason in reasons.append(reason) }
        let deadline = Date().addingTimeInterval(8)
        while player.phase != .playing, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(player.phase, .playing)
        player.pause()
        let sought = await player.seek(to: player.duration - 0.15)
        XCTAssertTrue(sought)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(player.phase, .paused)
        XCTAssertFalse(reasons.contains(.ended))
    }

    func testDenseTimelinePreparationDoesNotBlockTheMainActor() async throws {
        let comments = (0..<50_000).map { n in
            DirectDanmakuComment(id: String(n + 1), seconds: Double(n) / 40, mode: 1,
                color: 0xffffff, text: "自造弹幕 \(n)")
        }
        var beats = 0
        let probe = Task { @MainActor in
            for _ in 0..<20 {
                try await Task.sleep(for: .milliseconds(2))
                beats += 1
            }
        }
        let timeline = try await AppModel.buildDanmakuTimeline(comments, revision: "synthetic")
        XCTAssertEqual(timeline.items.count, 50_000)
        XCTAssertGreaterThan(beats, 0, "Main actor must continue processing while the pool is normalized and sorted")
        probe.cancel()
    }
}

extension PlayerPerformanceTests {
    func testSourceAuditFingerprintIsUpdatedWhenRuleContentChanges() throws {
        let app = AppModel(defaults: UserDefaults(suiteName: "doki.rule-perf.\(UUID().uuidString)")!)
        let ruleJSON = #"{"stableID":"doki-maintained-perf","factoryId":"web-selector","version":2,"arguments":{"name":"Perf Rule","searchConfig":{"searchUrl":"https://perf.example/search?wd={keyword}","subjectFormatId":"a","channelFormatId":"index-grouped"}}}"#
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(ruleJSON.utf8))
        app.onlineRules = [rule]
        let before = app.sourceRulesSignature
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(rule)) as? [String: Any])
        var arguments = try XCTUnwrap(object["arguments"] as? [String: Any])
        arguments["name"] = "Updated synthetic rule"
        object["arguments"] = arguments
        let changed = try JSONDecoder().decode(OnlineSourceRule.self, from: JSONSerialization.data(withJSONObject: object))
        app.onlineRules = [changed]
        XCTAssertNotEqual(app.sourceRulesSignature, before)
        XCTAssertEqual(app.sourceRulesSignature, changed.cacheIdentity)
        app.onlineRules = []
        XCTAssertEqual(app.sourceRulesSignature, "")
    }
}

extension PlayerPerformanceTests {
    func testTogglingSourceInvalidatesCachedDisabledResultsAndInFlightAudit() {
        let app = AppModel(defaults: UserDefaults(suiteName: "doki.rule-toggle.\(UUID().uuidString)")!)
        app.sourceAuditKey = "synthetic-episode"
        app.sourceAuditRunning = true
        app.sourceAuditCache["synthetic-episode"] = .init(checks: [:], date: .now, rulesSignature: "old")
        let previousGeneration = app.sourceAuditGeneration
        let previousRevision = app.sourceQualityRevision
        app.setOnlineRule("synthetic-rule", enabled: false)
        XCTAssertFalse(app.isOnlineRuleEnabled("synthetic-rule"))
        XCTAssertFalse(app.sourceAuditRunning)
        XCTAssertNil(app.sourceAuditKey)
        XCTAssertNotEqual(app.sourceAuditGeneration, previousGeneration)
        XCTAssertTrue(app.sourceAuditCache.isEmpty)
        XCTAssertGreaterThan(app.sourceQualityRevision, previousRevision)
        app.sourceAuditCache["synthetic-episode"] = .init(checks: [:], date: .now, rulesSignature: "disabled")
        app.setOnlineRule("synthetic-rule", enabled: true)
        XCTAssertTrue(app.isOnlineRuleEnabled("synthetic-rule"))
        XCTAssertTrue(app.sourceAuditCache.isEmpty)
    }
}

extension PlayerPerformanceTests {
    func testBackgroundSourceAuditNeedsRealBufferedDataEvenAfterTenSeconds() {
        XCTAssertFalse(AppModel.sourceAuditHasBuffer(bufferedAhead: 0, mediaTime: 100, progressiveMP4: false))
        XCTAssertFalse(AppModel.sourceAuditHasBuffer(bufferedAhead: 0, mediaTime: 100, progressiveMP4: true))
        XCTAssertFalse(AppModel.sourceAuditHasBuffer(bufferedAhead: 4.9, mediaTime: 100, progressiveMP4: false))
        XCTAssertTrue(AppModel.sourceAuditHasBuffer(bufferedAhead: 5, mediaTime: 1, progressiveMP4: false))
        XCTAssertFalse(AppModel.sourceAuditHasBuffer(bufferedAhead: 1, mediaTime: 9, progressiveMP4: true))
        XCTAssertTrue(AppModel.sourceAuditHasBuffer(bufferedAhead: 1, mediaTime: 10, progressiveMP4: true))
        XCTAssertFalse(AppModel.sourceAuditHasBuffer(bufferedAhead: .nan, mediaTime: 100, progressiveMP4: true))
    }

    func testTransportBarInstallsNativeMenuBuilderItems() {
        var selected = false
        let bridge = PlayerViewControllerRepresentable(
            player: AVPlayer(),
            menuContext: "episode-1",
            transportMenuBuilder: {
                [
                    UIMenu(title: "换源 · 演示源", children: [
                        UIAction(title: "本集可用", state: .on) { _ in selected = true },
                    ]),
                    UIAction(title: "下一集") { _ in },
                ]
            },
            transportMenuSignature: "menus-1"
        )
        let coordinator = PlayerViewControllerRepresentable.Coordinator()
        let controller = AVPlayerViewController()
        bridge.updateActions(controller, coordinator: coordinator)

        XCTAssertEqual(controller.transportBarCustomMenuItems.map(\.title), ["换源 · 演示源", "下一集"])
        let sourceMenu = controller.transportBarCustomMenuItems.first as? UIMenu
        let action = sourceMenu?.children.first as? UIAction
        XCTAssertEqual(action?.state, .on)
        if let action { UIControl().sendAction(action) }
        XCTAssertTrue(selected)
    }

    func testBackDismissesVisibleTransportBarBeforeExitingPlayer() async {
        let chromeBridge = PlayerTransportChromeBridge()
        var chromeVisibleMirror = false
        let representable = PlayerViewControllerRepresentable(
            player: AVPlayer(),
            onTransportChromeVisible: { chromeVisibleMirror = $0 },
            chromeBridge: chromeBridge,
            showsPlaybackControls: true,
            menuContext: "episode-1"
        )
        let coordinator = PlayerViewControllerRepresentable.Coordinator()
        let controller = AVPlayerViewController()
        controller.showsPlaybackControls = true
        coordinator.allowsPlaybackControls = true
        coordinator.playerViewController = controller
        chromeBridge.coordinator = coordinator
        coordinator.transportChrome.owner = coordinator
        coordinator.transportChrome.onChromeVisible = representable.onTransportChromeVisible
        representable.updateActions(controller, coordinator: coordinator)

        // When transport bar is already hidden, Back should not be consumed by the toolbar.
        coordinator.installMenuPressRecognizerIfNeeded(on: controller)
        let menuRecognizer = try? XCTUnwrap(coordinator.menuPressRecognizer)
        XCTAssertNotNil(menuRecognizer)
        coordinator.transportChrome.setChromeVisible(false)
        if let menuRecognizer {
            XCTAssertFalse(coordinator.menuGestureDelegate.gestureRecognizerShouldBegin(menuRecognizer))
        }
        XCTAssertFalse(chromeBridge.dismissTransportBarIfVisible())
        XCTAssertFalse(chromeBridge.consumeExitOrDismissTransportBar())

        // When transport bar is visible, Back closes the transport bar first.
        coordinator.transportChrome.setChromeVisible(true)
        if let menuRecognizer {
            XCTAssertTrue(coordinator.menuGestureDelegate.gestureRecognizerShouldBegin(menuRecognizer))
        }
        XCTAssertTrue(chromeVisibleMirror)
        XCTAssertTrue(chromeBridge.dismissTransportBarIfVisible())
        XCTAssertFalse(coordinator.transportChrome.isVisible)
        XCTAssertFalse(chromeVisibleMirror)
        XCTAssertFalse(controller.showsPlaybackControls)
        // Immediate duplicate exit callback within debounce window is still consumed so player stays presented.
        XCTAssertTrue(chromeBridge.consumeExitOrDismissTransportBar())

        // Next non-menu interaction restores playback controls so remote Up/PlayPause continue working.
        coordinator.restorePlaybackControlsOnInteraction()
        XCTAssertTrue(controller.showsPlaybackControls)
        XCTAssertFalse(coordinator.transportChrome.isVisible)

        // A second Back after the debounce window while transport bar is hidden returns false so the player can exit.
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(chromeBridge.consumeExitOrDismissTransportBar())
    }

    func testProgressiveMP4ExpandsForwardBufferAfterStablePlayback() async throws {
        let app = AppModel(defaults: UserDefaults(suiteName: "doki.buffer.\(UUID().uuidString)")!)
        let url = try XCTUnwrap(app.demoMediaURL)
        let player = PlayerViewModel()
        defer { player.stop() }
        player.load(url: url, startAt: 0, durationHint: 1440) { _, _, _ in }

        let itemDeadline = Date().addingTimeInterval(5)
        while player.player.currentItem == nil, Date() < itemDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let item = try XCTUnwrap(player.player.currentItem)
        XCTAssertEqual(item.preferredForwardBufferDuration, 1, accuracy: 0.01,
                       "Progressive MP4 must start with a 1-second forward buffer")

        player.videoPresentationChanged(true)
        let playDeadline = Date().addingTimeInterval(8)
        while (player.phase != .playing || item.preferredForwardBufferDuration < 8), Date() < playDeadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThanOrEqual(item.preferredForwardBufferDuration, 30,
                                    "Player must expand forward buffer to 30s after stable playback")
    }

    func testMidPlaybackRetryDoesNotLockDirectRuleIntoProxy() {
        XCTAssertTrue(
            PlayerScreen.shouldFallbackToProxyOnRetry(
                hasPresentedVideo: false,
                failureStage: .preparing,
                requiresPolicyProxy: false
            ),
            "Pre-first-frame direct preparation failure should fall back to local proxy"
        )
        XCTAssertTrue(
            PlayerScreen.shouldFallbackToProxyOnRetry(
                hasPresentedVideo: false,
                failureStage: .firstFrame,
                requiresPolicyProxy: false
            ),
            "First-frame timeout on direct URL should fall back to local proxy"
        )
        XCTAssertFalse(
            PlayerScreen.shouldFallbackToProxyOnRetry(
                hasPresentedVideo: true,
                failureStage: .playback,
                requiresPolicyProxy: false
            ),
            "Mid-playback stall after video already presented must not lock direct rule into proxy"
        )
        XCTAssertFalse(
            PlayerScreen.shouldFallbackToProxyOnRetry(
                hasPresentedVideo: false,
                failureStage: .playback,
                requiresPolicyProxy: false
            ),
            "Playback-stage failure must not force proxy"
        )
        XCTAssertFalse(
            PlayerScreen.shouldFallbackToProxyOnRetry(
                hasPresentedVideo: false,
                failureStage: .preparing,
                requiresPolicyProxy: true
            ),
            "Rules already requiring proxy by header policy do not need fallback marking"
        )
    }
}
