import XCTest

/// PROFILE-REDESIGN-003: 「我的」 uses a compact header with trailing account and
/// playback-history pills, adaptive 16:9 continue watching cards, and exposes
/// the watching shelf and history pill inside the first screen.
@MainActor
final class ProfileRedesignUITests: XCTestCase {
    private func launch(_ extra: [String] = [], light: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        // One scheme flag only: passing both made --demo-dark win even for the
        // light/reduced screenshots.
        let scheme = extra.contains("--demo-light") ? "--demo-light"
            : (extra.contains("--demo-dark") ? "--demo-dark" : (light ? "--demo-light" : "--demo-dark"))
        app.launchArguments = ["--demo-fixtures", scheme, "--demo-tab", "profile"]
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

    func testEmptyStateShowsShelfTitlesAndHistoryOnFirstScreen() {
        continueAfterFailure = false
        let app = launch(["--demo-clear-history"], light: true)
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["我的"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["我的追番"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.descendants(matching: .any)["profile-spotlight"].exists,
                       "Spotlight banner must not occlude normal browsing")

        // With empty local history, integrated 「我的追番」 opens cleanly on the first screen.
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library-demo-'"))
        XCTAssertGreaterThanOrEqual(cards.count, 2)
        for index in 0..<2 {
            let card = cards.element(boundBy: index)
            XCTAssertTrue(card.waitForExistence(timeout: 6))
            XCTAssertFalse(card.label.isEmpty)
            XCTAssertLessThanOrEqual(card.frame.maxY, app.frame.maxY - 50,
                                     "Library poster \(index) must be fully on the first screen")
        }
        // The history pill sits in the top-right header row above the integrated library.
        let history = app.buttons["profile-history"]
        let identity = app.buttons["profile-identity"]
        XCTAssertTrue(history.exists && identity.exists, "Header tool pills stay on the first screen")
        XCTAssertLessThanOrEqual(history.frame.maxY, cards.element(boundBy: 0).frame.minY,
                                 "Header history pill sits above the library grid, not over it")
        XCTAssertGreaterThan(history.frame.minX, identity.frame.maxX,
                             "History pill stays to the right of the account pill")

        // Focus order: library poster → Up → category rail → Up → identity/history header.
        XCTAssertTrue(focused(app, prefix: "library-demo-").waitForExistence(timeout: 8))
        press(.up, times: 1, pause: 0.5)
        XCTAssertTrue(focused(app, prefix: "library-filter-").exists)
        press(.up, times: 1, pause: 0.5)
        expectFocus(identity)
        press(.right, times: 1, pause: 0.5)
        expectFocus(history)
        press(.left, times: 1, pause: 0.5)
        expectFocus(identity)
        press(.down, times: 2, pause: 0.5)
        XCTAssertTrue(focused(app, prefix: "library-demo-").exists)
        capture("profile-empty-light")
    }

    func testContinueCardAndShelfFocusOrder() {
        continueAfterFailure = false
        let app = launch(light: true)
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["我的"].waitForExistence(timeout: 15))
        let continueCard = focused(app, prefix: "profile-continue-")
        XCTAssertTrue(continueCard.waitForExistence(timeout: 8), "Continue watching owns the default focus")
        XCTAssertFalse(app.descendants(matching: .any)["profile-spotlight"].exists)
        capture("profile-continue")
        press(.up, times: 1, pause: 0.5)
        let identity = app.buttons["profile-identity"]
        expectFocus(identity)
        capture("profile-identity-focused")
        press(.right, times: 1, pause: 0.5)
        let history = app.buttons["profile-history"]
        expectFocus(history)
        capture("profile-history-focused")
        press(.left, times: 1, pause: 0.5)
        expectFocus(identity)
        press(.down, times: 1, pause: 0.5)
        expectFocus(continueCard)
        press(.down, times: 1, pause: 0.5)
        XCTAssertTrue(focused(app, prefix: "library-filter-").waitForExistence(timeout: 6),
                      "Down from continue watching reaches the integrated library category rail")
        press(.down, times: 1, pause: 0.5)
        XCTAssertTrue(focused(app, prefix: "library-demo-").waitForExistence(timeout: 6),
                      "Down from the category rail enters the library poster wall")
        capture("profile-shelf-focused")
    }

    func testLongNicknameKeepsAccountActionInsideContent() {
        continueAfterFailure = false
        for (extra, name) in [
            (["--demo-long-name"], "profile-long-name-light"),
            (["--demo-long-name", "--demo-clear-history", "--demo-dark"], "profile-long-name-dark"),
        ] {
            let app = launch(extra, light: !extra.contains("--demo-dark"))
            XCTAssertTrue(app.staticTexts["我的"].waitForExistence(timeout: 15))
            let identity = app.buttons["profile-identity"]
            let history = app.buttons["profile-history"]
            XCTAssertTrue(identity.waitForExistence(timeout: 8))
            XCTAssertTrue(history.waitForExistence(timeout: 8))
            XCTAssertTrue(identity.label.contains("账号与同步"),
                          "The account entry stays present: \(identity.label)")
            XCTAssertLessThanOrEqual(identity.frame.width, 320,
                                     "Long nickname truncates inside the compact pill")
            XCTAssertLessThan(identity.frame.maxX, history.frame.minX,
                              "Account pill must not overlap history pill")
            XCTAssertLessThanOrEqual(history.frame.maxX, app.frame.maxX - 120,
                                     "Tool pills must not cross the safe area")
            capture(name)
            app.terminate()
        }
    }

    func testDarkAndReducedGraphics() {
        continueAfterFailure = false
        for (arguments, name) in [
            (["--demo-dark"], "profile-dark"),
            (["--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"], "profile-reduced"),
        ] {
            let app = launch(arguments)
            XCTAssertTrue(app.staticTexts["我的"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.buttons["profile-identity"].waitForExistence(timeout: 8))
            capture(name)
            app.terminate()
        }
    }

    func testGuestEmptyLibraryShowsSignInPrompt() {
        continueAfterFailure = false
        for (schemeFlag, suffix) in [("--demo-dark", "dark"), ("--demo-light", "light")] {
            let app = launch(["--demo-guest-profile", schemeFlag], light: schemeFlag == "--demo-light")
            XCTAssertTrue(app.staticTexts["我的"].waitForExistence(timeout: 15))
            let continueCard = focused(app, prefix: "profile-continue-")
            XCTAssertTrue(continueCard.waitForExistence(timeout: 8),
                          "Guest profile with local playback history focuses continue watching first")
            XCTAssertFalse(app.descendants(matching: .any)["profile-spotlight"].exists)
            XCTAssertFalse(app.staticTexts["本季热门"].exists,
                           "Guest empty state must not render a seasonal poster showcase")
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'profile-guest-'")).firstMatch.exists)
            XCTAssertTrue(app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", "还没有追番"))
                .firstMatch.waitForExistence(timeout: 6))
            capture("profile-guest-prompt-\(suffix)")

            press(.down, times: 1, pause: 0.5)
            let signInPrompt = app.buttons["library-empty"]
            expectFocus(signInPrompt)
            XCTAssertTrue(signInPrompt.label.contains("登录 Bangumi"))
            XCTAssertLessThanOrEqual(signInPrompt.frame.maxY, app.frame.maxY - 24,
                                     "Bangumi sync action must fit cleanly inside the first screen")
            if suffix == "dark" {
                capture("profile-guest-prompt-focused-dark")
            }
            app.terminate()
        }
    }
}
