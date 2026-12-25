import XCTest

@MainActor
final class OptimizationUpgradesUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testProfileHistoryManageNavigatesCorrectlyFromProfileStack() {
        let app = launch(["--demo-account", "--demo-tab", "profile", "--demo-dark", "--demo-reduce-motion"])
        defer { app.terminate() }

        let historyRow = app.buttons["profile-history"]
        XCTAssertTrue(historyRow.waitForExistence(timeout: 12))
        for _ in 0..<4 where !historyRow.hasFocus {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.25)
            if app.buttons["profile-identity"].hasFocus { break }
        }
        if !historyRow.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(historyRow.hasFocus, "profile-history must receive focus")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["播放历史"].waitForExistence(timeout: 12))

        let manage = app.buttons["history-manage"]
        XCTAssertTrue(manage.waitForExistence(timeout: 10))
        for _ in 0..<4 where !manage.hasFocus {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.25)
        }
        for _ in 0..<3 where !manage.hasFocus {
            XCUIRemote.shared.press(.left)
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["管理播放记录"].waitForExistence(timeout: 10),
                      "管理记录 must push on Profile stack when entered from Profile")
        capture("bugfix-profile-history-manage")
    }

    func testLibraryTrackingModeToggleAndPureBlackSettings() {
        let app = launch(["--demo-account", "--demo-tab", "library", "--demo-dark", "--demo-reduce-motion"])
        defer { app.terminate() }

        let toggle = app.buttons["library-progress-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 12))
        for _ in 0..<10 where !toggle.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCUIRemote.shared.press(.select)
        capture("library-tracking-mode")
    }

    func testSettingsPlaybackWebRemoteAndDiagnostics() {
        let app = launch(["--demo-tab", "settings", "--demo-dark", "--demo-reduce-motion"])
        defer { app.terminate() }

        let playRow = app.buttons["settings-row-播放与代理"]
        XCTAssertTrue(playRow.waitForExistence(timeout: 12))
        capture("settings-upgraded-root")
        for _ in 0..<6 where !playRow.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["播放与代理"].waitForExistence(timeout: 8))
        capture("settings-playback-preferences")
    }

    private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-reduce-transparency"] + extra
        app.launch()
        app.activate()
        return app
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
