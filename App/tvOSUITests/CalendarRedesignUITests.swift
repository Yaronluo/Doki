import XCTest

/// TV-PAGES-IMPL-001: the calendar is a compact seven-day rail plus a poster
/// wall. These tests verify the real remote path: date focus changes the day,
/// the selected day is reflected in the summary, and posters use the shared
/// preview/detail contract.
@MainActor
final class CalendarRedesignUITests: XCTestCase {
    private func launch(_ extra: [String] = [], light: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        // One scheme flag only: passing both made --demo-dark win even for the
        // light/reduced screenshots.
        let scheme = extra.contains("--demo-light") ? "--demo-light"
            : (extra.contains("--demo-dark") ? "--demo-dark" : (light ? "--demo-light" : "--demo-dark"))
        app.launchArguments = ["--demo-fixtures", scheme, "--demo-tab", "calendar"]
            + extra.filter { $0 != "--demo-light" && $0 != "--demo-dark" }
        app.launch(); app.activate()
        return app
    }

    private func focused(_ app: XCUIApplication, prefix: String) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", prefix)
        ).firstMatch
    }

    private func expectFocus(_ element: XCUIElement, timeout: TimeInterval = 6) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasFocus == true"), object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
                       "Expected focus on \(element.identifier)")
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    private func press(_ direction: XCUIRemote.Button, times: Int, pause: TimeInterval = 0.22) {
        for _ in 0..<times {
            XCUIRemote.shared.press(direction)
            Thread.sleep(forTimeInterval: pause)
        }
    }

    func testSevenDayRailSelectionAndPosterPreview() {
        continueAfterFailure = false
        let app = launch(light: true)
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["放送日历"].waitForExistence(timeout: 15))
        let today = focused(app, prefix: "calendar-day-")
        XCTAssertTrue(today.waitForExistence(timeout: 10), "The rail owns the initial focus")
        let todayID = today.identifier
        let railY = today.frame.minY
        capture("calendar-light-today")

        // All seven plates are inside the safe content width, in one row.
        let days = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'calendar-day-'"))
        XCTAssertEqual(days.count, 7, "The whole seven-day window must be visible")
        var previousMaxX: CGFloat = 0
        for index in 0..<days.count {
            let plate = days.element(boundBy: index)
            XCTAssertLessThanOrEqual(plate.frame.maxX, app.frame.maxX - 100,
                                     "Date plate \(index) crosses the safe area")
            XCTAssertGreaterThanOrEqual(plate.frame.minX, previousMaxX, "Date plates must not overlap")
            XCTAssertEqual(plate.frame.minY, railY, accuracy: 2)
            previousMaxX = plate.frame.maxX
        }

        // Right moves the selected day and its summary without Select.
        press(.right, times: 1, pause: 0.6)
        let nextDay = focused(app, prefix: "calendar-day-")
        XCTAssertTrue(nextDay.exists)
        XCTAssertNotEqual(nextDay.identifier, todayID, "Right must move the focused date")
        let summary = app.descendants(matching: .any)["calendar-day-summary"]
        XCTAssertTrue(summary.exists, "The compact day summary is present")
        let datePart = nextDay.label.components(separatedBy: "，").first ?? ""
        XCTAssertTrue(summary.label.contains(datePart),
                      "Summary \(summary.label) must follow the selected day \(datePart)")

        // Down enters the day's poster wall; Select opens the shared preview.
        press(.down, times: 1, pause: 0.6)
        let poster = focused(app, prefix: "calendar-demo-")
        XCTAssertTrue(poster.waitForExistence(timeout: 6), "Posters receive focus below the rail")
        capture("calendar-poster-focused")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["calendar-preview-stage"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["navigation-avatar"].exists, "Preview hides the avatar")
        capture("calendar-preview")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch.waitForExistence(timeout: 5))
        press(.up, times: 1, pause: 0.5)
        let restoredDay = focused(app, prefix: "calendar-day-")
        XCTAssertEqual(restoredDay.identifier, nextDay.identifier, "The selected date is restored")
        capture("calendar-preview-return")
    }

    func testEmptyDayShowsShortStateAndRailStaysUsable() {
        continueAfterFailure = false
        let app = launch(light: true)
        defer { app.terminate() }
        XCTAssertFalse(app.buttons["library-filter-all"].exists)
        XCTAssertTrue(app.staticTexts["放送日历"].waitForExistence(timeout: 15))
        XCTAssertTrue(focused(app, prefix: "calendar-day-").waitForExistence(timeout: 10))
        // Fixture window: today+4 has no airing works.
        press(.right, times: 4, pause: 0.5)
        let emptyDay = focused(app, prefix: "calendar-day-")
        XCTAssertTrue(emptyDay.exists)
        let empty = app.descendants(matching: .any)["calendar-empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 6), "An empty day keeps a short explanation")
        XCTAssertLessThan(empty.frame.height, 90, "The empty day is not a stage")
        capture("calendar-empty-day")
        // The rail remains operable: go back to today and see posters again.
        press(.left, times: 4, pause: 0.35)
        press(.down, times: 1, pause: 0.6)
        XCTAssertTrue(focused(app, prefix: "calendar-demo-").waitForExistence(timeout: 6))
    }

    func testTimesFailureKeepsCachedScheduleAndReportsStatus() {
        continueAfterFailure = false
        let app = launch(["--demo-calendar-times-failure"], light: true)
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["放送日历"].waitForExistence(timeout: 15))
        let failure = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "播放时刻更新失败")
        ).firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 6), "The clock failure is reported in the header")
        // The cached day list and posters stay on screen.
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'calendar-day-'")).count, 7)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'calendar-demo-'")).firstMatch.exists,
                      "A failed time refresh must not clear the cached schedule")
        capture("calendar-times-failure")
    }

    func testLightDarkAndReducedGraphicsScreens() {
        continueAfterFailure = false
        for (arguments, name) in [
            (["--demo-light"], "calendar-light"),
            (["--demo-dark"], "calendar-dark"),
            (["--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"], "calendar-reduced"),
        ] {
            let app = launch(arguments, light: false)
            XCTAssertTrue(app.staticTexts["放送日历"].waitForExistence(timeout: 15))
            XCTAssertTrue(focused(app, prefix: "calendar-day-").waitForExistence(timeout: 8))
            capture(name)
            app.terminate()
        }
    }
}
