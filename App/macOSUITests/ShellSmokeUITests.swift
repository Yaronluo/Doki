import XCTest

final class ShellSmokeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testGuestColdStartShowsDiscoverPopular() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skipByID = app.descendants(matching: .any)["auth-skip"]
        let skipByLabel = app.buttons["暂不登录，继续使用"]
        if skipByID.waitForExistence(timeout: 3) {
            skipByID.click()
        } else if skipByLabel.waitForExistence(timeout: 3) {
            skipByLabel.click()
        }

        _ = app.wait(for: .runningForeground, timeout: 10)
        app.activate()
        let windowDeadline = Date().addingTimeInterval(20)
        while Date() < windowDeadline, !app.windows.firstMatch.exists {
            app.activate()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(app.windows.firstMatch.exists, "main window should exist; hierarchy=\(app.debugDescription.prefix(2500))")

        // macOS often omits ScrollView accessibilityIdentifier from the AX tree.
        let popular = app.staticTexts["正在热播"]
        let discoverTitle = app.staticTexts["发现"]
        let sidebar = app.outlines.firstMatch
        let entered = popular.waitForExistence(timeout: 40)
            || discoverTitle.waitForExistence(timeout: 2)
            || sidebar.waitForExistence(timeout: 2)
        XCTAssertTrue(entered, "discover content should appear after guest entry; hierarchy=\(app.debugDescription.prefix(4000))")

        let grid = app.descendants(matching: .any)["discover-popular-grid"]
        let loading = app.descendants(matching: .any)["discover-popular-loading"]
        let error = app.descendants(matching: .any)["discover-popular-error"]
        let poster = app.buttons.matching(NSPredicate(format: "label CONTAINS '学生会' OR label CONTAINS '赛博朋克'")).firstMatch

        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            if grid.exists || poster.exists || popular.exists { break }
            if error.exists {
                let retry = app.buttons["discover-popular-retry"]
                if retry.exists { retry.click() }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }

        XCTAssertTrue(
            grid.exists || loading.exists || error.exists || popular.exists || poster.exists,
            "discover should reach loading, grid, posters, or error state"
        )
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "mac-discover-cold"
        attachment.lifetime = .keepAlways
        add(attachment)

        if !grid.exists {
            XCTAssertTrue(error.exists || loading.exists, "expected popular grid or visible failure/loading")
        }
    }
}
