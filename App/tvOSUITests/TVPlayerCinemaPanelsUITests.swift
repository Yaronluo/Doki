import XCTest

@MainActor
final class TVPlayerCinemaPanelsUITests: XCTestCase {
    private static let toolbarPrefixes = ["选集", "下一集", "换源", "弹幕", "画面", "播放速度", "更多"]

    func testCinemaToolbarMenusAndInfoPanelTabsDark() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-source-panel-data", "--demo-enable-danmaku", "--demo-start-at", "60",
            "--demo-reset-progress", "--demo-dark",
        ]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let clock = app.staticTexts["player-clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 15), app.debugDescription)

        // 1. Native transport bar: 选集 / 下一集 / 换源 / 弹幕 / 画面 / 播放速度 / 更多.
        ensureToolbarVisible(app)
        var labels: [String] = app.cells.allElementsBoundByIndex.map(\.label)
        for _ in 0..<3 {
            if Self.toolbarPrefixes.allSatisfy({ prefix in labels.contains { $0.hasPrefix(prefix) } }) { break }
            ensureToolbarVisible(app)
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.25)
            labels = app.cells.allElementsBoundByIndex.map(\.label)
        }
        for prefix in Self.toolbarPrefixes {
            XCTAssertTrue(labels.contains { $0.hasPrefix(prefix) },
                          "Missing toolbar item \(prefix); labels=\(labels)")
        }
        capture(app, "tv-player-toolbar-native-menus")

        // 2. 选集 menu lists episodes with current checkmark.
        openToolbarMenu(app, prefix: "选集")
        XCTAssertTrue(menuItem(app, containing: "第 1 话").waitForExistence(timeout: 6), app.debugDescription)
        capture(app, "tv-player-episodes-menu")
        dismissMenu(app)
        XCTAssertTrue(clock.exists)

        // 3. 换源 uses the shared PlayerSourceMenu hierarchy (matching preparation).
        openToolbarMenu(app, prefix: "换源")
        XCTAssertTrue(menuItem(app, containing: "重新查找").waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(menuItem(app, containing: "测试片源（自造）").waitForExistence(timeout: 8), app.debugDescription)
        capture(app, "tv-player-source-menu")
        dismissMenu(app)
        XCTAssertTrue(clock.exists)

        // 4. 弹幕 menu exposes common controls.
        openToolbarMenu(app, prefix: "弹幕")
        XCTAssertTrue(menuItem(app, containing: "启用弹幕").waitForExistence(timeout: 6), app.debugDescription)
        capture(app, "tv-player-danmaku-menu")
        dismissMenu(app)
        XCTAssertTrue(clock.exists)

        // 5. 画面 menu includes native aspect submenu and updates bar title in place.
        openToolbarMenu(app, prefix: "画面")
        XCTAssertTrue(menuItem(app, containing: "画面比例").waitForExistence(timeout: 6), app.debugDescription)
        capture(app, "tv-player-picture-menu")
        XCTAssertTrue(selectMenuItem(app, containing: "画面比例"), app.debugDescription)
        XCTAssertTrue(menuItem(app, containing: "填充全屏").waitForExistence(timeout: 6), app.debugDescription)
        capture(app, "tv-player-picture-aspect-submenu")
        XCTAssertTrue(selectMenuItem(app, containing: "填充全屏"), app.debugDescription)
        XCTAssertTrue(toolbarCell(app, prefix: "画面 · 填充").waitForExistence(timeout: 6), app.debugDescription)
        capture(app, "tv-player-picture-fill-applied")

        openToolbarMenu(app, prefix: "画面")
        XCTAssertTrue(selectMenuItem(app, containing: "画面比例"), app.debugDescription)
        XCTAssertTrue(selectMenuItem(app, containing: "适应屏幕"), app.debugDescription)
        XCTAssertTrue(toolbarCell(app, prefix: "画面 · 适应").waitForExistence(timeout: 6), app.debugDescription)

        // 6. 播放速度 carries the current value in its title.
        openToolbarMenu(app, prefix: "播放速度")
        XCTAssertTrue(menuItem(app, containing: "1.25×").waitForExistence(timeout: 6), app.debugDescription)
        capture(app, "tv-player-speed-menu")
        XCTAssertTrue(selectMenuItem(app, containing: "1.25×"), app.debugDescription)
        XCTAssertTrue(toolbarCell(app, prefix: "播放速度 · 1.25×").waitForExistence(timeout: 6), app.debugDescription)
        capture(app, "tv-player-speed-applied")

        openToolbarMenu(app, prefix: "播放速度")
        XCTAssertTrue(selectMenuItemExact(app, "1×"), app.debugDescription)
        XCTAssertTrue(toolbarCell(app, prefix: "播放速度 · 1×").waitForExistence(timeout: 6), app.debugDescription)

        // 7. 更多 folds secondary controls and toggles the plain-text info HUD.
        // Pause first so the transport bar stays put during the longer menu/HUD/diagnostics checks.
        XCUIRemote.shared.press(.playPause)
        XCTAssertTrue(waitForPhase(app, "paused", timeout: 8), app.debugDescription)
        XCTAssertTrue(waitForTransportChrome(app, visible: true, timeout: 5))
        openToolbarMenu(app, prefix: "更多")
        let moreItems = ["音频与同步", "片头片尾", "逐帧与 A-B 循环", "睡眠定时", "显示播放信息", "播放与音频诊断"]
        var moreLabels = app.cells.allElementsBoundByIndex.map(\.label)
        if !moreItems.allSatisfy({ item in moreLabels.contains { $0.contains(item) } }) {
            ensureToolbarVisible(app)
            moreLabels = app.cells.allElementsBoundByIndex.map(\.label)
        }
        for label in moreItems {
            XCTAssertTrue(moreLabels.contains { $0.contains(label) },
                          "Missing 更多 item \(label); cells=\(moreLabels)")
        }
        capture(app, "tv-player-more-menu")
        XCTAssertTrue(selectMenuItem(app, containing: "显示播放信息"), app.debugDescription)
        ensureToolbarVisible(app)
        let hud = app.descendants(matching: .any)["tv-player-playback-info"]
        XCTAssertTrue(hud.waitForExistence(timeout: 6), app.debugDescription)
        capture(app, "tv-player-playback-info-hud")

        openToolbarMenu(app, prefix: "更多")
        XCTAssertTrue(selectMenuItem(app, containing: "显示播放信息"), app.debugDescription)
        ensureToolbarVisible(app)
        XCTAssertTrue(hud.waitForNonExistence(timeout: 5), "Info HUD should hide after toggling it off")

        // 8. Diagnostics sheet opens natively and dismisses with Menu.
        openToolbarMenu(app, prefix: "更多")
        XCTAssertTrue(selectMenuItem(app, containing: "播放与音频诊断"), app.debugDescription)
        let diagnosticsButton = app.buttons["tv-diagnostics-refresh-audio"]
        XCTAssertTrue(diagnosticsButton.waitForExistence(timeout: 8)
                      || app.navigationBars["播放与音频诊断"].waitForExistence(timeout: 4), app.debugDescription)
        capture(app, "tv-player-diagnostics-sheet")
        XCUIRemote.shared.press(.menu)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(clock.waitForExistence(timeout: 5), "Closing diagnostics must keep the player active")

        // 9. Info panel tabs: without skip chapters the custom tabs start with 本集 → 选集
        // (tab content driven, independent of AVKit tab AX). Toggle play/pause so
        // focus returns from the toolbar item to the player before swiping down.
        XCUIRemote.shared.press(.playPause)
        _ = waitForPhase(app, "playing", timeout: 5)
        XCUIRemote.shared.press(.playPause)
        XCTAssertTrue(waitForPhase(app, "paused", timeout: 8), app.debugDescription)
        XCTAssertTrue(waitForTransportChrome(app, visible: true, timeout: 5))
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons["从头播放"].waitForExistence(timeout: 6), app.debugDescription)
        capture(app, "tv-info-episode-tab")

        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 0.6)
        let episodesPanel = app.descendants(matching: .any)["player.episodes.panel"]
        XCTAssertTrue(episodesPanel.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.staticTexts["正在播放"].waitForExistence(timeout: 5), app.debugDescription)
        capture(app, "tv-info-episodes-tab")

        XCUIRemote.shared.press(.menu)
        Thread.sleep(forTimeInterval: 0.45)
        XCTAssertTrue(clock.exists, "Closing Info Panel must keep the player active")
    }

    func testInPlayerSourceMenuUsesNestedHierarchyAndKeepsPlayerAlive() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-source-panel-data", "--demo-start-at", "60", "--demo-reset-progress", "--demo-dark",
        ]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let clock = app.staticTexts["player-clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 15), app.debugDescription)

        openToolbarMenu(app, prefix: "换源")
        XCTAssertTrue(menuItem(app, containing: "重新查找").waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(menuItem(app, containing: "测试片源（自造）").waitForExistence(timeout: 8), app.debugDescription)
        capture(app, "tv-player-source-menu-root")

        XCTAssertTrue(selectMenuItem(app, containing: "测试片源（自造）"), app.debugDescription)
        XCTAssertTrue(menuItem(app, containing: "星海邮差（自造）").waitForExistence(timeout: 8), app.debugDescription)
        capture(app, "tv-player-source-menu-works")

        XCTAssertTrue(selectMenuItem(app, containing: "星海邮差（自造）"), app.debugDescription)
        XCTAssertTrue(menuItem(app, containing: "第5话").waitForExistence(timeout: 8), app.debugDescription)
        capture(app, "tv-player-source-menu-episodes")

        for _ in 0..<4 where popupLikelyOpen(app) {
            XCUIRemote.shared.press(.menu)
            Thread.sleep(forTimeInterval: 0.4)
        }
        XCTAssertTrue(clock.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testCinemaPanelsReducedTransparencyAndMotion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-enable-danmaku", "--demo-start-at", "60", "--demo-reset-progress",
            "--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency",
        ]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let clock = app.staticTexts["player-clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 15), app.debugDescription)

        openToolbarMenu(app, prefix: "更多")
        XCTAssertTrue(menuItem(app, containing: "音频与同步").waitForExistence(timeout: 6), app.debugDescription)
        capture(app, "tv-player-more-reduced")
        dismissMenu(app)

        XCUIRemote.shared.press(.playPause)
        XCTAssertTrue(waitForPhase(app, "paused", timeout: 8), app.debugDescription)
        XCTAssertTrue(waitForTransportChrome(app, visible: true, timeout: 5))
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons["从头播放"].waitForExistence(timeout: 6), app.debugDescription)
        capture(app, "tv-info-episode-tab")

        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(app.descendants(matching: .any)["player.episodes.panel"].waitForExistence(timeout: 6))
        capture(app, "tv-info-episodes-reduced")

        XCUIRemote.shared.press(.menu)
        Thread.sleep(forTimeInterval: 0.45)
        XCTAssertTrue(clock.exists)
    }

    func testImmediateMenuClosesEveryMenuWithoutExitingPlayerAndFinalMenuExits() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-source-panel-data", "--demo-enable-danmaku", "--demo-start-at", "60",
            "--demo-reset-progress", "--demo-dark", "--demo-reduce-motion",
        ]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let clock = app.staticTexts["player-clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 15), app.debugDescription)

        for prefix in ["选集", "换源", "弹幕", "画面", "播放速度", "更多"] {
            openToolbarMenu(app, prefix: prefix)
            // Press Menu IMMEDIATELY with zero navigation inside the menu.
            XCUIRemote.shared.press(.menu)
            Thread.sleep(forTimeInterval: 0.35)
            XCTAssertTrue(clock.exists, "Closing \(prefix) menu with Menu must keep the player active")
            XCTAssertNotEqual(app.staticTexts["player-phase"].label, "failed")
        }

        // Info panel Menu closes only the panel, never the video.
        XCUIRemote.shared.press(.playPause)
        XCTAssertTrue(waitForPhase(app, "paused", timeout: 8), app.debugDescription)
        XCTAssertTrue(waitForTransportChrome(app, visible: true, timeout: 5))
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons["从头播放"].waitForExistence(timeout: 6), app.debugDescription)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["从头播放"])],
                timeout: 5
            ),
            .completed,
            "Immediate Menu must dismiss the Info Panel"
        )
        XCTAssertTrue(clock.exists, "Closing the Info Panel with Menu must NOT exit the video")

        // After the panel closes, hide the transport bar with Menu, then exit with Menu.
        Thread.sleep(forTimeInterval: 0.65)
        if waitForTransportChrome(app, visible: true, timeout: 2) {
            XCUIRemote.shared.press(.menu)
            _ = waitForTransportChrome(app, visible: false, timeout: 5)
        }
        Thread.sleep(forTimeInterval: 0.65)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(
            app.buttons["hero-primary"].waitForExistence(timeout: 10),
            "Pressing Menu after menus and panels are closed must still exit the player"
        )
    }

    func testInfoPanelSwitchBetweenEpisodeAndChaptersKeepsBothTabsWithoutFlicker() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-episode", "1", "--demo-skip-segments", "--demo-dark",
        ]
        app.launch()
        app.activate()
        defer { app.terminate() }

        XCTAssertTrue(toolbarCell(app, prefix: "弹幕").waitForExistence(timeout: 15), app.debugDescription)
        XCUIRemote.shared.press(.playPause)
        Thread.sleep(forTimeInterval: 0.6)

        // Open bottom Info Panel with Down: 章节 content appears first.
        XCUIRemote.shared.press(.down)
        let introCard = app.staticTexts["片头"]
        XCTAssertTrue(introCard.waitForExistence(timeout: 6), "Expected 章节 content\n\(app.debugDescription)")
        capture(app, "tv-info-chapters-initial")

        // Move right to the 本集 tab so the episode panel appears.
        for _ in 0..<4 where !app.buttons["从头播放"].exists {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 0.55)
        }
        let restart = app.buttons["从头播放"]
        XCTAssertTrue(restart.waitForExistence(timeout: 6), "Expected 本集 panel\n\(app.debugDescription)")
        capture(app, "tv-info-episode-tab")

        // Press Left directly back to the 章节 tab and sample the old 0–600ms window:
        // chapters content must stay stable and switching back to 本集 must still work.
        XCUIRemote.shared.press(.left)
        XCTAssertTrue(introCard.waitForExistence(timeout: 4), "Expected 片头 chapter card\n\(app.debugDescription)")
        let initialIntroY = introCard.frame.midY
        for sample in 0..<6 {
            XCTAssertTrue(
                introCard.exists,
                "章节 content vanished during switch at sample \(sample)\n\(app.debugDescription)"
            )
            let currentY = introCard.frame.midY
            XCTAssertLessThanOrEqual(
                abs(currentY - initialIntroY), 8,
                "章节 content shifted during switch: initial=\(initialIntroY) current=\(currentY)"
            )
            Thread.sleep(forTimeInterval: 0.12)
        }
        capture(app, "tv-info-chapters-after-switch")

        // The 本集 and 选集 tabs remain reachable after the round trip.
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(restart.waitForExistence(timeout: 5), "本集 tab must still be available")
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.descendants(matching: .any)["player.episodes.panel"].waitForExistence(timeout: 6),
                      "选集 tab must be reachable beside 本集")
    }

    func testSkipOutroMenuNextEpisodeKeepsPlayerResponsive() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-episode", "1", "--demo-start-at", "1325", "--demo-skip-segments",
            "--demo-skip-manual-only", "--demo-dark",
        ]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let clock = app.staticTexts["player-clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 20), app.debugDescription)
        // Pause first so AVKit presents the transport bar instead of leaving focus on
        // the contextual outro button while the bar is auto-hidden.
        XCUIRemote.shared.press(.playPause)
        XCTAssertTrue(waitForPhase(app, "paused", timeout: 8), app.debugDescription)
        XCTAssertTrue(waitForTransportChrome(app, visible: true, timeout: 5))

        openToolbarMenu(app, prefix: "更多")
        XCTAssertTrue(selectMenuItem(app, containing: "片头片尾"), app.debugDescription)
        let intro = menuItem(app, containing: "跳过片头")
        let outro = menuItem(app, containing: "跳过片尾")
        let fastOutro = menuItem(app, containing: "快进片尾")
        XCTAssertTrue(outro.waitForExistence(timeout: 5) || fastOutro.exists, app.debugDescription)
        XCTAssertTrue(outro.exists, "Expected next-episode outro action, got \(app.debugDescription)")
        XCTAssertTrue(outro.label.contains("下一话"), "Expected next-episode outro action, got \(outro.label)")
        XCTAssertTrue(focusMenuItem(app, containing: "跳过片尾"), app.debugDescription)
        capture(app, "tv-player-skip-outro-before")
        XCUIRemote.shared.press(.select)

        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(clock.waitForExistence(timeout: 10), "Player must remain responsive after skip-outro")
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertNotEqual(app.staticTexts["player-phase"].label, "failed")
        XCTAssertFalse(intro.exists, "Skip menu should be dismissed after selecting 跳过片尾")
        capture(app, "tv-player-skip-outro-after-next")
    }

    func testSkipOutroPostCreditsJumpKeepsPlayerResponsive() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-episode", "1", "--demo-start-at", "1325", "--demo-skip-segments",
            "--demo-skip-postcredits", "--demo-skip-manual-only", "--demo-dark",
        ]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let clock = app.staticTexts["player-clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 20), app.debugDescription)
        let before = clock.label

        openToolbarMenu(app, prefix: "更多")
        XCTAssertTrue(selectMenuItem(app, containing: "片头片尾"), app.debugDescription)
        let credits = menuItem(app, containing: "彩蛋")
        XCTAssertTrue(credits.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(credits.label.contains("彩蛋"), "Expected post-credits action, got \(credits.label)")
        XCTAssertTrue(focusMenuItem(app, containing: "彩蛋"), app.debugDescription)
        capture(app, "tv-player-skip-postcredits-before")
        XCUIRemote.shared.press(.select)

        let jumped = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@ AND label BEGINSWITH %@", before, "23:5"),
            object: clock
        )
        XCTAssertEqual(XCTWaiter.wait(for: [jumped], timeout: 10), .completed,
                       "Clock must land in the post-credits window, got \(clock.label)")
        XCTAssertNotEqual(app.staticTexts["player-phase"].label, "failed")
        let afterJump = clock.label
        let advanced = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", afterJump),
            object: clock
        )
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 6), .completed,
                       "Playback clock must continue advancing after post-credits seek")
        capture(app, "tv-player-skip-postcredits-after")
    }

    // MARK: - Helpers

    private func toolbarCell(_ app: XCUIApplication, prefix: String) -> XCUIElement {
        app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func focusedToolbarCell(_ app: XCUIApplication) -> XCUIElement? {
        for prefix in Self.toolbarPrefixes {
            let cell = app.cells.matching(NSPredicate(format: "hasFocus == true AND label BEGINSWITH %@", prefix)).firstMatch
            if cell.exists { return cell }
        }
        return nil
    }

    private func ensureToolbarVisible(_ app: XCUIApplication) {
        let chrome = app.staticTexts["player-transport-chrome"]
        for _ in 0..<5 {
            if chrome.exists, chrome.label == "visible", toolbarCell(app, prefix: "更多").exists { return }
            XCUIRemote.shared.press(.up)
            _ = XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "visible"), object: chrome)],
                timeout: 2.5
            )
        }
    }

    private func waitForTransportChrome(_ app: XCUIApplication, visible: Bool, timeout: TimeInterval) -> Bool {
        let chrome = app.staticTexts["player-transport-chrome"]
        let target = visible ? "visible" : "hidden"
        let predicate = NSPredicate(format: "label == %@", target)
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: chrome)], timeout: timeout) == .completed
    }

    private func waitForPhase(_ app: XCUIApplication, _ phase: String, timeout: TimeInterval) -> Bool {
        let element = app.staticTexts["player-phase"]
        let predicate = NSPredicate(format: "label == %@", phase)
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: timeout) == .completed
    }

    private func focusedToolbarAction(_ app: XCUIApplication, prefix: String) {
        let target = toolbarCell(app, prefix: prefix)
        var ready = false
        for _ in 0..<4 {
            ensureToolbarVisible(app)
            if target.waitForExistence(timeout: 2) {
                ready = true
                break
            }
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(ready, "Toolbar cell \(prefix) not found\n\(app.debugDescription)")
        for _ in 0..<8 where focusedToolbarCell(app) == nil {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.15)
        }
        for _ in 0..<14 {
            if target.hasFocus { break }
            guard let current = focusedToolbarCell(app) else {
                XCUIRemote.shared.press(.up)
                Thread.sleep(forTimeInterval: 0.15)
                continue
            }
            if target.exists, current.exists, target.frame.width > 0, current.frame.width > 0,
               abs(target.frame.midX - current.frame.midX) > 4 {
                let direction: XCUIRemote.Button = target.frame.midX > current.frame.midX ? .right : .left
                XCUIRemote.shared.press(direction)
            } else {
                XCUIRemote.shared.press(.right)
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTAssertTrue(target.hasFocus, "Could not focus toolbar action \(prefix)\n\(app.debugDescription)")
    }

    private func openToolbarMenu(_ app: XCUIApplication, prefix: String) {
        focusedToolbarAction(app, prefix: prefix)
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.55)
    }

    private func menuItem(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func focusMenuItem(_ app: XCUIApplication, containing text: String, maxMoves: Int = 24) -> Bool {
        let target = menuItem(app, containing: text)
        guard target.exists || target.waitForExistence(timeout: 8) else { return false }
        for _ in 0..<maxMoves {
            let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if focused.exists, focused.label.contains(text) { return true }
            if focused.exists, focused.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists { return true }
            if focused.exists, target.exists, focused.frame.height > 0, target.frame.height > 0,
               abs(focused.frame.midY - target.frame.midY) > 12 {
                XCUIRemote.shared.press(target.frame.midY > focused.frame.midY ? .down : .up)
            } else {
                XCUIRemote.shared.press(.down)
            }
            Thread.sleep(forTimeInterval: 0.18)
        }
        return false
    }

    @discardableResult
    private func selectMenuItem(_ app: XCUIApplication, containing text: String, maxMoves: Int = 24) -> Bool {
        guard focusMenuItem(app, containing: text, maxMoves: maxMoves) else { return false }
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.45)
        return true
    }

    private func selectMenuItemExact(_ app: XCUIApplication, _ label: String, maxMoves: Int = 16) -> Bool {
        let target = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", label)).firstMatch
        guard target.waitForExistence(timeout: 8) else { return false }
        for _ in 0..<maxMoves {
            let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if focused.exists, focused.label == label { break }
            if focused.exists, target.exists, focused.frame.height > 0, target.frame.height > 0,
               abs(focused.frame.midY - target.frame.midY) > 12 {
                XCUIRemote.shared.press(target.frame.midY > focused.frame.midY ? .down : .up)
            } else {
                XCUIRemote.shared.press(.down)
            }
            Thread.sleep(forTimeInterval: 0.18)
        }
        let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard focused.exists, focused.label == label else { return false }
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.45)
        return true
    }

    private func popupLikelyOpen(_ app: XCUIApplication) -> Bool {
        ["重新查找", "测试片源（自造）", "星海邮差（自造）", "第5话", "正在查询"].contains {
            menuItem(app, containing: $0).exists
        }
    }

    private func dismissMenu(_ app: XCUIApplication) {
        XCUIRemote.shared.press(.menu)
        Thread.sleep(forTimeInterval: 0.45)
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 0.45)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
