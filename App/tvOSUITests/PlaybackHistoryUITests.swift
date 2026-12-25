import XCTest

@MainActor
final class PlaybackHistoryUITests: XCTestCase {
    func testSignedInHistoryPageShowsSeededRows() {
        continueAfterFailure = false
        let app = launch(["--demo-account", "--demo-route", "history", "--demo-dark", "--demo-reduce-motion"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["播放历史"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["演示账号 · 不写入 Bangumi"].waitForExistence(timeout: 5))
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "history-day-"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        // Every chapter appears once in its date row; there is no duplicated
        // "continue watching" shelf above it.
        XCTAssertFalse(app.staticTexts["继续观看"].exists)
        let focused = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 6),
                      "The most recent resumable chapter owns the initial focus")
        capture("history-signed-in-dark")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.cells["弹幕"].waitForExistence(timeout: 20),
                      "Selecting a history row must open the native player")
    }

    func testSignedOutProfileHasLocalHistoryEntry() {
        continueAfterFailure = false
        let app = launch(["--demo-tab", "profile", "--demo-dark"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["我的"].waitForExistence(timeout: 15))
        let row = app.buttons["profile-history"]
        XCTAssertTrue(row.waitForExistence(timeout: 8),
                      "Local playback history is available without a Bangumi login")
        capture("history-signed-out-profile")
    }

    func testSignedInProfileOpensHistory() {
        continueAfterFailure = false
        let app = launch(["--demo-account", "--demo-tab", "profile", "--demo-dark"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["我的"].waitForExistence(timeout: 15))
        let row = app.buttons["profile-history"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<4 where !row.hasFocus {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.25)
            if app.buttons["profile-identity"].hasFocus { break }
        }
        if !row.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(row.hasFocus)
        capture("profile-signed-in-history-row")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["播放历史"].waitForExistence(timeout: 10))
        capture("history-opened-from-profile")
    }


    func testSignedInHistoryLightReducedTransparency() {
        continueAfterFailure = false
        let app = launch(["--demo-account", "--demo-route", "history", "--demo-light"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["播放历史"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "history-day-")).firstMatch.waitForExistence(timeout: 10))
        capture("history-signed-in-light-reduced-transparency")
    }


    func testSignedInDiscoverShowsContinueShelf() {
        continueAfterFailure = false
        let app = launch(["--demo-account", "--demo-dark"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["继续观看"].waitForExistence(timeout: 15))
        capture("discover-signed-in-continue")
    }

    func testSignedOutDiscoverShowsLocalContinueShelf() {
        continueAfterFailure = false
        let app = launch(["--demo-dark"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["继续观看"].waitForExistence(timeout: 10),
                      "Seeded fixture history is device-local and visible without login")
        capture("discover-signed-out-local-continue")
    }


    func testSignedInEmptyHistoryState() {
        continueAfterFailure = false
        let app = launch(["--demo-account", "--demo-clear-history", "--demo-route", "history", "--demo-dark"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["这台电视上还没有播放记录"].waitForExistence(timeout: 15))
        capture("history-empty-state")
    }


    func testSignedOutHistoryPageShowsLocalRows() {
        continueAfterFailure = false
        let app = launch(["--demo-route", "history", "--demo-dark"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["播放历史"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["本机记录 · 登录 Bangumi 后可同步收藏与已看"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "history-day-")).firstMatch.waitForExistence(timeout: 10))
        // Local history works without an account and keeps its own actions.
        XCTAssertTrue(app.buttons["history-manage"].exists)
        capture("history-signed-out-local")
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
