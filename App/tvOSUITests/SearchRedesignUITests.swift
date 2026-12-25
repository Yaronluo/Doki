import XCTest

/// SEARCH-REDESIGN-001: Search uses intrinsic-width recent-search capsules,
/// crisp light/dark focus styling, a symmetrical 6-column poster grid without
/// right-edge clipping, and centered state stages with retry recovery.
@MainActor
final class SearchRedesignUITests: XCTestCase {
    private func launch(_ extra: [String] = [], light: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        let scheme = light ? "--demo-light" : "--demo-dark"
        app.launchArguments = ["--demo-fixtures", scheme, "--demo-tab", "search"] + extra
        app.launch()
        app.activate()
        return app
    }

    private func expectFocus(_ element: XCUIElement, timeout: TimeInterval = 6, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasFocus == true"),
            object: element
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [expectation], timeout: timeout),
            .completed,
            "Expected focus on \(element.identifier)",
            file: file,
            line: line
        )
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testIdleLightAndDarkCapsulesAndSixColumnSymmetry() {
        continueAfterFailure = false
        let app = launch(["--demo-discovery", "--demo-search-history"], light: true)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))

        let firstHistory = app.buttons["history-葬送的芙莉莲"]
        let shortHistory = app.buttons["history-星海"]
        let manage = app.buttons["history-manage"]
        XCTAssertTrue(firstHistory.waitForExistence(timeout: 10))
        XCTAssertTrue(shortHistory.exists)
        XCTAssertTrue(manage.exists)
        XCTAssertLessThan(
            shortHistory.frame.width,
            firstHistory.frame.width,
            "Recent search pills must size to their text rather than uniform bricks"
        )
        XCTAssertLessThanOrEqual(manage.frame.maxX, app.frame.maxX - 100)

        // Verify 6 symmetrical posters in「正在热播」with zero right-edge clipping.
        let popularCards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'popular-'"))
        XCTAssertTrue(popularCards.firstMatch.waitForExistence(timeout: 10))
        let firstRowY = popularCards.firstMatch.frame.minY
        let firstRowCards = (0..<popularCards.count)
            .map { popularCards.element(boundBy: $0) }
            .filter { abs($0.frame.minY - firstRowY) <= 5 }
            .sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertEqual(firstRowCards.count, 6, "Idle shelf must render 6 symmetrical columns per row")
        if let lastCard = firstRowCards.last {
            XCTAssertLessThanOrEqual(
                lastCard.frame.maxX,
                app.frame.maxX - 100,
                "6th poster must sit comfortably inside the right safe margin with no chopped 7th card"
            )
        }
        capture("search-idle-light")

        // Move from keyboard down into recent search capsules.
        XCUIRemote.shared.press(.down)
        expectFocus(firstHistory)
        capture("search-history-focused-light")

        for _ in 0..<6 where !manage.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 0.2)
        }
        expectFocus(manage)

        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["清空搜索历史"].waitForExistence(timeout: 8))
        capture("search-manage-sheet-light")

        XCUIRemote.shared.press(.menu)
        expectFocus(manage)
        app.terminate()

        // Verify Dark Mode idle state with history capsule focus.
        let dark = launch(["--demo-discovery", "--demo-search-history"], light: false)
        defer { dark.terminate() }
        XCTAssertTrue(dark.keyboards.firstMatch.waitForExistence(timeout: 15))
        let darkHistory = dark.buttons["history-葬送的芙莉莲"]
        XCTAssertTrue(darkHistory.waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.down)
        expectFocus(darkHistory)
        capture("search-idle-dark")
    }

    func testEmptyAndErrorStatesAndRetry() {
        continueAfterFailure = false
        let emptyApp = launch(["--demo-search-query", "不存在的番剧"], light: true)
        XCTAssertTrue(emptyApp.keyboards.firstMatch.waitForExistence(timeout: 15))
        let clearButton = emptyApp.buttons["search-empty-clear"]
        XCTAssertTrue(clearButton.waitForExistence(timeout: 12))
        capture("search-empty-light")

        for _ in 0..<6 where !clearButton.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.25)
        }
        expectFocus(clearButton)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(emptyApp.staticTexts["正在热播"].waitForExistence(timeout: 8))
        emptyApp.terminate()

        let errorApp = launch(["--demo-search-query", "星海", "--demo-search-error"], light: false)
        defer { errorApp.terminate() }
        XCTAssertTrue(errorApp.keyboards.firstMatch.waitForExistence(timeout: 15))
        let retryButton = errorApp.buttons["search-error-retry"]
        XCTAssertTrue(retryButton.waitForExistence(timeout: 12))
        capture("search-error-dark")

        for _ in 0..<6 where !retryButton.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.25)
        }
        expectFocus(retryButton)
        XCUIRemote.shared.press(.select)

        let recovered = errorApp.buttons["search-demo-subject-01"]
        XCTAssertTrue(recovered.waitForExistence(timeout: 8))
        expectFocus(recovered)
        capture("search-error-recovered-dark")
    }

    func testMultiEntitySearchScopesAndCards() {
        continueAfterFailure = false
        let studioApp = launch(["--demo-search-query", "京都动画"], light: true)
        XCTAssertTrue(studioApp.keyboards.firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(studioApp.buttons["scope-all"].waitForExistence(timeout: 10))
        XCTAssertTrue(studioApp.buttons["scope-studios"].exists)
        XCTAssertTrue(studioApp.buttons["scope-voiceActors"].exists)
        XCTAssertTrue(studioApp.buttons["scope-staff"].exists)
        XCTAssertTrue(studioApp.buttons["scope-characters"].exists)
        XCTAssertTrue(studioApp.buttons["entity-person-2481"].waitForExistence(timeout: 10))
        capture("tv-search-all-studio-light")
        studioApp.terminate()

        let charApp = launch(["--demo-search-query", "芙莉莲", "--demo-search-scope", "characters"], light: false)
        defer { charApp.terminate() }
        XCTAssertTrue(charApp.keyboards.firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(charApp.buttons["entity-character-80452"].waitForExistence(timeout: 12))
        capture("tv-search-characters-dark")
    }
}
