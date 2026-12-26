import UIKit
import XCTest

final class BrowseSmokeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testFeaturedRowShowsContextThenCapsule() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launch()

        let skipByID = app.descendants(matching: .any)["auth-skip"]
        let skipByLabel = app.buttons["暂不登录，继续使用"]
        if skipByID.waitForExistence(timeout: 2) {
            skipByID.tap()
        } else if skipByLabel.waitForExistence(timeout: 2) {
            skipByLabel.tap()
        }

        XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20))
        let header = app.buttons["discover-all-collections-link"]
        for _ in 0..<14 where !header.exists || !header.isHittable {
            let offscreenAbove = header.exists && header.frame.maxY <= 0
            if offscreenAbove { app.swipeDown() } else { app.swipeUp() }
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        }
        XCTAssertTrue(header.waitForExistence(timeout: 6), "Doki 策展特辑 should scroll on screen")
        attachScreenshot(named: "ios-featured-collections-1")

        var seen: [String] = []
        let cardsQuery = NSPredicate(format: "identifier BEGINSWITH 'editorial-collection-'")
        for step in 0..<5 {
            let cards = app.descendants(matching: .any).matching(cardsQuery)
            var visible: [(CGFloat, String)] = []
            for index in 0..<cards.count {
                let card = cards.element(boundBy: index)
                guard card.exists, card.frame.minX < app.frame.width, card.frame.maxX > 0 else { continue }
                visible.append((card.frame.minX, card.identifier))
            }
            visible.sort { $0.0 < $1.0 }
            for item in visible where !seen.contains(item.1) {
                seen.append(item.1)
            }
            if seen.count >= 3 { break }
            guard let anchor = visible.first else { break }
            let anchorCard = cards.matching(NSPredicate(format: "identifier == %@", anchor.1)).firstMatch
            let start = anchorCard.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.4))
            let end = anchorCard.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.4))
            start.press(forDuration: 0.05, thenDragTo: end)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            attachScreenshot(named: "ios-featured-collections-\(step + 2)")
        }

        XCTAssertGreaterThanOrEqual(seen.count, 3, "Need the first three featured cards, saw \(seen)")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let weekday = calendar.component(.weekday, from: Date())
        let ids = Array(seen.prefix(3))
        if [1, 6, 7].contains(weekday) {
            XCTAssertEqual(ids[0], "editorial-collection-weekend-binge-12", "Friday–Sunday should lead with the weekend binge, saw \(ids)")
        } else {
            XCTAssertNotEqual(ids[0], "editorial-collection-weekend-binge-12", "Weekdays should lead with the season, saw \(ids)")
        }
        XCTAssertTrue(ids[2].hasPrefix("editorial-collection-capsule-"), "Third card should be a decade capsule, saw \(ids)")
        XCTAssertEqual(Set(ids).count, 3, "Featured cards should be distinct, saw \(ids)")
    }

    @MainActor
    func testGuestBrowseTabsReachCalendarCatalogProfileAndSearch() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skipByID = app.descendants(matching: .any)["auth-skip"]
        let skipByLabel = app.buttons["暂不登录，继续使用"]
        if skipByID.waitForExistence(timeout: 2) {
            skipByID.tap()
        } else if skipByLabel.waitForExistence(timeout: 2) {
            skipByLabel.tap()
        }

        XCTAssertTrue(
            app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20),
            "discover should appear"
        )
        let carousel = app.buttons.matching(identifier: "hero-detail-button").firstMatch
        XCTAssertTrue(
            carousel.waitForExistence(timeout: 8),
            "Hero carousel should render on Discover"
        )

        let discoverShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        discoverShot.name = "ios-browse-discover"
        discoverShot.lifetime = .keepAlways
        add(discoverShot)

        carousel.swipeLeft()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let slide2Shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        slide2Shot.name = "ios-browse-discover-slide2"
        slide2Shot.lifetime = .keepAlways
        add(slide2Shot)

        carousel.swipeRight()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))

        // Pull down gently from the top of the Hero to exercise elastic stretch-zoom.
        let pullStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
        let pullEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.58))
        pullStart.press(forDuration: 0.05, thenDragTo: pullEnd, withVelocity: .slow, thenHoldForDuration: 0.5)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let scrolledShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        scrolledShot.name = "ios-browse-discover-scrolled"
        scrolledShot.lifetime = .keepAlways
        add(scrolledShot)

        app.swipeDown()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        // Tap Hero detail link to verify Subject Detail features.
        let heroDetail = app.buttons.matching(identifier: "hero-detail-button").firstMatch
        if !heroDetail.waitForExistence(timeout: 2) {
            app.swipeDown()
        }
        XCTAssertTrue(heroDetail.waitForExistence(timeout: 5))
        heroDetail.tap()
        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 10), "detail screen")
        XCTAssertTrue(
            app.descendants(matching: .any)["detail-collection-editor-button"].waitForExistence(timeout: 5),
            "collection editor trigger"
        )
        attachScreenshot(named: "ios-browse-detail")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(
            tabBar.buttons["首页"].wait(for: \.isHittable, toEqual: true, timeout: 5),
            "tab bar should remain present immediately after popping detail"
        )
        for _ in 0..<4 where !tabBar.buttons["放送"].isHittable {
            app.swipeDown()
        }
        XCTAssertTrue(
            tabBar.buttons["放送"].wait(for: \.isHittable, toEqual: true, timeout: 5),
            "scrolling back to the top should expand the tabs after popping detail"
        )
        attachScreenshot(named: "ios-browse-restored-tabs")

        tabBar.buttons["放送"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["calendar-root"].waitForExistence(timeout: 15)
                || app.navigationBars["放送"].waitForExistence(timeout: 2),
            "broadcast tab"
        )
        let calendarShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        calendarShot.name = "ios-browse-calendar"
        calendarShot.lifetime = .keepAlways
        add(calendarShot)

        tabBar.buttons["片库"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["catalog-root"].waitForExistence(timeout: 15)
                || app.navigationBars["片库"].waitForExistence(timeout: 2),
            "catalog tab"
        )
        _ = app.descendants(matching: .any)["catalog-filter-strip"].waitForExistence(timeout: 5)
        let catalogShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        catalogShot.name = "ios-browse-catalog"
        catalogShot.lifetime = .keepAlways
        add(catalogShot)

        tabBar.buttons["我的"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["profile-root"].waitForExistence(timeout: 10)
                || app.navigationBars["我的"].waitForExistence(timeout: 2),
            "my doki tab"
        )
        XCTAssertTrue(
            app.descendants(matching: .any)["library-root"].waitForExistence(timeout: 6),
            "library section embedded inside My Doki"
        )
        XCTAssertTrue(
            app.descendants(matching: .any)["ios-open-settings"].waitForExistence(timeout: 4),
            "settings gear inside My Doki"
        )
        let profileShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        profileShot.name = "ios-browse-profile"
        profileShot.lifetime = .keepAlways
        add(profileShot)

        app.buttons["搜索"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["search-root"].waitForExistence(timeout: 10)
                || app.searchFields.firstMatch.waitForExistence(timeout: 3)
                || app.navigationBars["搜索"].waitForExistence(timeout: 2),
            "search tab"
        )

        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "ios-browse-search"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testLightModeBrowseAndLandscapePlayer() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-light", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skipByID = app.descendants(matching: .any)["auth-skip"]
        if skipByID.waitForExistence(timeout: 2) { skipByID.tap() }

        XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons.matching(identifier: "hero-detail-button").firstMatch.waitForExistence(timeout: 8))

        let lightDiscover = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        lightDiscover.name = "ios-light-discover"
        lightDiscover.lifetime = .keepAlways
        add(lightDiscover)

        let heroDetail = app.buttons.matching(identifier: "hero-detail-button").firstMatch
        if heroDetail.waitForExistence(timeout: 5) {
            heroDetail.tap()
            XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 10))
            let lightDetail = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            lightDetail.name = "ios-light-detail"
            lightDetail.lifetime = .keepAlways
            add(lightDetail)
            app.swipeUp()
            let lightDetailScrolled = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            lightDetailScrolled.name = "ios-light-detail-episodes"
            lightDetailScrolled.lifetime = .keepAlways
            add(lightDetailScrolled)
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.exists { back.tap() }
        }

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        tabBar.buttons["放送"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["calendar-root"].waitForExistence(timeout: 12),
            "light mode broadcast tab should appear"
        )
        let lightBroadcast = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        lightBroadcast.name = "ios-light-broadcast"
        lightBroadcast.lifetime = .keepAlways
        add(lightBroadcast)

        tabBar.buttons["片库"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["catalog-root"].waitForExistence(timeout: 12),
            "light mode catalog tab should appear"
        )
        XCTAssertFalse(
            app.descendants(matching: .any)["catalog-summary"].exists,
            "catalog summary count must be removed"
        )
        let lightCatalog = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        lightCatalog.name = "ios-light-catalog"
        lightCatalog.lifetime = .keepAlways
        add(lightCatalog)

        tabBar.buttons["我的"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["profile-root"].waitForExistence(timeout: 10))
        let lightProfile = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        lightProfile.name = "ios-light-profile"
        lightProfile.lifetime = .keepAlways
        add(lightProfile)

        app.buttons["搜索"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["search-root"].waitForExistence(timeout: 10),
            "light mode search tab should appear"
        )
        XCTAssertFalse(app.staticTexts["暂无简介"].exists, "placeholder synopsis must be hidden in light search")
        let lightSearch = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        lightSearch.name = "ios-light-search"
        lightSearch.lifetime = .keepAlways
        add(lightSearch)

        tabBar.buttons["首页"].tap()
        let heroPlayDetail = app.buttons.matching(identifier: "hero-detail-button").firstMatch
        XCTAssertTrue(heroPlayDetail.waitForExistence(timeout: 5))
        heroPlayDetail.tap()
        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 10))
        let detailPrimaryPlay = app.descendants(matching: .any)["detail-primary-play"]
        XCTAssertTrue(detailPrimaryPlay.waitForExistence(timeout: 5))
        detailPrimaryPlay.tap()

        XCTAssertTrue(app.descendants(matching: .any)["ios-player-root"].waitForExistence(timeout: 15))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertFalse(
            app.descendants(matching: .any)["ios-player-portrait-details"].exists,
            "redundant portrait mini-detail page must not exist"
        )
        let rotateBtn = app.buttons["ios-player-rotate"]
        if !rotateBtn.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(rotateBtn.waitForExistence(timeout: 6), "player rotate control should exist")
        XCTAssertGreaterThan(app.frame.width, app.frame.height, "player should default to landscape full-screen")
        let landscapeShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscapeShot.name = "ios-player-landscape"
        landscapeShot.lifetime = .keepAlways
        add(landscapeShot)

        rotateBtn.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.9))
        if !rotateBtn.exists || !rotateBtn.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            _ = rotateBtn.waitForExistence(timeout: 3)
        }
        XCTAssertGreaterThan(app.frame.height, app.frame.width, "rotate button should switch to portrait theater mode")
        XCTAssertFalse(
            app.descendants(matching: .any)["ios-player-portrait-details"].exists,
            "portrait theater mode must not show duplicate detail view"
        )
        let portraitShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        portraitShot.name = "ios-player-portrait-cinema"
        portraitShot.lifetime = .keepAlways
        add(portraitShot)

        let closeBtn = app.buttons["ios-player-close"]
        if !closeBtn.waitForExistence(timeout: 3) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(closeBtn.waitForExistence(timeout: 4), "single close button should exit player")
        closeBtn.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 8),
            "single close should return directly to subject detail"
        )
    }

    @MainActor
    func testPopularRankTypographyAndTheme() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        let variants = [
            ("light", ["--demo-light"]),
            ("dark", ["--demo-dark"]),
            ("reduce-motion", ["--demo-light", "--demo-reduce-motion"])
        ]

        for (appearance, arguments) in variants {
            app.launchArguments = [
                "--demo-skip-auth", "--demo-fixtures", "--demo-large-library", "--demo-discovery"
            ] + arguments
            app.launch()

            let first = heroElement(titled: "星海邮差 1", in: app)
            XCTAssertTrue(first.waitForExistence(timeout: 20))
            let upStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.74))
            let upEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            upStart.press(forDuration: 0.05, thenDragTo: upEnd, withVelocity: .slow, thenHoldForDuration: 0.2)

            let shelf = app.scrollViews["discover-popular-grid"]
            for _ in 0..<3 where !shelf.exists || !shelf.isHittable {
                app.swipeUp()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            }
            XCTAssertTrue(shelf.waitForExistence(timeout: 5))
            let ninth = app.buttons["top10-poster-demo-large-8"]
            let tenth = app.buttons["top10-poster-demo-large-9"]
            for _ in 0..<6 {
                shelf.swipeLeft()
            }
            XCTAssertTrue(ninth.exists)
            XCTAssertTrue(tenth.exists)
            attachScreenshot(named: "ios-ranks-\(appearance)-before")

            if appearance == "light" {
                shelf.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.48)).tap()
                XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 8))
                app.navigationBars.buttons.element(boundBy: 0).tap()
                XCTAssertTrue(shelf.waitForExistence(timeout: 5))
            }

            // Scroll back to top so the sticky header clears the Hero before swiping.
            let activeHero = heroElement(titled: "星海邮差 1", in: app)
            for _ in 0..<4 where !activeHero.exists || activeHero.frame.minY < -20 {
                app.swipeDown()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            }
            XCTAssertTrue(activeHero.waitForExistence(timeout: 5))
            dragHero(activeHero, fromX: 0.86, toX: 0.16)
            XCTAssertTrue(heroElement(titled: "夏日回声 2", in: app).waitForExistence(timeout: 5))

            for _ in 0..<3 where !shelf.isHittable {
                app.swipeUp()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            }
            XCTAssertTrue(tenth.exists)
            attachScreenshot(named: "ios-ranks-\(appearance)-after")
            app.terminate()
        }
    }

    @MainActor
    func testHeroCrossfadeAndTextSlideMotion() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20))
        let carousel = app.buttons.matching(identifier: "hero-detail-button").firstMatch
        XCTAssertTrue(carousel.waitForExistence(timeout: 8))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        attachScreenshot(named: "ios-hero-fade-before")

        let start = carousel.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.55))
        let end = carousel.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.55))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        attachScreenshot(named: "ios-hero-fade-early")
        RunLoop.current.run(until: Date().addingTimeInterval(0.14))
        attachScreenshot(named: "ios-hero-fade-mid")
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        attachScreenshot(named: "ios-hero-fade-mid2")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertTrue(heroElement(titled: "夏日回声", in: app).waitForExistence(timeout: 3), "second Hero page should be active")
        attachScreenshot(named: "ios-hero-fade-settled")

        end.press(forDuration: 0.05, thenDragTo: start, withVelocity: .slow, thenHoldForDuration: 0)
        attachScreenshot(named: "ios-hero-fade-back-early")
        RunLoop.current.run(until: Date().addingTimeInterval(0.14))
        attachScreenshot(named: "ios-hero-fade-back-mid")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertTrue(heroElement(titled: "星海邮差", in: app).waitForExistence(timeout: 3), "first Hero page should be restored")

        // A short drag below the commit threshold must settle back to the same cover.
        let shortStart = carousel.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.55))
        let shortEnd = carousel.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.55))
        shortStart.press(forDuration: 0.05, thenDragTo: shortEnd, withVelocity: .slow, thenHoldForDuration: 0)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(heroElement(titled: "星海邮差", in: app).waitForExistence(timeout: 2), "short drag should snap back")
        attachScreenshot(named: "ios-hero-fade-cancelled")

    }

    @MainActor
    func testHeroWrapsAroundInBothDirections() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20))
        let hero = app.buttons.matching(identifier: "hero-detail-button").firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 8))
        XCTAssertTrue(
            heroElement(titled: "星海邮差", in: app).waitForExistence(timeout: 4),
            "first Hero page should be active before wrapping"
        )

        // Swiping right from the first page must wrap to the last one instead of stopping at a boundary.
        // Fixture season picks end at 深夜电台 24:00 (fifth Hero page).
        dragHero(hero, fromX: 0.18, toX: 0.86)
        XCTAssertTrue(
            heroElement(titled: "深夜电台 24:00", in: app).waitForExistence(timeout: 4),
            "right swipe at the first page should wrap to the last Hero page"
        )
        attachScreenshot(named: "ios-hero-loop-wrapped-back")

        // Swiping left from the last page must wrap back to the first one.
        dragHero(heroElement(titled: "深夜电台 24:00", in: app), fromX: 0.86, toX: 0.18)
        XCTAssertTrue(
            heroElement(titled: "星海邮差", in: app).waitForExistence(timeout: 4),
            "left swipe at the last page should wrap to the first Hero page"
        )
        attachScreenshot(named: "ios-hero-loop-wrapped-forward")
    }

    @MainActor
    func testHeroSwitchesInstantlyWithReduceMotion() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures", "--demo-reduce-motion"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20))
        let hero = app.buttons.matching(identifier: "hero-detail-button").firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 8))
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))

        let start = hero.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.55))
        let end = hero.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.55))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(heroElement(titled: "夏日回声", in: app).waitForExistence(timeout: 3), "native paging should settle with Reduce Motion enabled")
        attachScreenshot(named: "ios-hero-reduce-motion-settled")
    }

    @MainActor
    func testHeroPageControlCanJumpPastAdjacentPages() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let first = heroElement(titled: "星海邮差", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        let indicator = app.pageIndicators["hero-page-control"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))

        let leading = indicator.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        let trailing = indicator.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        leading.press(forDuration: 0.6, thenDragTo: trailing, withVelocity: .slow, thenHoldForDuration: 0.3)
        let last = heroElement(titled: "深夜电台 24:00", in: app)
        XCTAssertTrue(last.waitForExistence(timeout: 5), "scrubbing the page control should select the last page")
        attachScreenshot(named: "ios-hero-native-page-control")
        last.tap()
        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testHeroReturnsToSamePageAfterDeepPull() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"

        for (appearance, extraArguments) in [
            ("dark", ["--demo-dark"]),
            ("light-reduce-motion", ["--demo-light", "--demo-reduce-motion"])
        ] {
            app.launchArguments = ["--demo-skip-auth", "--demo-fixtures"] + extraArguments
            app.launch()

            let first = heroElement(titled: "星海邮差", in: app)
            XCTAssertTrue(first.waitForExistence(timeout: 20))
            let midPullStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.26))
            let midPullEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52))
            midPullStart.press(forDuration: 0.05, thenDragTo: midPullEnd, withVelocity: .slow, thenHoldForDuration: 1.2)

            dragHero(first, fromX: 0.18, toX: 0.86)
            let last = heroElement(titled: "深夜电台 24:00", in: app)
            XCTAssertTrue(last.waitForExistence(timeout: 5))
            let originalTop = last.frame.minY

            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.90))
            let velocities: [XCUIGestureVelocity] = appearance == "dark" ? [.slow, .init(rawValue: 115)] : [.slow]
            for velocity in velocities {
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: velocity, thenHoldForDuration: 2)
                let returned = XCTNSPredicateExpectation(
                    predicate: NSPredicate { _, _ in last.exists && abs(last.frame.minY - originalTop) < 3 },
                    object: nil
                )
                XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 6), .completed)
            }
            XCTAssertTrue(app.pageIndicators["hero-page-control"].exists)
            attachScreenshot(named: "ios-hero-deep-pull-return-\(appearance)")
            app.terminate()
        }
    }

    @MainActor
    func testMyReviewKeepsDraftWhenAddingToTracking() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-route", "detail", "--demo-subject", "demo-subject-07",
            "--demo-review-uncollected", "--demo-light",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        let review = app.buttons["detail-collection-editor-button"]
        XCTAssertTrue(review.waitForExistence(timeout: 12))
        review.tap()
        let save = app.buttons["collection-editor-save"]
        let nine = app.buttons["collection-review-score-9"]
        XCTAssertTrue(nine.waitForExistence(timeout: 6))
        XCTAssertFalse(save.isEnabled)
        XCTAssertFalse(app.staticTexts["收藏状态"].exists)
        nine.tap()
        XCTAssertEqual(app.staticTexts["collection-review-score"].label, "9 分")
        attachScreenshot(named: "iphone-my-review-light")
        save.tap()

        let follow = app.sheets["先加入追番"].buttons.matching(identifier: "detail-follow-state-watching").firstMatch
        XCTAssertTrue(follow.waitForExistence(timeout: 6))
        attachScreenshot(named: "iphone-my-review-add-to-tracking")
        follow.tap()
        XCTAssertTrue(nine.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(app.staticTexts["collection-review-score"].label, "9 分")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["detail-follow-picker"].label.contains("在看"))
        review.tap()
        XCTAssertTrue(nine.waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["collection-review-score"].label, "9 分")
        XCTAssertFalse(save.isEnabled)
        app.buttons["取消"].tap()

        app.terminate()
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-route", "detail", "--demo-subject", "demo-subject-07",
            "--demo-review-uncollected", "--demo-dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        XCTAssertTrue(review.waitForExistence(timeout: 12))
        review.tap()
        XCTAssertTrue(nine.waitForExistence(timeout: 6))
        XCTAssertTrue(nine.isHittable)
        XCTAssertTrue(save.isHittable)
        attachScreenshot(named: "iphone-my-review-dark-largest-type")
    }

    @MainActor
    func testDetailRedesignLayoutSheetsAndPullDown() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20))
        let hero = app.buttons.matching(identifier: "hero-detail-button").firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 8))
        hero.tap()

        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 10))
        let playButton = app.descendants(matching: .any)["detail-primary-play"]
        XCTAssertTrue(playButton.waitForExistence(timeout: 5), "primary play capsule")
        let followPicker = app.descendants(matching: .any)["detail-follow-picker"]
        XCTAssertTrue(followPicker.waitForExistence(timeout: 5), "follow status capsule")
        let collectionButton = app.descendants(matching: .any)["detail-collection-editor-button"]
        XCTAssertTrue(collectionButton.waitForExistence(timeout: 5), "collection editor circle button")
        XCTAssertTrue(app.descendants(matching: .any)["detail-more-menu"].waitForExistence(timeout: 5), "more actions toolbar menu")

        // Verify the top action row sits cleanly without horizontal overflow.
        XCTAssertLessThanOrEqual(collectionButton.frame.maxX, app.frame.width, "rating button must fit within screen width")
        attachScreenshot(named: "ios-detail-dark-top")

        // Open Synopsis overview sheet if available and dismiss.
        let synopsisButton = app.descendants(matching: .any)["detail-synopsis"]
        if synopsisButton.waitForExistence(timeout: 2) {
            synopsisButton.tap()
            let overviewSheet = app.descendants(matching: .any)["detail-overview-sheet"]
            XCTAssertTrue(overviewSheet.waitForExistence(timeout: 4), "overview sheet should open")
            let overviewDone = app.buttons["完成"]
            XCTAssertTrue(overviewDone.waitForExistence(timeout: 3))
            overviewDone.tap()
        }

        // Open Collection Editor sheet and dismiss.
        collectionButton.tap()
        let cancelCollection = app.buttons["取消"]
        XCTAssertTrue(cancelCollection.waitForExistence(timeout: 4), "collection editor should present")
        cancelCollection.tap()

        // Verify horizontal episodes rail and open All Episodes sheet.
        let episodesRail = app.descendants(matching: .any)["detail-episodes-rail"]
        if !episodesRail.exists {
            app.swipeUp()
        }
        XCTAssertTrue(episodesRail.waitForExistence(timeout: 5), "horizontal episodes rail")
        let allEpisodesButton = app.descendants(matching: .any)["detail-all-episodes-button"]
        XCTAssertTrue(allEpisodesButton.waitForExistence(timeout: 5), "all episodes sheet trigger")

        if !allEpisodesButton.isHittable {
            app.swipeUp()
        }
        allEpisodesButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["detail-all-episodes-sheet"].waitForExistence(timeout: 5), "all episodes sheet should open")
        attachScreenshot(named: "ios-detail-all-episodes-sheet")
        let doneButton = app.buttons["完成"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 3))
        doneButton.tap()

        // Scroll down to inspect episodes, credits, info card, comments and related rails.
        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        attachScreenshot(named: "ios-detail-dark-scrolled")

        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        attachScreenshot(named: "ios-detail-dark-bottom")
    }

    @MainActor
    func testBroadcastRedesignTimelineGridAndFilter() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 20))
        tabBar.buttons["放送"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["calendar-root"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["calendar-onair-stage"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["calendar-date-trigger"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["calendar-horizon-scrubber"].exists)
        XCTAssertTrue(app.buttons["calendar-filter-all"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["calendar-filter-followed"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["calendar-grid"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["calendar-mode-toggle"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["暂无简介"].exists, "placeholder synopsis must be hidden")

        attachScreenshot(named: "ios-broadcast-dark-timeline")

        // Scroll slightly to inspect daypart headers and timeline optical fiber cards.
        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        attachScreenshot(named: "ios-broadcast-dark-timeline-scrolled")
        app.swipeDown()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))

        // Toggle reminder bell on a schedule item and confirm filter works.
        let followPredicate = NSPredicate(format: "identifier BEGINSWITH %@", "calendar-follow-")
        let firstBell = app.buttons.matching(followPredicate).firstMatch
        XCTAssertTrue(firstBell.waitForExistence(timeout: 5), "circular reminder toggle should exist")
        if firstBell.isHittable {
            firstBell.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            attachScreenshot(named: "ios-broadcast-dark-followed")
        }

        app.buttons["calendar-filter-followed"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        app.buttons["calendar-filter-all"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        // Switch to 3-column poster grid and back.
        let modeToggle = app.buttons["calendar-mode-toggle"]
        modeToggle.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(app.descendants(matching: .any)["calendar-grid"].waitForExistence(timeout: 5))
        attachScreenshot(named: "ios-broadcast-dark-grid")
        modeToggle.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        // Open radial fan date dial from top-left trigger, verify 7 day blades, select a non-today day, and return to today.
        let dateTrigger = app.buttons["calendar-date-trigger"]
        XCTAssertTrue(dateTrigger.waitForExistence(timeout: 5))
        dateTrigger.tap()
        XCTAssertTrue(app.descendants(matching: .any)["calendar-rail"].waitForExistence(timeout: 5), "radial fan date dial should open")
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        attachScreenshot(named: "ios-broadcast-dark-fan")
        let dayPredicate = NSPredicate(format: "identifier BEGINSWITH %@", "calendar-day-")
        let dayButtons = app.buttons.matching(dayPredicate)
        XCTAssertGreaterThanOrEqual(dayButtons.count, 7, "radial fan should contain 7 day blades")
        dayButtons.element(boundBy: 0).tap()
        let todayButton = app.buttons["calendar-today-button"]
        XCTAssertTrue(todayButton.waitForExistence(timeout: 5), "today quick return button should appear on non-today day")
        todayButton.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        // Verify Light Mode + Reduce Motion renders cleanly and fan dial opens cleanly in Light Mode.
        app.terminate()
        let lightApp = XCUIApplication()
        lightApp.launchArguments += ["--demo-skip-auth", "--demo-light", "--demo-reduce-motion", "--demo-fixtures"]
        lightApp.launchEnvironment["DOKI_UI_TESTING"] = "1"
        lightApp.launch()
        let lightSkip = lightApp.descendants(matching: .any)["auth-skip"]
        if lightSkip.waitForExistence(timeout: 2) { lightSkip.tap() }
        let lightTabBar = lightApp.tabBars.firstMatch
        XCTAssertTrue(lightTabBar.waitForExistence(timeout: 20))
        lightTabBar.buttons["放送"].tap()
        XCTAssertTrue(lightApp.descendants(matching: .any)["calendar-onair-stage"].waitForExistence(timeout: 12))
        XCTAssertTrue(lightApp.buttons["calendar-date-trigger"].waitForExistence(timeout: 5))
        attachScreenshot(named: "ios-broadcast-light-timeline")
        lightApp.buttons["calendar-date-trigger"].tap()
        XCTAssertTrue(lightApp.descendants(matching: .any)["calendar-rail"].waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        attachScreenshot(named: "ios-broadcast-light-fan")
        lightApp.buttons["calendar-date-trigger"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        lightApp.buttons["calendar-mode-toggle"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        attachScreenshot(named: "ios-broadcast-light-weekboard")
    }

    @MainActor
    func testCatalogRedesignFilterPopoverGridAndList() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 20))
        tabBar.buttons["片库"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["catalog-root"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["catalog-filter-strip"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["catalog-grid"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["catalog-mode-toggle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["catalog-more-menu"].waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.descendants(matching: .any)["catalog-summary"].exists,
            "catalog count text must not exist"
        )
        attachScreenshot(named: "ios-catalog-dark-grid")

        // The public catalogue only returns safe content; the more menu must
        // offer the follow filter without dead R18 policy options.
        app.buttons["catalog-more-menu"].tap()
        XCTAssertTrue(
            app.buttons["隐藏已追番"].waitForExistence(timeout: 5)
                || app.staticTexts["隐藏已追番"].waitForExistence(timeout: 5),
            "more menu should still offer 隐藏已追番"
        )
        XCTAssertFalse(app.buttons["分级内容"].exists, "dead NSFW picker must be removed")
        XCTAssertFalse(app.staticTexts["包含全部内容"].exists)
        XCTAssertFalse(app.staticTexts["仅限 R18"].exists)
        attachScreenshot(named: "ios-catalog-dark-more-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.55)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        let qualityChip = app.buttons["catalog-chip-quality"]
        XCTAssertTrue(qualityChip.waitForExistence(timeout: 5))
        qualityChip.tap()
        XCTAssertTrue(app.staticTexts["最低评分"].waitForExistence(timeout: 5),
                      "quality menu should show rating section")
        XCTAssertTrue(app.staticTexts["最少评分人数"].exists)
        XCTAssertTrue(app.buttons["隐藏已追番"].exists || app.staticTexts["隐藏已追番"].exists)
        attachScreenshot(named: "ios-catalog-dark-quality-menu")
        tapMenuLabel(app, "8.0+")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(app.staticTexts["最少评分人数"].exists, "selecting a rating should dismiss the menu")

        let genreChip = app.buttons["catalog-chip-genre"]
        XCTAssertTrue(genreChip.waitForExistence(timeout: 5))
        genreChip.tap()
        XCTAssertTrue(app.staticTexts["全部"].waitForExistence(timeout: 5)
                      || app.buttons["全部"].waitForExistence(timeout: 5),
                      "native genre menu should list options")
        XCTAssertFalse(app.descendants(matching: .any)["catalog-filter-panel"].exists,
                       "self-drawn filter panel must be replaced by the native menu")
        attachScreenshot(named: "ios-catalog-dark-genre-menu")

        tapMenuLabel(app, "科幻")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(app.buttons["全部"].exists, "selecting a genre should dismiss the menu")
        XCTAssertTrue(app.buttons["catalog-reset-filters"].waitForExistence(timeout: 5))
        attachScreenshot(named: "ios-catalog-dark-filtered")

        let timeChip = app.buttons["catalog-chip-time"]
        XCTAssertTrue(timeChip.waitForExistence(timeout: 5))
        timeChip.tap()
        XCTAssertTrue(app.staticTexts["番季"].waitForExistence(timeout: 5),
                      "time menu should show season section")
        XCTAssertTrue(app.staticTexts["年份"].exists)
        attachScreenshot(named: "ios-catalog-dark-time-menu")

        tapMenuLabel(app, "选择年份")
        XCTAssertTrue(app.staticTexts["2020 年代"].waitForExistence(timeout: 5),
                      "year submenu should group years by decade")
        attachScreenshot(named: "ios-catalog-dark-year-submenu")
        tapMenuLabel(app, "2024")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(app.staticTexts["2020 年代"].waitForNonExistence(timeout: 5),
                      "selecting a year should dismiss the native menu")

        let resetButton = app.buttons["catalog-reset-filters"]
        XCTAssertTrue(resetButton.waitForExistence(timeout: 5))
        for _ in 0..<2 where resetButton.frame.midX > app.frame.width - 6 {
            app.buttons["catalog-chip-time"].swipeLeft()
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        }
        resetButton.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        let modeToggle = app.buttons["catalog-mode-toggle"]
        modeToggle.tap()
        XCTAssertTrue(app.descendants(matching: .any)["catalog-list"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["暂无简介"].exists, "placeholder synopsis must be hidden in list view")
        attachScreenshot(named: "ios-catalog-dark-list")

        modeToggle.tap()
        XCTAssertTrue(app.descendants(matching: .any)["catalog-grid"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testCatalogFilterMenusRenderInLightMode() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-light", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 20))
        tabBar.buttons["片库"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["catalog-root"].waitForExistence(timeout: 15))

        let qualityChip = app.buttons["catalog-chip-quality"]
        XCTAssertTrue(qualityChip.waitForExistence(timeout: 5))
        qualityChip.tap()
        XCTAssertTrue(app.staticTexts["最低评分"].waitForExistence(timeout: 5))
        attachScreenshot(named: "ios-catalog-light-quality-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.75)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))

        let genreChip = app.buttons["catalog-chip-genre"]
        genreChip.tap()
        XCTAssertTrue(app.staticTexts["全部"].waitForExistence(timeout: 5)
                      || app.buttons["全部"].waitForExistence(timeout: 5))
        attachScreenshot(named: "ios-catalog-light-genre-menu")
        tapMenuLabel(app, "科幻")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))

        let timeChip = app.buttons["catalog-chip-time"]
        timeChip.tap()
        XCTAssertTrue(app.staticTexts["番季"].waitForExistence(timeout: 5))
        attachScreenshot(named: "ios-catalog-light-time-menu")
        tapMenuLabel(app, "选择年份")
        XCTAssertTrue(app.staticTexts["2020 年代"].waitForExistence(timeout: 5))
        attachScreenshot(named: "ios-catalog-light-year-submenu")
        tapMenuLabel(app, "2024")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(app.buttons["catalog-reset-filters"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testProfileRedesignIdentityTilesContinueAndLibrary() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 20))
        tabBar.buttons["我的"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["profile-root"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["profile-account-link"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["profile-offline-link"].waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.descendants(matching: .any)["profile-connect-link"].exists,
            "removed Doki Connect button must not appear on My Doki"
        )
        XCTAssertTrue(app.descendants(matching: .any)["profile-history-link"].waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.descendants(matching: .any)["profile-today-link"].exists,
            "redundant today-airing card should not reappear on frameless My Doki"
        )
        XCTAssertTrue(app.descendants(matching: .any)["library-root"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["library-sort"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["ios-open-settings"].waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.descendants(matching: .any)["profile-stat-watching"].exists,
            "frameless layout must not render duplicated stat card columns"
        )
        attachScreenshot(named: "ios-profile-dark-top")

        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        attachScreenshot(named: "ios-profile-dark-scrolled")

        let watchingFilter = app.buttons["library-filter-watching"]
        if watchingFilter.waitForExistence(timeout: 4) && watchingFilter.isHittable {
            watchingFilter.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let allFilter = app.buttons["library-filter-all"]
            if allFilter.exists && allFilter.isHittable {
                allFilter.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
        }

        app.swipeDown()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))

        let offlineRow = app.descendants(matching: .any)["profile-offline-link"]
        XCTAssertTrue(offlineRow.waitForExistence(timeout: 5))
        offlineRow.tap()
        XCTAssertTrue(
            app.navigationBars.buttons.element(boundBy: 0).waitForExistence(timeout: 6),
            "tapping offline row should push offline packs destination"
        )
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.descendants(matching: .any)["profile-root"].waitForExistence(timeout: 8))

        let historyRow = app.descendants(matching: .any)["profile-history-link"]
        XCTAssertTrue(historyRow.waitForExistence(timeout: 5))
        historyRow.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["history-root"].waitForExistence(timeout: 6),
            "tapping playback history row should push playback history destination"
        )
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.descendants(matching: .any)["profile-root"].waitForExistence(timeout: 8))
        app.terminate()

        // Light mode + signed-in fixture account screenshot verification.
        let lightApp = XCUIApplication()
        lightApp.launchArguments += ["--demo-skip-auth", "--demo-light", "--demo-fixtures", "--demo-account", "--demo-tab", "profile"]
        lightApp.launchEnvironment["DOKI_UI_TESTING"] = "1"
        lightApp.launch()
        XCTAssertTrue(lightApp.descendants(matching: .any)["profile-root"].waitForExistence(timeout: 15))
        XCTAssertTrue(lightApp.descendants(matching: .any)["profile-account-link"].waitForExistence(timeout: 5))
        attachScreenshot(named: "ios-profile-light-signed-in")
        lightApp.terminate()
    }

    @MainActor
    func testContinueWatchingEpisodeStillCards() throws {
        let app = XCUIApplication()
        // No DOKI_UI_TESTING: the isolated UI-test defaults have no history.
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-tab", "discover"]
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 3) { skip.tap() }

        XCTAssertTrue(
            app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 30),
            "home should open with the simulator's live playback history"
        )
        let shelf = app.descendants(matching: .any)["discover-continue-shelf"]
        if !shelf.waitForExistence(timeout: 5) {
            app.swipeUp()
        }
        guard shelf.waitForExistence(timeout: 25) else {
            throw XCTSkip("This simulator has no local playback history for continue cards")
        }

        let cards = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'continue-'")
        )
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10))
        scrollUpGently(app)
        RunLoop.current.run(until: Date().addingTimeInterval(10))
        attachScreenshot(named: "ios-continue-stills-home")
        shelf.swipeLeft()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        attachScreenshot(named: "ios-continue-stills-home-second")

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10))
        for _ in 0..<4 where !tabBar.buttons["我的"].isHittable {
            app.swipeDown()
        }
        XCTAssertTrue(tabBar.buttons["我的"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        tabBar.buttons["我的"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["profile-root"].waitForExistence(timeout: 15))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10))
        scrollUpGently(app)
        RunLoop.current.run(until: Date().addingTimeInterval(6))
        attachScreenshot(named: "ios-continue-stills-profile")

        // Light appearance on the same two entry points.
        let lightApp = XCUIApplication()
        lightApp.launchArguments = ["--demo-skip-auth", "--demo-light", "--demo-tab", "discover"]
        lightApp.launch()
        let lightShelf = lightApp.descendants(matching: .any)["discover-continue-shelf"]
        if !lightShelf.waitForExistence(timeout: 5) { lightApp.swipeUp() }
        XCTAssertTrue(lightShelf.waitForExistence(timeout: 25))
        let lightCards = lightApp.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'continue-'")
        )
        XCTAssertTrue(lightCards.firstMatch.waitForExistence(timeout: 10))
        scrollUpGently(lightApp)
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        attachScreenshot(named: "ios-continue-stills-home-light")
        let lightTabBar = lightApp.tabBars.firstMatch
        XCTAssertTrue(lightTabBar.waitForExistence(timeout: 10))
        lightTabBar.buttons["我的"].tap()
        XCTAssertTrue(lightApp.descendants(matching: .any)["profile-root"].waitForExistence(timeout: 15))
        XCTAssertTrue(lightCards.firstMatch.waitForExistence(timeout: 10))
        scrollUpGently(lightApp)
        RunLoop.current.run(until: Date().addingTimeInterval(6))
        attachScreenshot(named: "ios-continue-stills-profile-light")

        // No-still fallback: fixture progress has episodes but no TMDB stills.
        let fixtureApp = XCUIApplication()
        fixtureApp.launchArguments = [
            "--demo-skip-auth", "--demo-dark", "--demo-fixtures", "--demo-tab", "discover"
        ]
        fixtureApp.launch()
        let fixtureShelf = fixtureApp.descendants(matching: .any)["discover-continue-shelf"]
        if !fixtureShelf.waitForExistence(timeout: 5) { fixtureApp.swipeUp() }
        XCTAssertTrue(fixtureShelf.waitForExistence(timeout: 20))
        scrollUpGently(fixtureApp)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        attachScreenshot(named: "ios-continue-stills-placeholder")

        // Accessibility text size: the fixed 16:9 artwork must not clip the overlay.
        let largeTypeApp = XCUIApplication()
        largeTypeApp.launchArguments = [
            "--demo-skip-auth", "--demo-dark", "--demo-tab", "discover",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        largeTypeApp.launch()
        let largeTypeShelf = largeTypeApp.descendants(matching: .any)["discover-continue-shelf"]
        if !largeTypeShelf.waitForExistence(timeout: 5) { largeTypeApp.swipeUp() }
        XCTAssertTrue(largeTypeShelf.waitForExistence(timeout: 20))
        scrollUpGently(largeTypeApp)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        scrollUpGently(largeTypeApp)
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        attachScreenshot(named: "ios-continue-stills-large-type")
    }

    @MainActor
    func testLiveKOnDetailUsesTextlessTMDBPortrait() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real TMDB portrait")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-skip-auth", "--demo-dark", "--demo-tab", "search",
            "--demo-search-query", "轻音少女"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
        app.launch()

        // Season two exercises the season-specific portrait path.
        let subject = app.descendants(matching: .any)["poster-bgm-3774"].firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout: 40), "real Bangumi search result")
        subject.tap()
        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].firstMatch.waitForExistence(timeout: 20))
        // The Bangumi cover must not flash while the textless portrait resolves.
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        attachScreenshot(named: "ios-detail-kon-portrait-loading")
        // The textless TMDB portrait paints once the season/show lookup returns.
        RunLoop.current.run(until: Date().addingTimeInterval(12))
        attachScreenshot(named: "ios-detail-kon-textless-portrait")
    }

    @MainActor
    func testLiveSubjectCreditNavigation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real Bangumi credits")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-skip-auth", "--demo-dark", "--demo-tab", "search",
            "--demo-search-query", "葬送的芙莉莲"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "subject-credit-ui-tests"
        app.launch()

        let subject = app.descendants(matching: .any)["poster-bgm-400602"].firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout: 35), "real Bangumi search result")
        subject.tap()
        let subjectDetail = app.descendants(matching: .any)["detail-root"].firstMatch
        let creditDetail = app.descendants(matching: .any)["credit-detail-root"].firstMatch
        XCTAssertTrue(subjectDetail.waitForExistence(timeout: 15))

        for (section, prefix) in [("角色与声优", "detail-character-"), ("制作人员", "detail-staff-")] {
            let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
            revealByScrolling(card, in: app)
            XCTAssertTrue(card.isHittable, section)
            attachScreenshot(named: "ios-\(prefix)shelf")

            let name = card.label
            card.tap()
            XCTAssertTrue(creditDetail.waitForExistence(timeout: 8), "\(section) opened a credit detail")
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 15), "loaded \(name) from Bangumi")
            let works = app.staticTexts[prefix == "detail-character-" ? "登场动画" : "参与动画作品"]
            if prefix == "detail-character-" {
                let actor = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "credit-actor-")).firstMatch
                XCTAssertTrue(actor.waitForExistence(timeout: 15), "real character voice actor")
                attachScreenshot(named: "ios-character-profile")
                let actorName = actor.label
                actor.tap()
                let actorBar = app.navigationBars[actorName]
                XCTAssertTrue(actorBar.waitForExistence(timeout: 15), "loaded voice actor profile")
                XCTAssertTrue(app.staticTexts["参与动画作品"].waitForExistence(timeout: 10))
                attachScreenshot(named: "ios-actor-profile")
                actorBar.buttons.firstMatch.tap()
                XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 8))
            } else {
                attachScreenshot(named: "ios-staff-profile")
            }
            XCTAssertTrue(works.waitForExistence(timeout: 10), "related animation for \(name)")
            app.navigationBars[name].buttons.firstMatch.tap()
            XCTAssertTrue(subjectDetail.waitForExistence(timeout: 8))
            XCTAssertTrue(card.isHittable, "returned to \(section) at the same scroll position")
        }
    }

    @MainActor
    func testLiveShiroganeCastSeparatesLiveActionActor() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real Bangumi character cast")
        XCUIDevice.shared.orientation = .portrait
        for style in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "--demo-skip-auth", "--demo-\(style)", "--demo-tab", "search",
                "--demo-search-query", "辉夜大小姐想让我告白?"
            ]
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "credit-cast-media-ui-tests"
            app.launch()

            let poster = app.buttons["poster-bgm-293049"]
            revealByScrolling(poster, in: app)
            XCTAssertTrue(poster.waitForExistence(timeout: 35), "real S2 search result (\(style))")
            poster.tap()
            let detail = app.descendants(matching: .any)["detail-root"].firstMatch
            XCTAssertTrue(detail.waitForExistence(timeout: 15))

            let character = app.buttons["detail-character-66900"]
            revealByScrolling(character, in: app)
            XCTAssertTrue(character.isHittable, app.debugDescription)
            XCTAssertEqual(character.value as? String, "大地葉 / 古川慎")
            attachScreenshot(named: "ios-live-series-two-character-rail-\(style)")
            character.tap()

            XCTAssertTrue(app.descendants(matching: .any)["credit-detail-root"].firstMatch.waitForExistence(timeout: 10))
            let furukawa = app.buttons["credit-actor-12483"]
            XCTAssertTrue(furukawa.waitForExistence(timeout: 20), app.debugDescription)
            XCTAssertTrue(app.buttons["credit-actor-10869"].exists)
            XCTAssertFalse(app.buttons["credit-actor-34187"].exists, "live-action actor must not be listed as 声优")
            XCTAssertEqual(furukawa.value as? String, "本角色 动画 7 部 · 游戏 2 部")
            XCTAssertTrue(
                app.staticTexts["同一角色的幼年、成年或不同配音版本可能由不同声优饰演。"].exists,
                app.debugDescription
            )
            attachScreenshot(named: "ios-live-shirogane-voice-actors-\(style)")
            app.terminate()
        }
    }

    @MainActor
    func testSubjectCreditNavigationAfterSeasonSelection() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-skip-auth", "--demo-light", "--demo-reduce-motion", "--demo-fixtures", "--demo-detail-shelves",
            "--demo-route", "detail", "--demo-subject", "demo-subject-01"
        ]
        app.launch()

        let season = app.buttons["detail-season-menu"]
        revealByScrolling(season, in: app)
        XCTAssertTrue(season.isHittable)
        attachScreenshot(named: "ios-fixture-series-menu-light")
        season.tap()
        let otherSeasonTitle = "自造番剧 2"
        let otherSeason = app.buttons[otherSeasonTitle].firstMatch
        XCTAssertTrue(otherSeason.waitForExistence(timeout: 8))
        otherSeason.tap()
        let seasonTitle = app.staticTexts[otherSeasonTitle].firstMatch
        XCTAssertTrue(seasonTitle.waitForExistence(timeout: 8))

        let character = app.buttons["detail-character-1"]
        revealByScrolling(character, in: app)
        scrollUpGently(app)
        XCTAssertTrue(character.isHittable)
        let characterY = character.frame.minY
        attachScreenshot(named: "ios-credit-rail-light-missing-images")
        character.tap()
        XCTAssertTrue(app.descendants(matching: .any)["credit-detail-root"].firstMatch.waitForExistence(timeout: 8))
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(seasonTitle.waitForExistence(timeout: 8))
        XCTAssertTrue(character.isHittable, "returned to the selected season's credit rail")
        XCTAssertEqual(character.frame.minY, characterY, accuracy: 4)
    }

    @MainActor
    func testLivePolarOppositesSecondSeasonEpisodeStills() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real episode artwork")
        let app = XCUIApplication()
        app.launchArguments += ["--demo-dark", "--demo-tab", "search"]
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        XCTAssertTrue(app.descendants(matching: .any)["search-root"].waitForExistence(timeout: 25))
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("相反的你和我")

        let result = app.descendants(matching: .any)["poster-bgm-638497"]
        XCTAssertTrue(result.waitForExistence(timeout: 25), "real search result for subject 638497")
        result.tap()

        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 20))
        let rail = app.descendants(matching: .any)["detail-episodes-rail"]
        XCTAssertTrue(rail.waitForExistence(timeout: 10))
        sleep(6)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.74))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.54))
        start.press(forDuration: 0.1, thenDragTo: end)
        sleep(3)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "ios-polar-opposites-s2-real-episode-stills"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testLivePolarOppositesSeasonHeroesAreDifferent() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real per-season hero artwork")
        XCUIDevice.shared.orientation = .portrait
        for (subjectID, season, scheme, reduced) in [
            ("bgm-525565", "s1", "dark", false),
            ("bgm-638497", "s2", "dark", false),
            ("bgm-525565", "s1", "light", false),
            ("bgm-525565", "s1", "dark", true),
        ] {
            let app = XCUIApplication()
            app.launchArguments = [
                "--demo-skip-auth", "--demo-\(scheme)", "--demo-route", "detail", "--demo-subject", subjectID
            ] + (reduced ? ["--demo-reduce-transparency"] : [])
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
            app.launch()
            defer { app.terminate() }

            XCTAssertTrue(
                app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 30),
                "real detail for \(subjectID)"
            )
            // Let the TMDB season poster and its high-resolution rendition land.
            sleep(12)
            attachScreenshot(named: "ios-detail-hero-polar-\(season)-\(scheme)\(reduced ? "-reduced" : "")")
            app.terminate()
        }
    }

    @MainActor
    func testLiveSeasonMenuUsesExplicitRelationChain() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real Bangumi season menu")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-tab", "search", "--demo-dark"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        XCTAssertTrue(app.descendants(matching: .any)["search-root"].waitForExistence(timeout: 25))
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("CLANNAD")

        let afterStory = app.descendants(matching: .any)["poster-bgm-876"]
        XCTAssertTrue(afterStory.waitForExistence(timeout: 30), "real CLANNAD AFTER STORY result")
        afterStory.tap()

        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 20))
        let menu = app.buttons["detail-season-menu"]
        revealByScrolling(menu, in: app)
        XCTAssertTrue(menu.isHittable)
        XCTAssertEqual(menu.label, "切换季或系列，当前第 2 季")
        attachScreenshot(named: "ios-live-clannad-after-story-season-menu")

        menu.tap()
        let firstSeason = app.buttons["CLANNAD"].firstMatch
        XCTAssertTrue(firstSeason.waitForExistence(timeout: 8), "season menu lists CLANNAD")
        attachScreenshot(named: "ios-live-clannad-season-menu-expanded")
    }

    @MainActor
    func testLiveKOnSeasonMenuIncludesTheatricalFilm() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real Bangumi theatrical side story")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-tab", "search", "--demo-dark"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        XCTAssertTrue(app.descendants(matching: .any)["search-root"].waitForExistence(timeout: 25))
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("轻音少女")
        let result = app.descendants(matching: .any)["poster-bgm-1424"]
        XCTAssertTrue(result.waitForExistence(timeout: 30), "real K-On! result")
        result.tap()

        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 20))
        let menu = app.buttons["detail-season-menu"]
        revealByScrolling(menu, in: app)
        XCTAssertTrue(menu.isHittable)
        XCTAssertEqual(menu.label, "切换季或系列，当前第 1 季")
        menu.tap()

        let film = app.buttons["轻音少女 剧场版"].firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 10), "K-On! theatrical film should be in the season menu")
        attachScreenshot(named: "ios-live-kon-season-menu-with-film")
    }

    @MainActor
    func testLiveSingleSeasonAndMovieHideSeasonMenu() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real Bangumi series menu")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-tab", "search", "--demo-dark"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        func openResult(_ query: String, identifier: String) {
            XCTAssertTrue(app.descendants(matching: .any)["search-root"].waitForExistence(timeout: 25))
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 8))
            field.tap()
            field.typeText(query)
            let result = app.descendants(matching: .any)[identifier]
            XCTAssertTrue(result.waitForExistence(timeout: 30), "real result \(identifier)")
            result.tap()
            XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 20))
        }

        openResult("夏日重现", identifier: "poster-bgm-326895")
        let seriesHeading = app.staticTexts["剧集"].firstMatch
        revealByScrolling(seriesHeading, in: app)
        XCTAssertTrue(seriesHeading.isHittable)
        XCTAssertFalse(app.buttons["detail-season-menu"].exists, "single-season TV must not show a series menu")
        attachScreenshot(named: "ios-live-single-season-no-menu")

        app.terminate()
        app.launch()

        openResult("你的名字", identifier: "poster-bgm-160209")
        let filmHeading = app.staticTexts["正片"].firstMatch
        revealByScrolling(filmHeading, in: app)
        XCTAssertTrue(filmHeading.isHittable)
        XCTAssertFalse(app.buttons["detail-season-menu"].exists, "single film must not show a series menu")
        XCTAssertFalse(app.buttons["detail-all-episodes-button"].exists, "single film must not show the all-episodes button")
        attachScreenshot(named: "ios-live-single-movie-no-menu")
    }

    @MainActor
    func testSearchRedesignIdleResultsAndSwitch() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--demo-skip-auth",
            "--demo-dark",
            "--demo-fixtures",
            "--demo-search-history",
            "--demo-tab",
            "search"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        XCTAssertTrue(app.descendants(matching: .any)["search-root"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5), "native search field should stay visible")
        XCTAssertTrue(app.buttons["search-history-clear"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["search-quick-tags"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["search-idle-popular"].waitForExistence(timeout: 5))
        let expandToggle = app.buttons["search-popular-expand-toggle"]
        XCTAssertTrue(expandToggle.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["暂无简介"].exists, "placeholder synopsis must be hidden in search idle")
        attachScreenshot(named: "ios-search-dark-idle")

        expandToggle.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        XCTAssertFalse(app.staticTexts["暂无简介"].exists, "placeholder synopsis must be hidden in expanded popular list")
        attachScreenshot(named: "ios-search-dark-idle-expanded")
        expandToggle.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        let historyChip = app.buttons["search-history-星海"]
        XCTAssertTrue(historyChip.waitForExistence(timeout: 5))
        historyChip.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["search-results-list"].waitForExistence(timeout: 8),
            "default search results layout should be rich info list"
        )
        XCTAssertTrue(app.descendants(matching: .any)["search-refinement-strip"].waitForExistence(timeout: 5))
        let modeToggle = app.buttons["search-mode-toggle"]
        XCTAssertTrue(modeToggle.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["暂无简介"].exists, "placeholder synopsis must be hidden in search results list")
        attachScreenshot(named: "ios-search-dark-results-list")

        modeToggle.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["search-results-grid"].waitForExistence(timeout: 5),
            "toggling mode should switch to 3-column poster grid"
        )
        attachScreenshot(named: "ios-search-dark-results-grid")

        modeToggle.tap()
        XCTAssertTrue(app.descendants(matching: .any)["search-results-list"].waitForExistence(timeout: 5))

        let followedFilter = app.buttons["search-filter-followed"]
        XCTAssertTrue(followedFilter.waitForExistence(timeout: 5))
        followedFilter.tap()
        let resetRefinements = app.buttons["search-refinement-reset"]
        XCTAssertTrue(resetRefinements.waitForExistence(timeout: 5))
        resetRefinements.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }

    @MainActor
    func testMultiEntitySearchScopesLightAndDark() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--demo-skip-auth",
            "--demo-light",
            "--demo-fixtures",
            "--demo-tab",
            "search",
            "--demo-search-query",
            "京都动画"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        XCTAssertTrue(app.descendants(matching: .any)["search-root"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any)["search-scope-strip"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["search-entity-spotlight"].waitForExistence(timeout: 8))
        attachScreenshot(named: "ios-search-light-all-studio")

        let studiosScope = app.buttons["search-scope-studios"]
        XCTAssertTrue(studiosScope.waitForExistence(timeout: 5))
        studiosScope.tap()
        XCTAssertTrue(app.descendants(matching: .any)["search-entity-results-list"].waitForExistence(timeout: 8))
        attachScreenshot(named: "ios-search-light-studios")

        let kyoaniCard = app.descendants(matching: .any)["search-entity-person-2481"]
        XCTAssertTrue(kyoaniCard.waitForExistence(timeout: 5))
        kyoaniCard.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        attachScreenshot(named: "ios-search-navigated-studio")
        app.terminate()

        let charApp = XCUIApplication()
        charApp.launchArguments += [
            "--demo-skip-auth",
            "--demo-dark",
            "--demo-fixtures",
            "--demo-tab",
            "search",
            "--demo-search-query",
            "芙莉莲",
            "--demo-search-scope",
            "characters"
        ]
        charApp.launchEnvironment["DOKI_UI_TESTING"] = "1"
        charApp.launch()
        let skip2 = charApp.descendants(matching: .any)["auth-skip"]
        if skip2.waitForExistence(timeout: 2) { skip2.tap() }
        XCTAssertTrue(charApp.descendants(matching: .any)["search-entity-results-list"].waitForExistence(timeout: 12))
        attachScreenshot(named: "ios-search-dark-characters")
    }

    @MainActor
    func testDarkHorseArtworkInPortraitAndLandscape() {
        let device = XCUIDevice.shared
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        defer { device.orientation = .portrait }

        for (orientation, appearance, name) in [
            (UIDeviceOrientation.portrait, "--demo-light", "portrait"),
            (UIDeviceOrientation.landscapeLeft, "--demo-dark", "landscape")
        ] {
            device.orientation = orientation
            app.launchArguments = [
                "--demo-skip-auth", "--demo-fixtures", "--demo-discovery", "--demo-clean-catalog",
                "--demo-dark-horse-artwork", "--demo-failed-detail-artwork", appearance
            ] + (orientation == .landscapeLeft ? ["--demo-reveal-dark-horses"] : [])
            app.launch()
            XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 15))
            XCTAssertEqual(app.frame.width > app.frame.height, orientation == .landscapeLeft)

            let posterOnly = app.descendants(matching: .any).matching(identifier: "dark-horse-demo-subject-12").firstMatch
            for _ in 0..<10 where orientation == .portrait {
                let viewport = app.frame
                var travel = viewport.height * 0.4
                if posterOnly.exists {
                    let card = posterOnly.frame
                    if posterOnly.isHittable, card.minY >= 36, card.maxY < viewport.maxY - 40 { break }
                    if !card.isEmpty {
                        let offset = card.midY - viewport.midY
                        travel = min(travel, max(-travel, offset))
                    }
                }
                let halfShift = travel / viewport.height / 2
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.54 + halfShift))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.54 - halfShift))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
            }
            XCTAssertTrue(posterOnly.waitForExistence(timeout: 5))
            XCTAssertTrue(posterOnly.isHittable, "card \(posterOnly.frame), viewport \(app.frame)")
            attachScreenshot(named: "ios-dark-horses-\(name)")

            if orientation == .portrait {
                let y = posterOnly.frame.minY + 70
                let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 230, dy: y))
                let end = start.withOffset(CGVector(dx: -205, dy: 0))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
                let landscape = app.descendants(matching: .any).matching(identifier: "dark-horse-demo-subject-02").firstMatch
                XCTAssertTrue(landscape.isHittable)
                attachScreenshot(named: "ios-dark-horses-scrolled")
                landscape.tap()
            } else {
                posterOnly.tap()
            }
            XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 8))
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 8))
            app.terminate()
        }
    }

    @MainActor
    func testDiscoverCurationShelvesDestinationsAndLayout() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--demo-skip-auth",
            "--demo-dark",
            "--demo-fixtures",
            "--demo-discovery"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons.matching(identifier: "hero-detail-button").firstMatch.waitForExistence(timeout: 8))
        attachScreenshot(named: "ios-discover-curated-dark-top")

        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(
            app.descendants(matching: .any)["discover-schedule-section"].waitForExistence(timeout: 6)
                || app.descendants(matching: .any)["discover-popular-grid"].waitForExistence(timeout: 6),
            "schedule or top10 should appear on scroll 1"
        )
        attachScreenshot(named: "ios-discover-curated-dark-mid1")

        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(app.buttons["discover-shuffle-button"].exists)
        XCTAssertFalse(app.staticTexts["查看更多"].exists)
        attachScreenshot(named: "ios-discover-curated-dark-mid2")

        var seedMore = app.buttons["shelf-more-seedForYou"]
        for _ in 0..<3 where !seedMore.exists || !seedMore.isHittable {
            app.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            seedMore = app.buttons["shelf-more-seedForYou"]
        }
        XCTAssertFalse(app.staticTexts["查看更多"].exists)
        if seedMore.waitForExistence(timeout: 4) && seedMore.isHittable {
            attachScreenshot(named: "ios-discover-personal-dark")
            seedMore.tap()
            XCTAssertTrue(app.descendants(matching: .any)["discovery-shelf-seedForYou"].waitForExistence(timeout: 8))
            attachScreenshot(named: "ios-discover-personal-seeall")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 8))
        }

        // 「全部」on the collections header opens the full curated grid. The
        // earlier personal-shelf scroll can leave it above the viewport, so
        // scroll in whichever direction brings it back.
        var allCollectionsLink = app.buttons["discover-all-collections-link"]
        for _ in 0..<8 where !allCollectionsLink.exists || !allCollectionsLink.isHittable {
            let offscreenAbove = allCollectionsLink.exists && allCollectionsLink.frame.maxY <= 0
            if offscreenAbove { app.swipeDown() } else { app.swipeUp() }
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            allCollectionsLink = app.buttons["discover-all-collections-link"]
        }
        XCTAssertTrue(allCollectionsLink.exists, "collections header should expose 全部")
        XCTAssertTrue(allCollectionsLink.isHittable, "collections header should scroll back on screen")
        attachScreenshot(named: "ios-discover-collections-rail")
        // A tap that lands while the scroll view is decelerating only stops the
        // scroll, so settle first and retry once if the push did not happen.
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        allCollectionsLink.tap()
        if !app.descendants(matching: .any)["discovery-all-collections-root"].waitForExistence(timeout: 3) {
            allCollectionsLink.tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["discovery-all-collections-root"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["editorial-collection-weekend-binge-12"].firstMatch.waitForExistence(timeout: 8))
        attachScreenshot(named: "ios-discover-all-collections")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 8))

        // Scroll down until studios / rankings / creators / footer controls appear.
        var studioCard = app.buttons["studio-card-kyoani"]
        for _ in 0..<4 where !studioCard.exists || !studioCard.isHittable {
            app.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            studioCard = app.buttons["studio-card-kyoani"]
        }
        attachScreenshot(named: "ios-discover-curated-dark-mid3")

        if studioCard.waitForExistence(timeout: 5) && studioCard.isHittable {
            studioCard.tap()
            XCTAssertTrue(app.descendants(matching: .any)["discovery-destination-root"].waitForExistence(timeout: 8))
            attachScreenshot(named: "ios-discover-curated-studio")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 8))
        }

        let rankingCard = app.buttons["ranking-card-bgm-all-time"]
        if rankingCard.waitForExistence(timeout: 4) && rankingCard.isHittable {
            rankingCard.tap()
            XCTAssertTrue(app.descendants(matching: .any)["discovery-destination-root"].waitForExistence(timeout: 8))
            attachScreenshot(named: "ios-discover-curated-ranking")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 8))
        }

        // Scroll to creators and bottom controls.
        var creatorCard = app.buttons["creator-card-1040"]
        for _ in 0..<3 where !creatorCard.exists || !creatorCard.isHittable {
            app.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            creatorCard = app.buttons["creator-card-1040"]
        }
        if creatorCard.waitForExistence(timeout: 4) && creatorCard.isHittable {
            creatorCard.tap()
            XCTAssertTrue(app.descendants(matching: .any)["credit-detail-root"].waitForExistence(timeout: 8))
            attachScreenshot(named: "ios-discover-curated-creator")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 8))
        }

        var editLayoutButton = app.buttons["discover-edit-layout-button"]
        for _ in 0..<3 where !editLayoutButton.exists || !editLayoutButton.isHittable {
            app.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            editLayoutButton = app.buttons["discover-edit-layout-button"]
        }
        XCTAssertTrue(editLayoutButton.waitForExistence(timeout: 6))
        attachScreenshot(named: "ios-discover-curated-dark-bottom")

        editLayoutButton.tap()
        let toggleStudios = app.switches["layout-toggle-studios"]
        XCTAssertTrue(toggleStudios.waitForExistence(timeout: 6) || app.buttons["layout-done-button"].waitForExistence(timeout: 6))
        attachScreenshot(named: "ios-discover-curated-layout-sheet")
        if toggleStudios.exists {
            toggleStudios.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        let resetLayout = app.buttons["layout-reset-button"]
        if resetLayout.exists {
            resetLayout.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        app.buttons["layout-done-button"].tap()

        let randomButton = app.buttons["discover-random-button"]
        XCTAssertTrue(randomButton.waitForExistence(timeout: 5))
        randomButton.tap()
        XCTAssertTrue(app.buttons["random-box-reroll"].waitForExistence(timeout: 6))
        attachScreenshot(named: "ios-discover-curated-random-box")
        app.buttons["random-box-reroll"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        app.buttons["关闭"].tap()
        app.terminate()

        // Light mode + reduced effects pass
        let lightApp = XCUIApplication()
        lightApp.launchArguments += [
            "--demo-skip-auth",
            "--demo-light",
            "--demo-reduce-motion",
            "--demo-reduce-transparency",
            "--demo-fixtures",
            "--demo-discovery"
        ]
        lightApp.launchEnvironment["DOKI_UI_TESTING"] = "1"
        lightApp.launch()
        let lightSkip = lightApp.descendants(matching: .any)["auth-skip"]
        if lightSkip.waitForExistence(timeout: 2) { lightSkip.tap() }
        XCTAssertTrue(lightApp.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20))
        attachScreenshot(named: "ios-discover-curated-light-top")
        lightApp.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        lightApp.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        attachScreenshot(named: "ios-discover-curated-light-mid")
    }

    @MainActor
    func testIntegrationSettingsTMDBRelayFields() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 20))
        tabBar.buttons["我的"].tap()

        let settingsBtn = app.buttons["ios-open-settings"]
        XCTAssertTrue(settingsBtn.waitForExistence(timeout: 10))
        settingsBtn.tap()

        let integrationRow = app.buttons["settings-integration"]
        XCTAssertTrue(integrationRow.waitForExistence(timeout: 8))
        integrationRow.tap()

        XCTAssertTrue(app.descendants(matching: .any)["integration-settings-root"].waitForExistence(timeout: 8))
        let hostField = app.textFields["tmdb-relay-host-field"]
        for _ in 0..<3 where !hostField.exists {
            app.swipeUp()
        }
        XCTAssertTrue(hostField.waitForExistence(timeout: 6), "TMDB relay host field should appear")
        let keyField = app.secureTextFields["tmdb-relay-key-field"]
        for _ in 0..<3 where !keyField.exists {
            app.swipeUp()
        }
        XCTAssertTrue(keyField.waitForExistence(timeout: 6), "TMDB relay key field should appear")
        let saveButton = app.buttons["tmdb-relay-save-button"]
        for _ in 0..<6 where !saveButton.exists {
            app.swipeUp()
        }
        XCTAssertTrue(saveButton.exists, "TMDB relay save button should be reachable")
        attachScreenshot(named: "ios-integration-settings-tmdb")
    }

    @MainActor
    func testSavedServiceCredentialsCanBeClearedWithoutBuiltIn() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--demo-skip-auth", "--demo-dark", "--demo-fixtures", "--demo-service-credentials"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "saved-services-ui-tests"
        app.launch()

        if app.descendants(matching: .any)["auth-skip"].waitForExistence(timeout: 2) {
            app.descendants(matching: .any)["auth-skip"].tap()
        }
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        app.tabBars.firstMatch.buttons["我的"].tap()
        XCTAssertTrue(app.buttons["ios-open-settings"].waitForExistence(timeout: 10))
        app.buttons["ios-open-settings"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["settings-root"].waitForExistence(timeout: 8))

        let integration = app.buttons["settings-integration"]
        XCTAssertTrue(integration.waitForExistence(timeout: 5))
        integration.tap()
        XCTAssertTrue(app.descendants(matching: .any)["integration-settings-root"].waitForExistence(timeout: 8))

        let clear = app.buttons["tmdb-clear-override-button"]
        for _ in 0..<8 where !clear.exists {
            app.swipeUp()
        }
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "Saved credentials must be clearable without a built-in service")
        clear.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["doki-toast"].waitForExistence(timeout: 3),
            "Clearing credentials must show feedback in the settings sheet"
        )
        for _ in 0..<8 {
            app.swipeDown()
        }
        let state = app.descendants(matching: .any)["tmdb-config-state"].firstMatch
        XCTAssertTrue(state.waitForExistence(timeout: 5))
        let stateText = "\(state.label) \((state.value as? String) ?? "")"
        XCTAssertFalse(stateText.contains("凭据已保存"),
                       "Clearing the token must remove the saved state (got: \(stateText))")
        attachScreenshot(named: "ios-settings-credentials-cleared")
    }

    @MainActor
    func testIntegrationSettingsBuiltInServicesAndDisclosure() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures", "--demo-builtin-services"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "builtin-services-ui-tests"
        app.launch()

        let skip = app.descendants(matching: .any)["auth-skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 20))
        tabBar.buttons["我的"].tap()

        let settingsBtn = app.buttons["ios-open-settings"]
        XCTAssertTrue(settingsBtn.waitForExistence(timeout: 10))
        settingsBtn.tap()

        let integrationRow = app.buttons["settings-integration"]
        XCTAssertTrue(integrationRow.waitForExistence(timeout: 8))
        XCTAssertTrue(
            integrationRow.label.contains("已内置")
                || app.staticTexts["已内置"].waitForExistence(timeout: 4),
            "Settings summary should show built-in ready state (got: \(integrationRow.label))"
        )
        attachScreenshot(named: "ios-settings-builtin-dark")
        integrationRow.tap()

        XCTAssertTrue(app.descendants(matching: .any)["integration-settings-root"].waitForExistence(timeout: 8))
        let stateRow = app.descendants(matching: .any)["tmdb-config-state"].firstMatch
        XCTAssertTrue(stateRow.waitForExistence(timeout: 6))
        let stateText = "\(stateRow.label) \((stateRow.value as? String) ?? "")"
        XCTAssertTrue(stateText.contains("已内置服务"), "Expected 已内置服务 in \(stateText)")
        let relayRow = app.descendants(matching: .any)["tmdb-relay-summary"].firstMatch
        XCTAssertTrue(relayRow.exists)
        let relayText = "\(relayRow.label) \((relayRow.value as? String) ?? "")"
        XCTAssertTrue(relayText.contains("内置云端加速"), "Expected 内置云端加速 in \(relayText)")
        XCTAssertFalse(app.textFields["tmdb-relay-host-field"].exists, "Advanced manual fields should start collapsed when built-in")

        let checkBtn = app.buttons["tmdb-check-button"]
        XCTAssertTrue(checkBtn.waitForExistence(timeout: 6))
        XCTAssertTrue(checkBtn.isEnabled)
        checkBtn.tap()
        XCTAssertTrue(
            app.staticTexts["TMDB 云端服务可访问，服务端鉴权正常。"].waitForExistence(timeout: 10),
            "Built-in TMDB check should succeed"
        )
        attachScreenshot(named: "ios-integration-builtin-dark")

        let disclosure = app.buttons["高级：自定义凭据与线路覆盖"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 6))
        disclosure.tap()
        app.swipeUp()
        XCTAssertTrue(app.textFields["tmdb-relay-host-field"].waitForExistence(timeout: 6), "Expanding advanced disclosure reveals override fields")
        attachScreenshot(named: "ios-integration-builtin-expanded-dark")
        app.terminate()

        let light = XCUIApplication()
        light.launchArguments += ["--demo-skip-auth", "--demo-light", "--demo-fixtures", "--demo-builtin-services"]
        light.launchEnvironment["DOKI_UI_TESTING"] = "1"
        light.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "builtin-services-ui-tests"
        light.launch()
        let lightSkip = light.descendants(matching: .any)["auth-skip"]
        if lightSkip.waitForExistence(timeout: 2) { lightSkip.tap() }
        XCTAssertTrue(light.tabBars.firstMatch.waitForExistence(timeout: 20))
        light.tabBars.firstMatch.buttons["我的"].tap()
        XCTAssertTrue(light.buttons["ios-open-settings"].waitForExistence(timeout: 10))
        light.buttons["ios-open-settings"].tap()
        XCTAssertTrue(light.buttons["settings-integration"].waitForExistence(timeout: 8))
        light.buttons["settings-integration"].tap()
        XCTAssertTrue(light.descendants(matching: .any)["integration-settings-root"].waitForExistence(timeout: 8))
        let lightStateRow = light.descendants(matching: .any)["tmdb-config-state"].firstMatch
        XCTAssertTrue(lightStateRow.waitForExistence(timeout: 6))
        let lightStateText = "\(lightStateRow.label) \((lightStateRow.value as? String) ?? "")"
        XCTAssertTrue(lightStateText.contains("已内置服务"), "Expected 已内置服务 in \(lightStateText)")
        attachScreenshot(named: "ios-integration-builtin-light")
    }

    @MainActor
    func testPlaybackHistoryTimelineAndFilters() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        let launchArguments = ["--demo-skip-auth", "--demo-fixtures", "--demo-tab", "profile"]
        let history = app.descendants(matching: .any)["history-root"]
        let historyLink = app.descendants(matching: .any)["profile-history-link"]
        let featured = app.descendants(matching: .any)["history-featured-demo-subject-08"]
        let play = app.buttons["history-play-demo-subject-08-ep-02"]

        func openHistory() {
            XCTAssertTrue(historyLink.waitForExistence(timeout: 20))
            for _ in 0..<3 where !historyLink.isHittable { app.swipeUp() }
            historyLink.tap()
            XCTAssertTrue(history.waitForExistence(timeout: 8))
            XCTAssertFalse(app.tabBars.buttons["我的"].isHittable)
        }

        app.launchArguments = launchArguments + ["--demo-light"]
        app.launch()
        defer { app.terminate() }
        openHistory()
        attachScreenshot(named: "ios-history-timeline-light")
        XCTAssertTrue(featured.waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons.matching(identifier: "history-play-demo-subject-08-ep-02").count, 1)

        app.buttons["可续播"].tap()
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertFalse(featured.exists)
        app.buttons["已看"].tap()
        XCTAssertTrue(app.buttons["history-play-demo-subject-05-ep-12"].waitForExistence(timeout: 5))
        XCTAssertFalse(play.exists)
        attachScreenshot(named: "ios-history-filter-watched")
        app.buttons["全部"].tap()
        XCTAssertTrue(featured.waitForExistence(timeout: 5))
        play.tap()
        let closePlayer = app.buttons["ios-player-close"]
        XCTAssertTrue(closePlayer.waitForExistence(timeout: 20))
        closePlayer.tap()
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.tabBars.buttons["我的"].wait(for: \.isHittable, toEqual: true, timeout: 8))

        app.terminate()
        app.launchArguments = launchArguments + ["--demo-dark", "--demo-reduce-motion", "--demo-reduce-transparency"]
        app.launch()
        openHistory()
        XCTAssertTrue(featured.waitForExistence(timeout: 6))
        attachScreenshot(named: "ios-history-timeline-dark")
    }

    @MainActor
    func testSettingsFeedbackProgressSyncAndHistoryManagement() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "settings-fix-ui-tests"
        app.launch()

        if app.descendants(matching: .any)["auth-skip"].waitForExistence(timeout: 2) {
            app.descendants(matching: .any)["auth-skip"].tap()
        }
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        app.tabBars.firstMatch.buttons["我的"].tap()
        XCTAssertTrue(app.buttons["ios-open-settings"].waitForExistence(timeout: 10))
        app.buttons["ios-open-settings"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["settings-root"].waitForExistence(timeout: 8))

        XCTAssertTrue(app.buttons["settings-progress-sync"].waitForExistence(timeout: 5))
        app.buttons["settings-progress-sync"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["progress-sync-root"].waitForExistence(timeout: 8))
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", "主服务器"))
                .firstMatch
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", "访问口令"))
                .firstMatch
                .waitForExistence(timeout: 5)
        )
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "一键启用")).firstMatch.exists,
            "The stale LAN preset must not be offered on a configured cloud server"
        )
        attachScreenshot(named: "ios-settings-progress-sync")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        XCTAssertTrue(app.buttons["settings-danmaku"].waitForExistence(timeout: 5))
        app.buttons["settings-danmaku"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["danmaku-settings-root"].waitForExistence(timeout: 8))
        let regexField = app.textFields["danmaku-regex-field"]
        for _ in 0..<8 where !regexField.exists {
            app.swipeUp()
        }
        XCTAssertTrue(regexField.waitForExistence(timeout: 5))
        regexField.tap()
        regexField.typeText("(")
        let addRegex = app.buttons["danmaku-add-regex"]
        XCTAssertTrue(addRegex.waitForExistence(timeout: 3))
        addRegex.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["doki-toast"].waitForExistence(timeout: 3),
            "Invalid regex feedback must be visible inside the settings sheet"
        )
        attachScreenshot(named: "ios-settings-toast")
        if app.buttons["关闭"].exists {
            app.buttons["关闭"].tap()
        } else {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCTAssertTrue(app.buttons["ios-open-settings"].waitForExistence(timeout: 8))
        app.buttons["ios-open-settings"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["settings-root"].waitForExistence(timeout: 8))

        let historyRow = app.buttons["settings-history"]
        for _ in 0..<8 where !historyRow.exists {
            app.swipeUp()
        }
        XCTAssertTrue(historyRow.waitForExistence(timeout: 5))
        historyRow.tap()
        XCTAssertTrue(app.descendants(matching: .any)["history-root"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["history-more-menu"].waitForExistence(timeout: 5))
        app.buttons["history-more-menu"].tap()
        XCTAssertTrue(app.buttons["立即同步"].firstMatch.waitForExistence(timeout: 5))
        let clearAll = app.buttons["清除全部本机记录"]
        XCTAssertTrue(clearAll.waitForExistence(timeout: 5))
        clearAll.tap()
        let confirmLocal = app.buttons["只清除此设备"]
        let confirmAll = app.buttons["全部清除"]
        if confirmLocal.waitForExistence(timeout: 4) {
            confirmLocal.tap()
        } else {
            XCTAssertTrue(confirmAll.waitForExistence(timeout: 4), "Clearing history must ask for confirmation")
            confirmAll.tap()
        }
        XCTAssertTrue(
            app.staticTexts["暂无播放历史"].waitForExistence(timeout: 6),
            "Clearing local history must empty the list"
        )
        attachScreenshot(named: "ios-history-management")
    }

    @MainActor
    func testSettingsAboutShowsVersionAndDataSources() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark", "--demo-fixtures"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "settings-fix-ui-tests"
        app.launch()

        if app.descendants(matching: .any)["auth-skip"].waitForExistence(timeout: 2) {
            app.descendants(matching: .any)["auth-skip"].tap()
        }
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        app.tabBars.firstMatch.buttons["我的"].tap()
        XCTAssertTrue(app.buttons["ios-open-settings"].waitForExistence(timeout: 10))
        app.buttons["ios-open-settings"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["settings-root"].waitForExistence(timeout: 8))

        let about = app.buttons["settings-about"]
        for _ in 0..<10 where !about.exists {
            app.swipeUp()
        }
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        about.tap()
        XCTAssertTrue(app.descendants(matching: .any)["about-root"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["about-version"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", "Bangumi"))
                .firstMatch
                .waitForExistence(timeout: 5),
            "About must name the data source"
        )
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", "bgmlist"))
                .firstMatch
                .exists,
            "About must keep the bgmlist attribution"
        )
        attachScreenshot(named: "ios-settings-about")
    }

    @MainActor
    func testTabBarMinimizesOnScrollDownAndExpandsOnScrollUp() throws {
        let tabs: [(label: String, root: String, slug: String)] = [
            ("首页", "discover-root", "discover"),
            ("放送", "calendar-root", "calendar"),
            ("片库", "catalog-root", "catalog"),
            ("我的", "profile-root", "profile"),
            ("搜索", "search-root", "search"),
        ]

        for (schemeLabel, schemeArguments) in [
            ("dark", ["--demo-dark"]),
            ("light", ["--demo-light"])
        ] {
            let app = XCUIApplication()
            app.launchArguments += ["--demo-skip-auth", "--demo-fixtures"] + schemeArguments
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            app.launch()

            let skip = app.descendants(matching: .any)["auth-skip"]
            if skip.waitForExistence(timeout: 2) { skip.tap() }

            XCTAssertTrue(
                app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20),
                "discover should appear in \(schemeLabel)"
            )
            let tabBar = app.tabBars.firstMatch
            XCTAssertTrue(tabBar.waitForExistence(timeout: 10))

            for (index, tab) in tabs.enumerated() {
                for _ in 0..<4 where !tabBar.buttons[tab.label].isHittable {
                    app.swipeDown()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                }
                XCTAssertTrue(
                    tabBar.buttons[tab.label].wait(for: \.isHittable, toEqual: true, timeout: 6),
                    "\(tab.label) should be reachable before opening it in \(schemeLabel)"
                )
                tabBar.buttons[tab.label].tap()
                XCTAssertTrue(
                    app.descendants(matching: .any)[tab.root].waitForExistence(timeout: 15),
                    "\(tab.label) root should appear in \(schemeLabel)"
                )

                if index == 0 {
                    attachScreenshot(named: "ios-tabbar-\(tab.slug)-expanded-\(schemeLabel)")
                }

                RunLoop.current.run(until: Date().addingTimeInterval(0.8))
                let scrollStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
                let scrollEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
                scrollStart.press(forDuration: 0.05, thenDragTo: scrollEnd, withVelocity: .slow, thenHoldForDuration: 0.2)
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))

                let probe = tab.label == "片库" ? "放送" : "片库"
                XCTAssertTrue(
                    tabBar.buttons[probe].wait(for: \.isHittable, toEqual: false, timeout: 2),
                    "\(tab.label) should minimize the tab bar after scrolling down in \(schemeLabel)"
                )
                attachScreenshot(named: "ios-tabbar-\(tab.slug)-minimized-\(schemeLabel)")

                for _ in 0..<5 where !tabBar.buttons[probe].isHittable {
                    app.swipeDown()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                }
                XCTAssertTrue(
                    tabBar.buttons[probe].wait(for: \.isHittable, toEqual: true, timeout: 6),
                    "\(tab.label) should expand the tab bar after scrolling back to the top in \(schemeLabel)"
                )
                if index == 0 {
                    attachScreenshot(named: "ios-tabbar-\(tab.slug)-expanded-again-\(schemeLabel)")
                }
            }
            app.terminate()
        }

        // Reduce Motion / Reduce Transparency: the system still minimizes the
        // bar, but the transition and material fall back to their reduced
        // variants. Capture the top and minimized states for review.
        let reduced = XCUIApplication()
        reduced.launchArguments += [
            "--demo-skip-auth", "--demo-fixtures", "--demo-dark",
            "--demo-reduce-motion", "--demo-reduce-transparency",
        ]
        reduced.launchEnvironment["DOKI_UI_TESTING"] = "1"
        reduced.launch()
        let reducedSkip = reduced.descendants(matching: .any)["auth-skip"]
        if reducedSkip.waitForExistence(timeout: 2) { reducedSkip.tap() }
        XCTAssertTrue(reduced.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20))
        let reducedBar = reduced.tabBars.firstMatch
        XCTAssertTrue(reducedBar.waitForExistence(timeout: 10))
        XCTAssertTrue(reducedBar.buttons["片库"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        attachScreenshot(named: "ios-tabbar-discover-expanded-reduced")
        let reducedStart = reduced.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        let reducedEnd = reduced.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
        reducedStart.press(forDuration: 0.05, thenDragTo: reducedEnd, withVelocity: .slow, thenHoldForDuration: 0.2)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertTrue(
            reducedBar.buttons["片库"].wait(for: \.isHittable, toEqual: false, timeout: 2),
            "reduce motion / transparency should still minimize the tab bar"
        )
        attachScreenshot(named: "ios-tabbar-discover-minimized-reduced")
        reduced.terminate()
    }

    private func heroElement(titled title: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label == %@", "hero-detail-button", title))
            .firstMatch
    }

    private func dragHero(_ hero: XCUIElement, fromX: CGFloat, toX: CGFloat) {
        let start = hero.coordinate(withNormalizedOffset: CGVector(dx: fromX, dy: 0.55))
        let end = hero.coordinate(withNormalizedOffset: CGVector(dx: toX, dy: 0.55))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
    }

    @MainActor
    func testCancelledZoomSwipeBackRestoresDetailNavBar() throws {
        for (schemeLabel, schemeArguments) in [
            ("dark", ["--demo-dark"]),
            ("light", ["--demo-light"])
        ] {
            let app = XCUIApplication()
            app.launchArguments += ["--demo-skip-auth", "--demo-fixtures"] + schemeArguments
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            app.launch()

            let skip = app.descendants(matching: .any)["auth-skip"]
            if skip.waitForExistence(timeout: 2) { skip.tap() }

            XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20),
                          "[\(schemeLabel)] discover root")

            // 1. Verify full-bleed Hero native push & pop cleanly preserves nav bar and tabs.
            let hero = app.buttons.matching(identifier: "hero-detail-button").firstMatch
            XCTAssertTrue(hero.waitForExistence(timeout: 8), "[\(schemeLabel)] hero detail entry")
            hero.tap()
            XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 10),
                          "[\(schemeLabel)] hero detail root")
            let heroBack = app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(heroBack.waitForExistence(timeout: 5) && heroBack.isHittable,
                          "[\(schemeLabel)] hero detail back button")
            attachScreenshot(named: "ios-hero-native-push-\(schemeLabel)")
            heroBack.tap()
            XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 8),
                          "[\(schemeLabel)] discover root after hero pop")
            XCTAssertTrue(app.tabBars.firstMatch.buttons["放送"].wait(for: \.isHittable, toEqual: true, timeout: 5),
                          "[\(schemeLabel)] tabs should return after popping hero detail")
            attachScreenshot(named: "ios-hero-native-pop-\(schemeLabel)")

            // 2. Scroll to a rounded poster card (TOP 10) to exercise real zoom transition
            // and verify cancelled zoom swipe-back keeps the detail nav bar intact (ADR-238).
            let topTenCard = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", "top10-poster-"))
                .firstMatch
            for _ in 0..<4 where !topTenCard.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(topTenCard.waitForExistence(timeout: 6), "[\(schemeLabel)] top10 zoom card")
            topTenCard.tap()

            XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 10),
                          "[\(schemeLabel)] detail root")
            let more = app.descendants(matching: .any)["detail-more-menu"]
            XCTAssertTrue(more.waitForExistence(timeout: 5), "[\(schemeLabel)] more menu before swipe")
            let back = app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(back.exists && back.isHittable, "[\(schemeLabel)] back button before swipe")
            XCTAssertTrue(more.isHittable, "[\(schemeLabel)] more menu before swipe")
            attachScreenshot(named: "ios-detail-cancel-swipe-before-\(schemeLabel)")

            // Drag far enough to start the zoom pop, then hold and release slowly
            // so UIKit cancels the transition instead of committing it.
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.5))
            start.press(forDuration: 0.25, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)

            XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 5),
                          "[\(schemeLabel)] an interrupted swipe must keep the detail page")
            let restoredBack = app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(restoredBack.waitForExistence(timeout: 5),
                          "[\(schemeLabel)] back button after cancelled swipe")
            XCTAssertTrue(restoredBack.isHittable,
                          "[\(schemeLabel)] back button must be tappable after cancelled swipe")
            XCTAssertTrue(more.waitForExistence(timeout: 5),
                          "[\(schemeLabel)] more menu after cancelled swipe")
            XCTAssertTrue(more.isHittable,
                          "[\(schemeLabel)] more menu must be tappable after cancelled swipe")
            attachScreenshot(named: "ios-detail-cancel-swipe-restored-\(schemeLabel)")

            more.tap()
            XCTAssertTrue(app.buttons["手动选源"].waitForExistence(timeout: 4),
                          "[\(schemeLabel)] more menu should open after cancelled swipe")
            attachScreenshot(named: "ios-detail-cancel-swipe-menu-\(schemeLabel)")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88)).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))

            restoredBack.tap()
            XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 8),
                          "[\(schemeLabel)] discover root after pop")
            // Discover was scrolled down to reach TOP 10, so iOS 26 minimizes the
            // floating tab bar until the user scrolls back up slightly.
            if !app.tabBars.firstMatch.buttons["放送"].isHittable {
                app.swipeDown()
            }
            XCTAssertTrue(app.tabBars.firstMatch.buttons["放送"].wait(for: \.isHittable, toEqual: true, timeout: 5),
                          "[\(schemeLabel)] tabs should return after popping detail")
            attachScreenshot(named: "ios-detail-cancel-swipe-home-\(schemeLabel)")

            app.terminate()
        }
    }

    @MainActor
    func testLiveStudioShelfUsesHighResolutionLogos() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real Bangumi studio logos")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-skip-auth", "--demo-dark", "--demo-subject", "bgm-400602"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        // Shelf logos for non-curated studios (MADHOUSE, ShoPro…) only become
        // TMDB wordmarks when the real relay config is in play; the stubbed
        // in-memory services answer TMDB with an empty payload.
        app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
        app.launch()
        defer { app.terminate() }

        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 30))
        let shelf = app.descendants(matching: .any)["detail-studios-section"]
        let studioCard = app.descendants(matching: .any)["detail-studio-person-603"]
        for _ in 0..<14 {
            if studioCard.exists {
                let frame = studioCard.frame
                if frame.minY >= 0 && frame.maxY <= app.frame.height - 140 { break }
                if frame.maxY < 0 {
                    app.swipeDown()
                } else {
                    app.swipeUp()
                }
            } else {
                app.swipeUp()
            }
        }
        XCTAssertTrue(shelf.waitForExistence(timeout: 15), "real subject studio shelf")
        XCTAssertTrue(studioCard.exists, "real MADHOUSE studio card")
        // Let the just-scrolled cards finish their image processing and release
        // any interactive glass press highlight before capturing the evidence.
        sleep(2)
        attachScreenshot(named: "ios-live-studio-shelf-dark")
    }

    @MainActor
    func testSubpageReturnPreservesViewportAndFilters() {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-skip-auth", "--demo-fixtures", "--demo-studio", "7", "--demo-studio-name", "京都动画"
        ]
        app.launch()

        let root = app.descendants(matching: .any)["discovery-destination-root"].firstMatch
        XCTAssertTrue(root.waitForExistence(timeout: 30), app.debugDescription)
        let screenHeight = app.windows.firstMatch.frame.height
        let bio = app.descendants(matching: .any)["studio-read-full-bio"].firstMatch
        let cards = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'poster-'"))

        var targetCard: XCUIElement?
        var targetID = ""
        var targetMinY: CGFloat = 0
        for _ in 0..<14 {
            let bioOut = !bio.exists || bio.frame.maxY <= 0
            if bioOut {
                let count = min(cards.count, 60)
                for index in 0..<count {
                    let card = cards.element(boundBy: index)
                    guard card.exists else { continue }
                    let frame = card.frame
                    if frame.minY >= 150, frame.maxY <= screenHeight - 150,
                       frame.width >= 60, frame.height >= 120, card.isHittable {
                        targetCard = card
                        targetID = card.identifier
                        targetMinY = frame.minY
                        break
                    }
                }
            }
            if targetCard != nil { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.12)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        }
        XCTAssertNotNil(targetCard, "lower poster grid card should enter viewport; hierarchy=\(app.debugDescription.prefix(4000))")
        XCTAssertFalse(targetID.isEmpty)
        guard let targetCard else { return }
        attachScreenshot(named: "ios-studio-before-push")

        targetCard.tap()
        let detail = app.descendants(matching: .any)["detail-root"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 15), app.debugDescription)

        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 6), app.debugDescription)
        back.tap()
        XCTAssertTrue(root.waitForExistence(timeout: 12), app.debugDescription)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        attachScreenshot(named: "ios-studio-after-return")

        let returnedCards = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", targetID))
        var returnedMinY: CGFloat?
        for index in 0..<returnedCards.count {
            let card = returnedCards.element(boundBy: index)
            guard card.exists else { continue }
            let frame = card.frame
            if frame.minY >= 0, frame.maxY <= screenHeight, frame.height >= 120 {
                returnedMinY = frame.minY
                break
            }
        }
        XCTAssertNotNil(returnedMinY, "tapped poster \(targetID) should remain visible after returning")
        if let returnedMinY {
            XCTAssertEqual(
                returnedMinY,
                targetMinY,
                accuracy: 70,
                "returning should preserve the poster position instead of jumping to top"
            )
        }
        let bioAfter = app.descendants(matching: .any)["studio-read-full-bio"].firstMatch
        let bioVisible = bioAfter.exists
            && bioAfter.frame.maxY > 0
            && bioAfter.frame.minY < screenHeight
            && bioAfter.isHittable
        XCTAssertFalse(bioVisible, "studio header bio should stay scrolled out of the top viewport")
    }

    @MainActor
    func testStudioTimelineHidesSortOptionsAndRestoresOnPosterWall() {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-skip-auth", "--demo-fixtures", "--demo-studio", "7", "--demo-studio-name", "京都动画"
        ]
        app.launch()

        let root = app.descendants(matching: .any)["discovery-destination-root"].firstMatch
        XCTAssertTrue(root.waitForExistence(timeout: 30), app.debugDescription)
        let filterMenu = app.buttons["studio-filter-menu"]
        XCTAssertTrue(filterMenu.waitForExistence(timeout: 10), app.debugDescription)

        // Poster wall menu exposes the three sort modes.
        filterMenu.tap()
        XCTAssertTrue(app.buttons["编年史"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["评分最高"].exists, app.debugDescription)
        XCTAssertTrue(app.buttons["热度最高"].exists, app.debugDescription)
        XCTAssertTrue(app.buttons["最新播出"].exists, app.debugDescription)
        attachScreenshot(named: "ios-studio-poster-filter-menu")

        // Timeline menu hides sort modes and explains the fixed chronological order.
        app.buttons["编年史"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        filterMenu.tap()
        let timelineNote = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'studio-timeline-order-note' OR label CONTAINS '按年份倒序'"
        )).firstMatch
        XCTAssertTrue(timelineNote.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["评分最高"].exists, "Timeline must not expose score sort")
        XCTAssertFalse(app.buttons["热度最高"].exists, "Timeline must not expose heat sort")
        XCTAssertFalse(app.buttons["最新播出"].exists, "Timeline must not expose latest sort")
        attachScreenshot(named: "ios-studio-timeline-filter-menu")

        // Switching back to poster wall restores the sort choices.
        app.buttons["海报墙"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        filterMenu.tap()
        XCTAssertTrue(app.buttons["评分最高"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["热度最高"].exists)
        XCTAssertTrue(app.buttons["最新播出"].exists)
        XCTAssertFalse(timelineNote.exists, "Poster wall menu must not show timeline order note")
        attachScreenshot(named: "ios-studio-poster-filter-menu-restored")
    }

    @MainActor
    func testStudioBrandHeroShowsWideSignatureDeckWithoutDuplicateRail() {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-skip-auth", "--demo-fixtures", "--demo-dark",
            "--demo-studio", "7", "--demo-studio-name", "京都动画"
        ]
        app.launch()

        let root = app.descendants(matching: .any)["discovery-destination-root"].firstMatch
        XCTAssertTrue(root.waitForExistence(timeout: 30), app.debugDescription)

        let section = app.descendants(matching: .any)["studio-featured-masterpieces"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 10), app.debugDescription)
        let cards = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'studio-showcase-card-'"))
        XCTAssertGreaterThanOrEqual(cards.count, 2, "studio should expose multiple showcase slides")
        let firstCard = cards.element(boundBy: 0)
        XCTAssertTrue(firstCard.waitForExistence(timeout: 5), app.debugDescription)

        let windowWidth = app.windows.firstMatch.frame.width
        let portraitFrame = firstCard.frame
        XCTAssertEqual(portraitFrame.width / portraitFrame.height, 16.0 / 9.0, accuracy: 0.08,
                       "signature deck card must keep native 16:9 aspect ratio")
        XCTAssertLessThan(portraitFrame.maxX, windowWidth, "next signature card should peek on the trailing edge")
        let secondCard = cards.element(boundBy: 1)
        XCTAssertTrue(secondCard.exists, "second signature card should be available")
        XCTAssertGreaterThan(secondCard.frame.minX, portraitFrame.maxX,
                             "second signature card starts off the trailing edge")
        XCTAssertTrue(app.descendants(matching: .any)["studio-read-full-bio"].firstMatch.exists,
                      "editorial bio link remains available below the deck")
        let dots = app.descendants(matching: .any)["studio-showcase-dots"].firstMatch
        XCTAssertTrue(dots.waitForExistence(timeout: 5), app.debugDescription)
        let dot0 = app.buttons["studio-showcase-dot-0"]
        let dot1 = app.buttons["studio-showcase-dot-1"]
        XCTAssertTrue(dot0.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(dot0.label.contains("当前展示"), "first slide starts selected: \(dot0.label)")
        attachScreenshot(named: "ios-studio-brand-plate-deck-portrait")

        // Landscape keeps the two-column brand plate + native 16:9 deck usable.
        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        let landscapeFrame = firstCard.frame
        XCTAssertEqual(landscapeFrame.width / landscapeFrame.height, 16.0 / 9.0, accuracy: 0.08,
                       "landscape deck card keeps 16:9 aspect ratio")
        XCTAssertLessThanOrEqual(landscapeFrame.maxX, app.windows.firstMatch.frame.width + 1,
                                 "landscape deck must stay inside the viewport")
        attachScreenshot(named: "ios-studio-brand-plate-deck-landscape")

        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))

        // Horizontal swipe advances the native pager to align the second card.
        firstCard.swipeLeft()
        var alignedSecond = false
        for _ in 0..<24 {
            if secondCard.frame.minX < portraitFrame.minX + 36 {
                alignedSecond = true
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertTrue(
            alignedSecond,
            "swipe should page the 16:9 deck to the next card; card2=\(secondCard.frame)"
        )
        XCTAssertLessThan(secondCard.frame.maxX, windowWidth, "second card keeps trailing peek after paging")
        var dotUpdated = false
        for _ in 0..<12 {
            if dot1.label.contains("当前展示") && !dot0.label.contains("当前展示") {
                dotUpdated = true
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        XCTAssertTrue(dotUpdated, "page indicator should move to slide 2; dot0=\(dot0.label) dot1=\(dot1.label)")
        attachScreenshot(named: "ios-studio-brand-plate-deck-slide2")
    }

    /// Real-network studio page capture. Kyoto Animation's Bangumi person image
    /// is only ~220 px, so the page has to show the high-resolution TMDB
    /// wordmark instead of upscaling the tiny raster; MAPPA has no curated logo
    /// and must resolve one through the relay's company search. Opt-in:
    /// DOKI_LIVE_UI=1.
    @MainActor
    func testLiveStudioProfileShowsHighResolutionLogo() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real studio page logo")
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }

        let studios: [(id: String, name: String, shot: String)] = [
            ("2481", "京都动画", "ios-live-studio-kyoani-tmdb-dark"),
            ("7357", "MAPPA", "ios-live-studio-mappa-relay-dark"),
            // CJK-only names: TMDB's company search cannot match 電通/東宝, so
            // these pages only resolve through the Bangumi alias round.
            ("221", "電通", "ios-live-studio-dentsu-alias-dark"),
            ("985", "東宝", "ios-live-studio-toho-alias-dark")
        ]
        for studio in studios {
            let app = XCUIApplication()
            app.launchArguments = [
                "--demo-dark", "--demo-studio", studio.id, "--demo-studio-name", studio.name,
                "--demo-studio-static-deck"
            ]
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            // Keep the provisioned personal relay/TMDB config instead of the
            // stubbed in-memory services, so company search is a real request.
            app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
            app.launch()

            // `--demo-studio` routes once the session gate opens; a fresh
            // simulator install still shows the guest onboarding first.
            let skipByID = app.descendants(matching: .any)["auth-skip"]
            if skipByID.waitForExistence(timeout: 6) {
                skipByID.tap()
            } else {
                let skipByLabel = app.buttons["暂不登录，继续使用"]
                if skipByLabel.waitForExistence(timeout: 2) { skipByLabel.tap() }
            }

            XCTAssertTrue(app.descendants(matching: .any)["discovery-destination-root"].waitForExistence(timeout: 30),
                          "real studio profile page: \(studio.name)")
            XCTAssertTrue(app.buttons["studio-filter-menu"].waitForExistence(timeout: 10),
                          "studio filter menu: \(studio.name)")
            // Give the logo resolve + image decode a beat before capturing.
            sleep(5)
            attachScreenshot(named: studio.shot)
            app.terminate()
        }
    }

    /// Real-network regression for the two iPhone clipping bugs the user
    /// reported: the related-series year line must stay inside its shelf, and
    /// the studio DNA chips must clip at their own scroll viewport instead of
    /// painting over the "创作基因" label or outside the card.
    @MainActor
    func testLiveRelatedShelfYearAndStudioTagRowClipping() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1",
                          "Opt-in real related shelf and studio tag row")
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }

        // 1. KonoSuba has 2017 / 2019 / 2024 series entries. Use the real
        // search path: a cold `--demo-subject` deep link has no cached detail
        // and can land on the "未找到作品" state before Bangumi responds.
        let detailApp = XCUIApplication()
        detailApp.launchArguments = [
            "--demo-dark", "--demo-tab", "search", "--demo-search-query", "为美好的世界献上祝福"
        ]
        detailApp.launchEnvironment["DOKI_UI_TESTING"] = "1"
        detailApp.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
        detailApp.launch()

        let skipByID = detailApp.descendants(matching: .any)["auth-skip"]
        if skipByID.waitForExistence(timeout: 6) {
            skipByID.tap()
        } else {
            let skipByLabel = detailApp.buttons["暂不登录，继续使用"]
            if skipByLabel.waitForExistence(timeout: 2) { skipByLabel.tap() }
        }

        let moviePoster = detailApp.buttons["poster-bgm-220631"]
        let firstSeasonPoster = detailApp.buttons["poster-bgm-135275"]
        revealByScrolling(moviePoster, in: detailApp)
        if moviePoster.waitForExistence(timeout: 12) {
            moviePoster.tap()
        } else {
            revealByScrolling(firstSeasonPoster, in: detailApp)
            XCTAssertTrue(firstSeasonPoster.waitForExistence(timeout: 20), "real KonoSuba search result")
            firstSeasonPoster.tap()
        }
        XCTAssertTrue(detailApp.descendants(matching: .any)["detail-root"].firstMatch.waitForExistence(timeout: 30),
                      "real KonoSuba detail")

        let seriesHeading = detailApp.staticTexts["系列关联"].firstMatch
        revealByScrolling(seriesHeading, in: detailApp)
        XCTAssertTrue(seriesHeading.waitForExistence(timeout: 25), "series rail heading")
        let seriesShelf = detailApp.descendants(matching: .any)["detail-series-shelf"].firstMatch
        XCTAssertTrue(seriesShelf.waitForExistence(timeout: 15), "series rail viewport")
        // `isHittable` is true for off-screen static text in a long ScrollView;
        // scroll until the shelf itself intersects the viewport before the shot.
        let screenHeight = detailApp.windows.firstMatch.frame.height
        for _ in 0..<12 {
            if seriesShelf.frame.minY > 120, seriesShelf.frame.maxY < screenHeight - 40 { break }
            scrollUpGently(detailApp)
        }
        XCTAssertGreaterThanOrEqual(seriesShelf.frame.height, 220,
                                    "rail must reserve poster + two title lines + year line")
        let movieYear = seriesShelf.staticTexts["2019"].firstMatch
        XCTAssertTrue(movieYear.waitForExistence(timeout: 10), "movie year line in series rail")
        XCTAssertLessThanOrEqual(movieYear.frame.maxY, seriesShelf.frame.maxY + 0.5,
                                 "year line must not be clipped by the rail viewport")
        attachScreenshot(named: "ios-live-related-shelf-years-dark")
        detailApp.terminate()

        // 2. Kyoto Animation has enough genre tags to scroll the chip row.
        let studioApp = XCUIApplication()
        studioApp.launchArguments = [
            "--demo-dark", "--demo-studio", "2481", "--demo-studio-name", "京都动画"
        ]
        studioApp.launchEnvironment["DOKI_UI_TESTING"] = "1"
        studioApp.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
        studioApp.launch()

        let studioSkipByID = studioApp.descendants(matching: .any)["auth-skip"]
        if studioSkipByID.waitForExistence(timeout: 6) {
            studioSkipByID.tap()
        } else {
            let skipByLabel = studioApp.buttons["暂不登录，继续使用"]
            if skipByLabel.waitForExistence(timeout: 2) { skipByLabel.tap() }
        }
        XCTAssertTrue(studioApp.descendants(matching: .any)["discovery-destination-root"].waitForExistence(timeout: 30),
                      "real studio profile page")

        let dnaLabel = studioApp.staticTexts["创作基因"].firstMatch
        revealByScrolling(dnaLabel, in: studioApp)
        XCTAssertTrue(dnaLabel.waitForExistence(timeout: 15), "studio DNA label")
        let tagRow = studioApp.descendants(matching: .any)["studio-dna-tag-row"].firstMatch
        XCTAssertTrue(tagRow.waitForExistence(timeout: 10), "studio DNA tag row")
        tagRow.swipeLeft()
        sleep(1)
        XCTAssertTrue(dnaLabel.exists, "label stays outside the scrolled chip viewport")
        attachScreenshot(named: "ios-live-studio-dna-tags-dark")
        studioApp.terminate()
    }

    private func scrollUpGently(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.76))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.58))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    private func revealByScrolling(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<9 {
            if element.exists && element.isHittable { return }
            scrollUpGently(app)
        }
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func tapMenuLabel(_ app: XCUIApplication, _ label: String, timeout: TimeInterval = 5) {
        let button = app.buttons[label].firstMatch
        if button.waitForExistence(timeout: timeout) {
            button.tap()
            return
        }
        let text = app.staticTexts[label].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: timeout), "Menu item \(label) missing")
        text.tap()
    }
}

extension BrowseSmokeUITests {
    @MainActor
    func testResumeFromHomeAndProfile() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--demo-skip-auth", "--demo-fixtures", "--demo-dark"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        // Shelf logos for non-curated studios (MADHOUSE, ShoPro…) only become
        // TMDB wordmarks when the real relay config is in play; the stubbed
        // in-memory services answer TMDB with an empty payload.
        app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
        app.launch()
        defer { app.terminate() }
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 15))
        for (name, root) in [("首页", "discover-root"), ("我的", "profile-root")] {
            if name == "我的" { tabBar.buttons[name].tap() }
            XCTAssertTrue(app.descendants(matching: .any)[root].waitForExistence(timeout: 8))
            let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "continue-")).firstMatch
            for _ in 0..<4 {
                if card.exists && card.isHittable { break }
                app.coordinate(withNormalizedOffset: .init(dx: 0.52, dy: 0.76))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.52, dy: 0.42)))
            }
            XCTAssertTrue(card.exists && card.isHittable, "\(name) continue card")
            let portraitFrame = app.frame
            let expectedLandscape = CGRect(
                x: 0,
                y: 0,
                width: max(portraitFrame.width, portraitFrame.height),
                height: min(portraitFrame.width, portraitFrame.height)
            )
            let label = card.label
            attachScreenshot(named: "\(root)-resume-before")
            card.tap()
            let playerRoot = app.descendants(matching: .any)["ios-player-root"]
            XCTAssertTrue(playerRoot.waitForExistence(timeout: 15))
            let playPause = app.buttons["ios-player-play-pause"]
            XCTAssertTrue(playPause.waitForExistence(timeout: 15))
            XCTAssertTrue(app.wait(for: \.frame, toEqual: expectedLandscape, timeout: 8))
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            attachScreenshot(named: "\(root)-resume-landscape")
            let close = app.buttons["ios-player-close"]
            XCTAssertTrue(close.waitForExistence(timeout: 6))
            close.tap()
            XCTAssertTrue(app.descendants(matching: .any)[root].waitForExistence(timeout: 8))
            XCTAssertTrue(app.wait(for: \.frame, toEqual: portraitFrame, timeout: 8))
            if name == "首页" { XCTAssertEqual(card.label, label) }
            XCTAssertTrue(card.isHittable)
            attachScreenshot(named: "\(root)-resume-after")
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
    }

    @MainActor
    func testUnfollowedCardContextMenuFollowStatusHasNoDefaultCheckmark() throws {
        XCUIDevice.shared.orientation = .portrait
        for (schemeLabel, extraArgs) in [("light", ["--demo-light"]), ("dark", ["--demo-dark"])] {
            let app = XCUIApplication()
            app.launchArguments = ["--demo-skip-auth", "--demo-fixtures", "--demo-tab", "search"] + extraArgs
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            app.launch()
            defer { app.terminate() }

            XCTAssertTrue(app.descendants(matching: .any)["search-root"].waitForExistence(timeout: 15), "[\(schemeLabel)] search-root")

            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 8), "[\(schemeLabel)] search field")
            field.tap()
            field.typeText("Wheat\n")
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))

            // demo-subject-11 ("机械与麦穗" / "Machines and Wheat") is an uncollected (.planned) fixture subject.
            let targetCard = app.descendants(matching: .any)["poster-demo-subject-11"].firstMatch
            XCTAssertTrue(targetCard.waitForExistence(timeout: 8), "[\(schemeLabel)] unfollowed card poster-demo-subject-11")

            targetCard.press(forDuration: 1.0)
            let followMenu = app.buttons["追番状态"].firstMatch
            XCTAssertTrue(followMenu.waitForExistence(timeout: 5), "[\(schemeLabel)] 追番状态 menu")
            followMenu.tap()

            let plannedButton = app.buttons["想看"].firstMatch
            XCTAssertTrue(plannedButton.waitForExistence(timeout: 5), "[\(schemeLabel)] 想看 option")
            XCTAssertFalse(plannedButton.isSelected, "[\(schemeLabel)] 想看 must not be selected by default")
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            attachScreenshot(named: "ios-context-follow-uncollected-\(schemeLabel)")

            if schemeLabel == "light" {
                let watchingButton = app.buttons["在看"].firstMatch
                XCTAssertTrue(watchingButton.waitForExistence(timeout: 4))
                watchingButton.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))

                targetCard.press(forDuration: 1.0)
                XCTAssertTrue(followMenu.waitForExistence(timeout: 5))
                followMenu.tap()
                XCTAssertTrue(app.buttons["在看"].firstMatch.waitForExistence(timeout: 5))
                RunLoop.current.run(until: Date().addingTimeInterval(0.35))
                attachScreenshot(named: "ios-context-follow-watching-light")
            }
        }
    }

    @MainActor
    func testLiveKonoSubaSeriesIncludesBakuenAndOADInChronologicalOrder() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real Bangumi KonoSuba series test")
        XCUIDevice.shared.orientation = .portrait

        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-dark", "--demo-tab", "search", "--demo-search-query", "为美好的世界献上祝福"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
        app.launch()
        defer { app.terminate() }

        let skipByID = app.descendants(matching: .any)["auth-skip"]
        if skipByID.waitForExistence(timeout: 6) {
            skipByID.tap()
        } else {
            let skipByLabel = app.buttons["暂不登录，继续使用"]
            if skipByLabel.waitForExistence(timeout: 2) { skipByLabel.tap() }
        }

        let s1Poster = app.buttons["poster-bgm-135275"]
        revealByScrolling(s1Poster, in: app)
        XCTAssertTrue(s1Poster.waitForExistence(timeout: 25), "real KonoSuba S1 result")
        s1Poster.tap()

        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].firstMatch.waitForExistence(timeout: 30))

        // Verify season menu groups mainline seasons and spin-offs/OVAs into separate sections.
        let seasonMenu = app.buttons["detail-season-menu"]
        revealByScrolling(seasonMenu, in: app)
        XCTAssertTrue(seasonMenu.waitForExistence(timeout: 15))
        seasonMenu.tap()
        XCTAssertTrue(app.buttons["为美好的世界献上祝福！ 第二季"].firstMatch.waitForExistence(timeout: 8))
        let extraPredicate = NSPredicate(format: "label BEGINSWITH %@", "为美好的世界献上爆焰！")
        let oadPredicate = NSPredicate(format: "label BEGINSWITH %@", "为美好的世界献上祝福！ OAD")
        XCTAssertTrue(app.buttons.matching(extraPredicate).firstMatch.waitForExistence(timeout: 5), "spin-off should appear in extra section")
        XCTAssertTrue(app.buttons.matching(oadPredicate).firstMatch.waitForExistence(timeout: 5), "OAD should appear in extra section")
        attachScreenshot(named: "ios-live-konosuba-season-menu-grouped")
        // Dismiss menu by tapping outside.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()

        // Verify series shelf contains mainline + OAD + Bakuen in chronological order (undated S4 last).
        let seriesHeading = app.staticTexts["系列关联"].firstMatch
        revealByScrolling(seriesHeading, in: app)
        XCTAssertTrue(seriesHeading.waitForExistence(timeout: 25))
        let seriesShelf = app.descendants(matching: .any)["detail-series-shelf"].firstMatch
        XCTAssertTrue(seriesShelf.waitForExistence(timeout: 15))
        let screenHeight = app.windows.firstMatch.frame.height
        for _ in 0..<12 {
            if seriesShelf.frame.minY > 120, seriesShelf.frame.maxY < screenHeight - 40 { break }
            scrollUpGently(app)
        }

        let orderedIDs = [
            "poster-bgm-135275", // 2016 S1
            "poster-bgm-162771", // 2016 OAD
            "poster-bgm-174043", // 2017 S2
            "poster-bgm-220631", // 2019 Movie
            "poster-bgm-385209", // 2023 Bakuen
            "poster-bgm-342667", // 2024 S3
            "poster-bgm-513089", // 2025 Bonus Stage
            "poster-bgm-544024"  // undated S4
        ]
        let s1Card = seriesShelf.descendants(matching: .any)[orderedIDs[0]].firstMatch
        let oadCard = seriesShelf.descendants(matching: .any)[orderedIDs[1]].firstMatch
        let s2Card = seriesShelf.descendants(matching: .any)[orderedIDs[2]].firstMatch
        XCTAssertTrue(s1Card.waitForExistence(timeout: 15), "S1 in series shelf")
        XCTAssertTrue(oadCard.waitForExistence(timeout: 5), "OAD in series shelf")
        XCTAssertTrue(s2Card.waitForExistence(timeout: 5), "S2 in series shelf")
        XCTAssertLessThan(s1Card.frame.minX, oadCard.frame.minX, "2016 S1 before 2016 OAD")
        XCTAssertLessThan(oadCard.frame.minX, s2Card.frame.minX, "2016 OAD before 2017 S2")
        attachScreenshot(named: "ios-live-konosuba-series-start-dark")

        // Swipe left inside the series shelf to reveal Bakuen, S3, BONUS STAGE, and undated S4 at the end.
        for _ in 0..<3 {
            seriesShelf.swipeLeft()
        }
        let bakuenCard = seriesShelf.descendants(matching: .any)["poster-bgm-385209"].firstMatch
        let s3Card = seriesShelf.descendants(matching: .any)["poster-bgm-342667"].firstMatch
        let bonusCard = seriesShelf.descendants(matching: .any)["poster-bgm-513089"].firstMatch
        let s4Card = seriesShelf.descendants(matching: .any)["poster-bgm-544024"].firstMatch
        XCTAssertTrue(bakuenCard.waitForExistence(timeout: 8), "Bakuen in series shelf")
        XCTAssertTrue(s3Card.waitForExistence(timeout: 5), "S3 in series shelf")
        XCTAssertTrue(bonusCard.waitForExistence(timeout: 5), "BONUS STAGE in series shelf")
        XCTAssertTrue(s4Card.waitForExistence(timeout: 5), "undated S4 in series shelf")
        XCTAssertLessThan(bakuenCard.frame.minX, s3Card.frame.minX, "2023 Bakuen before 2024 S3")
        XCTAssertLessThan(s3Card.frame.minX, bonusCard.frame.minX, "2024 S3 before 2025 BONUS STAGE")
        XCTAssertLessThan(bonusCard.frame.minX, s4Card.frame.minX, "2025 BONUS STAGE before undated S4")
        attachScreenshot(named: "ios-live-konosuba-series-end-dark")
    }

    @MainActor
    func testLiveHelloWorldMovieShowsChineseTMDBSynopsisOverJapaneseBangumi() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real Bangumi + TMDB HELLO WORLD synopsis test")
        XCUIDevice.shared.orientation = .portrait

        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-dark", "--demo-tab", "search", "--demo-search-query", "HELLO WORLD"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
        app.launch()
        defer { app.terminate() }

        let skipByID = app.descendants(matching: .any)["auth-skip"]
        if skipByID.waitForExistence(timeout: 6) {
            skipByID.tap()
        } else {
            let skipByLabel = app.buttons["暂不登录，继续使用"]
            if skipByLabel.waitForExistence(timeout: 2) { skipByLabel.tap() }
        }

        let helloWorldPoster = app.buttons["poster-bgm-269090"]
        revealByScrolling(helloWorldPoster, in: app)
        XCTAssertTrue(helloWorldPoster.waitForExistence(timeout: 25), "real HELLO WORLD search result")
        helloWorldPoster.tap()

        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].firstMatch.waitForExistence(timeout: 30))
        let synopsis = app.descendants(matching: .any)["detail-synopsis"].firstMatch
        XCTAssertTrue(synopsis.waitForExistence(timeout: 20))

        // Wait up to 15s for TMDB overview hydration to replace Bangumi's Japanese synopsis.
        let chinesePredicate = NSPredicate(format: "label CONTAINS %@", "京都")
        let expectation = XCTNSPredicateExpectation(predicate: chinesePredicate, object: synopsis)
        let waiterResult = XCTWaiter.wait(for: [expectation], timeout: 15)
        attachScreenshot(named: "ios-live-hello-world-chinese-synopsis-dark")
        XCTAssertEqual(waiterResult, .completed, "HELLO WORLD should show Chinese TMDB overview, got: \(synopsis.label)")
        XCTAssertFalse(synopsis.label.contains("お前は今日から"), "Japanese Bangumi synopsis must be replaced")
    }

    @MainActor
    func testLiveSearchStudioLogosShuffleAndVoiceActor() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real Bangumi + TMDB search studio logos & voice actor test")
        XCUIDevice.shared.orientation = .portrait

        for (modeArg, label) in [("--demo-light", "light"), ("--demo-dark", "dark")] {
            let app = XCUIApplication()
            app.launchArguments = [modeArg, "--demo-skip-auth", "--demo-tab", "search"]
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
            app.launch()
            defer { app.terminate() }

            let skipByID = app.descendants(matching: .any)["auth-skip"]
            if skipByID.waitForExistence(timeout: 3) {
                skipByID.tap()
            }
            XCTAssertTrue(app.descendants(matching: .any)["search-root"].waitForExistence(timeout: 15))
            // Allow real TMDB transparent logos & popular covers to hydrate.
            RunLoop.current.run(until: Date().addingTimeInterval(3.0))
            attachScreenshot(named: "ios-live-search-idle-\(label)")

            let shuffleBtn = app.buttons["search-idle-entities-shuffle"].firstMatch
            XCTAssertTrue(shuffleBtn.waitForExistence(timeout: 6), "Shuffle button should be visible")
            shuffleBtn.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(2.5))
            attachScreenshot(named: "ios-live-search-shuffled-\(label)")

            if label == "light" {
                let searchField = app.searchFields.firstMatch
                XCTAssertTrue(searchField.waitForExistence(timeout: 6))
                searchField.tap()
                searchField.typeText("高桥李依\n")
                let vaCard = app.descendants(matching: .any)["search-entity-person-17491"].firstMatch
                XCTAssertTrue(vaCard.waitForExistence(timeout: 15), "Simplified voice actor query '高桥李依' must resolve live Bangumi person 17491")
                RunLoop.current.run(until: Date().addingTimeInterval(1.5))
                attachScreenshot(named: "ios-live-search-va-takahashi-light")
            }
        }
    }

    @MainActor
    func testLiveDiscoverScheduleAndSearchSpotlight() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real Bangumi + bgmlist schedule & search spotlight visual verification")
        XCUIDevice.shared.orientation = .portrait

        for (modeArg, label) in [("--demo-light", "light"), ("--demo-dark", "dark")] {
            let app = XCUIApplication()
            app.launchArguments = [modeArg, "--demo-skip-auth"]
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
            app.launch()
            defer { app.terminate() }

            let skipByID = app.descendants(matching: .any)["auth-skip"]
            if skipByID.waitForExistence(timeout: 3) {
                skipByID.tap()
            }
            XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 15))
            RunLoop.current.run(until: Date().addingTimeInterval(4.0))

            let scheduleSection = app.descendants(matching: .any)["discover-schedule-section"].firstMatch
            // Gentle half-screen drag puts 今日放送时刻 right in the middle of the viewport.
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
            start.press(forDuration: 0.05, thenDragTo: end)
            RunLoop.current.run(until: Date().addingTimeInterval(1.2))
            XCTAssertTrue(scheduleSection.waitForExistence(timeout: 6))
            attachScreenshot(named: "ios-live-discover-schedule-\(label)")

            if label == "dark" {
                // Swipe horizontally across the schedule rail to inspect evening / post-midnight / untimed cards.
                let railRight = app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.48))
                let railLeft = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.48))
                for _ in 0..<2 {
                    railRight.press(forDuration: 0.05, thenDragTo: railLeft)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                }
                attachScreenshot(named: "ios-live-discover-schedule-tail-dark")
            }

            // Launch Search tab directly to inspect 热门厂牌与影人 and monogram fallback.
            app.terminate()
            let searchApp = XCUIApplication()
            searchApp.launchArguments = [modeArg, "--demo-skip-auth", "--demo-tab", "search"]
            searchApp.launchEnvironment["DOKI_UI_TESTING"] = "1"
            searchApp.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
            searchApp.launch()
            defer { searchApp.terminate() }

            let skipSearch = searchApp.descendants(matching: .any)["auth-skip"]
            if skipSearch.waitForExistence(timeout: 2) {
                skipSearch.tap()
            }
            XCTAssertTrue(searchApp.descendants(matching: .any)["search-root"].waitForExistence(timeout: 12))
            RunLoop.current.run(until: Date().addingTimeInterval(2.5))
            attachScreenshot(named: "ios-live-search-spotlight-\(label)")

            if label == "light" {
                let searchField = searchApp.searchFields.firstMatch
                if searchField.waitForExistence(timeout: 6) {
                    searchField.tap()
                    searchField.typeText("反田誠二\n")
                    RunLoop.current.run(until: Date().addingTimeInterval(4.0))
                    attachScreenshot(named: "ios-live-search-monogram-light")
                }
            }
        }
    }
}
