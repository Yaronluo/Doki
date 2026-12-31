import XCTest

/// TV-PAGES-IMPL-001: the library is a content-first page — compact header,
/// seven measured categories (搁置 and 抛弃 stay separate) and a six-column
/// poster wall. These tests drive the real remote focus, not the SwiftUI state
/// alone.
@MainActor
final class LibraryRedesignUITests: XCTestCase {
    private func launch(_ extra: [String] = [], light: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        // One scheme flag only: passing both made --demo-dark win even for the
        // light/reduced screenshots.
        let scheme = extra.contains("--demo-light") ? "--demo-light"
            : (extra.contains("--demo-dark") ? "--demo-dark" : (light ? "--demo-light" : "--demo-dark"))
        let clearHistory = extra.contains("--demo-clear-history") ? [] : ["--demo-clear-history"]
        app.launchArguments = ["--demo-fixtures", scheme, "--demo-tab", "library"]
            + clearHistory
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

    func testCategoriesSwitchContentAndRestorePosterFocus() {
        continueAfterFailure = false
        let app = launch(light: true)
        defer { app.terminate() }

        // 1. Content-first entry: the first poster owns focus.
        let firstCard = focused(app, prefix: "library-demo-")
        XCTAssertTrue(firstCard.waitForExistence(timeout: 15), "The wall must open on a poster")
        XCTAssertTrue(app.staticTexts["我的追番"].exists)
        XCTAssertTrue(app.buttons["navigation-avatar"].exists, "The avatar stays available")
        capture("library-light-all")

        // 2. Move within 全部 and remember a card that is not the watching
        // category's first work, so cross-category memory is observable.
        press(.right, times: 2, pause: 0.35)
        let allCardID = focused(app, prefix: "library-demo-").identifier

        // 3. Up reaches the category rail, with the selected category restored.
        press(.up, times: 1, pause: 0.4)
        let all = app.buttons["library-filter-all"]
        expectFocus(all)
        capture("library-category-focused")

        // 4. Right focuses and immediately applies the watching category.
        press(.right, times: 1, pause: 0.5)
        let watching = app.buttons["library-filter-watching"]
        expectFocus(watching)
        capture("library-watching-selected")

        // 5. Down enters the wall at the category's own remembered work.
        press(.down, times: 1, pause: 0.5)
        let watchingCard = focused(app, prefix: "library-demo-")
        XCTAssertTrue(watchingCard.waitForExistence(timeout: 6), "Watching must expose its posters")
        let watchingID = watchingCard.identifier

        // 6. Up then Down restores that work instead of the first column.
        press(.up, times: 1, pause: 0.4)
        expectFocus(watching)
        press(.down, times: 1, pause: 0.5)
        expectFocus(app.buttons[watchingID], timeout: 6)

        // 7. Return to 全部: its own work is restored, not the watching card.
        press(.up, times: 1, pause: 0.4)
        press(.left, times: 1, pause: 0.5)
        expectFocus(all)
        press(.down, times: 1, pause: 0.5)
        let allCard = focused(app, prefix: "library-demo-")
        XCTAssertTrue(allCard.waitForExistence(timeout: 6))
        XCTAssertEqual(allCard.identifier, allCardID, "全部 must restore its own remembered work")
        XCTAssertNotEqual(allCard.identifier, watchingID)
        capture("library-all-returned")
    }

    func testTwoWatchingKeepsNormalLeftAlignedRows() {
        continueAfterFailure = false
        let app = launch(["--demo-two-watching"], light: true)
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["library-filter-all"].waitForExistence(timeout: 15))
        press(.up, times: 1, pause: 0.4)
        press(.right, times: 1, pause: 0.5)
        let watching = app.buttons["library-filter-watching"]
        expectFocus(watching)
        press(.down, times: 1, pause: 0.5)

        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library-demo-'"))
        XCTAssertEqual(cards.count, 2, "Two watching works must render exactly two posters")
        XCTAssertFalse(app.buttons["library-add"].exists, "No invented filler card")
        let first = cards.element(boundBy: 0)
        let second = cards.element(boundBy: 1)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertEqual(first.frame.midY, second.frame.midY, accuracy: 2,
                       "Both cards share the first row (the focused card scales around its centre)")
        XCTAssertLessThanOrEqual(first.frame.minX, 160, "The first card starts at the content baseline")
        XCTAssertGreaterThanOrEqual(second.frame.minX, first.frame.maxX, "Cards keep the normal gap")
        // The focused card scales by 1.06; the unfocused card keeps the real
        // 240pt layout width. A stretched row would be ~800pt per card.
        XCTAssertLessThanOrEqual(first.frame.width, 260, "A short row must not stretch its posters")
        XCTAssertLessThanOrEqual(second.frame.width, 250, "A short row must not stretch its posters")
        XCTAssertTrue(focused(app, prefix: "library-demo-").exists)
        capture("library-two-watching")
    }

    func testCompletedCategoryNeverLooksUnwatched() {
        continueAfterFailure = false
        let app = launch(light: true)
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["library-filter-all"].waitForExistence(timeout: 15))
        press(.up, times: 1, pause: 0.4)
        press(.right, times: 4, pause: 0.4)
        let completed = app.buttons["library-filter-completed"]
        expectFocus(completed)
        press(.down, times: 1, pause: 0.5)
        let card = focused(app, prefix: "library-demo-")
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        let label = card.label
        XCTAssertTrue(label.contains("已看"), "Completed works say 已看, got \(label)")
        XCTAssertFalse(label.contains("第 1 话"), "Completed works must not be presented as episode one")
        XCTAssertFalse(label.contains("已看 0"), "No invented 0/12 watched count")
        capture("library-completed")

        // The explicit episode action is a rewatch, not an invisible autostart.
        XCUIRemote.shared.press(.select, forDuration: 1)
        let rewatch = app.buttons["重温第 1 话"]
        XCTAssertTrue(rewatch.waitForExistence(timeout: 6), "The menu offers an explicit rewatch")
        capture("library-completed-menu")
    }

    func testLargeCountsKeepEveryCategoryReadable() {
        continueAfterFailure = false
        let app = launch(["--demo-large-library"], light: true)
        defer { app.terminate() }
        let all = app.buttons["library-filter-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 15))
        XCTAssertTrue(all.label.contains("122"), "Three-digit total must be rendered, got \(all.label)")

        let expected: [(String, String)] = [
            ("library-filter-all", "122"),
            ("library-filter-watching", "2"),
            ("library-filter-today", "0"),
            ("library-filter-planned", "13"),
            ("library-filter-completed", "97"),
            ("library-filter-paused", "7"),
            ("library-filter-dropped", "3"),
        ]
        var previousMaxX: CGFloat = 0
        for (identifier, count) in expected {
            let chip = app.buttons[identifier]
            XCTAssertTrue(chip.exists, "\(identifier) must exist")
            XCTAssertTrue(chip.label.contains(count), "\(identifier) must show \(count), got \(chip.label)")
            XCTAssertLessThanOrEqual(chip.frame.maxX, app.frame.maxX - 120,
                                     "\(identifier) must stay inside the safe content width")
            XCTAssertGreaterThanOrEqual(chip.frame.minX, previousMaxX,
                                        "Category chips must not overlap")
            previousMaxX = chip.frame.maxX
            XCTAssertLessThan(chip.frame.height, 80, "Category chips stay light")
        }
        capture("library-large-counts")
    }

    func testPreviewCrossesRowsThenDetailReturns() {
        continueAfterFailure = false
        let app = launch(light: true)
        defer { app.terminate() }
        let first = focused(app, prefix: "library-demo-")
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        let firstID = first.identifier
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["profile-preview-stage"].waitForExistence(timeout: 6))
        let firstTitle = app.descendants(matching: .any)["profile-preview-title"].label
        XCTAssertFalse(app.buttons["navigation-avatar"].exists, "Preview hides the avatar")
        capture("library-preview-first-row")

        // Down keeps the shared preview open and updates the work.
        press(.down, times: 1, pause: 0.6)
        XCTAssertTrue(app.descendants(matching: .any)["profile-preview-stage"].exists,
                      "Preview must survive moving to the next logical row")
        let secondTitle = app.descendants(matching: .any)["profile-preview-title"].label
        XCTAssertNotEqual(firstTitle, secondTitle, "The preview must update with the new row's work")
        press(.up, times: 1, pause: 0.6)
        XCTAssertEqual(app.descendants(matching: .any)["profile-preview-title"].label, firstTitle)

        // Second confirm → detail; Menu returns to the same preview.
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        capture("library-detail")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.descendants(matching: .any)["profile-preview-stage"].waitForExistence(timeout: 6))
        // The last Menu closes the preview and restores the original card.
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons[firstID].waitForExistence(timeout: 6))
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"),
                                                 object: app.buttons[firstID])
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 6), .completed)
        capture("library-preview-return")
    }

    func testSidebarKeepsTranslucentMaterialOverPreview() {
        continueAfterFailure = false
        let app = launch(light: true)
        defer { app.terminate() }
        let first = focused(app, prefix: "library-demo-")
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["profile-preview-stage"].waitForExistence(timeout: 6))
        // Left boundary opens the rail while the work's artwork is the floor.
        press(.left, times: 1, pause: 0.7)
        XCTAssertTrue(app.buttons["navigation-discover"].waitForExistence(timeout: 6),
                      "The sidebar opens over the preview")
        capture("library-sidebar-over-preview")
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.descendants(matching: .any)["profile-preview-stage"].waitForExistence(timeout: 6),
                      "Closing the rail keeps the preview")
        capture("library-sidebar-closed-preview")
    }

    func testEmptyLibraryKeepsCompactDiscoveryState() {
        continueAfterFailure = false
        let app = launch(["--demo-account", "--demo-empty-library"], light: true)
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["我的"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "还没有追番"))
            .firstMatch.waitForExistence(timeout: 6))
        let discover = app.buttons["library-empty"]
        XCTAssertTrue(discover.exists, "The compact empty action stays available")
        XCTAssertLessThan(discover.frame.height, 90, "The empty library is not a full-height stage")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library-demo-'")).firstMatch.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'profile-guest-'")).firstMatch.exists)
        XCTAssertTrue(focused(app, prefix: "library-empty").exists)
        capture("library-empty-library")
    }

    func testLightDarkAndReducedGraphicsScreens() {
        continueAfterFailure = false
        for (arguments, name) in [
            (["--demo-dark"], "library-dark"),
            (["--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"], "library-reduced"),
        ] {
            let app = launch(arguments)
            XCTAssertTrue(app.staticTexts["我的追番"].waitForExistence(timeout: 15))
            XCTAssertTrue(focused(app, prefix: "library-demo-").waitForExistence(timeout: 8))
            capture(name)
            app.terminate()
        }
    }

    func testEmptyCategoryStaysCompactAndReturnsToAll() {
        continueAfterFailure = false
        let app = launch(light: true)
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["library-filter-all"].waitForExistence(timeout: 15))
        press(.up, times: 1, pause: 0.4)
        press(.right, times: 5, pause: 0.4)
        let paused = app.buttons["library-filter-paused"]
        expectFocus(paused)
        let pausedEmpty = app.buttons["library-empty"]
        XCTAssertTrue(pausedEmpty.waitForExistence(timeout: 6), "An empty paused category keeps a short state")
        XCTAssertTrue(pausedEmpty.label.contains("没有搁置的番"), "Paused empty copy stays specific: \(pausedEmpty.label)")
        let pausedLabel = pausedEmpty.label
        XCTAssertLessThan(pausedEmpty.frame.height, 90, "The empty action is a pill, not a stage")
        capture("library-empty-category")

        // 抛弃 is its own category: focusing it must not reuse the paused state.
        press(.right, times: 1, pause: 0.5)
        let dropped = app.buttons["library-filter-dropped"]
        expectFocus(dropped)
        let droppedEmpty = app.buttons["library-empty"]
        XCTAssertTrue(droppedEmpty.waitForExistence(timeout: 6), "An empty dropped category keeps a short state")
        XCTAssertTrue(droppedEmpty.label.contains("没有抛弃的番"), "Dropped has its own empty copy: \(droppedEmpty.label)")
        XCTAssertNotEqual(pausedLabel, droppedEmpty.label,
                          "Paused and dropped must not share one merged empty state")
        capture("library-empty-dropped-category")

        press(.down, times: 1, pause: 0.5)
        expectFocus(droppedEmpty)
        XCUIRemote.shared.press(.select)
        let all = app.buttons["library-filter-all"]
        expectFocus(all, timeout: 8)
        press(.down, times: 1, pause: 0.5)
        XCTAssertTrue(focused(app, prefix: "library-demo-").waitForExistence(timeout: 6))
    }
}
