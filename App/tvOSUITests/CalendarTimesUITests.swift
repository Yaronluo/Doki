import XCTest

final class CalendarTimesUITests: XCTestCase {
    func testFixtureCalendarShowsTimeAndFocusesStageFromPoster() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-tab", "calendar", "--demo-reduce-motion"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 15))
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "calendar-day-")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 8), "Calendar should start with a focused date plate")
        XCUIRemote.shared.press(.down)
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "calendar-demo-")).firstMatch
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: card)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 8), .completed)
        XCTAssertTrue(card.label.contains("播出"), "Calendar poster accessibility label should carry the bgmlist-style clock; got \(card.label)")
        attach(app, name: "calendar-time-poster-focus-dark")
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 0.8)
        attach(app, name: "calendar-time-next-poster-dark")
        app.terminate()
    }

    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
