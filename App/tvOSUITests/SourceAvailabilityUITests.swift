import XCTest

@MainActor
final class SourceAvailabilityUITests: XCTestCase {
    private func waitForPlaybackPhase(_ app: XCUIApplication, _ value: String, timeout: TimeInterval) -> Bool {
        let phase = app.staticTexts["player-phase"]
        guard phase.waitForExistence(timeout: min(timeout, 10)) else { return false }
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", value), object: phase)
        return XCTWaiter.wait(for: [expected], timeout: timeout) == .completed
    }

    func testNativeSourceGroupsShowAvailabilityQualityAndFailure() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures","--demo-route","player","--demo-source-panel-data","--demo-audit-states"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"; app.launch()
        let source = app.cells["换源"]
        XCTAssertTrue(source.waitForExistence(timeout:15))
        if !app.cells["弹幕"].hasFocus && !source.hasFocus && !app.cells["下一集"].hasFocus { XCUIRemote.shared.press(.up) }
        for _ in 0..<3 where !source.hasFocus { XCUIRemote.shared.press(.left) }
        for _ in 0..<4 where !source.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(source.hasFocus); XCUIRemote.shared.press(.select)
        let ready = app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@","可用片源（自造）")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout:8))
        XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@","1080p")).firstMatch.exists)
        XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@","本集不可用")).firstMatch.exists)
        capture(app,"native-source-availability-groups")
        func focusPopupItem(_ prefix: String) -> Bool {
            let item = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", prefix)).firstMatch
            if !item.waitForExistence(timeout: 2) {
                for _ in 0..<12 where !item.exists {
                    XCUIRemote.shared.press(.down)
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
            guard item.waitForExistence(timeout: 3) else { return false }
            for _ in 0..<20 {
                let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
                if focused.exists, item.exists, item.frame.height > 0, focused.frame.height > 0,
                   abs(item.frame.midY - focused.frame.midY) < 12 {
                    return true
                }
                if focused.exists, focused.label.contains(prefix) {
                    return true
                }
                let direction: XCUIRemote.Button
                if focused.exists, item.exists, item.frame.height > 0, focused.frame.height > 0 {
                    direction = item.frame.midY < focused.frame.midY ? .up : .down
                } else {
                    direction = .down
                }
                XCUIRemote.shared.press(direction)
                Thread.sleep(forTimeInterval: 0.2)
            }
            return false
        }
        XCTAssertTrue(focusPopupItem("失败片源（自造）"))
        capture(app,"native-source-failure-colour")
        XCTAssertTrue(focusPopupItem("可用片源（自造）"))
        XCUIRemote.shared.press(.select)
        let chsLine = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@","简中 · 第5话")).firstMatch
        let chtLine = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@","繁中 · 第5话")).firstMatch
        XCTAssertTrue(chsLine.waitForExistence(timeout:5))
        XCTAssertTrue(chtLine.exists)
        capture(app,"native-source-ready-fine-grained-channels")
        XCTAssertTrue(focusPopupItem("返回作品"))
        XCUIRemote.shared.press(.select)
        let chtWork = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@","星海郵差 繁中版（自造）")).firstMatch
        XCTAssertTrue(chtWork.waitForExistence(timeout:5))
        capture(app,"native-source-ready-works-list")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(ready.waitForExistence(timeout: 5), "First Back from rule submenu must return to root source list")
        XCTAssertTrue(app.staticTexts["player-clock"].exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: ready)], timeout: 5), .completed)
        XCTAssertTrue(app.staticTexts["player-clock"].exists)
        XCUIRemote.shared.press(.menu)
    }

    func testSourceSwitchWhilePlayingShowsHUDAndPreservesPlayback() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-source-panel-data", "--demo-audit-states",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        XCTAssertTrue(waitForPlaybackPhase(app, "playing", timeout: 25))
        let clock = app.staticTexts["player-clock"]
        let beforeClock = clock.label

        let source = app.cells["换源"]
        XCTAssertTrue(source.waitForExistence(timeout: 15))
        if !app.cells["弹幕"].hasFocus && !source.hasFocus && !app.cells["下一集"].hasFocus {
            XCUIRemote.shared.press(.up)
        }
        for _ in 0..<3 where !source.hasFocus { XCUIRemote.shared.press(.left) }
        for _ in 0..<4 where !source.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(source.hasFocus)
        XCUIRemote.shared.press(.select)

        let ready = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "可用片源（自造）")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 8))

        func focusPopupItem(_ prefix: String) -> Bool {
            let item = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", prefix)).firstMatch
            if !item.waitForExistence(timeout: 2) {
                for _ in 0..<12 where !item.exists {
                    XCUIRemote.shared.press(.down)
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
            guard item.waitForExistence(timeout: 3) else { return false }
            for _ in 0..<20 {
                let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
                if focused.exists, item.exists, item.frame.height > 0, focused.frame.height > 0,
                   abs(item.frame.midY - focused.frame.midY) < 12 {
                    return true
                }
                if focused.exists, focused.label.contains(prefix) {
                    return true
                }
                let direction: XCUIRemote.Button
                if focused.exists, item.exists, item.frame.height > 0, focused.frame.height > 0 {
                    direction = item.frame.midY < focused.frame.midY ? .up : .down
                } else {
                    direction = .down
                }
                XCUIRemote.shared.press(direction)
                Thread.sleep(forTimeInterval: 0.2)
            }
            return false
        }

        XCTAssertTrue(focusPopupItem("可用片源（自造）"))
        XCUIRemote.shared.press(.select)

        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "简中 · 第5话")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 6))
        XCTAssertTrue(focusPopupItem("简中 · 第5话"))
        XCUIRemote.shared.press(.select)

        let hud = app.descendants(matching: .any)["player-source-switch-hud"]
        XCTAssertTrue(hud.waitForExistence(timeout: 3), "tvOS 点选换源后应立即关闭菜单并展示顶部切换胶囊")
        let resolvingText = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "正在解析「可用片源（自造）」")).firstMatch
        XCTAssertTrue(resolvingText.waitForExistence(timeout: 3))
        capture(app, "tv-source-switch-resolving")

        let failedText = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "「可用片源（自造）」不可用，已保留当前线路")).firstMatch
        XCTAssertTrue(failedText.waitForExistence(timeout: 8), "解析失败必须在全屏播放器内可见提示")
        capture(app, "tv-source-switch-failed")

        XCTAssertEqual(app.staticTexts["player-phase"].label, "playing")
        var advanced = false
        for _ in 0..<10 {
            if clock.label != beforeClock { advanced = true; break }
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(advanced, "换源失败后原视频必须持续正常播放")
    }
    func testMaintenanceUsesCustomPanelAndCancel() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures","--demo-route","source","--demo-source-panel-data","--demo-maintenance-settings","--demo-light","--demo-reduce-motion","--demo-reduce-transparency"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"; app.launch()
        XCTAssertTrue(app.textFields["source-subscription-address"].waitForExistence(timeout:15))
        XCTAssertTrue(app.buttons["source-subscription-save"].exists)
        capture(app,"maintained-source-custom-panel")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["播放源"].waitForExistence(timeout:8))
    }
    func testMaintenanceValidationFailureKeepsPanelAndCancel() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures","--demo-route","source","--demo-source-panel-data","--demo-maintenance-settings","--demo-maintenance-invalid"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"; app.launch()
        XCTAssertTrue(app.textFields["source-subscription-address"].waitForExistence(timeout:15))
        let save = app.buttons["source-subscription-save"]
        for _ in 0..<6 where !save.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(save.hasFocus); XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["请输入不含令牌或查询参数的公开 HTTPS 规则文件地址。"].waitForExistence(timeout:5))
        capture(app,"maintained-source-validation-failure")
        XCTAssertTrue(save.isEnabled)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["播放源"].waitForExistence(timeout:8))
        capture(app,"maintained-source-settings-list")
    }
    func testRealPlaybackKeepsCheckingOtherSources() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1","Opt-in background source trial")
        let app = XCUIApplication()
        app.launchArguments = ["--direct-quality-live"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"; app.launchEnvironment["DOKI_ALLOW_BENCHMARK_DNS"] = "1"; app.launch()
        let play = app.buttons["detail-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 40))
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: play)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 10), .completed, "detail-play must take focus before pressing select")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(waitForPlaybackPhase(app, "playing", timeout: 65))
        let clock = app.staticTexts["player-clock"], before = app.staticTexts["player-clock"].label
        // Give the maintained alternatives time for their silent trial while the main video runs.
        for _ in 0..<40 { if (app.staticTexts["player-phase"].label == "failed") { break }; Thread.sleep(forTimeInterval:1) }
        XCTAssertNotEqual(clock.label,before); XCTAssertFalse((app.staticTexts["player-phase"].label == "failed"))
        XCTAssertTrue((app.staticTexts["player-phase"].label == "playing"), "Background trials must not pause the main player")
        XCUIRemote.shared.press(.up)
        let source = app.cells["换源"]
        for _ in 0..<3 where !source.hasFocus { XCUIRemote.shared.press(.left) }
        for _ in 0..<4 where !source.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(source.hasFocus); XCUIRemote.shared.press(.select)
        let checkedPredicate = NSPredicate(
            format: "(label CONTAINS %@ OR label CONTAINS %@) AND NOT (label CONTAINS %@) AND NOT (label CONTAINS %@)",
            "试播成功", "可尝试播放", "当前", "失败"
        )
        let other = app.descendants(matching: .any).matching(checkedPredicate).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 15), "An alternative must be checked after foreground playback started")
        capture(app, "live-background-source-results")
        // Select an actually checked alternative; a retired site name must not
        // stay baked into this acceptance test when the curated catalog changes.
        let targetName = other.label.components(separatedBy: ",").first ?? other.label
        var alternativeFocused = false
        for _ in 0..<15 {
            let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if focused.exists && (
                focused.label.hasPrefix(targetName) ||
                focused.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", targetName)).firstMatch.exists
            ) {
                alternativeFocused = true
                break
            }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTAssertTrue(alternativeFocused, "Must focus checked alternative \(targetName)")
        XCUIRemote.shared.press(.select)
        let quickSection = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "本集线路")).firstMatch
        XCTAssertTrue(quickSection.waitForExistence(timeout: 8), "Selecting a ready source must open its fine-grained line menu")
        let linePredicate = NSPredicate(
            format: "(label CONTAINS %@ OR label CONTAINS %@) AND NOT (label CONTAINS %@ OR label CONTAINS %@)",
            " · ", "切换至此线路", "当前线路", "切换作品"
        )
        var lineFocused = false
        for _ in 0..<8 {
            let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if focused.exists {
                let lbl = focused.label
                let directMatch = (lbl.contains(" · ") || lbl.contains("切换至此线路"))
                    && !lbl.contains("当前线路") && !lbl.contains("切换作品")
                if directMatch || focused.descendants(matching: .any).matching(linePredicate).firstMatch.exists {
                    lineFocused = true
                    break
                }
            }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTAssertTrue(lineFocused, "Must focus a quick line option under 本集线路")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(waitForPlaybackPhase(app, "playing", timeout: 30))
        let switchedStartClock = clock.label
        var switchedAdvanced = false
        for _ in 0..<15 {
            if clock.label != switchedStartClock, app.staticTexts["player-phase"].label == "playing" {
                switchedAdvanced = true
                break
            }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(switchedAdvanced, "The newly selected video's media clock must advance (started at \(switchedStartClock))")
        capture(app,"live-quick-switch-maintained-source")
        XCUIRemote.shared.press(.menu)
    }
    private func capture(_ app:XCUIApplication,_ name:String) {
        let a=XCTAttachment(screenshot:app.screenshot()); a.name=name; a.lifetime = .keepAlways; add(a)
    }
}
