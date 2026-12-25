import XCTest

@MainActor
final class BangumiAccessUITests: XCTestCase {
    private func launch(_ scenario: String = "valid", saved: Bool = false, light: Bool = false, accountPage: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "auth-ui-tests"
        app.launchEnvironment["DOKI_AUTH_TEST_SCENARIO"] = scenario
        app.launchArguments = ["--demo-fixtures", "--demo-auth-required", light ? "--demo-light" : "--demo-dark"]
        if light { app.launchArguments += ["--demo-reduce-motion", "--demo-reduce-transparency"] }
        if saved { app.launchArguments += ["--demo-auth-saved-session"] }
        if accountPage { app.launchArguments += ["--demo-route", "auth"] }
        app.launch(); app.activate()
        return app
    }
    private func systemSheet(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.sheets.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }
    private func capture(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func assertLocked(_ app: XCUIApplication) {
        XCTAssertFalse(app.buttons["hero-primary"].exists)
        XCTAssertFalse(app.buttons["navigation-avatar"].exists)
        XCTAssertFalse(app.buttons["navigation-discover"].exists)
    }
    /// Focus is moved top-down through a form; confirmation dialogs are a
    /// horizontal band, so they move right. This avoids relying on frame
    /// geometry, which differs between a full-width cell and its inner button.
    private func select(_ app: XCUIApplication, _ target: XCUIElement, moves: Int = 18) {
        XCTAssertTrue(target.waitForExistence(timeout: 12))
        if pressIfFocused(app, target) { return }
        let inSheet = app.sheets.count > 0
        for _ in 0..<moves {
            XCUIRemote.shared.press(inSheet ? .right : .down)
            if pressIfFocused(app, target) { return }
        }
        if !inSheet {
            for _ in 0..<moves {
                XCUIRemote.shared.press(.up)
                if pressIfFocused(app, target) { return }
            }
        }
        XCTFail("Cannot focus \(target.identifier)")
    }

    private func pressIfFocused(_ app: XCUIApplication, _ target: XCUIElement) -> Bool {
        if target.hasFocus { XCUIRemote.shared.press(.select); return true }
        // Some native onboarding/settings containers expose their rows as cells.
        let cell = app.cells.containing(.any, identifier: target.identifier).firstMatch
        if cell.exists, cell.hasFocus { XCUIRemote.shared.press(.select); return true }
        return false
    }
    private func tokenMode(_ app: XCUIApplication) {
        let method = app.buttons["auth-method-token"].firstMatch
        XCTAssertTrue(method.waitForExistence(timeout: 12))
        select(app, method)
        XCTAssertTrue(app.secureTextFields["auth-token"].waitForExistence(timeout: 6))
    }
    private func emailMode(_ app: XCUIApplication) {
        let method = app.buttons["auth-method-email"].firstMatch
        XCTAssertTrue(method.waitForExistence(timeout: 12))
        select(app, method)
        XCTAssertTrue(app.textFields["auth-email"].waitForExistence(timeout: 6))
    }
    private func enterToken(_ app: XCUIApplication) {
        let field = app.secureTextFields["auth-token"]
        select(app, field)
        field.typeText("fixture-token-1234567890")
        XCUIRemote.shared.press(.menu)
    }
    func testGuestCanSkipRelaunchAndSignInFromSettings() {
        let app = launch(); defer { app.terminate() }
        XCTAssertTrue(app.buttons["auth-skip"].waitForExistence(timeout: 12))
        capture("auth-optional-welcome")
        select(app, app.buttons["auth-skip"])
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 12))
        capture("auth-guest-home")
        app.terminate()
        app.launchArguments += ["--demo-auth-preserve"]
        app.launch()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 12))
        for _ in 0..<4 where !app.buttons["navigation-settings"].exists { XCUIRemote.shared.press(.up) }
        select(app, app.buttons["navigation-settings"])
        select(app, app.buttons["settings-row-Bangumi 账号"])
        XCTAssertTrue(app.buttons["auth-method-token"].waitForExistence(timeout: 10))
        capture("auth-guest-settings-method-choice")
        tokenMode(app); enterToken(app)
        select(app, app.buttons["auth-login"])
        XCTAssertTrue(app.buttons["auth-logout"].waitForExistence(timeout: 12))
        capture("auth-guest-later-signed-in")
    }
    func testReleaseCannotBypassLoginWithDemoArguments() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_AUTH_RELEASE_UI"] == "1", "Release-app smoke check")
        continueAfterFailure = false
        let app = XCUIApplication()
        #if DEBUG
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "auth-release-smoke"
        app.launchArguments = ["--demo-fixtures", "--demo-auth-required", "--demo-account", "--demo-route", "source-preview"]
        #else
        app.launchArguments = ["--demo-fixtures", "--demo-account", "--demo-route", "source-preview"]
        #endif
        app.launch(); app.activate()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["auth-method-email"].waitForExistence(timeout: 15))
        assertLocked(app)
        capture("auth-release-cannot-bypass-login")
        tokenMode(app)
        assertLocked(app)
        capture("auth-release-token-input")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["auth-skip"].waitForExistence(timeout: 8))
        select(app, app.buttons["auth-skip"])
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        capture("auth-release-explicit-guest-home")
    }
    func testFirstLaunchCannotBypassLoginAndTokenMode() {
        let app = launch(); defer { app.terminate() }
        XCTAssertTrue(app.buttons["auth-method-email"].waitForExistence(timeout: 15))
        assertLocked(app); capture("auth-required-method-choice")
        XCUIRemote.shared.press(.left)
        assertLocked(app)
        XCUIRemote.shared.press(.menu)
        app.activate()
        XCTAssertTrue(app.buttons["auth-method-email"].waitForExistence(timeout: 10))
        assertLocked(app)
        tokenMode(app)
        capture("auth-required-token")
        assertLocked(app)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["auth-method-email"].waitForExistence(timeout: 8))
        assertLocked(app)
    }
    func testNativeTokenLoginAndSavedSessionColdStartOpensImmediately() {
        let app = launch(); defer { app.terminate() }
        tokenMode(app); enterToken(app)
        select(app, app.buttons["auth-login"])
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 12))
        capture("auth-success-home")
        app.terminate()
        app.launchArguments += ["--demo-auth-preserve"]
        app.launch()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.descendants(matching: .any)["auth-restoring"].firstMatch.exists)
        capture("auth-restored-home")
    }
    func testRejectedTokenStaysLockedAndCanRetry() {
        let app = launch("retry"); defer { app.terminate() }
        tokenMode(app); enterToken(app)
        select(app, app.buttons["auth-login"])
        XCTAssertTrue(app.staticTexts["auth-error"].waitForExistence(timeout: 8))
        assertLocked(app); capture("auth-token-rejected")
        enterToken(app)
        select(app, app.buttons["auth-login"])
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 12))
        capture("auth-retry-success")
    }
    func testEmailMethodLoadsCaptchaGroupWithoutBlockingThePage() {
        let app = launch(); defer { app.terminate() }
        emailMode(app)
        XCTAssertTrue(app.secureTextFields["auth-password"].exists)
        XCTAssertTrue(app.buttons["auth-refresh-captcha"].exists)
        XCTAssertTrue(app.images["auth-captcha-image"].waitForExistence(timeout: 8))
        capture("auth-required-email")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["auth-method-token"].waitForExistence(timeout: 8),
                      "Leaving the email form returns to the method choice")
    }
    func testLogoutReturnsToRequiredLogin() {
        let app = launch(accountPage: true); defer { app.terminate() }
        // The gate is locked, so first sign in through the token method.
        tokenMode(app); enterToken(app)
        select(app, app.buttons["auth-login"])
        XCTAssertTrue(app.buttons["auth-logout"].waitForExistence(timeout: 12))
        capture("auth-account-signed-in")
        select(app, app.buttons["auth-logout"])
        XCTAssertTrue(systemSheet(app, "退出这台电视的 Bangumi 账号").waitForExistence(timeout: 6))
        capture("auth-logout-confirmation")
        select(app, app.buttons["退出账号"].firstMatch)
        XCTAssertTrue(app.buttons["auth-method-email"].waitForExistence(timeout: 10))
        assertLocked(app); capture("auth-logout-required-login")
    }
    func testSavedSessionOpensHomeWhileValidationRuns() {
        let app = launch("slow", saved: true); defer { app.terminate() }
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.descendants(matching: .any)["auth-restoring"].firstMatch.exists)
        capture("auth-saved-session-immediate-home")
    }
    func testInvalidSavedSessionKeepsHomeAndExposesRelogin() {
        let app = launch("invalid", saved: true); defer { app.terminate() }
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.descendants(matching: .any)["auth-restoring"].firstMatch.exists)
        capture("auth-invalid-saved-session-home")
        for _ in 0..<4 where !app.buttons["navigation-settings"].exists {
            XCUIRemote.shared.press(.up)
        }
        select(app, app.buttons["navigation-settings"])
        select(app, app.buttons["settings-row-Bangumi 账号"])
        XCTAssertTrue(app.staticTexts["auth-expired"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["auth-method-email"].exists)
        XCTAssertFalse(app.buttons["auth-restore-retry"].exists)
        capture("auth-expired-account-entry")
    }
    func testOfflineSavedSessionStillOpensLocalHome() {
        let app = launch("offline", saved: true); defer { app.terminate() }
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.descendants(matching: .any)["auth-restoring"].firstMatch.exists)
        capture("auth-offline-saved-session-home")
    }
    func testLightReducedEffectsLogin() {
        let app = launch(light: true); defer { app.terminate() }
        XCTAssertTrue(app.buttons["auth-method-email"].waitForExistence(timeout: 15))
        capture("auth-required-light")
        tokenMode(app); assertLocked(app)
        capture("auth-required-token-light")
    }
}
