import XCTest

@MainActor
final class ShelfFocusUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dense-shelves", "--demo-dark"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        expectFocus(app, "hero-primary")
        for _ in 0..<5 where !app.buttons["season-demo-subject-01"].hasFocus { XCUIRemote.shared.press(.down) }
        expectFocus(app, "season-demo-subject-01")
        XCUIRemote.shared.press(.right)
        expectFocus(app, "season-demo-subject-02")
        return app
    }

    private func expectFocus(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = app.buttons[id]
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: target)
        let result = XCTWaiter.wait(for: [expectation], timeout: 4)
        if result != .completed {
            print("EXPECTED", id, "ACTUAL", app.buttons.matching(NSPredicate(format: "hasFocus == true")).allElementsBoundByIndex.map(\.identifier))
            capture("unexpected-\(id)")
        }
        XCTAssertEqual(result, .completed, "One command must land on the adjacent row and preserve its column", file: file, line: line)
        XCTAssertGreaterThanOrEqual(target.frame.minY, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(target.frame.maxY, app.frame.maxY + 1, "Focus must remain on screen", file: file, line: line)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testOnePressMovesExactlyOneOfThreeRows() {
        let app = launch()
        defer { app.terminate() }
        // Eight recommendations + four recommendations + today's shelf.
        // The old five-pick fixture had no middle row to accidentally skip.
        for _ in 0..<3 {
            XCUIRemote.shared.press(.down)
            expectFocus(app, "season-demo-subject-10")
            XCUIRemote.shared.press(.down)
            expectFocus(app, "today-demo-subject-01")
            XCUIRemote.shared.press(.up)
            expectFocus(app, "season-demo-subject-10")
            XCUIRemote.shared.press(.up)
            expectFocus(app, "season-demo-subject-02")
        }
        capture("three-row-focus")
    }

    func testPlainShelfUpRestoresVisibleHeroWithoutPreview() {
        let app = launch()
        defer { app.terminate() }
        for _ in 0..<4 where !app.buttons["hero-primary"].hasFocus { XCUIRemote.shared.press(.up) }
        expectFocus(app, "hero-primary")
        for _ in 0..<4 where !app.buttons["season-demo-subject-01"].hasFocus { XCUIRemote.shared.press(.down) }
        expectFocus(app, "season-demo-subject-01")
        capture("plain-shelf-return-with-focus")
    }

    func testLiveThreeRowsMoveOneAtATime() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live network test")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-dark", "--demo-hub-url", ""]
        app.launch(); app.activate()
        defer { app.terminate() }
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'season-bgm-'")).firstMatch
        XCTAssertTrue(cards.waitForExistence(timeout: 35))
        func row(_ offset: Int) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "discover-shelf-season-\(offset)").firstMatch
        }
        for _ in 0..<8 {
            if row(0).buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists { break }
            XCUIRemote.shared.press(.down)
        }
        let focused = row(0).buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.exists)
        let first = focused.identifier
        func ids(_ offset: Int) -> [String] {
            var seen = Set<String>()
            return row(offset).buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'season-bgm-'"))
                .allElementsBoundByIndex.map(\.identifier).filter { seen.insert($0).inserted }
        }
        let column = try XCTUnwrap(ids(0).firstIndex(of: first))
        print("LIVE_SHELF_ORIGIN", first, "column", column, "row", ids(0))
        expectFocus(app, first)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(row(8).waitForExistence(timeout: 5))
        let middleIDs = ids(8)
        let middle = try XCTUnwrap(middleIDs.isEmpty ? nil : middleIDs[min(column, middleIDs.count - 1)])
        expectFocus(app, middle)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(row(16).waitForExistence(timeout: 5))
        let lastIDs = ids(16)
        let last = try XCTUnwrap(lastIDs.isEmpty ? nil : lastIDs[min(column, lastIDs.count - 1)])
        expectFocus(app, last)
        XCUIRemote.shared.press(.up)
        expectFocus(app, middle)
        XCUIRemote.shared.press(.up)
        expectFocus(app, first)
        capture("live-three-row-focus")
    }

    func testExpandedPreviewMovesAcrossRowsWithoutClosing() {
        let app = launch()
        defer { app.terminate() }
        XCUIRemote.shared.press(.select)
        let stage = app.descendants(matching: .any)["shelf-preview"].firstMatch
        XCTAssertTrue(stage.waitForExistence(timeout: 5))
        for _ in 0..<2 {
            XCUIRemote.shared.press(.down)
            expectFocus(app, "season-demo-subject-10")
            XCTAssertTrue(stage.exists)
            capture("preview-middle-row")
            XCUIRemote.shared.press(.down)
            expectFocus(app, "today-demo-subject-01")
            XCTAssertTrue(stage.exists)
            capture("preview-last-row")
            XCUIRemote.shared.press(.up)
            expectFocus(app, "season-demo-subject-10")
            XCTAssertTrue(stage.exists)
            XCUIRemote.shared.press(.up)
            expectFocus(app, "season-demo-subject-02")
            XCTAssertTrue(stage.exists)
        }
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(stage.waitForNonExistence(timeout: 5))
        expectFocus(app, "season-demo-subject-02")
        capture("preview-menu-return-wall")
    }
}
