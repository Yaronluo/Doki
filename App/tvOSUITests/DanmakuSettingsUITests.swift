import XCTest

final class DanmakuSettingsUITests: XCTestCase {
    func testDanmakuFirstScreenAndAdvancedPageKeepEveryPreference() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures", "--demo-route", "danmaku", "--demo-dark"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "danmaku-ui-tests"
        app.launch()

        XCTAssertTrue(app.staticTexts["弹幕"].waitForExistence(timeout: 15))
        for label in ["启用弹幕", "字号", "不透明度", "密度", "显示区域"] {
            XCTAssertTrue(hasLabel(app, label), label)
        }

        let top = XCTAttachment(screenshot: app.screenshot())
        top.name = "danmaku-settings-first-screen-dark"
        top.lifetime = .keepAlways
        add(top)

        // Open the native option list for one common preference.
        let font = app.buttons["danmaku-row-font"]
        selectRow(app, font)
        XCTAssertTrue(app.buttons["settings-option-标准 · 1.00x"].waitForExistence(timeout: 8))
        let options = XCTAttachment(screenshot: app.screenshot())
        options.name = "danmaku-font-native-option-list"
        options.lifetime = .keepAlways
        add(options)
        XCUIRemote.shared.press(.menu)

        // The advanced page keeps the rest of the capabilities.
        let advanced = app.buttons["danmaku-advanced"]
        selectRow(app, advanced)
        XCTAssertTrue(app.staticTexts["更多弹幕设置"].waitForExistence(timeout: 8))
        for label in ["速度", "描边", "字重", "文本转换", "默认时间偏移", "添加屏蔽词", "本机缓存"] {
            XCTAssertTrue(hasLabel(app, label), label)
        }
        let mid = XCTAttachment(screenshot: app.screenshot())
        mid.name = "danmaku-settings-advanced-top"
        mid.lifetime = .keepAlways
        add(mid)

        for _ in 0..<10 { XCUIRemote.shared.press(.down) }
        let lower = XCTAttachment(screenshot: app.screenshot())
        lower.name = "danmaku-settings-advanced-sources"
        lower.lifetime = .keepAlways
        add(lower)
        for _ in 0..<12 { XCUIRemote.shared.press(.down) }
        let bottom = XCTAttachment(screenshot: app.screenshot())
        bottom.name = "danmaku-settings-advanced-cache-match"
        bottom.lifetime = .keepAlways
        add(bottom)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["弹幕"].waitForExistence(timeout: 8))
    }

    /// Custom settings rows focus the button itself (no Form cell wrapper).
    private func selectRow(_ app: XCUIApplication, _ target: XCUIElement, moves: Int = 14) {
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        for _ in 0..<moves {
            if target.hasFocus { XCUIRemote.shared.press(.select); return }
            XCUIRemote.shared.press(.down)
        }
        XCTAssertTrue(target.hasFocus, "Cannot focus \(target.identifier)")
        XCUIRemote.shared.press(.select)
    }

    private func hasLabel(_ app: XCUIApplication, _ label: String) -> Bool {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", label))
            .firstMatch.waitForExistence(timeout: 3)
    }
}
