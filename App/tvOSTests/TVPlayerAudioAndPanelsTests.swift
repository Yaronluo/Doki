import AVKit
import XCTest
import SwiftUI
import DokiCore
import DokiDanmaku
import DokiPlayback
import DokiVideoEnhance
@testable import Doki
@testable import DokiAppCore

@MainActor
final class TVPlayerAudioAndPanelsTests: XCTestCase {
    func testPlayerPlaybackStartUsesNewRouteInsteadOfPreviousClock() {
        let previous = UUID()
        let next = UUID()

        // Next-episode switch: the player still holds the previous episode's
        // clock, but the new route was never installed yet.
        XCTAssertEqual(TVPlayerPlaybackStart.position(
            routeID: next,
            loadedRouteID: previous,
            routeStartAt: 0,
            phase: .playing,
            livePosition: 617
        ), 0)
        XCTAssertEqual(TVPlayerPlaybackStart.position(
            routeID: next,
            loadedRouteID: previous,
            routeStartAt: 240,
            phase: .cancelled,
            livePosition: 617
        ), 240)

        // Retrying or returning to the installed route resumes the live clock.
        XCTAssertEqual(TVPlayerPlaybackStart.position(
            routeID: next,
            loadedRouteID: next,
            routeStartAt: 0,
            phase: .playing,
            livePosition: 617
        ), 617)
        XCTAssertEqual(TVPlayerPlaybackStart.position(
            routeID: next,
            loadedRouteID: next,
            routeStartAt: 120,
            phase: .idle,
            livePosition: 617
        ), 120)

        XCTAssertEqual(TVPlayerPlaybackStart.position(
            routeID: next,
            loadedRouteID: previous,
            routeStartAt: .infinity,
            phase: .playing,
            livePosition: 617
        ), 0)
    }

    func testAudioSessionCoordinatorActivatesAndFormatsRouteDiagnostics() async {
        let coordinator = TVAudioSessionCoordinator()
        coordinator.start()
        defer { coordinator.stop() }

        coordinator.refreshDiagnostics()
        XCTAssertFalse(coordinator.diagnostics.routeLine.isEmpty)
        XCTAssertFalse(coordinator.diagnostics.outputRouteName.isEmpty)

        // Manual re-activation bumps recovery counter when reason is non-initial.
        let before = coordinator.diagnostics.recoveryCount
        let ok = await coordinator.activateSession(reason: "manual-refresh")
        if ok {
            XCTAssertGreaterThanOrEqual(coordinator.diagnostics.recoveryCount, before + 1)
            XCTAssertTrue(coordinator.diagnostics.sessionActive)
        }
    }

    func testPlayerViewModelApplyPlaybackRateClampsAndRefreshesAudioSafely() async {
        let vm = PlayerViewModel()
        vm.applyPlaybackRate(1.5, applyImmediately: false)
        XCTAssertEqual(vm.player.defaultRate, 1.5, accuracy: 0.001)

        vm.applyPlaybackRate(10.0, applyImmediately: false)
        XCTAssertEqual(vm.player.defaultRate, 4.0, accuracy: 0.001)

        // Refreshing audio with no current item returns false cleanly without crashing.
        let refreshed = await vm.refreshAudioPipeline()
        XCTAssertFalse(refreshed)
    }

    func testSettingsMenusExposeCurrentValuesAndNativeChoices() throws {
        let suite = "doki.tv.settings-menus.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        let episodes = model.episodes(for: subject)
        let episode = try XCTUnwrap(episodes.first)
        let route = PlaybackRoute(subject: subject, episode: episode, sourceID: "demo", startAtSeconds: 0)
        let playerModel = PlayerViewModel()
        let skipCoordinator = PlayerSkipCoordinator()
        let enhanceStore = VideoEnhancementStore(defaults: defaults)
        let audioStore = AudioEnhancementStore(defaults: defaults)

        var selectedSpeed: Double?
        let speedMenu = TVPlayerSettingsMenus.speedMenu(current: 1.25, onSet: { selectedSpeed = $0 })
        XCTAssertEqual(speedMenu.title, "播放速度 · 1.25×")
        XCTAssertEqual(
            speedMenu.children.compactMap { $0 as? UIAction }.filter { $0.state == .on }.map(\.title),
            ["1.25×"]
        )
        let halfSpeed = try XCTUnwrap(speedMenu.children.compactMap { $0 as? UIAction }.first { $0.title == "0.5×" })
        UIControl().sendAction(halfSpeed)
        XCTAssertEqual(selectedSpeed, 0.5)

        var selectedEpisodeID: String?
        let episodesMenu = TVPlayerSettingsMenus.episodesMenu(
            episodes: episodes,
            currentEpisodeID: episode.id,
            titleFor: { item in
                let display = model.displayEpisodeTitle(for: item, subjectID: subject.id)
                return EpisodeDisplayFormatter.fullLine(for: item, displayTitle: display)
            },
            onSelect: { selectedEpisodeID = $0.id }
        )
        XCTAssertEqual(episodesMenu.title, "选集")
        let episodeActions = episodesMenu.children.compactMap { $0 as? UIAction }
        XCTAssertEqual(episodeActions.count, episodes.count)
        XCTAssertEqual(episodeActions.first(where: { $0.state == .on })?.title,
                       EpisodeDisplayFormatter.fullLine(for: episode, displayTitle: model.displayEpisodeTitle(for: episode, subjectID: subject.id)))
        if let second = episodes.dropFirst().first {
            let action = try XCTUnwrap(episodeActions.first { $0.title.contains(EpisodeDisplayFormatter.shortLabel(for: second)) })
            UIControl().sendAction(action)
            XCTAssertEqual(selectedEpisodeID, second.id)
        }

        var toggledPlaybackInfo = false
        let moreMenu = TVPlayerSettingsMenus.moreMenu(
            model: model,
            playerModel: playerModel,
            skipCoordinator: skipCoordinator,
            audioStore: audioStore,
            route: route,
            hasNextEpisode: true,
            showsPlaybackInfo: false,
            onTogglePlaybackInfo: { toggledPlaybackInfo = true },
            onOpenDiagnostics: {},
            onAudioChanged: {},
            onRefreshAudioPipeline: {},
            onRefreshSkipPlan: {},
            onSkipIntro: {},
            onSkipOutro: {},
            onStateChanged: {}
        )
        XCTAssertEqual(moreMenu.title, "更多")
        XCTAssertEqual(moreMenu.children.map(\.title), [
            "音频与同步", "片头片尾", "逐帧与 A-B 循环", "睡眠定时", "显示播放信息", "播放与音频诊断…",
        ])
        let audioMenu = try XCTUnwrap(moreMenu.children.compactMap { $0 as? UIMenu }.first { $0.title == "音频与同步" })
        XCTAssertTrue(audioMenu.children.map(\.title).contains { $0.contains("音画同步偏移") })
        XCTAssertTrue(audioMenu.children.map(\.title).contains { $0.contains("空间音频") })
        XCTAssertTrue(audioMenu.children.compactMap { $0 as? UIMenu }.flatMap(\.children).compactMap { $0 as? UIAction }.contains { $0.title == "刷新音频管线（无声自救）" })
        XCTAssertTrue(audioMenu.children.compactMap { $0 as? UIMenu }.flatMap(\.children).compactMap { $0 as? UIAction }.contains { $0.identifier == .init("doki.tv.audio.loudness") })
        XCTAssertTrue(audioMenu.children.compactMap { $0 as? UIMenu }.flatMap(\.children).compactMap { $0 as? UIAction }.contains { $0.identifier == .init("doki.tv.audio.protect-multichannel") })
        let skipMenu = try XCTUnwrap(moreMenu.children.compactMap { $0 as? UIMenu }.first { $0.title == "片头片尾" })
        XCTAssertTrue(skipMenu.children.contains { $0.title.hasPrefix("跳过片头") })
        XCTAssertTrue(skipMenu.children.contains { $0.title.hasPrefix("跳过片尾") || $0.title.hasPrefix("快进片尾") })
        let sleepMenu = try XCTUnwrap(moreMenu.children.compactMap { $0 as? UIMenu }.first { $0.title == "睡眠定时" })
        XCTAssertEqual(sleepMenu.children.compactMap { $0 as? UIAction }.count, SleepTimerOption.allOptions.count)
        let playbackInfoAction = try XCTUnwrap(moreMenu.children.compactMap { $0 as? UIAction }.first { $0.title == "显示播放信息" })
        XCTAssertEqual(playbackInfoAction.state, .off)
        UIControl().sendAction(playbackInfoAction)
        XCTAssertTrue(toggledPlaybackInfo)

        var pictureToggled = false
        let pictureMenu = PlayerEnhanceMenu(
            store: enhanceStore,
            platform: .tvOS,
            keepsMenuPresented: false,
            includeSplitCompare: false,
            onChanged: {},
            title: "画面 · 适应",
            includePictureControls: true,
            pictureFill: false,
            onTogglePicture: { pictureToggled = true }
        ).make()
        XCTAssertEqual(pictureMenu.title, "画面 · 适应")
        let aspectMenu = try XCTUnwrap(pictureMenu.children.compactMap { $0 as? UIMenu }.first { $0.title == "画面比例" })
        let fit = try XCTUnwrap(aspectMenu.children.compactMap { $0 as? UIAction }.first { $0.title == "适应屏幕" })
        let fill = try XCTUnwrap(aspectMenu.children.compactMap { $0 as? UIAction }.first { $0.title == "填充全屏" })
        XCTAssertEqual(fit.state, .on)
        XCTAssertEqual(fill.state, .off)
        XCTAssertFalse(fit.attributes.contains(.keepsMenuPresented))
        UIControl().sendAction(fill)
        XCTAssertTrue(pictureToggled)
    }

    func testNativePlayerPanelsAndMenusInstantiateCleanly() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "doki.overlays.\(UUID().uuidString)")!)
        model.usesFixtures = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        let episodes = model.episodes(for: subject)
        let episode = try XCTUnwrap(episodes.first)

        let episodesData = TVPlayerEpisodesPanelData(
            model: model,
            subject: subject,
            episodes: episodes,
            currentEpisodeID: episode.id,
            previousEpisode: nil,
            nextEpisode: episodes.dropFirst().first,
            onSelectEpisode: { _ in }
        )
        XCTAssertNotNil(UIHostingController(rootView: TVPlayerEpisodesPanel(data: episodesData)).view)
        XCTAssertNotNil(TVPlayerEpisodesPanelHost(rootView: TVPlayerEpisodesPanel(data: episodesData)).view)
        let chaptersData = TVPlayerChaptersPanelData(
            items: [
                TVPlayerChapterItem(id: "intro", title: "片头", startTime: 0, endTime: 90),
                TVPlayerChapterItem(id: "outro", title: "片尾", startTime: 1200, endTime: 1380),
            ],
            onSelect: { _ in }
        )
        XCTAssertNotNil(UIHostingController(rootView: TVPlayerChaptersPanel(data: chaptersData)).view)
        XCTAssertNotNil(TVPlayerChaptersPanelHost(rootView: TVPlayerChaptersPanel(data: chaptersData)).view)

        let snapshot = PlayerEpisodeInfoSnapshot(
            id: episode.id,
            subjectTitle: subject.title,
            episodeLine: "第 \(episode.number) 话",
            synopsis: "简介",
            workSynopsis: "",
            metadata: "2026 · 24 分钟",
            artworkAsset: nil,
            artworkURL: nil,
            accentHex: subject.accentHex,
            totalEpisodes: episodes.count,
            nextSubtitle: nil,
            canNext: true
        )
        XCTAssertNotNil(UIHostingController(rootView: PlayerEpisodeInfoPanel(snapshot: snapshot, onRestart: {}, onNext: {})).view)

        let audioCoordinator = TVAudioSessionCoordinator()
        let playerModel = PlayerViewModel()
        XCTAssertNotNil(UIHostingController(rootView: TVPlayerPlaybackInfoHUD(
            model: model,
            playerModel: playerModel,
            audioCoordinator: audioCoordinator,
            sourceName: "演示源",
            danmakuStatus: "弹幕已加载"
        )).view)
        XCTAssertNotNil(UIHostingController(rootView: TVPlayerDiagnosticsSheet(
            playerModel: playerModel,
            audioCoordinator: audioCoordinator,
            displayTitle: subject.title,
            episodeLine: "第 \(episode.number) 话",
            sourceName: "演示源",
            danmakuStatus: "弹幕已加载",
            enhanceSummary: "已关闭",
            transportSummary: "原生直连",
            onRefreshAudio: {}
        )).view)
    }

    func testEpisodeInfoHostDetectsDetachedOrDismissedContainer() {
        let snapshot = PlayerEpisodeInfoSnapshot(
            id: "ep-1",
            subjectTitle: "星海邮差",
            episodeLine: "第 1 话 · 第一话",
            synopsis: "简介",
            workSynopsis: "作品简介",
            metadata: "2026",
            artworkAsset: nil,
            artworkURL: nil,
            accentHex: "4F86F7",
            totalEpisodes: 12,
            nextSubtitle: nil,
            canNext: false
        )
        let host = PlayerEpisodeInfoPanelHost(
            rootView: PlayerEpisodeInfoPanel(snapshot: snapshot, onRestart: {}, onNext: {})
        )
        let playerVC = AVPlayerViewController()
        // Unmounted host is not visible inside an open Info Panel container.
        XCTAssertFalse(host.isInfoPanelContainerStillVisible(in: playerVC))

        var detachedCount = 0
        host.onDetachedFromParent = { detachedCount += 1 }
        host.willMove(toParent: nil)
        XCTAssertEqual(detachedCount, 1)
    }

    @MainActor
    func testTVDisplayCriteriaCoordinatorAndMenus() async {
        let suite = "com.doki.tv.enhance.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        let coord = TVDisplayCriteriaCoordinator()
        let vc = AVPlayerViewController()
        let player = AVPlayer()

        coord.update(
            controller: vc,
            player: player,
            matchContentFrameRate: true,
            matchDynamicRangeHDROnly: true,
            isSourceHDR: false,
            enhancementRequest: nil
        )
        XCTAssertFalse(vc.appliesPreferredDisplayCriteriaAutomatically)

        var desc: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: kCMVideoCodecType_HEVC,
            width: 1920,
            height: 1080,
            extensions: nil,
            formatDescriptionOut: &desc
        )
        coord.update(
            controller: vc,
            player: player,
            matchContentFrameRate: true,
            matchDynamicRangeHDROnly: false,
            isSourceHDR: false,
            enhancementRequest: desc.map { (rate: 60.0, format: $0) }
        )
        XCTAssertFalse(vc.appliesPreferredDisplayCriteriaAutomatically)

        let enhance = VideoEnhancementStore(defaults: defaults)
        enhance.sdrToHDR = true
        enhance.hdrStrength = .high
        enhance.debandingEnabled = true
        enhance.colorStyle = .animePop
        XCTAssertTrue(enhance.hasAnyRequestedEnhancement)

        let menu = PlayerEnhanceMenu(
            store: enhance,
            platform: .tvOS,
            keepsMenuPresented: false,
            includeSplitCompare: false,
            onChanged: {},
            title: "画面 · 填充",
            includePictureControls: true,
            pictureFill: true,
            onTogglePicture: {}
        ).make()
        XCTAssertEqual(menu.title, "画面 · 填充")
        XCTAssertEqual(menu.identifier, UIMenu.Identifier("doki.player.enhance"))
        XCTAssertNotNil(menu.children.compactMap { $0 as? UIMenu }.first { $0.title == "画质档位" })
        XCTAssertNotNil(menu.children.compactMap { $0 as? UIMenu }.first { $0.title == "画面对比" })

        guard let subject = model.library.subjects.first(where: { !$0.isRealCatalog }),
              let episode = model.library.episodes(for: subject).first else {
            XCTFail("demo library subject required")
            return
        }
        let route = PlaybackRoute(subject: subject, episode: episode, sourceID: "demo", startAtSeconds: 10)
        let more = TVPlayerSettingsMenus.moreMenu(
            model: model,
            playerModel: PlayerViewModel(),
            skipCoordinator: PlayerSkipCoordinator(),
            audioStore: AudioEnhancementStore(defaults: defaults),
            route: route,
            hasNextEpisode: false,
            showsPlaybackInfo: true,
            onTogglePlaybackInfo: {},
            onOpenDiagnostics: {},
            onAudioChanged: {},
            onRefreshAudioPipeline: {},
            onRefreshSkipPlan: {},
            onSkipIntro: {},
            onSkipOutro: {},
            onStateChanged: {}
        )
        XCTAssertEqual(more.children.compactMap { $0 as? UIAction }.first { $0.title == "显示播放信息" }?.state, .on)
        coord.teardown(controller: vc)
    }

    func testInfoPanelCardsRenderVisibleBackdropInLightAndDark() throws {
        let suite = "doki.info-cards.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        let episodes = model.episodes(for: subject)
        let episode = try XCTUnwrap(episodes.first)
        let episodesData = TVPlayerEpisodesPanelData(
            model: model, subject: subject, episodes: episodes, currentEpisodeID: episode.id,
            previousEpisode: nil, nextEpisode: episodes.dropFirst().first, onSelectEpisode: { _ in }
        )
        let snapshot = PlayerEpisodeInfoSnapshot(
            id: episode.id, subjectTitle: subject.title, episodeLine: "第 \(episode.number) 话",
            synopsis: "简介", workSynopsis: "", metadata: "2026 · 24 分钟",
            artworkAsset: nil, artworkURL: nil, accentHex: subject.accentHex,
            totalEpisodes: episodes.count, nextSubtitle: nil, canNext: true
        )
        let chaptersData = TVPlayerChaptersPanelData(
            items: [
                TVPlayerChapterItem(id: "intro", title: "片头", startTime: 0, endTime: 90),
                TVPlayerChapterItem(id: "outro", title: "片尾", startTime: 1200, endTime: 1380),
            ],
            onSelect: { _ in }
        )
        for (name, style) in [("dark", UIUserInterfaceStyle.dark), ("light", UIUserInterfaceStyle.light)] {
            for (panelName, panel) in [
                ("chapters", AnyView(TVPlayerChaptersPanel(data: chaptersData))),
                ("episode", AnyView(PlayerEpisodeInfoPanel(snapshot: snapshot, onRestart: {}, onNext: {}))),
                ("episodes", AnyView(TVPlayerEpisodesPanel(data: episodesData))),
            ] {
                let container = ZStack {
                    Color.white
                    panel
                }.frame(width: 1760, height: 308)
                let vc = UIHostingController(rootView: container)
                vc.overrideUserInterfaceStyle = style
                vc.view.frame = CGRect(x: 0, y: 0, width: 1760, height: 308)
                vc.view.layoutIfNeeded()
                let renderer = UIGraphicsImageRenderer(size: vc.view.bounds.size)
                let img = renderer.image { _ in
                    vc.view.drawHierarchy(in: vc.view.bounds, afterScreenUpdates: true)
                }
                let data = try XCTUnwrap(img.pngData())
                let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
                attachment.name = "tv-info-card-\(panelName)-\(name)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    func testTVPlayerGesturePolicyHoldFastForwardDuration() {
        XCTAssertEqual(TVPlayerGesturePolicy.holdFastForwardMinimumDuration, 0.35, accuracy: 0.001)
    }
}
