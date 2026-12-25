import XCTest

final class PlayerSkipUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testPostCreditsSkipMenuKeepsPlayerResponsive() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "1", "--demo-start-at", "1325",
            "--demo-skip-segments", "--demo-skip-postcredits", "--demo-skip-manual-only", "--demo-dark",
        ]
        app.launch()
        app.activate()
        defer { app.terminate() }

        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        let prompt = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@", "跳至片尾彩蛋"
        )).firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 25), app.debugDescription)
        attach(app, "mac-player-skip-postcredits-prompt")
        prompt.click()

        XCTAssertTrue(prompt.waitForNonExistence(timeout: 6),
                      "Skip must dismiss the prompt instead of freezing\n\(app.debugDescription)")
        let upNextNow = app.buttons["立即播放"]
        XCTAssertTrue(upNextNow.waitForExistence(timeout: 6),
                      "Post-credits seek must land near the end and keep player responsive\n\(app.debugDescription)")
        attach(app, "mac-player-skip-postcredits-after")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(app.descendants(matching: .any)["mac-player-root"].exists,
                      "Player must remain alive after post-credits seek")
        XCTAssertFalse(app.staticTexts["暂时无法播放"].exists)
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
