import XCTest

@MainActor
final class InteractionUITests: XCTestCase {
    private func launch(_ tab: String, clearHistory: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-tab", tab, "--demo-search-query", "星海"]
            + (clearHistory ? ["--demo-clear-history"] : [])
        app.launch(); app.activate()
        return app
    }

    private func openMenu(_ app: XCUIApplication) {
        for _ in 0..<12 {
            if app.buttons["navigation-discover"].exists { return }
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTFail("The sidebar must be reachable")
    }

    private func expectFocus(_ element: XCUIElement) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testLibrarySidebarRestoresFilterRatherThanOldCard() {
        continueAfterFailure = false
        let app = launch("library", clearHistory: true)
        defer { app.terminate() }
        let all = app.buttons["library-filter-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 15))
        // Visit a card first, then return to the categories; both need memory.
        for _ in 0..<4 where !app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library-demo-' AND hasFocus == true")).firstMatch.exists {
            XCUIRemote.shared.press(.down)
        }
        for _ in 0..<5 where !all.hasFocus { XCUIRemote.shared.press(.up) }
        expectFocus(all)
        XCUIRemote.shared.press(.right)
        let watching = app.buttons["library-filter-watching"]
        expectFocus(watching)
        XCUIRemote.shared.press(.select)
        capture("library-filter-before-menu")
        openMenu(app)
        XCUIRemote.shared.press(.right)
        // The sidebar closes on Right. Opening it from the category rail must
        // restore that rail entry, not an old poster card.
        let returned = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(returned.waitForExistence(timeout: 5))
        XCTAssertFalse(returned.identifier.hasPrefix("library-demo-"),
                       "Sidebar close must not restore an old poster card")
        capture("library-filter-after-menu")
    }

    func testCalendarSidebarRestoresDateRatherThanOldCard() {
        continueAfterFailure = false
        let app = launch("calendar")
        defer { app.terminate() }
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'calendar-demo-'")).firstMatch
        XCTAssertTrue(cards.waitForExistence(timeout: 15))
        for _ in 0..<5 {
            if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'calendar-demo-' AND hasFocus == true")).firstMatch.exists { break }
            XCUIRemote.shared.press(.down)
        }
        XCUIRemote.shared.press(.up)
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'calendar-day-' AND hasFocus == true")).firstMatch
        XCTAssertTrue(day.exists)
        let identifier = day.identifier
        capture("calendar-date-before-menu")
        openMenu(app)
        XCUIRemote.shared.press(.right)
        expectFocus(app.buttons[identifier])
        capture("calendar-date-after-menu")
    }

    func testEveryRootPageKeepsFocusedControlsOnScreen() {
        continueAfterFailure = false
        for tab in ["discover", "catalog", "calendar", "search", "profile", "settings"] {
            let app = launch(tab)
            // The native search keyboard can cover the avatar. Its results
            // are the page anchor; the focus/frame assertions below still
            // include the system keyboard and every subsequent destination.
            let anchor = app.buttons[tab == "search" ? "search-demo-subject-01"
                : tab == "catalog" ? "catalog-tool-filter"
                : tab == "profile" ? "profile-identity"
                : tab == "settings" ? "settings-row-Bangumi 账号"
                : "navigation-avatar"]
            XCTAssertTrue(anchor.waitForExistence(timeout: 15), "\(tab) anchor missing: \(anchor.identifier)")
            Thread.sleep(forTimeInterval: 0.8)
            capture("\(tab)-entry")
            for step in 0..<7 {
                XCUIRemote.shared.press(.down)
                Thread.sleep(forTimeInterval: 0.45)
                let focus = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
                if !focus.exists {
                    XCTFail("\(tab) lost focus at step \(step)")
                    return
                }
                let frame = focus.frame
                XCTAssertGreaterThanOrEqual(frame.minY, 0, "\(tab): \(focus.identifier) is above screen")
                XCTAssertLessThanOrEqual(frame.maxY, app.frame.maxY + 1, "\(tab): \(focus.identifier) is below screen")
                if step == 2 || step == 6 { capture("\(tab)-down-\(step)") }
            }
            app.terminate()
        }
    }

    func testContinueWatchingUsesEpisodeStillsOnDiscoverAndProfile() throws {
        continueAfterFailure = false
        let darkApp = XCUIApplication()
        // Real local history: the isolated UI-test defaults have no continue rows.
        darkApp.launchArguments = ["--demo-skip-auth", "--demo-dark", "--demo-tab", "discover"]
        darkApp.launch(); darkApp.activate()
        try captureContinueStills(darkApp, prefix: "tv-continue-stills")
        darkApp.terminate()

        let lightApp = XCUIApplication()
        lightApp.launchArguments = ["--demo-skip-auth", "--demo-light", "--demo-tab", "discover"]
        lightApp.launch(); lightApp.activate()
        try captureContinueStills(lightApp, prefix: "tv-continue-stills-light")
        lightApp.terminate()
    }

    private func captureContinueStills(_ app: XCUIApplication, prefix: String) throws {
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 25))
        let continueCards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'continue-'"))
        for _ in 0..<8 where !continueCards.firstMatch.exists {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.45)
        }
        let discoverCard = continueCards.firstMatch
        guard discoverCard.exists else {
            throw XCTSkip("This Apple TV simulator has no local playback history")
        }
        for _ in 0..<8 where !discoverCard.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.35)
        }
        Thread.sleep(forTimeInterval: 5)
        capture("\(prefix)-discover")

        openMenu(app)
        for _ in 0..<4 {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.45)
        }
        XCTAssertTrue(app.buttons["navigation-profile"].hasFocus, "Menu should reach 我的")
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 1.2)

        let profileCards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'profile-continue-'"))
        for _ in 0..<8 where !profileCards.firstMatch.exists {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.45)
        }
        let profileCard = profileCards.firstMatch
        guard profileCard.exists else {
            throw XCTSkip("Profile continue shelf is missing")
        }
        for _ in 0..<6 where !profileCard.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.35)
        }
        Thread.sleep(forTimeInterval: 5)
        capture("\(prefix)-profile")
    }

    func testSettingsLowerRowReturnsToSameVisibleRow() {
        continueAfterFailure = false
        let app = launch("settings")
        defer { app.terminate() }
        let target = app.buttons["settings-row-诊断"]
        XCTAssertTrue(app.buttons["settings-row-Bangumi 账号"].waitForExistence(timeout: 15))
        for _ in 0..<12 where !target.hasFocus { XCUIRemote.shared.press(.down) }
        expectFocus(target)
        let before = target.frame
        capture("settings-lower-row-before")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["诊断"].waitForExistence(timeout: 8))
        XCUIRemote.shared.press(.menu)
        expectFocus(target)
        XCTAssertEqual(target.frame.minY, before.minY, accuracy: 4, "Returning must preserve the viewport")
        capture("settings-lower-row-return")
    }
}
