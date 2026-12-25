import XCTest
import SwiftUI
import UIKit
import DokiCore
import DokiDanmaku
import DokiVideoEnhance
@testable import Doki
@testable import DokiAppCore

@MainActor
final class PlayerMenuLayoutTests: XCTestCase {
    func testPlayerEnableIsUncheckedWhenAllEpisodeSourcesAreDisabled() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "doki.menu-enable.\(UUID().uuidString)")!)
        model.usesFixtures = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        let episode = try XCTUnwrap(model.episodes(for: subject).first)
        model.danmakuPreferences.enabled = true
        for source in DanmakuSource.known { model.danmakuPreferences.setSourceEnabled(source, false) }
        let menu = PlayerDanmakuMenu(model: model, episode: episode, offsetSeconds: 0, setOffset: { _ in },
            onRefresh: {}, onSearchCandidates: {}, onChanged: {}).make()
        XCTAssertEqual(menu.children.first?.title, "本集弹幕来源已关闭")
        let common = try XCTUnwrap(menu.children.compactMap { $0 as? UIMenu }.first { $0.title == "常用" })
        let enable = try XCTUnwrap(common.children.first as? UIAction)
        XCTAssertEqual(enable.state, .off)
        XCTAssertEqual(enable.subtitle, "已关闭")
    }
    func testVisibleSubmenusRefreshTheirOwnChoicesAndKeepStableActions() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "doki.menu-refresh.\(UUID().uuidString)")!)
        func make() -> UIMenu {
            PlayerDanmakuMenu(model: model, episode: nil, offsetSeconds: 0, setOffset: { _ in },
                onRefresh: {}, onSearchCandidates: {}, onChanged: {}).make()
        }
        let oldRoot = make()
        let common = try XCTUnwrap(oldRoot.children.compactMap { $0 as? UIMenu }.first { $0.title == "常用" })
        let oldFont = try XCTUnwrap(common.children.compactMap { $0 as? UIMenu }.first { $0.title == "字号" })
        model.danmakuPreferences.fontScale = 1.30
        let newRoot = make()
        let font = PlayerMenuPresenter.refreshedMenu(oldFont, from: newRoot)
        XCTAssertEqual(font.identifier, oldFont.identifier)
        XCTAssertEqual(font.title, "字号")
        XCTAssertEqual(font.children.map(\.title), oldFont.children.map(\.title))
        XCTAssertEqual(font.children.compactMap { $0 as? UIAction }.first { $0.title == "1.30x" }?.state, .on)
        XCTAssertEqual(font.children.compactMap { $0 as? UIAction }.map(\.identifier),
                       oldFont.children.compactMap { $0 as? UIAction }.map(\.identifier))
        XCTAssertTrue(PlayerMenuPresenter.refreshedMenu(oldRoot, from: newRoot) === newRoot)

        let more = try XCTUnwrap(oldRoot.children.compactMap { $0 as? UIMenu }.first { $0.title == "更多显示" })
        let stroke = try XCTUnwrap(more.children.compactMap { $0 as? UIMenu }.first { $0.title == "描边" })
        XCTAssertEqual(PlayerMenuPresenter.refreshedMenu(stroke, from: newRoot).title, "描边")
        let removed = UIMenu(title: "已删除候选", identifier: .init("removed"), children: [UIAction(title: "过期操作") { _ in }])
        XCTAssertTrue(PlayerMenuPresenter.refreshedMenu(removed, from: newRoot).children.isEmpty)
    }

    func testLongInlineListRemainsInOneSectionWithOriginalActionsAndSelection() {
        let actions = (1...137).map { number in
            UIAction(title: "第 \(number) 话", state: number == 73 ? .on : .off) { _ in }
        }
        actions[0].attributes = .disabled
        actions[136].attributes = .destructive
        let root = UIMenu(title: "剧集", children: [UIMenu(title: "选集", options: .displayInline, children: actions)])
        let sections = PlayerMenuLayout.sections(root)
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].elements.count, 137)
        XCTAssertEqual(sections[0].title, "选集")
        for (element, original) in zip(sections[0].elements, actions) { XCTAssertTrue(element === original) }
        XCTAssertEqual((sections[0].elements[72] as? UIAction)?.state, .on)
    }

    func testHiddenActionsAreExcludedAndRealOptionMenusRemainNavigable() {
        let hidden = UIAction(title: "隐藏", attributes: .hidden) { _ in }
        let choice = UIMenu(title: "字号", children: [UIAction(title: "1.30x", state: .on) { _ in }])
        let sections = PlayerMenuLayout.sections(UIMenu(title: "弹幕", children: [hidden, choice]))
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].elements.count, 1)
        XCTAssertTrue(sections[0].elements[0] === choice)
    }

    func testDanmakuRootKeepsCommonControlsShallowAndMatchingSeparate() {
        let model = AppModel(defaults: UserDefaults(suiteName: "doki.menu-ux.\(UUID().uuidString)")!)
        let menu = PlayerDanmakuMenu(
            model: model,
            episode: nil,
            offsetSeconds: 0,
            setOffset: { _ in },
            onRefresh: {},
            onSearchCandidates: {},
            onChanged: {}
        ).make()
        let titles = menu.children.map(\.title)
        XCTAssertTrue(titles.contains("常用"))
        XCTAssertTrue(titles.contains("更多显示"))
        let common = menu.children.compactMap { $0 as? UIMenu }.first { $0.title == "常用" }
        XCTAssertEqual(common?.children.map(\.title),
                       ["启用弹幕", "一键预设", "字号", "不透明度", "密度", "显示区域"])
        let more = menu.children.compactMap { $0 as? UIMenu }.first { $0.title == "更多显示" }
        XCTAssertNotEqual(more?.options.contains(.displayInline), true)
        XCTAssertEqual(more?.children.map(\.title),
                       ["速度", "轨道行距", "描边", "字重", "彩色弹幕", "防挡底部字幕", "显示模式"])
    }
}

extension PlayerMenuLayoutTests {
    func testSourceMenuUsesStableIdentifiersAndPreservesAuditSubmenu() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "doki.source-menu-ids.\(UUID().uuidString)")!)
        model.usesFixtures = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        let episode = try XCTUnwrap(model.episodes(for: subject).first)
        model.sourceAuditKey = "\(subject.id)|\(episode.id)|1"
        let sourceMenu = PlayerSourceMenu()
        let menu = sourceMenu.menu(
            model: model,
            subject: subject,
            episode: episode,
            currentSourceID: "current",

            keepsMenuPresented: true,
            keepsMenuPresentedOnResolve: true,
            onResolved: { _ in }
        )

        XCTAssertEqual(menu.identifier, UIMenu.Identifier("doki.player.source"))
        let audit = menu.children.compactMap { $0 as? UIMenu }.first { $0.title == "本集检测" }
        XCTAssertNotNil(audit)
        XCTAssertEqual(audit?.identifier, UIMenu.Identifier("doki.source.menu.audit"))
        let refresh = audit?.children.compactMap { $0 as? UIAction }.first { $0.title == "重新检测本集" }
        XCTAssertEqual(refresh?.identifier, UIAction.Identifier("doki.source.audit.refresh"))
        XCTAssertTrue(refresh?.attributes.contains(.keepsMenuPresented) == true)
    }

    func testDanmakuMenuIdentifiersAreUniqueAndUnmapDismissesMenu() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "doki.danmaku-ids.\(UUID().uuidString)")!)
        model.usesFixtures = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        let episode = try XCTUnwrap(model.episodes(for: subject).first)
        model.danmakuMappings[episode.id] = DanmakuMapping(
            episodeID: episode.id,
            danmakuEpisodeID: "9001",
            title: "Fixture Episode",
            revision: 1,
            confirmed: true,
            provenance: "test"
        )
        model.danmakuErrors[episode.id] = "网络超时"
        let menu = PlayerDanmakuMenu(
            model: model,
            episode: episode,
            offsetSeconds: 0,
            setOffset: { _ in },
            onRefresh: {},
            onSearchCandidates: {},
            onChanged: {}
        ).make()

        var actionIDs: [String] = []
        var menuIDs: [String] = []
        var matching: UIMenu?
        func collect(_ current: UIMenu) {
            if current.title == "更改匹配" { matching = current }
            menuIDs.append(current.identifier.rawValue)
            for element in current.children {
                if let child = element as? UIMenu {
                    collect(child)
                } else if let action = element as? UIAction {
                    actionIDs.append(action.identifier.rawValue)
                }
            }
        }
        collect(menu)
        XCTAssertEqual(actionIDs.count, Set(actionIDs).count, "All danmaku action identifiers must be unique")
        XCTAssertEqual(menuIDs.count, Set(menuIDs).count, "All danmaku menu identifiers must be unique")

        XCTAssertNotNil(matching)
        let clear = matching?.children.compactMap { $0 as? UIAction }.first { $0.title == "取消弹幕匹配" }
        XCTAssertNotNil(clear)
        XCTAssertFalse(clear?.attributes.contains(.keepsMenuPresented) ?? true,
                       "Clearing mapping removes the matching submenu so the action must dismiss instead of blanking")
    }

    func testSourceMenuCoalescesRapidBackgroundProbeUpdates() throws {
        let base = Date(timeIntervalSince1970: 1_000)
        // Explicit user-driven menus always apply immediately without coalescing.
        XCTAssertNil(PlayerMenuPresenter.coalesceDelay(for: "danmaku", lastAppliedAt: base, now: base.addingTimeInterval(0.05)))
        XCTAssertNil(PlayerMenuPresenter.coalesceDelay(for: "speed", lastAppliedAt: base, now: base.addingTimeInterval(0.05)))

        // First source update after interval applies immediately; burst updates within 400ms coalesce.
        XCTAssertNil(PlayerMenuPresenter.coalesceDelay(for: "source", lastAppliedAt: base, now: base.addingTimeInterval(0.5)))
        let delay = PlayerMenuPresenter.coalesceDelay(for: "source", lastAppliedAt: base, now: base.addingTimeInterval(0.10))
        XCTAssertEqual(try XCTUnwrap(delay), PlayerMenuPresenter.sourceUpdateCoalesceInterval - 0.10, accuracy: 0.001)
    }

    func testSubmenuEscapePopBridgePopsWithoutDismissingModalSheet() throws {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let presenter = UIViewController()
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let root = UIViewController()
        let nav = UINavigationController(rootViewController: root)
        presenter.present(nav, animated: false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))

        var poppedByHandler = false
        let submenu = UIHostingController(rootView: Text("Submenu").dokiSubmenuEscapePop(isActive: true) {
            poppedByHandler = true
            nav.popViewController(animated: false)
        })
        nav.pushViewController(submenu, animated: false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))

        XCTAssertTrue(nav.isModalInPresentation, "Pushed submenu must disable modal sheet dismissal")
        let escapeOnTop = submenu.keyCommands?.first { $0.input == UIKeyCommand.inputEscape }
        XCTAssertNotNil(escapeOnTop, "Pushed topViewController must register inputEscape key command")
        XCTAssertTrue(escapeOnTop?.wantsPriorityOverSystemBehavior == true)

        submenu.dokiHandleSubmenuEscape(escapeOnTop)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))

        XCTAssertTrue(poppedByHandler, "Escape handler must invoke onBack callback instead of dismissing sheet")
        XCTAssertEqual(nav.viewControllers.count, 1, "Navigation controller must pop back to root view controller")
        XCTAssertNotNil(nav.presentingViewController, "Modal sheet itself must stay presented")
        XCTAssertFalse(nav.isModalInPresentation, "Returning to sheet root must restore modal dismissal")
        XCTAssertFalse(nav.keyCommands?.contains(where: { $0.input == UIKeyCommand.inputEscape }) == true,
                       "Root view controller must not retain Escape override after popping")
    }

    func testSourceMenuMarksSwitchingTargetAddsCancelAndPreservesActiveResolveOnDismiss() async throws {
        let suite = "doki.source-switch-menu.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.onlineSource = OnlineSourceClient(http: DirectHTTP { _, _ in
            try await Task.sleep(for: .milliseconds(120))
            throw DirectServiceError("测试源不可用")
        })
        let subject = try JSONDecoder().decode(
            CatalogSubject.self,
            from: Data(#"{"id":501,"type":2,"name":"Switch menu test"}"#.utf8)
        ).subject()
        let episode = Episode(
            id: "bgm-ep-501", bgmEpisodeId: 501, subjectID: subject.id,
            number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440,
            airDate: nil, availability: .unavailable
        )
        let ruleA = try JSONDecoder().decode(
            OnlineSourceRule.self,
            from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"源A","searchConfig":{"searchUrl":"https://a.example/s?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8)
        )
        let ruleB = try JSONDecoder().decode(
            OnlineSourceRule.self,
            from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"源B","searchConfig":{"searchUrl":"https://b.example/s?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8)
        )
        let workA = OnlineSourceSubject(id: "wa", name: "Switch menu test", url: URL(string: "https://a.example/show")!, sourceID: ruleA.id)
        let workB = OnlineSourceSubject(id: "wb", name: "Switch menu test", url: URL(string: "https://b.example/show")!, sourceID: ruleB.id)
        let epA1 = OnlineSourceEpisode(id: "a-1", number: 1, title: "第1话", channel: "主线", url: URL(string: "https://a.example/1")!, channelID: "a")
        let epA2 = OnlineSourceEpisode(id: "a-2", number: 1, title: "第1话", channel: "备线", url: URL(string: "https://a.example/2")!, channelID: "b")
        let epB1 = OnlineSourceEpisode(id: "b-1", number: 1, title: "第1话", channel: "主线", url: URL(string: "https://b.example/1")!, channelID: "a")
        let verdict = SourceTitleVerdict(confidence: .definite, reasons: [], matchedName: "Switch menu test", pageSeasons: [], ownSeasons: [], pagePart: nil, ownPart: nil)
        model.onlineRules = [ruleA, ruleB]
        model.sourceAuditKey = "\(subject.id)|\(episode.id)|1"
        model.episodeSourceChecks = [
            ruleA.id: .init(ruleID: ruleA.id, status: .ready, candidate: .init(rule: ruleA, subject: workA, episode: epA1), episodes: [epA1, epA2], matches: [.init(rule: ruleA, subject: workA, titleVerdict: verdict, episodeMapping: .init(), episodes: [epA1, epA2], searchKeyword: "Switch menu test", pageAttempted: true)]),
            ruleB.id: .init(ruleID: ruleB.id, status: .ready, candidate: .init(rule: ruleB, subject: workB, episode: epB1), episodes: [epB1], matches: [.init(rule: ruleB, subject: workB, titleVerdict: verdict, episodeMapping: .init(), episodes: [epB1], searchKeyword: "Switch menu test", pageAttempted: true)]),
        ]

        let sourceMenu = PlayerSourceMenu()
        var cancelTapped = false
        let markedRoot = sourceMenu.menu(
            model: model,
            subject: subject,
            episode: episode,
            currentSourceID: "b-1",
            keepsMenuPresented: true,
            keepsMenuPresentedOnResolve: false,
            switchingTarget: (ruleID: ruleA.id, sourceID: epA2.id, sourceName: ruleA.name),
            isCurrentPlaybackActive: { true },
            onCancelSwitch: { cancelTapped = true },
            onResolved: { _ in }
        )
        let cancelAction = try XCTUnwrap(
            markedRoot.children.compactMap { $0 as? UIAction }.first { $0.identifier == UIAction.Identifier("doki.source.action.cancelSwitch") }
        )
        XCTAssertEqual(cancelAction.title, "取消切换到「源A」")
        UIControl().sendAction(cancelAction)
        XCTAssertTrue(cancelTapped)

        let readyGroup = try XCTUnwrap(markedRoot.children.compactMap { $0 as? UIMenu }.first { $0.title == "本集可用（2）" })
        let ruleAMenu = try XCTUnwrap(readyGroup.children.compactMap { $0 as? UIMenu }.first { $0.identifier == UIMenu.Identifier("doki.source.rule.\(ruleA.id)") })
        XCTAssertEqual(ruleAMenu.subtitle, "正在切换…")

        let ruleAChildren = sourceMenu.openRuleForTesting(
            ruleA, model: model, subject: subject, episode: episode,
            currentSourceID: "b-1", keepsMenuPresented: true, keepsMenuPresentedOnResolve: false,
            switchingTarget: (ruleID: ruleA.id, sourceID: epA2.id, sourceName: ruleA.name),
            isCurrentPlaybackActive: { true }, onResolved: { _ in }
        )
        let quick = try XCTUnwrap(ruleAChildren.compactMap { $0 as? UIMenu }.first { $0.title == "本集线路" })
        let switchingQuick = try XCTUnwrap(quick.children.compactMap { $0 as? UIAction }.last)
        XCTAssertTrue(switchingQuick.attributes.contains(.disabled))
        XCTAssertEqual(switchingQuick.subtitle, "正在切换至此线路…")

        // Now verify background resolve when keepsMenuPresentedOnResolve == false.
        var startedRuleID: String?
        var failedMessage: String?
        let unlockedChildren = sourceMenu.openRuleForTesting(
            ruleA, model: model, subject: subject, episode: episode,
            currentSourceID: "b-1", keepsMenuPresented: true, keepsMenuPresentedOnResolve: false,
            isCurrentPlaybackActive: { true },
            onResolveStarted: { rule, _ in startedRuleID = rule.id },
            onResolveFailed: { _, message in failedMessage = message },
            onResolved: { _ in }
        )
        let unlockedQuick = try XCTUnwrap(unlockedChildren.compactMap { $0 as? UIMenu }.first { $0.title == "本集线路" })
        let targetAction = try XCTUnwrap(unlockedQuick.children.compactMap { $0 as? UIAction }.last)
        XCTAssertFalse(targetAction.attributes.contains(.disabled))
        UIControl().sendAction(targetAction)

        XCTAssertEqual(startedRuleID, ruleA.id)
        XCTAssertTrue(sourceMenu.isResolving)
        // Dismissing menu or browsing ruleB must NOT cancel background playback resolve.
        sourceMenu.cancelResolveIfNeeded()
        XCTAssertTrue(sourceMenu.isResolving)
        _ = sourceMenu.openRuleForTesting(
            ruleB, model: model, subject: subject, episode: episode,
            currentSourceID: "b-1", keepsMenuPresented: true, keepsMenuPresentedOnResolve: false,
            isCurrentPlaybackActive: { true },
            onResolveStarted: { rule, _ in startedRuleID = rule.id },
            onResolveFailed: { _, message in failedMessage = message },
            onResolved: { _ in }
        )
        XCTAssertTrue(sourceMenu.isResolving)

        for _ in 0..<40 where failedMessage == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(failedMessage, "视频暂时播不了")
        XCTAssertFalse(sourceMenu.isResolving)
    }

    func testPlayerSourceMenuExternalSelectLineCallbackRespectsContinuePosition() throws {
        let suite = "doki.source-external-select.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        let subject = try JSONDecoder().decode(
            CatalogSubject.self,
            from: Data(#"{"id":601,"type":2,"name":"External select test"}"#.utf8)
        ).subject()
        let episode = Episode(
            id: "bgm-ep-601", bgmEpisodeId: 601, subjectID: subject.id,
            number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440,
            airDate: nil, availability: .unavailable
        )
        let rule = try JSONDecoder().decode(
            OnlineSourceRule.self,
            from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"外部选线测试源","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8)
        )
        let work = OnlineSourceSubject(
            id: "work", name: "External select test",
            url: URL(string: "https://source.example/show")!, sourceID: rule.id
        )
        let episodes: [OnlineSourceEpisode] = [
            .init(id: "main-1", number: 1, title: "第1话", channel: "主线", url: URL(string: "https://source.example/main/1")!, channelID: "main"),
            .init(id: "alt-1", number: 1, title: "第1话", channel: "备线", url: URL(string: "https://source.example/alt/1")!, channelID: "alt"),
        ]
        let verdict = SourceTitleVerdict(
            confidence: .definite, reasons: ["一致"], matchedName: work.name,
            pageSeasons: [], ownSeasons: [], pagePart: nil, ownPart: nil
        )
        model.onlineRules = [rule]
        model.sourceAuditKey = subject.id + "|" + episode.id + "|1"
        model.episodeSourceChecks[rule.id] = .init(
            ruleID: rule.id, status: .ready, probe: .init(height: 1080),
            candidate: .init(rule: rule, subject: work, episode: episodes[0]),
            episodes: episodes,
            matches: [.init(rule: rule, subject: work, titleVerdict: verdict, episodeMapping: .init(), episodes: episodes, searchKeyword: "External select test", pageAttempted: true)]
        )
        let sourceMenu = PlayerSourceMenu()
        var selected: [(ruleID: String, episodeID: String, confirmedCount: Int, continuePosition: Bool)] = []
        func openChildren() -> [UIMenuElement] {
            sourceMenu.openRuleForTesting(
                rule, model: model, subject: subject, episode: episode,
                currentSourceID: "main-1",
                keepsMenuPresented: true,
                keepsMenuPresentedOnResolve: false,
                onSelectLine: { rule, _, item, confirmed, continuePosition in
                    selected.append((rule.id, item.id, confirmed.count, continuePosition))
                }
            )
        }
        let children = openChildren()
        let quick = try XCTUnwrap(children.compactMap { $0 as? UIMenu }.first { $0.title == "本集线路" })
        let quickActions = quick.children.compactMap { $0 as? UIAction }
        let altAction = try XCTUnwrap(quickActions.first { $0.title == "备线 · 第1话" })
        XCTAssertFalse(altAction.attributes.contains(.keepsMenuPresented))
        UIControl().sendAction(altAction)
        XCTAssertEqual(selected.count, 1)
        XCTAssertEqual(selected.last?.ruleID, rule.id)
        XCTAssertEqual(selected.last?.episodeID, "alt-1")
        XCTAssertEqual(selected.last?.confirmedCount, 2)
        XCTAssertEqual(selected.last?.continuePosition, true)

        let toggle = try XCTUnwrap(children.compactMap { $0 as? UIAction }.first { $0.title == "沿用当前进度" })
        UIControl().sendAction(toggle)
        let childrenAfterToggle = openChildren()
        let quickAfterToggle = try XCTUnwrap(childrenAfterToggle.compactMap { $0 as? UIMenu }.first { $0.title == "本集线路" })
        let altActionAfterToggle = try XCTUnwrap(quickAfterToggle.children.compactMap { $0 as? UIAction }.first { $0.title == "备线 · 第1话" })
        UIControl().sendAction(altActionAfterToggle)
        XCTAssertEqual(selected.count, 2)
        XCTAssertEqual(selected.last?.continuePosition, false)
    }

    func testEnhanceMenuStructureSelectionRefreshAndSettingsRender() throws {
        let suite = "doki.tv.enhance-menu.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VideoEnhancementStore(defaults: defaults)
        var changedCount = 0

        func makeMenu() -> UIMenu {
            PlayerEnhanceMenu(
                store: store,
                platform: .tvOS,
                keepsMenuPresented: true,
                includeSplitCompare: false,
                onChanged: { changedCount += 1 }
            ).make()
        }

        let offMenu = makeMenu()
        XCTAssertEqual(offMenu.identifier, UIMenu.Identifier("doki.player.enhance"))
        let presetSection = try XCTUnwrap(offMenu.children.compactMap { $0 as? UIMenu }.first { $0.title == "画质档位" })
        let presetActions = presetSection.children.compactMap { $0 as? UIAction }
        XCTAssertEqual(presetActions.count, VideoEnhancementPreset.allCases.count)
        XCTAssertEqual(presetActions.first?.state, .on) // .off selected initially
        XCTAssertTrue(presetActions.allSatisfy { $0.attributes.contains(.keepsMenuPresented) })
        // Compare section hidden when off
        XCTAssertNil(offMenu.children.compactMap { $0 as? UIMenu }.first { $0.title == "画面对比" })

        // Switch preset to .retroRestore (last case) -> menu refreshes cleanly and exposes original-compare toggle
        store.preset = .retroRestore
        let retroMenu = makeMenu()
        let refreshed = PlayerMenuPresenter.refreshedMenu(offMenu, from: retroMenu)
        XCTAssertEqual(refreshed.identifier, offMenu.identifier)
        let retroPresets = try XCTUnwrap(refreshed.children.compactMap { $0 as? UIMenu }.first { $0.title == "画质档位" })
        let retroAction = try XCTUnwrap(retroPresets.children.compactMap { $0 as? UIAction }.last)
        XCTAssertEqual(retroAction.state, .on)
        XCTAssertNotNil(refreshed.children.compactMap { $0 as? UIMenu }.first { $0.title == "画面对比" })

        // Verify tvOS PlaybackPreferencesSettingsView renders with the new device-local enhancement group
        let sharedStore = VideoEnhancementStore.shared
        let prevPreset = sharedStore.preset
        let prevHDR = sharedStore.sdrToHDR
        defer {
            sharedStore.preset = prevPreset
            sharedStore.sdrToHDR = prevHDR
        }
        sharedStore.preset = .clarity
        sharedStore.sdrToHDR = true
        let model = AppModel(defaults: defaults)
        for (name, style) in [("dark", UIUserInterfaceStyle.dark), ("light", UIUserInterfaceStyle.light)] {
            let vc = UIHostingController(rootView: PlaybackPreferencesSettingsView(model: model))
            vc.overrideUserInterfaceStyle = style
            vc.view.frame = CGRect(x: 0, y: 0, width: 1920, height: 1920)
            vc.view.layoutIfNeeded()
            let renderer = UIGraphicsImageRenderer(size: vc.view.bounds.size)
            let img = renderer.image { _ in
                vc.view.drawHierarchy(in: vc.view.bounds, afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(img.pngData())
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "tv-settings-enhance-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertEqual(changedCount, 0)
    }

    func testTVTransportDanmakuMenuCarriesTitleAndDismissesOnSelect() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "doki.menu-tv.\(UUID().uuidString)")!)
        model.usesFixtures = true
        model.danmakuPreferences.enabled = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        let episode = try XCTUnwrap(model.episodes(for: subject).first)
        let menu = PlayerDanmakuMenu(
            model: model,
            episode: episode,
            offsetSeconds: 0,
            setOffset: { _ in },
            onRefresh: {},
            onSearchCandidates: {},
            onChanged: {},
            keepsMenuPresented: false
        ).make(title: "弹幕 · 开")
        XCTAssertEqual(menu.title, "弹幕 · 开")
        let common = try XCTUnwrap(menu.children.compactMap { $0 as? UIMenu }.first { $0.title == "常用" })
        let enable = try XCTUnwrap(common.children.first as? UIAction)
        XCTAssertEqual(enable.title, "启用弹幕")
        XCTAssertEqual(enable.state, .on)
        XCTAssertFalse(enable.attributes.contains(.keepsMenuPresented),
                       "tvOS transport-bar menus dismiss after selection so titles and checks refresh in place")
        let keep = PlayerDanmakuMenu(
            model: model,
            episode: episode,
            offsetSeconds: 0,
            setOffset: { _ in },
            onRefresh: {},
            onSearchCandidates: {},
            onChanged: {}
        ).make()
        let keepCommon = try XCTUnwrap(keep.children.compactMap { $0 as? UIMenu }.first { $0.title == "常用" })
        XCTAssertTrue((keepCommon.children.first as? UIAction)?.attributes.contains(.keepsMenuPresented) == true,
                      "Default keepsMenuPresented stays true for iOS/inline menus")
    }
}
