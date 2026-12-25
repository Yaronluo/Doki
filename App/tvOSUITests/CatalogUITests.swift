import XCTest

@MainActor
final class CatalogUITests: XCTestCase {
    func testEpisodeActionsKeepSelectedEpisodeAfterFocusLeavesCard() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-route", "detail", "--demo-subject", "demo-subject-01", "--demo-reduce-motion"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 15))
        let first = app.buttons["demo-subject-01-ep-01"]
        for _ in 0..<10 {
            if first.exists && first.hasFocus { break }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(first.hasFocus)
        XCUIRemote.shared.press(.right)
        let second = app.buttons["demo-subject-01-ep-02"]
        XCTAssertTrue(second.hasFocus)
        XCUIRemote.shared.press(.select, forDuration: 1)
        let mapping = app.buttons.matching(identifier: "匹配弹幕").firstMatch
        XCTAssertTrue(mapping.waitForExistence(timeout: 5))
        let focusedMapping = app.buttons.matching(identifier: "匹配弹幕").matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<4 where !focusedMapping.exists { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(focusedMapping.exists)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "第 2 话")).firstMatch.waitForExistence(timeout: 5),
                      "The mapping sheet must keep episode 2 after the card loses focus")
        capture("selected-episode-mapping")
        app.terminate()
    }

    func testLiveCatalogDetailAndReturn() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live network test")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-dark", "--demo-hub-url", ""]
        app.launch()
        app.activate()
        let poster = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "season-bgm-")).firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 35), "Bangumi posters must replace the fixture catalog")
        Thread.sleep(forTimeInterval: 8)
        capture("live-discover-dark")
        print("CATALOG_HOME_TREE\n\(app.debugDescription)")
        for _ in 0..<8 {
            let current = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if current.exists && current.identifier.hasPrefix("season-bgm-") { break }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.4)
        }
        let focused = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.identifier.hasPrefix("season-bgm-"))
        let posterID = focused.identifier
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 1)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 8)
        capture("live-detail-dark")
        print("CATALOG_DETAIL_TREE\n\(app.debugDescription)")
        XCTAssertFalse(app.staticTexts["自造条目"].exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons[posterID].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2)
        capture("live-return")
        print("CATALOG_RETURN_FOCUS \(app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.identifier)")
        print("CATALOG_UI_ASSERTIONS_PASSED")
        app.terminate()
    }
    func testLiveLightCalendarSearchAndSettings() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live network test")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-light", "--demo-hub-url", "", "--demo-tab", "calendar", "--demo-reduce-motion", "--demo-reduce-transparency"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "calendar-bgm-")).firstMatch.waitForExistence(timeout: 35))
        Thread.sleep(forTimeInterval: 7); capture("live-calendar-light-reduced")
        app.terminate()
        app.launchArguments = ["--demo-light", "--demo-hub-url", "", "--demo-tab", "search", "--demo-search-query", "葬送的芙莉莲"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-bgm-")).firstMatch.waitForExistence(timeout: 35))
        Thread.sleep(forTimeInterval: 7); capture("live-search-light")
        app.terminate()
        app.launchArguments = ["--demo-light", "--demo-route", "hub", "--demo-reduce-transparency", "--demo-reduce-motion"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["保存并检查"].waitForExistence(timeout: 15))
        capture("hub-settings-light-reduced")
        print("CATALOG_LIGHT_ASSERTIONS_PASSED")
        app.terminate()
    }
    func testHubFailureKeepsCatalog() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live network test")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-dark", "--demo-hub-url", ""]
        app.launch(); app.activate()
        let posters = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "season-bgm-"))
        XCTAssertTrue(posters.firstMatch.waitForExistence(timeout: 35))
        app.terminate()
        app.launchArguments = ["--demo-dark", "--demo-hub-url", "http://127.0.0.1:9"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["重试"].waitForExistence(timeout: 25))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "season-bgm-")).firstMatch.exists)
        capture("hub-failure-preserves-catalog")
        print("CATALOG_FAILURE_ASSERTIONS_PASSED")
        app.terminate()
        app.launchArguments = ["--demo-dark", "--demo-hub-url", ""]
        app.launch(); app.activate()
        app.terminate()
    }
    func testCollapsedNavigationAndHubPairing() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live network test")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-light", "--demo-hub-url", ""]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "season-bgm-")).firstMatch.waitForExistence(timeout: 35))
        let avatar = app.buttons["navigation-avatar"]
        XCTAssertTrue(avatar.exists)
        XCTAssertLessThan(avatar.frame.minY, 120)
        XCTAssertLessThan(avatar.frame.minX, 160)
        XCTAssertFalse(app.buttons["sparkles"].exists)
        Thread.sleep(forTimeInterval: 10)
        capture("collapsed-navigation-full-width-light")
        app.terminate()
        app.launchArguments = ["--demo-dark", "--demo-hub-url", "http://127.0.0.1:18080", "--demo-route", "auth"]
        app.launch(); app.activate()
        XCTAssertTrue(app.staticTexts["pairing-code"].waitForExistence(timeout: 20))
        capture("real-hub-tv-pairing")
        app.terminate()
        app.launchArguments = ["--demo-dark", "--demo-hub-url", ""]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "season-bgm-")).firstMatch.waitForExistence(timeout: 35))
    }
    func testPopularCarouselAndMenuPause() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live network test")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-dark", "--demo-hub-url", "http://127.0.0.1:18080"]
        app.launch(); app.activate()
        let page = app.descendants(matching: .any)["hero-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 35))
        XCTAssertFalse(app.staticTexts["Bangumi 热门"].exists)
        XCTAssertFalse(app.buttons["sparkles"].exists)
        let first = try XCTUnwrap(page.value as? String)
        capture("popular-carousel-dark")
        let advanced = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", first), object: page)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 45), .completed)
        capture("popular-carousel-next")
        let beforeMenu = page.value as? String
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(app.buttons["navigation-discover"].waitForExistence(timeout: 5))
        capture("popular-matte-navigation-dark")
        Thread.sleep(forTimeInterval: 9)
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 5))
        XCTAssertEqual(page.value as? String, beforeMenu, "Opening the menu must pause automatic rotation")
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.buttons["hero-primary"])
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 4), .completed, "Closing the menu restores content focus")
        let seasonFocus = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "season-bgm-")).firstMatch
        for _ in 0..<8 where !seasonFocus.exists { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(seasonFocus.exists, "Select an actual poster, including when a recoverable network error adds a retry row")
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 1)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 3)
        capture("popular-detail-flat-controls")
        XCTAssertFalse(app.buttons["navigation-avatar"].exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 8))
        capture("popular-detail-return")
        for _ in 0..<8 where !seasonFocus.exists { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "season-bgm-")).firstMatch.exists)
        capture("discover-shelf-colored-background")
        print("POPULAR_CAROUSEL_ASSERTIONS_PASSED")
        app.terminate()
    }

    func testReducedMatteNavigationAndManualCarousel() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"]
        app.launch(); app.activate()
        let page = app.descendants(matching: .any)["hero-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        let first = page.value as? String
        Thread.sleep(forTimeInterval: 9)
        XCTAssertEqual(page.value as? String, first)
        capture("carousel-reduced-light")
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(app.buttons["navigation-discover"].waitForExistence(timeout: 5))
        capture("navigation-solid-reduced-light")
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["hero-primary"].hasFocus)
        XCUIRemote.shared.press(.right)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", first ?? ""), object: page)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
        capture("carousel-manual-reduced-light")
        print("REDUCED_MATTE_ASSERTIONS_PASSED")
        app.terminate()
    }

    func testInitialFocusStartsOnPrimaryAction() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-clean-catalog"]
        app.launch(); app.activate()
        let play = app.buttons["hero-primary"]
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: play)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 6), .completed,
                       "The primary action should be the first focus target, not the avatar")
        XCTAssertFalse(app.buttons["navigation-discover"].exists, "Launch must not open the sidebar")
        XCTAssertFalse(app.keyboards.firstMatch.exists,
                       "The hidden Search tab must not keep its keyboard in the focus tree")
    }

    func testMenuTabSwitchRestoresFocus() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-clean-catalog"]
        app.launch(); app.activate()
        let play = app.buttons["hero-primary"]
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        openMenu(app)
        XCTAssertTrue(app.buttons["navigation-profile"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["navigation-discover"].hasFocus, "Menu should start on the current tab")
        selectMenuTab(app, "profile", direction: .down, steps: 4)
        XCTAssertTrue(app.staticTexts["我的"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.0)
        let focus = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focus.exists, "Closing the rail must leave focus on a visible control")
        XCTAssertTrue(focus.identifier == "profile-identity" || focus.identifier == "navigation-avatar"
                      || focus.identifier.hasPrefix("profile-continue-"),
                      "Unexpected focus after returning to Profile: \(focus.identifier)")
        XCUIRemote.shared.press(.down)
        let profileFocus = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", "profile-")).firstMatch
        XCTAssertTrue(profileFocus.waitForExistence(timeout: 3),
                      "Down must enter the profile wall")
        openMenu(app)
        XCTAssertTrue(app.buttons["navigation-discover"].waitForExistence(timeout: 5))
        let profileRow = app.buttons["navigation-profile"]
        let profileFocused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: profileRow)
        XCTAssertEqual(XCTWaiter.wait(for: [profileFocused], timeout: 4), .completed,
                       "Menu should start on the current tab")
        selectMenuTab(app, "discover", direction: .up, steps: 4)
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        let playFocused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: play)
        XCTAssertEqual(XCTWaiter.wait(for: [playFocused], timeout: 6), .completed,
                       "Discover must restore its remembered focus")
    }

    func testLibraryFilterKeepsFocusAfterSelection() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-clean-catalog", "--demo-clear-history"]
        app.launch(); app.activate()
        let play = app.buttons["hero-primary"]
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        openMenu(app)
        XCTAssertTrue(app.buttons["navigation-profile"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["navigation-library"].exists)
        XCTAssertTrue(app.buttons["navigation-discover"].hasFocus, "Menu should start on the current tab")
        selectMenuTab(app, "profile", direction: .down, steps: 3)
        XCTAssertTrue(app.staticTexts["我的追番"].waitForExistence(timeout: 10))
        let all = app.buttons["library-filter-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        // Entering the tab closes the sidebar and restores focus a moment later.
        // The content-first page opens on its first poster; Up reaches the
        // category rail, where the selected category is restored.
        let card = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'library-demo-' AND hasFocus == true")
        ).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8), "Library must restore focus to a poster")
        for _ in 0..<3 where !all.hasFocus {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(all.hasFocus, "The category rail should be reachable above the card grid")
        let watching = app.buttons["library-filter-watching"]
        for _ in 0..<4 where !watching.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(watching.hasFocus)
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(watching.hasFocus, "Selecting a filter must not steal focus into the results grid")
    }

    func testSearchTabStartsInSystemSearchField() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-clean-catalog"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        openMenu(app)
        XCTAssertTrue(app.buttons["navigation-search"].waitForExistence(timeout: 5))
        selectMenuTab(app, "search", direction: .up, steps: 1)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10),
                      "Selecting Search should put focus in the system search field")
        openMenu(app)
        XCTAssertTrue(app.buttons["navigation-discover"].exists,
                      "The sidebar must remain reachable from the search field")
    }

    func testSearchResultFocusRestoresAfterMenu() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-clean-catalog", "--demo-tab", "search", "--demo-search-query", "星海"]
        app.launch(); app.activate()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.down)
        let result = app.buttons["search-demo-subject-01"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        for _ in 0..<10 where !result.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(result.hasFocus)
        // Search's first poster opens the sidebar at the left boundary. Up
        // belongs to the native input layer and must not open the sidebar.
        XCUIRemote.shared.press(.left)
        XCTAssertTrue(app.buttons["navigation-search"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 1)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: result)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 6), .completed,
                       "Search must restore the focused result after the sidebar closes")
    }

    func testCalendarFocusRestoresAfterMenu() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-tab", "calendar"]
        app.launch(); app.activate()
        XCTAssertTrue(app.staticTexts["放送日历"].waitForExistence(timeout: 15))
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "calendar-day-")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 8), "Calendar should settle focus on a date plate")
        let focusedID = day.identifier
        openMenu(app)
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 1)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.buttons[focusedID])
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 6), .completed,
                       "Calendar must restore the focused date after the sidebar closes")
    }

    func testLibraryDetailReturnRestoresCardFocus() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-clean-catalog", "--demo-clear-history"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        openMenu(app)
        XCTAssertTrue(app.buttons["navigation-profile"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["navigation-library"].exists)
        selectMenuTab(app, "profile", direction: .down, steps: 3)
        XCTAssertTrue(app.staticTexts["我的追番"].waitForExistence(timeout: 10))
        // The content-first page restores the last focused poster directly.
        let card = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'library-demo-' AND hasFocus == true")
        ).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8), "Library must restore focus to its poster")
        XCTAssertTrue(card.hasFocus)
        let cardID = card.identifier
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["profile-preview-stage"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.buttons[cardID])
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 6), .completed,
                       "Library detail pop must restore the card, not the filter or first cell")
    }

    func testCalendarDetailReturnRestoresCardFocus() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-tab", "calendar"]
        app.launch(); app.activate()
        XCTAssertTrue(app.staticTexts["放送日历"].waitForExistence(timeout: 15))
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "calendar-day-")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 8))
        XCUIRemote.shared.press(.down)
        let focusedCard = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "calendar-demo-")).firstMatch
        XCTAssertTrue(focusedCard.waitForExistence(timeout: 6))
        let cardID = focusedCard.identifier
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["calendar-preview-stage"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.buttons[cardID])
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 6), .completed,
                       "Calendar detail pop must restore the card")
    }

    func testSearchDetailReturnRestoresResultFocus() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-clean-catalog", "--demo-tab", "search", "--demo-search-query", "星海"]
        app.launch(); app.activate()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.down)
        let result = app.buttons["search-demo-subject-01"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        for _ in 0..<10 where !result.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(result.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["search-preview-stage"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: result)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 6), .completed,
                       "Search detail pop must restore the result card")
    }

    func testEndedPlayerFocusesReplayAction() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-dark", "--demo-route", "player",
            // Start outside the last-five-seconds resume suppression window,
            // then let AVPlayer actually reach the end.
            "--demo-start-at", "1433"
        ]
        app.launch(); app.activate()
        let replay = app.buttons["重新播放"]
        XCTAssertTrue(replay.waitForExistence(timeout: 25), "The ended overlay did not appear")
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: replay)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 6), .completed,
                       "Ended playback must focus the visible replay action, not the hidden chrome")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "player-natural-end"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testAvatarOrSidebarReachableFromHero() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-clean-catalog"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.up)
        Thread.sleep(forTimeInterval: 0.8)
        let avatar = app.buttons["navigation-avatar"]
        let sidebar = app.buttons["navigation-discover"]
        let menuOpen = sidebar.exists
        let avatarFocused = avatar.exists && avatar.hasFocus
        XCTAssertTrue(menuOpen || avatarFocused,
                      "The top edge must expose the avatar or the sidebar")
    }

    func testMenuAccountDownAndRightClose() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-clean-catalog"]
        app.launch(); app.activate()
        let play = app.buttons["hero-primary"]
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        openMenu(app)
        let account = app.buttons["navigation-account"]
        let search = app.buttons["navigation-search"]
        XCTAssertTrue(account.waitForExistence(timeout: 5))
        for _ in 0..<3 where !account.hasFocus {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.35)
        }
        XCTAssertTrue(account.hasFocus)
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 0.45)
        XCTAssertTrue(search.hasFocus, "Down from the account row must move to Search, not close the menu")
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(app.buttons["navigation-discover"].exists, "Right must close the sidebar")
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: play)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 6), .completed,
                       "Closing the sidebar must restore hero focus")
    }

    func testFailedPlayerFocusesRetryAction() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-dark", "--demo-route", "player",
            "--demo-force-failure"
        ]
        app.launch(); app.activate()
        let retry = app.buttons["重试"]
        XCTAssertTrue(retry.waitForExistence(timeout: 25), "The failure overlay did not appear")
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: retry)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 6), .completed,
                       "Playback failure must focus the visible retry action")
    }

    func testSearchStageScreenshots() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-tab", "search", "--demo-search-query", "星海"]
        app.launch(); app.activate()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15),
                      "The system search layer must be active")
        XCTAssertTrue(app.buttons["search-demo-subject-01"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.2)
        capture("search-input-stage")
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1.5)
        capture("search-results-stage")
        XCTAssertTrue(app.buttons["search-demo-subject-01"].hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        Thread.sleep(forTimeInterval: 1.5)
        capture("search-return-stage")
        app.terminate()

        let idle = XCUIApplication()
        idle.launchEnvironment["DOKI_UI_TESTING"] = "1"
        idle.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-tab", "search"]
        idle.launch(); idle.activate()
        XCTAssertTrue(idle.keyboards.firstMatch.waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1.5)
        capture("search-idle-stage")
        XCTAssertTrue(idle.staticTexts["正在热播"].waitForExistence(timeout: 8))
        idle.terminate()
    }

    private func openMenu(_ app: XCUIApplication) {
        let menu = app.buttons["navigation-discover"]
        for _ in 0..<4 where !menu.exists {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.35)
        }
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "Sidebar did not open")
    }

    private func selectMenuTab(_ app: XCUIApplication, _ tab: String, direction: XCUIRemote.Button, steps: Int) {
        let row = app.buttons["navigation-\(tab)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        for _ in 0..<steps {
            XCUIRemote.shared.press(direction)
            Thread.sleep(forTimeInterval: 0.45)
        }
        XCTAssertTrue(row.exists, "Menu closed before reaching \(tab)")
        XCTAssertTrue(row.hasFocus, "Menu row \(tab) was not focused after \(steps) \(direction) presses")
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.8)
    }

    func testDemoPlayerOpensAndReturns() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-reset-progress"]
        app.launch(); app.activate()
        let play = app.buttons["hero-primary"]
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        // The launch focus can rest on the avatar; close the menu and walk the
        // focus back to the visible play capsule before selecting it.
        if app.buttons["navigation-discover"].exists {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 1)
        }
        for _ in 0..<8 where !play.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.3)
        }
        for _ in 0..<8 where !play.hasFocus {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(play.hasFocus, "The play capsule must be focusable")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["本地样片 · 非真实源"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 6)
        capture("demo-player-resume")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: play)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 6), .completed,
                       "Closing the player should return focus to the play capsule")
        capture("demo-player-return")
    }

    func testShelfPreviewAndCapsule() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-reduce-motion"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.buttons["hero-primary"].label, "立即播放")
        XCTAssertTrue(app.staticTexts["继续观看"].exists, "Local playback history is visible without login")
        XCTAssertFalse(app.buttons["hero-previous"].exists)
        XCTAssertFalse(app.buttons["hero-next"].exists)
        XCTAssertFalse(app.staticTexts["向右返回内容"].exists)
        capture("home-play-capsule-dark")
        let initialHeroLabel = app.buttons["hero-primary"].label
        for _ in 0..<8 {
            if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "season-")).firstMatch.exists { break }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.3)
        }
        let poster = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "season-")).firstMatch
        XCTAssertTrue(poster.exists)
        let posterID = poster.identifier
        capture("shelf-before-selection-dark")
        XCUIRemote.shared.press(.select)
        let preview = app.descendants(matching: .any)["shelf-preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons[posterID].hasFocus, "Preview keeps the selected poster focused")
        if app.buttons["hero-primary"].exists {
            XCTAssertEqual(app.buttons["hero-primary"].label, initialHeroLabel,
                           "Shelf preview must not replace the top carousel")
        }
        capture("shelf-geometry-final")
        XCTAssertLessThan(preview.frame.minY, 180)
        XCTAssertGreaterThan(app.buttons[posterID].frame.minY, preview.frame.minY + 300)
        capture("shelf-expanded-dark")
        XCTAssertFalse(app.buttons["navigation-avatar"].exists, "Capsule hides while browsing lower content")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons[posterID].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons[posterID].hasFocus)
        XCUIRemote.shared.press(.menu)
        XCTAssertFalse(preview.exists)
        for _ in 0..<10 {
            if app.buttons["navigation-discover"].exists { break }
            XCUIRemote.shared.press(.left)
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(app.buttons["navigation-discover"].waitForExistence(timeout: 5), "Left edge opens the menu with the capsule hidden")
        capture("capsule-expanded-dark")
        XCUIRemote.shared.press(.right)
        XCTAssertFalse(app.buttons["navigation-discover"].exists)
        app.terminate()
    }

    func testLiveHomeAndShelfPreview() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live network test")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-dark", "--demo-hub-url", ""]
        app.launch()
        let posters = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "season-bgm-"))
        XCTAssertTrue(posters.firstMatch.waitForExistence(timeout: 40))
        Thread.sleep(forTimeInterval: 8)
        capture("live-home-final-dark")
        for _ in 0..<8 {
            if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "season-bgm-")).firstMatch.exists { break }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.3)
        }
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "season-bgm-")).firstMatch
        XCTAssertTrue(selected.exists)
        let selectedID = selected.identifier
        capture("live-shelf-before-final-dark")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 6)
        XCTAssertTrue(app.buttons[selectedID].hasFocus)
        capture("live-shelf-expanded-final-dark")
        for _ in 0..<10 {
            if app.buttons["navigation-discover"].exists { break }
            XCUIRemote.shared.press(.left)
        }
        XCTAssertTrue(app.buttons["navigation-discover"].waitForExistence(timeout: 5))
        capture("live-capsule-expanded-final-dark")
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons[selectedID].hasFocus)
        app.terminate()
    }

    func testAnimatedShelfFocusAndCancellation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        let focusedPoster = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "season-")).firstMatch
        for _ in 0..<8 {
            if focusedPoster.exists { break }
            XCUIRemote.shared.press(.down)
        }
        XCTAssertTrue(focusedPoster.exists)
        let firstID = focusedPoster.identifier
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.menu)
        let preview = app.descendants(matching: .any)["shelf-preview"].firstMatch
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5), "Return during entry cancels all pending tracks")
        XCTAssertTrue(app.buttons[firstID].hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        capture("animated-shelf-open")
        let oldValue = preview.value as? String
        XCUIRemote.shared.press(.right)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", oldValue ?? ""), object: preview)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, "Hero follows focus without a second preview confirmation")
        let secondID = focusedPoster.identifier
        XCTAssertNotEqual(secondID, firstID)
        capture("animated-shelf-next-focus")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.buttons[secondID])
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 4), .completed)
        capture("animated-detail-return-hero")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons[secondID].hasFocus)
        capture("animated-shelf-restored")
        app.terminate()
    }

    func testShelfVerticalNavigationAndVisibleFocus() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-clean-catalog"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        let season = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "season-")).firstMatch
        for _ in 0..<8 {
            if season.exists { break }
            XCUIRemote.shared.press(.down)
        }
        XCTAssertTrue(season.exists)
        let previousID = season.identifier
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 0.6)
        let selectedID = season.identifier
        XCTAssertNotEqual(previousID, selectedID)
        XCTAssertEqual(selectedID, "season-demo-subject-02", "One Right command advances exactly one card")
        XCTAssertGreaterThan(app.buttons[selectedID].frame.width, app.buttons[previousID].frame.width * 1.10,
                             "The focused poster must be visibly larger than its neighbor")
        capture("poster-focus-size-and-outline")
        XCUIRemote.shared.press(.select)
        let preview = app.descendants(matching: .any)["shelf-preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertLessThan(app.buttons[selectedID].frame.minY, 650, "The shelf belongs immediately below the summary")
        XCTAssertLessThan(app.buttons[selectedID].frame.maxY, 1050, "The entire enlarged card must remain visible")
        capture("spring-shelf-open")
        XCUIRemote.shared.press(.down)
        let today = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "today-")).firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 5), "Down reaches the following shelf in hero mode")
        capture("spring-shelf-next-row")
        XCUIRemote.shared.press(.up)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.buttons[selectedID])
        let restoration = XCTWaiter.wait(for: [restored], timeout: 5)
        capture("spring-shelf-previous-row")
        if restoration != .completed {
            print("VERTICAL_FOCUS", app.buttons.matching(NSPredicate(format: "hasFocus == true")).allElementsBoundByIndex.map(\.identifier))
            print("VERTICAL_PREVIEW", preview.value ?? "missing")
        }
        XCTAssertEqual(restoration, .completed, "Up restores the preceding row and column")
        XCUIRemote.shared.press(.up)
        let hero = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.buttons["hero-primary"])
        let heroRestoration = XCTWaiter.wait(for: [hero], timeout: 5)
        capture("spring-shelf-hero-focus")
        if heroRestoration != .completed {
            print("HERO_FOCUS", app.buttons.matching(NSPredicate(format: "hasFocus == true")).allElementsBoundByIndex.map(\.identifier))
            print("HERO_FRAME", app.buttons["hero-primary"].frame)
        }
        XCTAssertEqual(heroRestoration, .completed, "Up from the first shelf returns to the carousel")
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
        capture("spring-shelf-closed-up")
        app.terminate()
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
    }
}
