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

        // Prefer launch-arg guest mode; fall back to tapping the onboarding CTA.
        let skipByID = app.descendants(matching: .any)["auth-skip"]
        let skipByLabel = app.buttons["暂不登录，继续使用"]
        if skipByID.waitForExistence(timeout: 2) {
            skipByID.tap()
        } else if skipByLabel.waitForExistence(timeout: 2) {
            skipByLabel.tap()
        }

        let root = app.descendants(matching: .any)["discover-root"]
        let popularTitle = app.staticTexts["正在热播"]
        let tab = app.descendants(matching: .any)["ios-tab-discover"]

        let entered = root.waitForExistence(timeout: 20)
            || popularTitle.waitForExistence(timeout: 1)
            || tab.waitForExistence(timeout: 1)
        XCTAssertTrue(entered, "discover UI should appear after guest entry; hierarchy=\(app.debugDescription.prefix(4000))")

        let grid = app.descendants(matching: .any)["discover-popular-grid"]
        let loading = app.descendants(matching: .any)["discover-popular-loading"]
        let error = app.descendants(matching: .any)["discover-popular-error"]
        let loadingLabel = app.staticTexts["正在加载热播…"]

        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            if grid.exists { break }
            if error.exists {
                let retry = app.descendants(matching: .any)["discover-popular-retry"]
                if retry.exists { retry.tap() }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }

        XCTAssertTrue(
            grid.exists || loading.exists || error.exists || loadingLabel.exists || popularTitle.exists,
            "discover should reach loading, grid, error, or titled empty state"
        )

        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "ios-discover-cold"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
