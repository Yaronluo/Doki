import XCTest

@MainActor final class InfrastructureUITests: XCTestCase {
    func testRefreshFailureNoticeIsScopedAndDoesNotBlockRemoteNavigation() {
        verifyRefreshFailureNotice(light: false)
    }
    func testRefreshFailureNoticeInLightModeWithReducedTransparency() {
        verifyRefreshFailureNotice(light: true)
    }
    private func verifyRefreshFailureNotice(light: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-discovery", "--demo-refresh-failure", "--demo-reduce-motion",
                               "--demo-reduce-transparency", light ? "--demo-light" : "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }
        let notice = app.staticTexts["content-refresh-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 15))
        XCTAssertEqual(notice.label, "推荐栏目暂时无法更新，将自动重试")
        XCTAssertTrue(app.buttons["hero-primary"].exists)
        let failure = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        failure.name = light ? "refresh-failure-light" : "refresh-failure-dark"
        failure.lifetime = .keepAlways; add(failure)
        XCUIRemote.shared.press(.up)
        let calendar = app.buttons["navigation-calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 5))
        for _ in 0..<6 where !calendar.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(calendar.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertFalse(notice.exists, "A failed recommendation must not mark the calendar as broken")
        let calendarShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        calendarShot.name = light ? "refresh-unaffected-calendar-light" : "refresh-unaffected-calendar-dark"
        calendarShot.lifetime = .keepAlways; add(calendarShot)
        XCUIRemote.shared.press(.menu)
        assertBackground(app)
    }
    func testNavigationContainsOnlyDestinations() {
        let app = XCUIApplication(); app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-reduce-motion"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(app.buttons["navigation-discover"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["navigation-catalog"].exists)
        XCTAssertTrue(app.buttons["navigation-settings"].exists)
        XCTAssertFalse(app.buttons["navigation-refresh"].exists)
        XCTAssertFalse(app.buttons["navigation-shuffle"].exists)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "automatic-refresh-navigation"; attachment.lifetime = .keepAlways; add(attachment)
        let profile = app.buttons["navigation-profile"]
        let settings = app.buttons["navigation-settings"]
        for _ in 0..<6 where !settings.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(settings.hasFocus, "The settings row must be reachable below the divider")
        let settingsShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        settingsShot.name = "sidebar-settings-focused"
        settingsShot.lifetime = .keepAlways
        add(settingsShot)
        for _ in 0..<6 where !profile.hasFocus { XCUIRemote.shared.press(.up) }
        XCTAssertTrue(profile.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["我的"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["profile-identity"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["navigation-discover"].exists,
                       "The rail must be gone after the tab switch")
    }
    func testBackFromRootReturnsToSystemHome() {
        let app = XCUIApplication(); app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-reduce-motion"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.menu)
        assertBackground(app)
    }
    func testBackClosesNavigationThenExitsFromLibrary() {
        let app = XCUIApplication(); app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-tab", "library", "--demo-reduce-motion"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.up); XCUIRemote.shared.press(.up)
        XCTAssertTrue(app.buttons["navigation-profile"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["navigation-library"].exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertFalse(app.buttons["navigation-profile"].exists)
        XCTAssertEqual(app.state, .runningForeground)
        XCUIRemote.shared.press(.menu)
        assertBackground(app)
    }
    func testBackClosesShelfPreviewThenExits() {
        let app = XCUIApplication(); app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-clear-history", "--demo-reduce-motion"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.down); XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.menu)
        XCTAssertFalse(app.descendants(matching: .any)["shelf-preview"].firstMatch.exists)
        XCTAssertEqual(app.state, .runningForeground)
        XCUIRemote.shared.press(.menu)
        assertBackground(app)
    }
    private func assertBackground(_ app: XCUIApplication) {
        let left = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.state != .runningForeground }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [left], timeout: 8), .completed)
        XCTAssertTrue(app.state == .runningBackground || app.state == .runningBackgroundSuspended,
                      "Back must reach system Home, not terminate or crash the process")
    }
    func testStorageSettingsDark() { storage(light: false) }
    func testStorageSettingsLightReducedEffects() { storage(light: true) }
    private func storage(light: Bool) {
        let app = XCUIApplication(); app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-route", "storage", light ? "--demo-light" : "--demo-dark", "--demo-reduce-motion", "--demo-reduce-transparency"]
        app.launch(); app.activate()
        XCTAssertFalse(app.buttons["重新获取资料"].exists)
        let clear = app.buttons["clear-artwork-cache"]
        XCTAssertTrue(clear.waitForExistence(timeout: 15))
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); attachment.name = light ? "storage-light" : "storage-dark"; attachment.lifetime = .keepAlways; add(attachment)
        for _ in 0..<5 where !clear.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(clear.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["图片缓存已清理，观看记录和账号已保留"].waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["settings-row-Bangumi 账号"].waitForExistence(timeout: 5))
    }
}
