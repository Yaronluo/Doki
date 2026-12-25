import XCTest

@MainActor
final class SmokeUITests: XCTestCase {
    func testExploreAccessibilityTree() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        Thread.sleep(forTimeInterval: 3)
        print("TREE_START")
        print(app.debugDescription)
        print("TREE_END")
        attach(name: "01-discover")

        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1)
        attach(name: "02-down")
        print("TREE_DOWN_START")
        print(app.debugDescription)
        print("TREE_DOWN_END")
    }

    func testCollapsedNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 2)
        attach(name: "collapsed-avatar-dark")
        XCUIRemote.shared.press(.up)
        Thread.sleep(forTimeInterval: 1)
        attach(name: "after-up")
        XCTAssertTrue(app.buttons["navigation-discover"].waitForExistence(timeout: 5))
        attach(name: "expanded-matte-dark")
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["navigation-discover"].exists)
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(app.buttons["navigation-discover"].waitForExistence(timeout: 5))
        // discover → catalog → calendar → profile (library is unified inside profile).
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertFalse(app.buttons["navigation-library"].exists)
        XCTAssertTrue(app.buttons["navigation-profile"].hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["我的追番"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["navigation-avatar"].exists)
        attach(name: "frosted-library-dark")
        print("NAVIGATION_ASSERTIONS_PASSED")
        app.terminate()
    }

    func testColoredBackgroundAndFocusedSegments() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-tab", "library", "--demo-clear-history", "--demo-reduce-motion"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["library-filter-all"].waitForExistence(timeout: 15))
        // With empty continue watching, the page opens on its first library poster;
        // one Up reaches the category rail.
        XCUIRemote.shared.press(.up)
        Thread.sleep(forTimeInterval: 0.6)
        let focused = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "library-filter-")).firstMatch
        XCTAssertTrue(focused.exists, "The category rail must receive focus above the wall")
        attach(name: "library-filter-focused-dark")
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 0.4)
        let watching = app.buttons["library-filter-watching"]
        XCTAssertTrue(watching.hasFocus)
        XCTAssertLessThan(watching.frame.height, 80, "Focus must not add an oversized system plate")
        XCTAssertLessThanOrEqual(app.buttons["library-filter-all"].frame.maxX, watching.frame.minX)
        XCTAssertLessThanOrEqual(watching.frame.maxX, app.buttons["library-filter-today"].frame.minX)
        attach(name: "library-filter-watching-dark")
        XCUIRemote.shared.press(.up)
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(app.buttons["navigation-profile"].waitForExistence(timeout: 5))
        attach(name: "navigation-color-translucency-dark")
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 5))
        print("COLORED_BACKGROUND_FOCUS_ASSERTIONS_PASSED")
        app.terminate()
    }

    func testCalendarAndSettingsFocusedControls() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-tab", "calendar", "--demo-reduce-motion"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 15))
        for _ in 0..<6 {
            if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "calendar-day-")).firstMatch.exists { break }
            XCUIRemote.shared.press(app.buttons["navigation-avatar"].hasFocus ? .down : .up)
        }
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "calendar-day-")).firstMatch
        XCTAssertTrue(day.exists)
        XCTAssertLessThan(day.frame.height, 115)
        attach(name: "calendar-focused-day-dark")
        XCUIRemote.shared.press(.right)
        attach(name: "calendar-focused-next-day-dark")
        app.terminate()
        app.launchArguments = ["--demo-fixtures", "--demo-light", "--demo-tab", "settings", "--demo-reduce-motion"]
        app.launch(); app.activate()
        let focusedRow = app.buttons["settings-row-Bangumi 账号"]
        XCTAssertTrue(focusedRow.waitForExistence(timeout: 15))
        for _ in 0..<6 where !focusedRow.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(focusedRow.hasFocus)
        attach(name: "settings-focused-row-light")
        print("CALENDAR_SETTINGS_FOCUS_ASSERTIONS_PASSED")
        app.terminate()
    }

    private func attach(name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
