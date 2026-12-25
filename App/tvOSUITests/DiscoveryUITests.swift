import XCTest

@MainActor
final class DiscoveryUITests: XCTestCase {
    private func launch(_ extra: [String] = [], curated: Bool = true) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-clean-catalog", "--demo-clear-history"]
            + (curated ? ["--demo-discovery"] : [])
            + (extra.contains("--demo-light") ? [] : ["--demo-dark"]) + extra
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 15))
        return app
    }
    private func focus(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let item = app.buttons[id]
        XCTAssertTrue(item.waitForExistence(timeout: 10), file: file, line: line)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: item)], timeout: 6), .completed, id, file: file, line: line)
        XCTAssertGreaterThanOrEqual(item.frame.minY, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(item.frame.maxY, app.frame.maxY + 1, file: file, line: line)
    }
    private func focusFirstCuratedPoster(_ app: XCUIApplication) -> String {
        for _ in 0..<8 {
            XCUIRemote.shared.press(.down)
            let top10 = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-top10-' AND hasFocus == true")).firstMatch
            if top10.exists { return top10.identifier }
        }
        XCTFail("Expected to reach discovery-top10 row")
        return ""
    }

    private func focusFirstPersonalRow(_ app: XCUIApplication) -> String {
        for _ in 0..<12 {
            XCUIRemote.shared.press(.down)
            let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-seedForYou-' AND hasFocus == true")).firstMatch
            if item.exists { return item.identifier }
        }
        XCTFail("Expected to reach discovery-seedForYou row")
        return ""
    }

    private func capture(_ name: String) {
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); item.name = name; item.lifetime = .keepAlways; add(item)
    }

    /// Presses right and returns the newly focused collection. The identifier
    /// is copied immediately; an `XCUIElement` query would otherwise resolve
    /// again after the next remote press.
    private func focusedCollectionID(_ app: XCUIApplication, otherThan previous: String) -> String {
        XCUIRemote.shared.press(.right)
        let hit = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'discovery-collection-' AND identifier != %@ AND hasFocus == true",
            previous
        )).firstMatch
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: hit)], timeout: 4),
            .completed,
            "Focus should leave \(previous)"
        )
        return hit.identifier
    }

    func testFeaturedCollectionsLeadWithContextAndCapsule() {
        let app = launch()
        defer { app.terminate() }
        focus(app, "hero-primary")

        var first = ""
        for _ in 0..<30 {
            XCUIRemote.shared.press(.down)
            let hit = app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH 'discovery-collection-' AND hasFocus == true"
            )).firstMatch
            if hit.exists { first = hit.identifier; break }
        }
        XCTAssertFalse(first.isEmpty, "Editorial collections rail should be focusable")
        capture("tv-featured-collections-first")

        // Read the identifier before the next press. The query is live, so
        // resolving it after another right reports the card that is focused then.
        let second = focusedCollectionID(app, otherThan: first)
        capture("tv-featured-collections-second")
        let third = focusedCollectionID(app, otherThan: second)
        capture("tv-featured-collections-third")

        let ids = [first, second, third]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let weekday = calendar.component(.weekday, from: Date())
        if [1, 6, 7].contains(weekday) {
            XCTAssertEqual(ids[0], "discovery-collection-weekend-binge-12", "Friday–Sunday lead, saw \(ids)")
        } else {
            XCTAssertNotEqual(ids[0], "discovery-collection-weekend-binge-12", "Weekday lead, saw \(ids)")
        }
        XCTAssertTrue(ids[2].hasPrefix("discovery-collection-capsule-"), "Third card should be a decade capsule, saw \(ids)")
        XCTAssertEqual(Set(ids).count, 3, "Featured cards should be distinct, saw \(ids)")
    }

    func testEightShelvesScopedBrowseAndReturn() {
        checkCuratedDiscovery([])
    }

    func testLightReducedEffectsEightShelves() {
        checkCuratedDiscovery(["--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"])
    }

    func testDarkHorseLandscapeAndPreview() {
        let app = launch(["--demo-light", "--demo-dark-horse-artwork", "--demo-failed-detail-artwork"])
        defer { app.terminate() }
        _ = focusFirstCuratedPoster(app)
        XCUIRemote.shared.press(.down)
        let horse = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'discovery-darkhorse-' AND hasFocus == true"
        )).firstMatch
        XCTAssertTrue(horse.waitForExistence(timeout: 8))
        capture("dark-horses-landscape")

        let missingID = "discovery-darkhorse-demo-subject-07"
        let focusedMissing = app.buttons.matching(NSPredicate(format: "identifier == %@ AND hasFocus == true", missingID))
        for _ in 0..<8 {
            if focusedMissing.firstMatch.exists { break }
            XCUIRemote.shared.press(.right)
        }
        focus(app, missingID)
        capture("dark-horses-failed-artwork")

        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.waitForExistence(timeout: 8))
        capture("dark-horses-preview")
        XCUIRemote.shared.press(.menu)
        focus(app, missingID)
    }

    /// Opt-in live-data check for the shared discovery/detail wide artwork.
    /// The host tests assert that both surfaces resolve the same URL; this
    /// case captures the real card and detail for visual review.
    func testLiveDarkHorseWideArtwork() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1",
            "Opt-in live dark-horse artwork"
        )
        continueAfterFailure = false
        let app = XCUIApplication()
        // Live mode needs the normal services (built-in TMDB relay) rather than
        // the UI-test credential suppression.
        app.launchEnvironment.removeValue(forKey: "DOKI_UI_TESTING")
        app.launchArguments = [
            "--demo-skip-auth", "--demo-tab", "discover", "--demo-hub-url", "", "--demo-dark"
        ]
        app.launch()
        app.activate()
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 45), "live discovery hero")
        // The public catalog can paint the hero before the curated discovery
        // (dark-horse) rows finish loading.
        Thread.sleep(forTimeInterval: 15)

        var horseID: String?
        for _ in 0..<30 {
            XCUIRemote.shared.press(.down)
            let focused = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if focused.exists, focused.identifier.hasPrefix("discovery-darkhorse-") {
                horseID = focused.identifier
                break
            }
        }
        guard let focusedHorseID = horseID else {
            capture("tv-live-dark-horse-missing")
            throw XCTSkip("Live discovery did not expose a dark-horse shelf within 30 focus moves")
        }

        // Prefer the originally reported work when it is on today's shelf.
        let reported = app.buttons["discovery-darkhorse-bgm-552533"]
        if reported.exists {
            for _ in 0..<12 {
                let focused = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
                if focused.exists, focused.identifier == reported.identifier {
                    horseID = focused.identifier
                    break
                }
                XCUIRemote.shared.press(.right)
            }
        }
        Thread.sleep(forTimeInterval: 10)
        capture("tv-live-dark-horse-card-\(horseID ?? focusedHorseID)")

        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.select)
        // Catch the 0.42s cover handoff before the detail settles: the
        // transition must carry the same canonical wide artwork as the card.
        for index in 0..<3 {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "tv-live-dark-horse-handoff-\(index)"
            shot.lifetime = .keepAlways
            add(shot)
            Thread.sleep(forTimeInterval: 0.08)
        }
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 12)
        capture("tv-live-dark-horse-detail-\(horseID ?? focusedHorseID)")
    }

    func testAllCollectionsPageShowsEveryCollectionCover() {
        checkAllCollectionsPage([], label: "dark")
        checkAllCollectionsPage(["--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"], label: "light")
        // The 2026-11-24 report state: only the featured card is warm.
        checkAllCollectionsPage(["--demo-missing-collection-previews"], label: "fallback")
    }

    private func checkAllCollectionsPage(_ extra: [String], label: String) {
        let app = launch(extra)
        defer { app.terminate() }
        focus(app, "hero-primary")

        var lastCollectionID = ""
        for _ in 0..<30 {
            XCUIRemote.shared.press(.down)
            let hit = app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH 'discovery-collection-' AND hasFocus == true"
            )).firstMatch
            if hit.exists { lastCollectionID = hit.identifier; break }
        }
        XCTAssertFalse(lastCollectionID.isEmpty, "Editorial collections rail should be focusable")
        for _ in 0..<8 { XCUIRemote.shared.press(.right) }
        lastCollectionID = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'discovery-collection-' AND hasFocus == true"
        )).firstMatch.identifier
        XCTAssertFalse(lastCollectionID.isEmpty)
        capture("collections-rail-last-\(label)")

        XCUIRemote.shared.press(.right, forDuration: 1.25)
        XCTAssertTrue(app.buttons["all-col-weekend-binge-12"].waitForExistence(timeout: 12))
        focus(app, "all-col-weekend-binge-12")
        capture("all-collections-first-card-\(label)")

        XCUIRemote.shared.press(.right)
        focus(app, "all-col-original-masterpieces")
        XCUIRemote.shared.press(.right)
        focus(app, "all-col-hidden-gems")
        capture("all-collections-first-row-\(label)")

        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'all-col-' AND hasFocus == true"
        )).firstMatch.waitForExistence(timeout: 6))
        capture("all-collections-second-row-\(label)")

        XCUIRemote.shared.press(.menu)
        focus(app, lastCollectionID)
    }

    /// Opt-in real Bangumi: cards the scheduling refresh never warmed must
    /// paint fetched covers on「全部策展特辑」instead of staying tint blocks.
    func testLiveAllCollectionsFillFetchedCovers() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real collection previews")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment.removeValue(forKey: "DOKI_UI_TESTING")
        app.launchArguments = ["--demo-tab", "discover", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }

        let skipLogin = app.buttons["暂不登录，继续使用"]
        if skipLogin.waitForExistence(timeout: 4) {
            XCUIRemote.shared.press(.select)
            Thread.sleep(forTimeInterval: 1)
        }

        var lastCollectionID = ""
        for _ in 0..<40 {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.12)
            let hit = app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH 'discovery-collection-' AND hasFocus == true"
            )).firstMatch
            if hit.exists { lastCollectionID = hit.identifier; break }
        }
        XCTAssertFalse(lastCollectionID.isEmpty, "Live discover should expose the collections rail")
        for _ in 0..<8 { XCUIRemote.shared.press(.right) }
        XCUIRemote.shared.press(.right, forDuration: 1.25)

        XCTAssertTrue(app.buttons["all-col-weekend-binge-12"].waitForExistence(timeout: 15))
        capture("live-all-collections-initial")
        // Give the lazy preview fill time to paint the first row before capturing.
        Thread.sleep(forTimeInterval: 8)
        capture("live-all-collections-first-row")
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 1)
        capture("live-all-collections-third-card")
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1)
        capture("live-all-collections-second-row")
        XCUIRemote.shared.press(.menu)
    }

    func testRandomBoxActions() {
        checkRandomBoxActions([])
    }

    func testLightReducedEffectsRandomBoxActions() {
        checkRandomBoxActions(["--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"])
    }

    func testEmptyRandomBoxCanRetryAndClose() {
        let app = launch(["--demo-empty-library"], curated: false)
        defer { app.terminate() }
        XCUIRemote.shared.press(.down)
        focus(app, "discover-random")
        XCUIRemote.shared.press(.select)

        let empty = app.staticTexts["暂无可抽取番剧"]
        XCTAssertTrue(empty.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["random-box-open"].exists)
        focus(app, "random-box-reroll")
        XCTAssertEqual(app.buttons["random-box-reroll"].label, "重试")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(empty.exists)
        capture("random-box-empty")
        XCUIRemote.shared.press(.right)
        focus(app, "random-box-close")
        XCUIRemote.shared.press(.select)
        focus(app, "discover-random")
    }

    private func checkRandomBoxActions(_ extra: [String]) {
        let app = launch(extra)
        defer { app.terminate() }
        _ = focusFirstCuratedPoster(app)
        XCUIRemote.shared.press(.down)
        let horse = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'discovery-darkhorse-' AND hasFocus == true"
        )).firstMatch
        XCTAssertTrue(horse.waitForExistence(timeout: 8))
        capture("dark-horses-before-random-box")

        let entry = "discover-random"
        let focusedEntry = app.buttons.matching(NSPredicate(format: "identifier == %@ AND hasFocus == true", entry))
        for _ in 0..<30 {
            if focusedEntry.firstMatch.exists { break }
            XCUIRemote.shared.press(.down)
        }
        focus(app, entry)
        XCTAssertFalse(app.staticTexts["正在精选番剧…"].exists)
        capture("discover-footer-without-loading-placeholder")
        XCUIRemote.shared.press(.select)

        let heading = app.staticTexts["random-box-heading"]
        XCTAssertTrue(heading.waitForExistence(timeout: 8))
        XCTAssertEqual(heading.label, "手气不错 · 随机推荐")
        XCTAssertEqual(app.buttons["random-box-open"].label, "查看详情")
        XCTAssertEqual(app.buttons["random-box-reroll"].label, "换一部")
        XCTAssertEqual(app.buttons["random-box-close"].label, "关闭")
        focus(app, "random-box-open")
        capture("random-box-open")

        XCUIRemote.shared.press(.right)
        focus(app, "random-box-reroll")
        let title = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'random-box-title-'")).firstMatch
        for _ in 0..<2 {
            let previous = title.identifier
            XCUIRemote.shared.press(.select)
            XCTAssertEqual(XCTWaiter.wait(for: [
                XCTNSPredicateExpectation(predicate: NSPredicate(format: "identifier != %@", previous), object: title)
            ], timeout: 6), .completed)
            focus(app, "random-box-reroll")
        }
        capture("random-box-rerolled")

        XCUIRemote.shared.press(.right)
        focus(app, "random-box-close")
        XCUIRemote.shared.press(.select)
        focus(app, entry)

        XCUIRemote.shared.press(.select)
        focus(app, "random-box-open")
        XCUIRemote.shared.press(.menu)
        focus(app, entry)
        XCUIRemote.shared.press(.select)
        focus(app, "random-box-open")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        capture("random-box-detail")
        XCUIRemote.shared.press(.menu)
        focus(app, entry)
    }

    private func checkCuratedDiscovery(_ extra: [String]) {
        let app = launch(extra)
        defer { app.terminate() }
        focus(app, "hero-primary")
        capture("tv-discover-hero")

        // Walk down to TOP 10, verify rank 10 alignment & visibility, then preview first poster.
        let top10ID = focusFirstCuratedPoster(app)
        for _ in 0..<9 { XCUIRemote.shared.press(.right) }
        capture("tv-discover-top10-end")
        for _ in 0..<9 { XCUIRemote.shared.press(.left) }
        focus(app, top10ID)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.waitForExistence(timeout: 8))
        capture("tv-discover-top10-preview")
        XCUIRemote.shared.press(.menu)
        focus(app, top10ID)

        XCTAssertFalse(app.buttons["discover-shuffle-button"].exists)

        // Walk to personal row, open preview, verify no trailing peek card, then move to last item.
        let seedID = focusFirstPersonalRow(app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '因为你喜欢《'")).firstMatch.waitForExistence(timeout: 8))
        capture("discovery-foryou-reason")
        XCUIRemote.shared.press(.menu)
        focus(app, seedID)
        for _ in 0..<12 { XCUIRemote.shared.press(.right) }
        XCTAssertFalse(app.buttons["discovery-peek-seedForYou"].exists)
        capture("tv-discover-seed-trailing")
        for _ in 0..<12 {
            if app.buttons[seedID].hasFocus { break }
            XCUIRemote.shared.press(.left)
        }
        focus(app, seedID)

        // Walk down across collections, studios, rankings, genres, creators.
        var sawCollections = false
        var sawStudios = false
        var sawRankings = false
        var sawGenres = false
        var sawCreators = false

        for _ in 0..<26 {
            XCUIRemote.shared.press(.down)
            if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-collection-' AND hasFocus == true")).firstMatch.exists {
                sawCollections = true
                capture("tv-discover-collections")
            } else if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-studio-' AND hasFocus == true")).firstMatch.exists {
                sawStudios = true
                capture("tv-discover-studios")
            } else if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-ranking-' AND hasFocus == true")).firstMatch.exists {
                sawRankings = true
                capture("tv-discover-rankings")
            } else if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-genre-' AND hasFocus == true")).firstMatch.exists {
                sawGenres = true
            } else if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-creator-' AND hasFocus == true")).firstMatch.exists {
                sawCreators = true
                capture("tv-discover-creators")
            } else if app.buttons.matching(NSPredicate(format: "identifier == 'discover-random' AND hasFocus == true")).firstMatch.exists {
                break
            }
        }

        XCTAssertTrue(sawCollections, "Editorial collections row should be focusable")
        XCTAssertTrue(sawStudios, "Studios row should be focusable")
        XCTAssertTrue(sawRankings, "Rankings row should be focusable")
        XCTAssertTrue(sawGenres, "Genres row should be focusable")
        XCTAssertTrue(sawCreators, "Creators row should be focusable")

        focus(app, "discover-random")
        // Open Edit Layout sheet and close.
        XCUIRemote.shared.press(.right)
        focus(app, "discover-edit-layout")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["layout-toggle-schedule"].waitForExistence(timeout: 8))
        capture("tv-discover-layout-sheet")
        XCUIRemote.shared.press(.menu)
        focus(app, "discover-edit-layout")
    }

    func testPreviewHeaderHiddenBottomShelfAndHoldCancellation() {
        let app = launch()
        defer { app.terminate() }
        let seedID = focusFirstPersonalRow(app)
        XCTAssertTrue(app.staticTexts["discovery-header-seedForYou"].exists)
        XCUIRemote.shared.press(.select)
        focus(app, seedID)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.staticTexts["discovery-header-seedForYou"])], timeout: 5), .completed)
        let focused = app.buttons[seedID]
        XCTAssertGreaterThan(focused.frame.maxY, app.frame.maxY - 75)
        capture("preview-bottom-shelf-without-header")
        XCUIRemote.shared.press(.menu)
        focus(app, seedID)

        // Move right to last poster, confirm no peek card, hold right to trigger trailingAction, then return.
        for _ in 0..<12 { XCUIRemote.shared.press(.right) }
        XCTAssertFalse(app.buttons["discovery-peek-seedForYou"].exists)
        let lastSeedID = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-seedForYou-' AND hasFocus == true")).firstMatch.identifier
        XCTAssertFalse(lastSeedID.isEmpty)
        capture("trailing-poster-before-hold")
        XCUIRemote.shared.press(.right, forDuration: 1.25)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-list-'")).firstMatch.waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        focus(app, lastSeedID)
        capture("hold-complete-return-last-poster")
    }

    func testContinuousCatalogPagingAndFocusReturnsToLaterPage() {
        let app = launch()
        defer { app.terminate() }
        // Reach season shelf ("本季与你合拍") and enter full browse via long-press right.
        var seasonID = ""
        for _ in 0..<14 {
            XCUIRemote.shared.press(.down)
            let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-seasonTaste-' AND hasFocus == true")).firstMatch
            if hit.exists { seasonID = hit.identifier; break }
        }
        XCTAssertFalse(seasonID.isEmpty)
        for _ in 0..<12 { XCUIRemote.shared.press(.right) }
        XCTAssertFalse(app.buttons["discovery-peek-seasonTaste"].exists)
        let lastSeasonID = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-seasonTaste-' AND hasFocus == true")).firstMatch.identifier
        XCTAssertFalse(lastSeasonID.isEmpty)
        XCUIRemote.shared.press(.right, forDuration: 1.25)
        let first = app.buttons["discovery-list-discovery-demo-seasonTaste-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["discover-preview-stage"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        focus(app, "discovery-list-discovery-demo-seasonTaste-0")
        XCUIRemote.shared.press(.menu)
        focus(app, "discovery-list-discovery-demo-seasonTaste-0")
        XCUIRemote.shared.press(.menu)
        focus(app, lastSeasonID)
    }

    func testCuratedStudioAndRankingDestinationNavigation() {
        let app = launch()
        defer { app.terminate() }
        var studioID = ""
        for _ in 0..<20 {
            XCUIRemote.shared.press(.down)
            let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-studio-' AND hasFocus == true")).firstMatch
            if hit.exists { studioID = hit.identifier; break }
        }
        XCTAssertFalse(studioID.isEmpty)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["studio-filter-button"].waitForExistence(timeout: 10))
        capture("tv-discover-studio-destination")
        XCUIRemote.shared.press(.menu)
        focus(app, studioID)
    }

    func testStudioReturnPreservesFocusAndFilters() {
        let app = launch()
        defer { app.terminate() }

        var studioID = ""
        for _ in 0..<24 {
            XCUIRemote.shared.press(.down)
            let hit = app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH 'discovery-studio-' AND hasFocus == true"
            )).firstMatch
            if hit.exists { studioID = hit.identifier; break }
        }
        XCTAssertFalse(studioID.isEmpty, "Should reach a curated studio card on Discover")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["studio-profile-root"].firstMatch.waitForExistence(timeout: 12))
        focus(app, "studio-filter-button")

        // Open native sort & filter sheet, toggle hide-followed, then dismiss back to hero
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["dest-hide-followed"].waitForExistence(timeout: 6), "Filter sheet should expose hide-followed toggle")
        let hideFollowedFocused = app.buttons.matching(NSPredicate(
            format: "identifier == 'dest-hide-followed' AND hasFocus == true"
        )).firstMatch
        for _ in 0..<6 where !hideFollowedFocused.exists {
            XCUIRemote.shared.press(.down)
        }
        for _ in 0..<6 where !hideFollowedFocused.exists {
            XCUIRemote.shared.press(.right)
        }
        if hideFollowedFocused.exists {
            XCUIRemote.shared.press(.select)
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["studio-filter-button"].waitForExistence(timeout: 6))

        var itemID = ""
        for _ in 0..<14 {
            XCUIRemote.shared.press(.down)
            let hit = app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH 'studio-item-' AND hasFocus == true"
            )).firstMatch
            if hit.exists { itemID = hit.identifier; break }
        }
        XCTAssertFalse(itemID.isEmpty, "Should focus a work card in the studio grid")
        capture("tv-studio-before-push")

        XCUIRemote.shared.press(.select)
        XCTAssertTrue(
            app.descendants(matching: .any)["discover-preview-title"].firstMatch.waitForExistence(timeout: 8),
            "first select expands poster preview"
        )
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(
            app.buttons["detail-follow"].firstMatch.waitForExistence(timeout: 10),
            "second select enters subject detail"
        )

        XCUIRemote.shared.press(.menu)
        let restored = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasFocus == true"),
            object: app.buttons[itemID]
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [restored], timeout: 8),
            .completed,
            "Studio return should restore focus to the same work card \(itemID)"
        )
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        capture("tv-studio-after-return")
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(
                format: "identifier == %@ AND hasFocus == true", itemID
            )).firstMatch.exists,
            "Focus should stay on the same studio work card"
        )
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(
                format: "identifier == 'studio-filter-button' AND hasFocus == true"
            )).firstMatch.exists,
            "Return must not jump focus back to the top filter control"
        )
    }

    func testStudioTimelineHidesSortControlsAndRestoresOnPosterWall() {
        let app = launch()
        defer { app.terminate() }

        var studioID = ""
        for _ in 0..<24 {
            XCUIRemote.shared.press(.down)
            let hit = app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH 'discovery-studio-' AND hasFocus == true"
            )).firstMatch
            if hit.exists { studioID = hit.identifier; break }
        }
        XCTAssertFalse(studioID.isEmpty, "Should reach a curated studio card on Discover")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["studio-filter-button"].waitForExistence(timeout: 12))
        focus(app, "studio-filter-button")

        // Switch to timeline via the hero pill and verify the pill title updates.
        XCUIRemote.shared.press(.right)
        focus(app, "studio-view-timeline")
        XCUIRemote.shared.press(.select)
        let timelinePill = app.buttons["studio-view-timeline"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS '返回海报墙'"),
            object: timelinePill
        )], timeout: 5), .completed, "Timeline pill should switch to return-to-poster-wall")
        capture("tv-studio-timeline-mode")

        // Timeline filter sheet must hide sort choices and explain the fixed order.
        XCUIRemote.shared.press(.left)
        focus(app, "studio-filter-button")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["dest-hide-followed"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["studio-sort-score"].exists, "Timeline must not expose score sort")
        XCTAssertFalse(app.buttons["studio-sort-heat"].exists, "Timeline must not expose heat sort")
        XCTAssertFalse(app.buttons["studio-sort-latest"].exists, "Timeline must not expose latest sort")
        let timelineNote = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'studio-timeline-order-note' OR label CONTAINS '按年份倒序'"
        )).firstMatch
        XCTAssertTrue(timelineNote.waitForExistence(timeout: 4), "Timeline sheet should show fixed order note")
        capture("tv-studio-timeline-filter-sheet")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["dest-hide-followed"].waitForNonExistence(timeout: 6))

        // Return to poster wall; sort buttons come back in the filter sheet.
        let focusedTimeline = app.buttons.matching(NSPredicate(
            format: "identifier == 'studio-view-timeline' AND hasFocus == true"
        )).firstMatch
        for _ in 0..<4 where !focusedTimeline.exists {
            XCUIRemote.shared.press(.right)
        }
        focus(app, "studio-view-timeline")
        XCUIRemote.shared.press(.select)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS '编年史'"),
            object: app.buttons["studio-view-timeline"]
        )], timeout: 5), .completed, "Pill should return to timeline entry")
        XCUIRemote.shared.press(.left)
        focus(app, "studio-filter-button")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["studio-sort-score"].waitForExistence(timeout: 6), "Poster wall sheet should restore sort choices")
        XCTAssertTrue(app.buttons["studio-sort-heat"].exists)
        XCTAssertTrue(app.buttons["studio-sort-latest"].exists)
        XCTAssertFalse(timelineNote.exists, "Poster wall sheet must not show timeline order note")
        capture("tv-studio-poster-filter-sheet")
        XCUIRemote.shared.press(.menu)
    }

    func testDefaultBackdropAndEightPopularEntries() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertEqual(app.descendants(matching: .any)["hero-page"].firstMatch.value as? String, "第 1 部，共 6 部")
        _ = focusFirstCuratedPoster(app)
        capture("default-frosted-background")
    }

    func testPreviewBackgroundTransitionsWithLocalArtwork() {
        let app = launch(["--demo-light"])
        defer { app.terminate() }
        let id = focusFirstCuratedPoster(app)
        capture("local-default-background")
        for _ in 0..<3 {
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.waitForExistence(timeout: 8))
            capture("local-cover-background")
            XCUIRemote.shared.press(.menu)
            focus(app, id)
        }
        capture("local-default-restored")
    }

    func testCoverToCoverTransitionsAndDefaultReturn() {
        checkCoverToCoverTransitions([])
    }

    func testReducedCoverToCoverTransitionsAndDefaultReturn() {
        checkCoverToCoverTransitions(["--demo-reduce-motion", "--demo-reduce-transparency"])
    }

    private func checkCoverToCoverTransitions(_ extra: [String]) {
        let app = launch(["--demo-light"] + extra)
        defer { app.terminate() }
        let firstID = focusFirstCuratedPoster(app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.waitForExistence(timeout: 8))
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.left)
        focus(app, firstID)
        XCUIRemote.shared.press(.menu)
        focus(app, firstID)
        for _ in 0..<8 {
            XCUIRemote.shared.press(.up)
            if app.buttons["hero-primary"].hasFocus { break }
        }
        focus(app, "hero-primary")
        if app.buttons["hero-detail"].exists {
            XCUIRemote.shared.press(.right); focus(app, "hero-detail")
            XCUIRemote.shared.press(.right)
            XCTAssertTrue(app.buttons["hero-detail"].exists || app.buttons["hero-primary"].exists)
            XCUIRemote.shared.press(.left)
            if app.buttons["hero-primary"].hasFocus {
                XCUIRemote.shared.press(.left)
            }
            focus(app, "hero-primary")
        } else {
            XCUIRemote.shared.press(.right); focus(app, "hero-primary")
            XCUIRemote.shared.press(.left); focus(app, "hero-primary")
        }
        capture("cover-to-cover-return-default")
    }

    func testLiveBangumiCatalogPagesAndReturn() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real directory paging")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-dark", "--demo-hub-url", ""]
        app.launch(); app.activate()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'season-bgm-'" )).firstMatch.waitForExistence(timeout: 120))
        XCTAssertTrue(app.descendants(matching: .any)["hero-watching"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue((app.descendants(matching: .any)["hero-page"].firstMatch.value as? String)?.hasSuffix("共 8 部") == true)
        capture("live-eight-pink-hero")
        XCUIRemote.shared.press(.down)
        for _ in 0..<32 { XCUIRemote.shared.press(.right) }
        let source = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'season-bgm-' AND hasFocus == true")).firstMatch.identifier
        XCUIRemote.shared.press(.right, forDuration: 1.25)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-list-bgm-'" )).firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["全部动画"].exists)
        XCTAssertFalse(app.buttons["discovery-filter"].exists)
        capture("live-season-scoped-default-background")
        for _ in 0..<6 { XCUIRemote.shared.press(.down) }
        let current = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-list-bgm-' AND hasFocus == true")).firstMatch.identifier
        XCTAssertFalse(current.isEmpty)
        capture("bangumi-live-third-page")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["discover-preview-stage"].waitForExistence(timeout: 8))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.menu)
        focus(app, current)
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.menu)
        focus(app, source)
    }

    func testLiveDailyArtworkAndCompleteList() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real artwork UI")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-dark", "--demo-hub-url", ""]
        app.launch(); app.activate()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-today-bgm-'" )).firstMatch.waitForExistence(timeout: 120))
        for _ in 0..<4 {
            XCUIRemote.shared.press(.down)
            if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-today-bgm-' AND hasFocus == true")).firstMatch.exists { break }
        }
        let focused = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-today-bgm-' AND hasFocus == true")).firstMatch
        XCTAssertTrue(focused.exists)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.waitForExistence(timeout: 10))
        capture("daily-real-poster-and-backdrop")
        for _ in 0..<32 { XCUIRemote.shared.press(.right) }
        let last = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-today-bgm-' AND hasFocus == true")).firstMatch
        let lastID = last.identifier
        XCUIRemote.shared.press(.right, forDuration: 1.25)
        focus(app, lastID)
        XCTAssertFalse(app.buttons["discovery-filter"].exists)
        capture("daily-real-complete-homepage")
    }

    func testLivePreviewFactsAndBackgroundTransitions() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real metadata and background transitions")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-light", "--demo-hub-url", ""]
        app.launch(); app.activate()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'season-bgm-'" )).firstMatch.waitForExistence(timeout: 120))
        XCUIRemote.shared.press(.down)
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'season-bgm-' AND hasFocus == true")).firstMatch
        XCTAssertTrue(card.exists)
        let id = card.identifier
        capture("live-default-before-preview")
        XCUIRemote.shared.press(.select)
        let facts = app.staticTexts["shelf-facts"]
        XCTAssertTrue(facts.waitForExistence(timeout: 15))
        XCTAssertTrue(facts.label.contains("人评分") || facts.label.contains("人在看") || facts.label.contains("Bangumi 第"))
        XCTAssertFalse(facts.label.contains("200～4999"))
        let synopsis = app.staticTexts["shelf-synopsis"]
        XCTAssertTrue(synopsis.exists)
        XCTAssertLessThan(synopsis.frame.maxX, app.frame.width * 0.42)
        XCTAssertGreaterThan(synopsis.frame.height, 110)
        capture("live-preview-reported-facts")
        for _ in 0..<3 {
            XCUIRemote.shared.press(.menu)
            focus(app, id)
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(facts.waitForExistence(timeout: 8))
        }
        XCUIRemote.shared.press(.menu)
        focus(app, id)
        capture("live-default-after-preview")
    }

    func testLiveOverlookedUsesSpecificSubjectFacts() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real overlooked shelf facts")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-light", "--demo-hub-url", ""]
        app.launch(); app.activate()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'season-bgm-'" )).firstMatch.waitForExistence(timeout: 120))
        for _ in 0..<6 { XCUIRemote.shared.press(.down) }
        let source = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-overlooked-' AND hasFocus == true")).firstMatch
        XCTAssertTrue(source.exists)
        let id = source.identifier
        XCUIRemote.shared.press(.select)
        let facts = app.staticTexts["shelf-facts"]
        XCTAssertTrue(facts.waitForExistence(timeout: 15))
        XCTAssertTrue(facts.label.contains("人评分"))
        XCTAssertFalse(facts.label.contains("200～4999"))
        print("LIVE_OVERLOOKED_FACTS card=\(id) text=\(facts.label)")
        capture("live-overlooked-subject-facts")
        XCUIRemote.shared.press(.menu)
        focus(app, id)
    }

    func testLiveDiscoveryHasIndependentShelves() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live metadata")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-dark", "--demo-hub-url", ""]
        app.launch(); app.activate()
        defer { app.terminate() }
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'season-bgm-'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 180))
        for _ in 0..<4 {
            XCUIRemote.shared.press(.down)
            if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'season-bgm-' AND hasFocus == true")).firstMatch.exists { break }
        }
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'season-bgm-' AND hasFocus == true")).firstMatch
        XCTAssertTrue(first.exists)
        let id = first.identifier
        XCUIRemote.shared.press(.select)
        capture("discovery-live-season")
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-today-' AND hasFocus == true")).firstMatch.exists)
        XCUIRemote.shared.press(.up)
        focus(app, id)
    }
}
