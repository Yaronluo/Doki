import XCTest

@MainActor
final class NativePlayerControlsUITests: XCTestCase {
    func testPlayerEnableRestoresAllMutedCurrentSources() {
        verifyPlayerEnableRestoresSources(light: false)
    }

    func testPlayerEnableRestoresSourcesInLightReducedEffects() {
        verifyPlayerEnableRestoresSources(light: true)
    }

    private func verifyPlayerEnableRestoresSources(light: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-enable-danmaku", "--demo-start-at", "60", "--demo-reset-progress"]
            + (light ? ["--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"] : ["--demo-dark"])
        app.launch(); app.activate()
        defer { app.terminate() }
        openDanmakuMenu(app)
        selectPopupItem(app, "来源")
        selectPopupItem(app, "弹弹play")
        XCUIRemote.shared.press(.menu)
        func focusEnable() {
            func isFocused() -> Bool {
                let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
                return focused.exists && (focused.label.hasPrefix("启用弹幕")
                    || focused.descendants(matching: .any)
                        .matching(NSPredicate(format: "label BEGINSWITH %@", "启用弹幕")).firstMatch.exists)
            }
            // UIMenu can expose offscreen items through AX. Navigate to the
            // actual focused row instead of comparing stale/clipped frames.
            for _ in 0..<24 where !isFocused() { XCUIRemote.shared.press(.up) }
            XCTAssertTrue(isFocused(), app.debugDescription)
        }
        focusEnable()
        XCTAssertTrue(popupItem(app, "本集弹幕来源已关闭").waitForExistence(timeout: 5), app.debugDescription)
        capturePopup(app, light ? "enable-sources-muted-light" : "enable-sources-muted-dark")

        // The global toggle is already true. One press must restore visible
        // sources instead of toggling that global flag off first.
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(popupItem(app, "弹幕已加载").waitForExistence(timeout: 5), app.debugDescription)
        capturePopup(app, light ? "enable-sources-restored-light" : "enable-sources-restored-dark")
        focusEnable()
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(popupItem(app, "弹幕已关闭").waitForExistence(timeout: 5))
        focusEnable()
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(popupItem(app, "弹幕已加载").waitForExistence(timeout: 5))
        closePopupToToolbar(app)
        let clock = app.staticTexts["player-clock"]
        let before = clock.label
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", before), object: clock)], timeout: 8), .completed)
        Thread.sleep(forTimeInterval: 7)
        capturePopup(app, light ? "enable-sources-playback-light" : "enable-sources-playback-dark")
    }

    func testCompactPlayerMenuPrototype() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01", "--demo-source-panel-data", "--demo-enable-danmaku", "--demo-dark"]
        app.launch()
        defer { app.terminate() }
        openDanmakuMenu(app)
        let toggle = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "启用弹幕")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.tables["player-menu-list"].exists)
        capturePopup(app, "compact-button-menu-prototype")
        for _ in 0..<12 { XCUIRemote.shared.press(.down) }
        capturePopup(app, "compact-button-menu-scroll")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["player-clock"].exists)
    }

    func testDenseDanmakuAndSourceMenusSupportRepeatedOpenAndBack() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
                               "--demo-enable-danmaku", "--demo-dense-danmaku", "--demo-start-at", "60",
                               "--demo-source-panel-data", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }
        for iteration in 0..<3 {
            openDanmakuMenu(app)
            let status = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "50000")).firstMatch
            XCTAssertTrue(status.waitForExistence(timeout: 8))
            if iteration == 0 {
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "dense-danmaku-native-menu"; shot.lifetime = .keepAlways; add(shot)
            }
            closePopupToToolbar(app)
            openSourceMenu(app)
            XCTAssertTrue(popupItem(app, "测试片源（自造）").waitForExistence(timeout: 8), app.debugDescription)
            if iteration == 0 {
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "dense-playback-native-source-menu"; shot.lifetime = .keepAlways; add(shot)
            }
            closePopupToToolbar(app)
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    /// Exercise repeated directional movement inside the bounded native groups.
    func testTransportMenuScrollStaysResponsiveUnderDenseDanmaku() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
                               "--demo-enable-danmaku", "--demo-dense-danmaku", "--demo-start-at", "60", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }
        openDanmakuMenu(app)
        XCTAssertTrue(popupItem(app, "启用弹幕").waitForExistence(timeout: 5))
        XCTAssertFalse(app.tables["player-menu-list"].exists)
        capturePopup(app, "compact-dense-top")
        for _ in 0..<12 { XCUIRemote.shared.press(.down) }
        capturePopup(app, "compact-dense-bottom")
        for _ in 0..<12 { XCUIRemote.shared.press(.up) }
        capturePopup(app, "compact-dense-return")
        closePopupToToolbar(app)
        XCTAssertTrue(app.cells["弹幕"].waitForExistence(timeout: 5))
    }

    func testNativePlayerExposesCircularActionsAboveProgress() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        // AVKit exposes its transport-bar custom actions as cells, not
        // SwiftUI buttons. The three items must be present as native 66x66
        // circular controls when the transport bar is visible.
        let danmaku = app.cells["弹幕"]
        let source = app.cells["换源"]
        let next = app.cells["下一集"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), "native 弹幕 action cell")
        XCTAssertTrue(source.waitForExistence(timeout: 5), "native 换源 action cell")
        XCTAssertTrue(next.waitForExistence(timeout: 5), "native 下一集 action cell")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "native-player-circular-actions"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testNativeSourceMenuAboveTransportBar() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01", "--demo-source-panel-data"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }
        openSourceMenu(app)
        XCTAssertTrue(popupItem(app, "测试片源（自造）").waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.textFields["搜索片源"].exists)
        XCTAssertFalse(app.tables["player-menu-list"].exists, "compact UIButton.menu, not formSheet list")
        let entry = popupItem(app, "测试片源（自造）")
        XCTAssertLessThan(entry.frame.width, 600)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "avkit-native-source-popup"; shot.lifetime = .keepAlways; add(shot)
        selectPopupItem(app, "测试片源（自造）")
        Thread.sleep(forTimeInterval: 2.5)
        // Query keeps the compact menu open; works appear without reopening.
        if !popupItem(app, "星海邮差（自造）").exists { openSourceMenu(app) }
        XCTAssertTrue(popupItem(app, "星海邮差（自造）").waitForExistence(timeout: 8), app.debugDescription)
        let works = XCTAttachment(screenshot: app.screenshot())
        works.name = "avkit-native-work-popup"; works.lifetime = .keepAlways; add(works)
        selectPopupItem(app, "星海邮差（自造）")
        Thread.sleep(forTimeInterval: 2.5)
        if !popupItem(app, "第5话").exists { openSourceMenu(app) }
        XCTAssertTrue(popupItem(app, "第5话").waitForExistence(timeout: 8), app.debugDescription)
        let episodes = XCTAttachment(screenshot: app.screenshot())
        episodes.name = "avkit-native-episode-popup"; episodes.lifetime = .keepAlways; add(episodes)
        closePopupToToolbar(app)
        XCTAssertTrue(app.cells["弹幕"].waitForExistence(timeout: 4))
    }

    private func popupItem(_ app: XCUIApplication, _ prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func selectPopupItem(_ app: XCUIApplication, _ prefix: String) {
        // Compact UIMenu rows often expose SF Symbol AX names (e.g. "更改文字大小")
        // instead of our title; match by label first, then align focus by frame.
        let item = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", prefix)).firstMatch
        if !item.waitForExistence(timeout: 2) {
            for _ in 0..<24 where !item.exists { XCUIRemote.shared.press(.down) }
        }
        XCTAssertTrue(item.waitForExistence(timeout: 6), "missing \(prefix)\n\(app.debugDescription)")
        var aligned = false
        for _ in 0..<40 {
            let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if focused.exists, item.exists, item.frame.height > 0, focused.frame.height > 0,
               abs(item.frame.midY - focused.frame.midY) < 12 {
                aligned = true
                break
            }
            if focused.exists, focused.label.contains(prefix) {
                aligned = true
                break
            }
            let direction: XCUIRemote.Button
            if focused.exists, item.exists, item.frame.height > 0, focused.frame.height > 0 {
                direction = item.frame.midY < focused.frame.midY ? .up : .down
            } else {
                direction = .down
            }
            XCUIRemote.shared.press(direction)
        }
        XCTAssertTrue(aligned, "focus \(prefix)\n\(app.debugDescription)")
        XCUIRemote.shared.press(.select)
    }

    private func capturePopup(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 0.4)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    private func popupLikelyOpen(_ app: XCUIApplication) -> Bool {
        ["启用弹幕", "本集可用", "检测中", "测试片源", "星海邮差（自造）", "选择作品", "第5话", "沿用当前进度", "字号", "更多显示"]
            .contains { popupItem(app, $0).exists }
    }

    private func closePopupToToolbar(_ app: XCUIApplication) {
        // Deeper submenus (Work -> Rule -> Root -> dismiss). Extra Menu exits the player.
        for _ in 0..<4 where popupLikelyOpen(app) {
            XCUIRemote.shared.press(.menu)
            Thread.sleep(forTimeInterval: 0.35)
        }
        if app.cells["弹幕"].exists {
            for _ in 0..<4 where !toolbarHasFocus(app) { XCUIRemote.shared.press(.up) }
        }
        XCTAssertFalse(app.tables["player-menu-list"].exists)
        XCTAssertTrue(app.staticTexts["player-clock"].waitForExistence(timeout: 3)
                      || app.cells["弹幕"].waitForExistence(timeout: 3),
                      "Menu must leave the player presented\n\(app.debugDescription)")
    }

    private func openSourceMenu(_ app: XCUIApplication) {
        let source = app.cells["换源"]
        let focused = app.cells.matching(NSPredicate(format: "hasFocus == true AND label == %@", "换源")).firstMatch
        if !source.exists { XCUIRemote.shared.press(.up) }
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        for _ in 0..<4 where !toolbarHasFocus(app) { XCUIRemote.shared.press(.up) }
        for _ in 0..<8 where !focused.exists { XCUIRemote.shared.press(.left) }
        for _ in 0..<8 where !focused.exists { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(focused.exists, app.debugDescription)
        XCUIRemote.shared.press(.select)
    }

    func testManualSourceKeywordSheetAcceptsRemoteInput() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures", "--demo-route", "source-select", "--demo-subject", "demo-subject-01",
                               "--manual", "--demo-source-panel-data"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        let options = app.buttons["playback-manual-selection"]
        XCTAssertTrue(options.waitForExistence(timeout: 20))
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.select)
        let work = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "星海邮差（自造）")).firstMatch
        XCTAssertTrue(work.waitForExistence(timeout: 10))
        for _ in 0..<8 { XCUIRemote.shared.press(.down) }
        XCUIRemote.shared.press(.select)
        let field = app.textFields["playback-keyword-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Native keyword sheet must expose a system text field")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "preparation-keyword-sheet"; shot.lifetime = .keepAlways; add(shot)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(field.hasFocus)
        field.typeText("Stellar")
        XCTAssertTrue((field.value as? String)?.contains("Stellar") == true)
        let typed = XCTAttachment(screenshot: app.screenshot())
        typed.name = "preparation-keyword-sheet-typed"; typed.lifetime = .keepAlways; add(typed)
    }

    func testNativeDanmakuMenuUsesTransportBarSurface() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
                               "--demo-source-panel-data", "--demo-enable-danmaku", "--demo-dark"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }
        openDanmakuMenu(app)
        XCTAssertFalse(app.tables["player-menu-list"].exists)
        capturePopup(app, "compact-danmaku-root")
        selectPopupItem(app, "字号")
        capturePopup(app, "compact-font-options")
        selectPopupItem(app, "1.30x")
        // Consecutive adjustments stay in the choice menu. Menu returns one
        // level, preserving the current value rather than jumping to the top.
        XCTAssertTrue(popupItem(app, "0.80x").waitForExistence(timeout: 5), app.debugDescription)
        capturePopup(app, "compact-font-keeps-submenu")
        selectPopupItem(app, "1.15x")
        XCTAssertTrue(popupItem(app, "0.80x").exists, app.debugDescription)
        XCUIRemote.shared.press(.menu)
        let font = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "字号")).firstMatch
        XCTAssertTrue(font.waitForExistence(timeout: 6), app.debugDescription)
        let focusedFont = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertEqual(focusedFont.frame.midY, font.frame.midY, accuracy: 12,
                       "Returning from choices keeps focus on 字号, not 启用弹幕")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "1.15x")).firstMatch.waitForExistence(timeout: 6), app.debugDescription)
        capturePopup(app, "compact-font-changed")
        selectPopupItem(app, "候选")
        selectPopupItem(app, "星海邮差 第 5 话（其他版本）")
        Thread.sleep(forTimeInterval: 0.6)
        // Only pop if the choice submenu remains visible. A scrolled root can
        // omit its common rows from AX; that does not mean the popup closed.
        if popupItem(app, "星海邮差 第 5 话（其他版本）").exists {
            XCUIRemote.shared.press(.menu)
        }
        let current = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "当前：星海邮差")).firstMatch
        if !current.waitForExistence(timeout: 2) {
            for _ in 0..<18 where !current.exists { XCUIRemote.shared.press(.down) }
        }
        XCTAssertTrue(current.waitForExistence(timeout: 5), app.debugDescription)
        for _ in 0..<18 where !popupItem(app, "启用弹幕").exists { XCUIRemote.shared.press(.up) }
        selectPopupItem(app, "启用弹幕")
        let closed = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "弹幕已关闭")).firstMatch
        if !closed.waitForExistence(timeout: 2) {
            for _ in 0..<8 where !closed.exists { XCUIRemote.shared.press(.up) }
        }
        XCTAssertTrue(closed.waitForExistence(timeout: 5), app.debugDescription)
        capturePopup(app, "compact-danmaku-disabled")
        selectPopupItem(app, "启用弹幕")
    }

    func testCompactMenuBackPopsOneLevelBeforeDismissing() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01", "--demo-enable-danmaku"]
        app.launch()
        defer { app.terminate() }
        openDanmakuMenu(app)
        selectPopupItem(app, "字号")
        XCTAssertTrue(popupItem(app, "1.00x").waitForExistence(timeout: 5) || popupItem(app, "1.30x").waitForExistence(timeout: 1), app.debugDescription)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(popupItem(app, "启用弹幕").waitForExistence(timeout: 5), "One Menu press returns to the danmaku root")
        capturePopup(app, "compact-native-back-root")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.cells["弹幕"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["player-clock"].exists, "Closing the menu must keep the player presented")
    }

    func testCompactSpeedChoiceClosesAndRevealsNativeToolbar() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }
        let speed = app.cells["播放速度"]
        XCTAssertTrue(speed.waitForExistence(timeout: 15))
        for _ in 0..<4 where !toolbarHasFocus(app) { XCUIRemote.shared.press(.up) }
        for _ in 0..<10 where !speed.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(speed.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(popupItem(app, "1.25×").waitForExistence(timeout: 5))
        capturePopup(app, "compact-speed-toolbar-anchor")
        selectPopupItem(app, "1.25×")
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
            object: popupItem(app, "0.5×"))
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 3), .completed, app.debugDescription)
        // AVKit's own five-second auto-hide continues while a UIKit menu is
        // open. One Up reveals the native toolbar; AVKit owns its default focus.
        if !toolbarHasFocus(app) { XCUIRemote.shared.press(.up) }
        let nativeFocus = app.cells.matching(NSPredicate(format: "hasFocus == true AND label IN %@",
            ["弹幕", "换源", "剧集", "下一集", "画面：适应", "画面：填充", "播放速度", "播放信息"])).firstMatch
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: nativeFocus)
        let result = XCTWaiter.wait(for: [focused], timeout: 5)
        capturePopup(app, "compact-speed-after-close")
        XCTAssertEqual(result, .completed, app.debugDescription)
        XCTAssertTrue(app.staticTexts["player-clock"].exists)
    }

    func testDanmakuOverlayStaysBelowNativeTransportBar() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-enable-danmaku",
            "--demo-dark",
            "--demo-reset-progress",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        XCTAssertTrue(app.cells["弹幕"].waitForExistence(timeout: 20), app.debugDescription)
        Thread.sleep(forTimeInterval: 1.5)
        let playingWithBar = XCTAttachment(screenshot: app.screenshot())
        playingWithBar.name = "danmaku-overlay-playing-with-transport-bar"
        playingWithBar.lifetime = .keepAlways
        add(playingWithBar)
        Thread.sleep(forTimeInterval: 5.5)
        let playingBarHidden = XCTAttachment(screenshot: app.screenshot())
        playingBarHidden.name = "danmaku-overlay-playing-transport-bar-hidden"
        playingBarHidden.lifetime = .keepAlways
        add(playingBarHidden)
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(app.cells["弹幕"].waitForExistence(timeout: 5), "Up reveals transport bar while playing")
        Thread.sleep(forTimeInterval: 0.8)
        let reopenedBar = XCTAttachment(screenshot: app.screenshot())
        reopenedBar.name = "danmaku-overlay-reopened-transport-bar"
        reopenedBar.lifetime = .keepAlways
        add(reopenedBar)
        XCUIRemote.shared.press(.playPause)
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertTrue(app.cells["弹幕"].exists, "transport bar remains visible while paused")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "danmaku-overlay-below-native-controls"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testNativeDanmakuMenuExposesSourcesAndTextConversion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
                               "--demo-source-panel-data", "--demo-enable-danmaku", "--demo-dark"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }
        openDanmakuMenu(app)
        selectPopupItem(app, "文本转换")
        capturePopup(app, "compact-text-conversion")
        XCUIRemote.shared.press(.menu)
        selectPopupItem(app, "来源")
        capturePopup(app, "compact-danmaku-sources")
        closePopupToToolbar(app)
    }

    func testNativeDanmakuMenuInLightReducedTransparency() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-enable-danmaku",
            "--demo-light",
            "--demo-reduce-transparency",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        openDanmakuMenu(app)
        let loaded = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "弹幕已加载")).firstMatch
        XCTAssertTrue(loaded.waitForExistence(timeout: 8), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "native-danmaku-menu-light-reduced-transparency"; shot.lifetime = .keepAlways; add(shot)
        XCUIRemote.shared.press(.menu)
    }

    func testPlayerUXTitleAndEightActions() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
            "--demo-player-real-title",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let title = app.descendants(matching: .any)
            .matching(identifier: "player-title-card").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20), app.debugDescription)

        for label in ["弹幕", "换源", "剧集", "下一集", "播放速度", "播放信息"] {
            XCTAssertTrue(app.cells[label].waitForExistence(timeout: 8),
                          "missing \(label): \(app.debugDescription)")
        }
        let picture = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "画面")).firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 5), app.debugDescription)

        XCUIRemote.shared.press(.playPause)
        Thread.sleep(forTimeInterval: 1.0)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "player-ux-paused-title-and-eight-actions"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testPlayerUXEpisodesMenu() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let danmaku = app.cells["弹幕"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        for _ in 0..<4 where !danmaku.hasFocus { XCUIRemote.shared.press(.up) }
        for _ in 0..<3 where !danmaku.hasFocus { XCUIRemote.shared.press(.left) }
        for _ in 0..<4 where !danmaku.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(danmaku.hasFocus, app.debugDescription)
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.cells["剧集"].hasFocus, app.debugDescription)
        XCUIRemote.shared.press(.select)
        let next = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "下一集")).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 6), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "player-ux-episodes-menu"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testPlayerEpisodesMenuSkipIntroFollowsPreference() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
            "--demo-skip-op-seconds", "0",
        ]
        app.launch()
        defer { app.terminate() }
        openEpisodesMenu(in: app)
        XCTAssertTrue(popupItem(app, "下一集").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(popupItem(app, "跳过片头").exists, "0 秒时片集菜单不应出现跳过片头")
        capturePopup(app, "episodes-menu-skip-intro-off")
    }

    func testPlayerEpisodesMenuShowsExactSkipSeconds() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
            "--demo-skip-op-seconds", "30",
        ]
        app.launch()
        defer { app.terminate() }
        openEpisodesMenu(in: app)
        let skip = popupItem(app, "跳过片头")
        XCTAssertTrue(skip.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(skip.label.contains("+30"), "非零设置必须显示精确秒数: \(skip.label)")
        capturePopup(app, "episodes-menu-skip-intro-30s")
    }

    private func openEpisodesMenu(in app: XCUIApplication) {
        let danmaku = app.cells["弹幕"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        for _ in 0..<4 where !danmaku.hasFocus { XCUIRemote.shared.press(.up) }
        for _ in 0..<3 where !danmaku.hasFocus { XCUIRemote.shared.press(.left) }
        for _ in 0..<4 where !danmaku.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(danmaku.hasFocus, app.debugDescription)
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.cells["剧集"].hasFocus, app.debugDescription)
        XCUIRemote.shared.press(.select)
    }

    func testPlayerUXPlaybackInfoSheet() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let danmaku = app.cells["弹幕"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        for _ in 0..<4 where !danmaku.hasFocus { XCUIRemote.shared.press(.up) }
        for _ in 0..<3 where !danmaku.hasFocus { XCUIRemote.shared.press(.left) }
        for _ in 0..<4 where !danmaku.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(danmaku.hasFocus, app.debugDescription)
        let infoEntry = app.cells["播放信息"]
        for _ in 0..<8 where !infoEntry.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(infoEntry.hasFocus, app.debugDescription)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["播放信息"].waitForExistence(timeout: 8), app.debugDescription)
        let info = XCTAttachment(screenshot: app.screenshot())
        info.name = "player-ux-playback-info-sheet"
        info.lifetime = .keepAlways
        add(info)
        XCUIRemote.shared.press(.menu)

        XCTAssertFalse(app.cells["操作说明"].exists, app.debugDescription)
    }

    func testPlayerDownEpisodeNextAction() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let danmaku = app.cells["弹幕"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        XCUIRemote.shared.press(.playPause)
        Thread.sleep(forTimeInterval: 1.0)
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1.5)
        let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "下一集", "回声")).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 8), app.debugDescription)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(next.hasFocus, app.debugDescription)
        XCUIRemote.shared.press(.select)
        let episode = app.staticTexts["第 2 话 · 回声"]
        XCTAssertTrue(episode.waitForExistence(timeout: 15), app.debugDescription)
    }

    func testPlayerDownWhilePlayingOpensInfoPanel() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let danmaku = app.cells["弹幕"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        // Let the transport bar auto-hide before the directional press.
        Thread.sleep(forTimeInterval: 6.0)
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1.5)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "player-down-while-playing"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(app.buttons["从头播放"].waitForExistence(timeout: 8), app.debugDescription)
    }

    func testPlayerFailureOverlayStyle() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-force-failure",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let retry = app.buttons["重试"]
        XCTAssertTrue(retry.waitForExistence(timeout: 25), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "player-failure-overlay"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testPlayerLaunchHasNoInfoPanel() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        let danmaku = app.cells["弹幕"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        Thread.sleep(forTimeInterval: 4.0)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "player-launch-no-info"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(app.staticTexts["本集"].exists, app.debugDescription)
        print("PLAYER_LAUNCH\n\(app.debugDescription)")
    }

    func testPlayerDownEpisodeInfoPanel() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let danmaku = app.cells["弹幕"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        XCUIRemote.shared.press(.playPause)
        Thread.sleep(forTimeInterval: 1.0)
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1.5)

        let restart = app.buttons["从头播放"]
        let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "下一集")).firstMatch
        let synopsis = app.buttons["player-info-synopsis-toggle"]
        XCTAssertTrue(restart.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(next.exists, app.debugDescription)
        XCTAssertTrue(synopsis.exists, app.debugDescription)
        XCTAssertTrue(restart.hasFocus, "默认焦点应在从头播放: \(app.debugDescription)")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "player-info-v3-default-focus"
        shot.lifetime = .keepAlways
        add(shot)

        // 1) Collapsed: pressing Left directly from「从头播放」must reach「简介」.
        XCUIRemote.shared.press(.left)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(synopsis.hasFocus, "折叠态从「从头播放」按左键应进入「简介」: \(app.debugDescription)")

        // Return right to action column, then test「下一集」-> Left ->「简介」.
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(restart.hasFocus || next.hasFocus, "折叠态从「简介」按右键应回到右侧按钮: \(app.debugDescription)")
        if restart.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.8)
        }
        XCTAssertTrue(next.hasFocus, app.debugDescription)

        XCUIRemote.shared.press(.left)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(synopsis.hasFocus, app.debugDescription)
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(synopsis.label.contains("收起"), app.debugDescription)
        let expanded = XCTAttachment(screenshot: app.screenshot())
        expanded.name = "player-info-v3-expanded"
        expanded.lifetime = .keepAlways
        add(expanded)

        // 2) Expanded: pressing Right from「收起」must return to action column.
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(restart.hasFocus || next.hasFocus, "展开态从「收起」按右键应回到右侧按钮: \(app.debugDescription)")

        // 3) Expanded: pressing Left from「从头播放」must reach「收起」.
        if next.hasFocus {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.8)
        }
        XCTAssertTrue(restart.hasFocus, "展开态应可聚焦「从头播放」: \(app.debugDescription)")
        XCUIRemote.shared.press(.left)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(synopsis.hasFocus, "展开态从「从头播放」按左键应进入「收起」: \(app.debugDescription)")

        // 4) Expanded: pressing Right then Down to「下一集」, then Left must reach「收起」.
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 0.8)
        if restart.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.8)
        }
        XCTAssertTrue(next.hasFocus, "展开态应可聚焦「下一集」: \(app.debugDescription)")
        XCUIRemote.shared.press(.left)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(synopsis.hasFocus, "展开态从「下一集」按左键应进入「收起」: \(app.debugDescription)")

        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.cells["弹幕"].waitForExistence(timeout: 5), app.debugDescription)
    }

    func testPlayerInfoPanelLastEpisodeHidesNextAction() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "24",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let danmaku = app.cells["弹幕"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        XCUIRemote.shared.press(.playPause)
        Thread.sleep(forTimeInterval: 1.0)
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1.5)

        XCTAssertTrue(app.buttons["从头播放"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "下一集")).firstMatch.exists,
            app.debugDescription
        )
        XCTAssertTrue(app.staticTexts["已是最后一集"].exists, app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "player-info-v3-last-episode"
        shot.lifetime = .keepAlways
        add(shot)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.cells["弹幕"].waitForExistence(timeout: 5), app.debugDescription)
    }

    func testPlayerInfoReopenKeepsCardAtBottom() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        let danmaku = app.cells["弹幕"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        XCUIRemote.shared.press(.playPause)
        Thread.sleep(forTimeInterval: 1.0)

        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1.5)
        let restart = app.buttons["从头播放"]
        XCTAssertTrue(restart.waitForExistence(timeout: 8), app.debugDescription)
        let firstY = restart.frame.midY
        let first = XCTAttachment(screenshot: app.screenshot())
        first.name = "player-info-open-first"
        first.lifetime = .keepAlways
        add(first)

        XCUIRemote.shared.press(.up)
        Thread.sleep(forTimeInterval: 1.5)
        let closed = XCTAttachment(screenshot: app.screenshot())
        closed.name = "player-info-closed"
        closed.lifetime = .keepAlways
        add(closed)

        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(restart.waitForExistence(timeout: 8), app.debugDescription)
        let secondY = restart.frame.midY
        XCTAssertLessThanOrEqual(abs(firstY - secondY), 20,
                                 "第二次打开卡片不应被系统抬到中间：first=\(firstY) second=\(secondY)")
        let second = XCTAttachment(screenshot: app.screenshot())
        second.name = "player-info-open-second"
        second.lifetime = .keepAlways
        add(second)
    }

    func testPlayerInfoPanelReduceTransparency() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
            "--demo-reduce-transparency",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let danmaku = app.cells["弹幕"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        XCUIRemote.shared.press(.playPause)
        Thread.sleep(forTimeInterval: 1.0)
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(app.buttons["从头播放"].waitForExistence(timeout: 8), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "player-info-v3-reduce-transparency"
        shot.lifetime = .keepAlways
        add(shot)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.cells["弹幕"].waitForExistence(timeout: 5), app.debugDescription)
    }

    func testPlayerUXNextEpisodeInPlace() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
            "--demo-reset-progress",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let danmaku = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "弹幕")).firstMatch
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        focusFromDanmaku(danmaku, app: app)
        let next = app.cells["下一集"]
        for _ in 0..<12 where !next.hasFocus {
            if next.exists, app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists {
                let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
                if focused.frame.width > 0, next.frame.width > 0,
                   abs(next.frame.midX - focused.frame.midX) > 4 {
                    XCUIRemote.shared.press(next.frame.midX > focused.frame.midX ? .right : .left)
                } else {
                    XCUIRemote.shared.press(.right)
                }
            } else {
                XCUIRemote.shared.press(.right)
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTAssertTrue(next.hasFocus, app.debugDescription)
        XCUIRemote.shared.press(.select)

        let second = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "第 2 话")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "弹幕")).firstMatch.waitForExistence(timeout: 5), "player must stay presented")

        // The next episode must not inherit the previous episode's clock.
        let clock = app.staticTexts["player-clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 5), app.debugDescription)
        let elapsed = clock.label
            .split(separator: "/", maxSplits: 1)
            .first
            .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        let parts = elapsed.split(separator: ":").compactMap { Double($0) }
        let seconds = parts.reduce(0) { $0 * 60 + $1 }
        XCTAssertLessThan(seconds, 60, "next episode started at \(elapsed): \(app.debugDescription)")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "player-ux-next-episode-in-place"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testPlayerUXEpisodeListSheet() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let danmaku = app.cells["弹幕"]
        XCTAssertTrue(danmaku.waitForExistence(timeout: 15), app.debugDescription)
        focusFromDanmaku(danmaku, app: app)
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.cells["剧集"].hasFocus, app.debugDescription)
        XCUIRemote.shared.press(.select)

        XCTAssertTrue(popupItem(app, "查看全部").waitForExistence(timeout: 6), app.debugDescription)
        selectPopupItem(app, "查看全部")
        XCTAssertTrue(app.staticTexts["选集"].waitForExistence(timeout: 8)
                      || app.navigationBars["选集"].waitForExistence(timeout: 8),
                      app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "player-ux-episode-list-sheet"
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func focusFromDanmaku(_ danmaku: XCUIElement, app: XCUIApplication) {
        for _ in 0..<4 where !danmaku.hasFocus { XCUIRemote.shared.press(.up) }
        for _ in 0..<3 where !danmaku.hasFocus { XCUIRemote.shared.press(.left) }
        for _ in 0..<4 where !danmaku.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(danmaku.hasFocus, app.debugDescription)
    }

    private func openDanmakuMenu(_ app: XCUIApplication) {
        let danmaku = app.cells["弹幕"]
        let focused = app.cells.matching(NSPredicate(format: "hasFocus == true AND label == %@", "弹幕")).firstMatch
        if !danmaku.exists { XCUIRemote.shared.press(.up) }
        XCTAssertTrue(danmaku.waitForExistence(timeout: 5))
        for _ in 0..<4 where !toolbarHasFocus(app) { XCUIRemote.shared.press(.up) }
        for _ in 0..<8 where !focused.exists { XCUIRemote.shared.press(.left) }
        for _ in 0..<8 where !focused.exists { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(focused.exists, app.debugDescription)
        XCUIRemote.shared.press(.select)
    }

    private func toolbarHasFocus(_ app: XCUIApplication) -> Bool {
        app.cells.matching(NSPredicate(format: "hasFocus == true AND label IN %@",
            ["弹幕", "换源", "剧集", "下一集", "画面：适应", "画面：填充", "播放速度", "播放信息"])).firstMatch.exists
    }

    func testPreparationFailureStopsLoadingAndAllowsManualChoice() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures", "--demo-route", "source-select", "--demo-subject", "demo-subject-01", "--demo-source-panel-data"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        let options = app.buttons["playback-manual-selection"]
        XCTAssertTrue(options.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["DOKI · 播放"].exists)
        XCTAssertFalse(app.staticTexts["优先尝试已保存的线路，失败后继续查找其他片源。"].exists)
        let loading = XCTAttachment(screenshot: app.screenshot())
        loading.name = "preparation-native-waiting"; loading.lifetime = .keepAlways; add(loading)
        let confirmTitle = app.staticTexts["请确认本集对应的片源分集"]
        let unavailableTitle = app.staticTexts["暂时无法播放"]
        XCTAssertTrue(confirmTitle.waitForExistence(timeout: 25) || unavailableTitle.exists)
        XCTAssertFalse(app.progressIndicators.firstMatch.exists)
        let failure = XCTAttachment(screenshot: app.screenshot())
        failure.name = "preparation-native-failure"; failure.lifetime = .keepAlways; add(failure)
        XCTAssertTrue(options.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "重新查找")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "测试片源（自造）")).firstMatch.exists)
        XCTAssertFalse(app.textFields["搜索片源"].exists)
        let popup = XCTAttachment(screenshot: app.screenshot())
        popup.name = "preparation-native-options"; popup.lifetime = .keepAlways; add(popup)
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "星海邮差（自造）")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(confirmTitle.exists || unavailableTitle.exists)
        let works = XCTAttachment(screenshot: app.screenshot())
        works.name = "preparation-native-work-results"; works.lifetime = .keepAlways; add(works)
        XCUIRemote.shared.press(.menu)
        let rootSource = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "测试片源（自造）")).firstMatch
        XCTAssertTrue(rootSource.waitForExistence(timeout: 5), "Back from rule submenu must return to root source menu")
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: options)], timeout: 5), .completed)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: options)], timeout: 5), .completed)
    }

    func testFailedResourceKeepsOtherResourcesAndBack() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures", "--demo-route", "source-select", "--demo-subject", "demo-subject-01", "--manual", "--demo-source-panel-data"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        let options = app.buttons["playback-manual-selection"]
        XCTAssertTrue(options.waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.select)
        func choose(_ prefix: String) {
            let item = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
            if !item.waitForExistence(timeout: 2) {
                for _ in 0..<24 where !item.exists {
                    XCUIRemote.shared.press(.down)
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
            XCTAssertTrue(item.waitForExistence(timeout: 6), prefix)
            var aligned = false
            for _ in 0..<40 {
                let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
                if focused.exists && (focused.label.hasPrefix(prefix) || focused.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch.exists) {
                    aligned = true
                    break
                }
                if focused.exists, item.exists, item.frame.height > 0, focused.frame.height > 0,
                   abs(item.frame.midX - focused.frame.midX) < 150,
                   abs(item.frame.midY - focused.frame.midY) < 12 {
                    aligned = true
                    break
                }
                let direction: XCUIRemote.Button
                if focused.exists, item.exists, item.frame.height > 0, focused.frame.height > 0 {
                    if abs(item.frame.midX - focused.frame.midX) > 150 {
                        direction = item.frame.midX < focused.frame.midX ? .left : .right
                    } else {
                        direction = item.frame.midY < focused.frame.midY ? .up : .down
                    }
                } else {
                    direction = .down
                }
                XCUIRemote.shared.press(direction)
                Thread.sleep(forTimeInterval: 0.2)
            }
            XCTAssertTrue(aligned, prefix)
            XCUIRemote.shared.press(.select)
        }
        choose("测试片源（自造）")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "选择作品")).firstMatch.waitForExistence(timeout: 10))
        choose("星海邮差（自造）")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "第1话")).firstMatch.waitForExistence(timeout: 10))
        choose("第1话")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "重试")).firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "第5话")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "failed-resource-retains-menu"; shot.lifetime = .keepAlways; add(shot)
        choose("第5话")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "重试")).firstMatch.waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "星海邮差（自造）")).firstMatch.waitForExistence(timeout: 6), "Back from work episodes must pop to 选择作品")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "测试片源（自造）")).firstMatch.waitForExistence(timeout: 6), "Back from 选择作品 must pop to root 片源 list")
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: options)], timeout: 5), .completed)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: options)], timeout: 5), .completed)
    }

    func testManualSourcePanelHasNativeListAndRemoteReturn() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures", "--demo-route", "source-select", "--demo-subject", "demo-subject-01", "--manual", "--demo-source-panel-data", "--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        let options = app.buttons["playback-manual-selection"]
        XCTAssertTrue(options.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["选择播放片源"].exists)
        XCTAssertFalse(app.progressIndicators.firstMatch.exists)
        XCTAssertFalse(app.textFields["搜索片源"].exists)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "测试片源（自造）")).firstMatch.waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "preparation-native-options-reduced"; shot.lifetime = .keepAlways; add(shot)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: options)], timeout: 5), .completed)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: options)], timeout: 5), .completed)
    }

    func testSourceAuditSubmenuRemainsIntactAfterRefresh() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-source-panel-data", "--demo-audit-states", "--demo-dark",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        openSourceMenu(app)
        selectPopupItem(app, "本集检测")

        let refreshAction = popupItem(app, "重新检测本集")
        XCTAssertTrue(refreshAction.waitForExistence(timeout: 5), "Expected 重新检测本集 inside 本集检测 submenu")
        selectPopupItem(app, "重新检测本集")

        // Give the keepsMenuPresented action a moment to rebuild the visible menu.
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertTrue(popupItem(app, "重新检测本集").exists,
                      "本集检测 submenu must remain populated instead of blanking after refresh")
        capturePopup(app, "source-audit-submenu-after-refresh")
        closePopupToToolbar(app)
    }

    func testDanmakuMatchSubmenuSearchAndUnmapDoNotBlank() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-enable-danmaku", "--demo-dark",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        openDanmakuMenu(app)
        selectPopupItem(app, "更改匹配")

        let searchCandidates = popupItem(app, "重新搜索候选")
        XCTAssertTrue(searchCandidates.waitForExistence(timeout: 5), "Expected 重新搜索候选 in 更改匹配 submenu")
        selectPopupItem(app, "重新搜索候选")

        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertTrue(popupItem(app, "取消弹幕匹配").waitForExistence(timeout: 5),
                      "更改匹配 submenu must stay visible after 重新搜索候选")
        capturePopup(app, "danmaku-match-submenu-after-search")

        selectPopupItem(app, "取消弹幕匹配")
        XCTAssertTrue(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: popupItem(app, "取消弹幕匹配"))], timeout: 5) == .completed,
            "取消弹幕匹配 must dismiss cleanly instead of leaving an empty submenu"
        )
    }

    func testEpisodeListSheetFocusesCurrentEpisodeAndSwitchesCleanly() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01", "--demo-dark",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let episodesButton = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "剧集"))
            .firstMatch
        if !episodesButton.exists { XCUIRemote.shared.press(.up) }
        XCTAssertTrue(episodesButton.waitForExistence(timeout: 5))
        for _ in 0..<4 where !toolbarHasFocus(app) { XCUIRemote.shared.press(.up) }
        let focused = app.descendants(matching: .any)
            .matching(NSPredicate(format: "hasFocus == true AND label == %@", "剧集"))
            .firstMatch
        for _ in 0..<8 where !focused.exists { XCUIRemote.shared.press(.left) }
        for _ in 0..<8 where !focused.exists { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(focused.exists, "剧集 action should be focusable on transport bar")
        XCUIRemote.shared.press(.select)

        let showAll = popupItem(app, "查看全部")
        XCTAssertTrue(showAll.waitForExistence(timeout: 5), "Expected 查看全部 X 集 in episodes popup")
        capturePopup(app, "episodes-popup-open")
        selectPopupItem(app, "查看全部")

        let sheetTitle = app.navigationBars["选集"]
        XCTAssertTrue(sheetTitle.waitForExistence(timeout: 6), "Expected 选集 sheet after delayed presentation")
        let playingLabel = app.staticTexts["正在播放"]
        XCTAssertTrue(playingLabel.waitForExistence(timeout: 5), "Expected 正在播放 badge on current episode")
        capturePopup(app, "episode-list-sheet-focused")

        // Default demo playback starts at 第 5 话; moving down selects 第 6 话.
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.select)
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheetTitle)], timeout: 6),
            .completed,
            "Selecting episode in sheet must close sheet and switch in place"
        )
        let switchedTitle = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "第 6 话")).firstMatch
        XCTAssertTrue(switchedTitle.waitForExistence(timeout: 6), "Title card or info should reflect switched 第 6 话")
        capturePopup(app, "episode-switched-to-6")
    }

    func testBackClosesTransportBarBeforeExitingPlayer() {
        verifyBackClosesTransportBarBeforeExitingPlayer(light: false)
    }

    func testBackClosesTransportBarInLightReducedEffects() {
        verifyBackClosesTransportBarBeforeExitingPlayer(light: true)
    }

    private func verifyBackClosesTransportBarBeforeExitingPlayer(light: Bool) {
        continueAfterFailure = false
        let suffix = light ? "light" : "dark"
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-enable-danmaku", "--demo-start-at", "60", "--demo-reset-progress",
        ] + (light ? ["--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"] : ["--demo-dark"])
        app.launch(); app.activate()
        defer { app.terminate() }

        let danmakuAction = app.cells["弹幕"]
        let clock = app.staticTexts["player-clock"]
        let chrome = app.staticTexts["player-transport-chrome"]
        let chromeVisible = NSPredicate(format: "label == %@", "visible")
        let chromeHidden = NSPredicate(format: "label == %@", "hidden")
        XCTAssertTrue(danmakuAction.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(clock.waitForExistence(timeout: 5), app.debugDescription)

        // Focus the transport bar and verify Back closes the transport bar instead of exiting playback.
        for _ in 0..<4 where !toolbarHasFocus(app) { XCUIRemote.shared.press(.up) }
        XCTAssertTrue(toolbarHasFocus(app), app.debugDescription)
        XCTAssertEqual(chrome.label, "visible")
        capturePopup(app, "toolbar-back-toolbar-visible-\(suffix)")

        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed, app.debugDescription)
        XCTAssertFalse(toolbarHasFocus(app))
        XCTAssertTrue(clock.exists, "Closing transport bar with Back must not exit player")
        capturePopup(app, "toolbar-back-toolbar-hidden-\(suffix)")

        // Pressing Up reopens the transport bar and restores focus to its controls.
        Thread.sleep(forTimeInterval: 0.3)
        XCUIRemote.shared.press(.up)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeVisible, object: chrome)], timeout: 5), .completed, app.debugDescription)
        for _ in 0..<4 where !toolbarHasFocus(app) { XCUIRemote.shared.press(.up) }
        XCTAssertTrue(toolbarHasFocus(app), "Up must reopen transport bar after Back closed it")
        capturePopup(app, "toolbar-back-toolbar-reopened-\(suffix)")

        // Open danmaku popup menu, then press Back once to close the popup without exiting player.
        openDanmakuMenu(app)
        XCTAssertTrue(popupItem(app, "启用弹幕").waitForExistence(timeout: 5), app.debugDescription)
        capturePopup(app, "toolbar-back-popup-open-\(suffix)")

        XCUIRemote.shared.press(.menu)
        let popupClosed = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: popupClosed, object: popupItem(app, "启用弹幕"))], timeout: 5), .completed)
        XCTAssertTrue(clock.exists, "First Back from popup must keep player active")

        // If the transport bar is still visible after popup dismissal, one Back closes it;
        // once the transport bar is hidden, pressing Back exits the player.
        if chrome.label == "visible" {
            XCUIRemote.shared.press(.menu)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed)
            XCTAssertTrue(clock.exists)
        }
        Thread.sleep(forTimeInterval: 0.25)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 10), "Back while transport bar is hidden must exit player")
        capturePopup(app, "toolbar-back-exited-player-\(suffix)")
    }
}
