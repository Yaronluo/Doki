import XCTest

@MainActor
final class DetailUITests: XCTestCase {
    func testFollowStatesAndFittedPanelsRestoreFocus() {
        let app = launch(["--demo-detail-community"])
        defer { app.terminate() }
        expect(app, "detail-play")
        XCUIRemote.shared.press(.right)
        expect(app, "detail-follow")
        // The play pill must return to the same frosted rest state as its
        // neighbours; only the focused action turns white.
        capture("detail-hero-follow-focused")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["追番状态"].waitForExistence(timeout: 5))
        for title in ["想看", "在看", "已看", "已搁置", "已抛弃"] {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch.exists)
        }
        capture("detail-follow-states")
        XCUIRemote.shared.press(.menu)
        expect(app, "detail-follow")
        XCUIRemote.shared.press(.right)
        expect(app, "detail-more")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["完整简介"].waitForExistence(timeout: 5))
        capture("detail-fitted-more")
        XCUIRemote.shared.press(.menu)
        expect(app, "detail-more")
    }
    func testCreditsHaveVisibleWholeCardFocus() {
        let app = launch(["--demo-detail-shelves", "--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"])
        defer { app.terminate() }
        expect(app, "detail-play")
        for _ in 0..<4 { XCUIRemote.shared.press(.down) }
        let character = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "角色与声优-")).firstMatch
        XCTAssertTrue(character.exists)
        XCTAssertGreaterThan(character.frame.width, 210)
        capture("credit-character-focused-light")
        XCUIRemote.shared.press(.down)
        let staff = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "制作人员-")).firstMatch
        XCTAssertTrue(staff.exists)
        XCTAssertGreaterThan(staff.frame.width, 210)
        capture("credit-staff-focused-light")
        let previousID = staff.identifier
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier != %@ AND identifier BEGINSWITH %@ AND hasFocus == true", previousID, "制作人员-")).firstMatch.waitForExistence(timeout: 5))
        capture("credit-adjacent-focus-light")
    }
    func testShelfCoverHandoffAndReturn() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dense-shelves", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }
        expect(app, "hero-primary")
        // Another test may have seeded a Continue Watching row above Season
        // Picks. Navigate to the intended shelf before moving across it.
        for _ in 0..<5 {
            let season = app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH 'season-' AND hasFocus == true")).firstMatch
            if season.exists { break }
            XCUIRemote.shared.press(.down)
        }
        XCUIRemote.shared.press(.right)
        expect(app, "season-demo-subject-02")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.waitForExistence(timeout: 5))
        capture("handoff-shelf")
        XCUIRemote.shared.press(.select)
        expect(app, "detail-play")
        capture("handoff-detail")
        XCUIRemote.shared.press(.menu)
        expect(app, "season-demo-subject-02")
        capture("handoff-return")
    }
    func testLiveShiroganeCastSeparatesLiveActionActor() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real public character cast")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-skip-auth", "--demo-credit", "66900", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }

        expect(app, "person-summary")
        let furukawa = app.buttons["person-actor-12483"]
        XCTAssertTrue(furukawa.waitForExistence(timeout: 40), app.debugDescription)
        XCTAssertTrue(app.buttons["person-actor-10869"].exists)
        XCTAssertFalse(app.buttons["person-actor-34187"].exists, "live-action actor must not be listed as 声优")
        XCTAssertTrue(furukawa.label.contains("本角色 动画 7 部 · 游戏 2 部"), furukawa.label)

        XCUIRemote.shared.press(.down)
        XCTAssertTrue(furukawa.hasFocus)
        capture("live-shirogane-voice-actor-focus")
        XCUIRemote.shared.press(.right)
        let taichi = app.buttons["person-actor-10869"]
        XCTAssertTrue(taichi.waitForExistence(timeout: 5))
        XCTAssertTrue(taichi.hasFocus)
        capture("live-shirogane-second-actor-focus")
    }

    func testLiveCharacterActorAndWorksNavigation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real public profile")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-tab", "search", "--demo-search-query", "轻音少女", "--demo-hub-url", "", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-bgm-")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 40))
        for _ in 0..<6 where !result.hasFocus { XCUIRemote.shared.press(.down) }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.otherElements["search-preview-stage"].waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.select)
        expect(app, "detail-follow")
        for _ in 0..<6 {
            let credit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "角色与声优-")).firstMatch
            if credit.exists { break }
            XCUIRemote.shared.press(.down)
        }
        let credit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "角色与声优-")).firstMatch
        XCTAssertTrue(credit.exists)
        let creditID = credit.identifier
        XCUIRemote.shared.press(.select)
        expect(app, "person-summary")
        let actor = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "person-actor-")).firstMatch
        XCTAssertTrue(actor.waitForExistence(timeout: 35))
        XCTAssertEqual(app.buttons["person-summary"].frame.minX, 80, accuracy: 2)
        capture("real-character-profile")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["person-reading-title"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["完成"].exists)
        capture("real-character-reading")
        XCUIRemote.shared.press(.menu)
        expect(app, "person-summary")
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(actor.hasFocus)
        let actorID = actor.identifier
        XCUIRemote.shared.press(.select)
        expect(app, "person-summary")
        let work = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "person-work-")).firstMatch
        XCTAssertTrue(work.waitForExistence(timeout: 35))
        XCTAssertEqual(app.buttons["person-summary"].frame.minX, 80, accuracy: 2)
        capture("real-actor-profile")
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(work.hasFocus)
        XCUIRemote.shared.press(.select)
        expect(app, "detail-follow")
        XCUIRemote.shared.press(.menu)
        expect(app, work.identifier)
        XCUIRemote.shared.press(.menu)
        expect(app, actorID)
        XCUIRemote.shared.press(.menu)
        expect(app, creditID)
    }
    func testSeriesAndCreditsUseTheSameAllItemsGesture() {
        let app = launch(["--demo-detail-shelves", "--demo-episode-stills", "--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"])
        defer { app.terminate() }
        expect(app, "detail-play")
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.down)
        for prefix in ["detail-series-", "角色与声优-", "制作人员-"] {
            XCUIRemote.shared.press(.down)
            let query = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
            XCTAssertTrue(query.firstMatch.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(query.count, 0)
            XCTAssertLessThanOrEqual(query.count, 12)
            for _ in 0..<12 { XCUIRemote.shared.press(.left) }
            let firstID = query.matching(NSPredicate(format: "hasFocus == true")).firstMatch.identifier
            XCTAssertFalse(firstID.isEmpty)
            for _ in 0..<11 { XCUIRemote.shared.press(.right) }
            let lastID = query.matching(NSPredicate(format: "hasFocus == true")).firstMatch.identifier
            XCTAssertNotEqual(firstID, lastID)
            XCUIRemote.shared.press(.right, forDuration: 1.3)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.descendants(matching: .any)[firstID])], timeout: 5), .completed)
            XCTAssertGreaterThan(query.count, 12)
            capture("detail-all-\(prefix)")
            XCUIRemote.shared.press(.menu)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.descendants(matching: .any)[lastID])], timeout: 5), .completed)
        }
        capture("detail-light-credit-preview")
    }
    func testCompactShelvesHoldRightToAllAndRestoreLastCard() {
        let app = launch(["--demo-detail-shelves", "--demo-episode-stills"])
        defer { app.terminate() }
        expect(app, "detail-play")
        XCUIRemote.shared.press(.down)
        expect(app, "demo-subject-01-ep-01")
        for _ in 0..<12 { XCUIRemote.shared.press(.right) }
        expect(app, "demo-subject-01-ep-13")
        capture("detail-complete-episodes")
        for _ in 0..<12 { XCUIRemote.shared.press(.left) }
        expect(app, "demo-subject-01-ep-01")
        let review = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "detail-comment-")).firstMatch
        for _ in 0..<10 where !review.exists { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(review.exists)
        XCTAssertLessThan(review.frame.height, 245)
        XCTAssertFalse(app.buttons["detail-comment-13"].exists)
        for _ in 0..<12 { XCUIRemote.shared.press(.left) }
        expect(app, "detail-comment-1")
        capture("detail-compact-reviews")
        for _ in 0..<11 { XCUIRemote.shared.press(.right) }
        expect(app, "detail-comment-12")
        capture("detail-hold-hint")
        XCUIRemote.shared.press(.right, forDuration: 1.3)
        expect(app, "detail-comment-1")
        XCTAssertTrue(app.buttons["detail-comment-13"].exists)
        capture("detail-all-reviews-grid")
        XCUIRemote.shared.press(.menu)
        expect(app, "detail-comment-12")
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "detail-recommendations-")).firstMatch.exists)
        capture("detail-recommendations")
        XCTAssertFalse(app.buttons["更多吐槽"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "全部 ")).firstMatch.exists)
    }
    func testLiveDetailUsesRealMetadataAndSourceSelection() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in public Bangumi network")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-tab", "search", "--demo-search-query", "轻音少女", "--demo-hub-url", "", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-bgm-")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 40))
        for _ in 0..<6 where !result.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(result.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.otherElements["search-preview-stage"].waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.select)
        expect(app, "detail-follow")
        let episode = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "bgm-ep-")).firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 30))
        // Wait for the optional independent logo/backdrop download, not for focus.
        Thread.sleep(forTimeInterval: 8)
        XCTAssertTrue(app.descendants(matching: .any)["detail-rating-distribution"].firstMatch.waitForExistence(timeout: 5))
        capture("detail-real-bangumi-no-configured-stills")
        XCTAssertTrue(app.buttons["detail-play"].exists)
        XCUIRemote.shared.press(.down)
        let focused = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "bgm-ep-")).firstMatch
        XCTAssertTrue(focused.exists)
        let id = focused.identifier
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["选择播放源"].waitForExistence(timeout: 5))
        capture("detail-real-source-selection")
        XCTAssertFalse(app.buttons["好"].exists)
        XCUIRemote.shared.press(.menu)
        expect(app, id)
        for _ in 0..<10 {
            if app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "detail-comment-")).firstMatch.exists { break }
            XCUIRemote.shared.press(.down)
        }
        let review = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "detail-comment-")).firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 12), "Real public short reviews must load, independently of artwork credentials")
        let reviewID = review.identifier
        capture("detail-real-bangumi-comments")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["comment-reading-title"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["完成"].exists)
        capture("detail-real-comment-reading")
        XCUIRemote.shared.press(.menu)
        expect(app, reviewID)
    }
    func testLiveSeriesRecommendationsAndCompleteCreditImages() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in public Bangumi network")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-tab", "search", "--demo-search-query", "轻音少女", "--demo-hub-url", "", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-bgm-")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 40))
        for _ in 0..<6 where !result.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(result.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.otherElements["search-preview-stage"].waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.select)
        expect(app, "detail-follow")
        let series = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "detail-series-")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 45))
        // Far-offscreen native cells are deliberately not resident yet.
        XCTAssertTrue(app.staticTexts["更多推荐"].waitForExistence(timeout: 45))
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "detail-series-")).firstMatch.exists)
        capture("detail-real-series")
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 5)
        capture("detail-real-complete-characters")
        XCUIRemote.shared.press(.down)
        capture("detail-real-staff")
        XCUIRemote.shared.press(.down)
        capture("detail-real-compact-reviews")
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "detail-recommendations-")).firstMatch.exists)
        capture("detail-real-recommendations")
    }
    func testLightBackdropRapidReversalsAndPeople() {
        let app = launch(["--demo-light", "--demo-detail-shelves"])
        defer { app.terminate() }
        expect(app, "detail-play")
        capture("backdrop-light-cover")
        for _ in 0..<5 { XCUIRemote.shared.press(.down); XCUIRemote.shared.press(.up) }
        expect(app, "detail-play")
        for _ in 0..<4 { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "角色与声优-")).firstMatch.exists)
        capture("backdrop-light-characters")
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "制作人员-")).firstMatch.exists)
        capture("backdrop-light-staff")
        for _ in 0..<5 { XCUIRemote.shared.press(.up) }
        expect(app, "detail-play")
    }
    func testDarkReducedMotionKeepsSameImageBackground() {
        let app = launch(["--demo-reduce-motion"])
        defer { app.terminate() }
        expect(app, "detail-play")
        XCUIRemote.shared.press(.down)
        expect(app, "demo-subject-01-ep-01")
        capture("backdrop-dark-reduced-motion-content")
        XCUIRemote.shared.press(.up)
        expect(app, "detail-play")
        capture("backdrop-dark-reduced-motion-cover")
    }
    func testFailedCoverStillNavigatesAndReturns() {
        let app = launch(["--demo-subject", "demo-subject-07", "--demo-failed-detail-artwork"])
        defer { app.terminate() }
        expect(app, "detail-play")
        capture("backdrop-failed-cover")
        for _ in 0..<3 { XCUIRemote.shared.press(.down); XCUIRemote.shared.press(.up) }
        expect(app, "detail-play")
        XCUIRemote.shared.press(.down)
        expect(app, "demo-subject-07-ep-01")
        capture("backdrop-failed-cover-episodes")
        XCUIRemote.shared.press(.up)
        expect(app, "detail-play")
    }
    func testStillsShelfViewerAndViewAllGrid() {
        let app = launch(["--demo-detail-shelves", "--demo-detail-stills", "--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"])
        defer { app.terminate() }
        expect(app, "detail-play")
        XCUIRemote.shared.press(.down) // episodes
        XCUIRemote.shared.press(.down) // tags
        XCUIRemote.shared.press(.down) // show-level stills
        let still = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "detail-still-")).firstMatch
        XCTAssertTrue(still.waitForExistence(timeout: 8))
        XCTAssertTrue(still.hasFocus)
        capture("detail-stills-light")

        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["detail-stills-viewer"].waitForExistence(timeout: 5))
        let position = app.staticTexts["detail-stills-position"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        XCTAssertEqual(position.label, "1 / 8")
        XCUIRemote.shared.press(.right)
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "2 / 8"), object: position)],
                timeout: 3
            ),
            .completed
        )
        capture("detail-stills-viewer-light")
        XCUIRemote.shared.press(.menu)
        expect(app, still.identifier)

        for _ in 0..<12 { XCUIRemote.shared.press(.right) }
        XCUIRemote.shared.press(.right, forDuration: 1.3)
        XCTAssertFalse(app.buttons["detail-play"].waitForExistence(timeout: 3))
        let gridStill = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "detail-still-")).firstMatch
        XCTAssertTrue(gridStill.waitForExistence(timeout: 8))
        capture("detail-stills-grid-light")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["detail-stills-viewer"].waitForExistence(timeout: 5))
        capture("detail-stills-viewer-grid-light")
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.menu)
    }

    func testStillsShelfAndViewerDark() {
        let app = launch(["--demo-detail-shelves", "--demo-detail-stills", "--demo-dark", "--demo-reduce-motion", "--demo-reduce-transparency"])
        defer { app.terminate() }
        expect(app, "detail-play")
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.down)
        let still = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "detail-still-")).firstMatch
        XCTAssertTrue(still.waitForExistence(timeout: 8))
        XCTAssertTrue(still.hasFocus)
        capture("detail-stills-dark")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["detail-stills-viewer"].waitForExistence(timeout: 5))
        capture("detail-stills-viewer-dark")
        XCUIRemote.shared.press(.menu)
        expect(app, still.identifier)
    }

    func testLiveSubjectStillsGallery() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in public Bangumi/TMDB network")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment.removeValue(forKey: "DOKI_UI_TESTING")
        app.launchArguments = ["--demo-skip-auth", "--demo-tab", "search", "--demo-search-query", "轻音少女", "--demo-hub-url", "", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-bgm-")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 40))
        for _ in 0..<6 where !result.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(result.hasFocus)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.otherElements["search-preview-stage"].waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 30))

        let stillsSection = app.otherElements["subject-stills"]
        XCTAssertTrue(stillsSection.waitForExistence(timeout: 30), "Real TMDB show-level backdrops must create a stills section")
        let still = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "detail-still-")).firstMatch
        for _ in 0..<6 where !still.exists { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(still.waitForExistence(timeout: 15), "Stills cells must appear when the row enters the viewport")
        for _ in 0..<4 where !still.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(still.hasFocus)
        capture("detail-live-stills")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["detail-stills-viewer"].waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 2.5)
        capture("detail-live-stills-viewer")
        XCUIRemote.shared.press(.menu)
    }

    func testLiveDetailHeroWideSeasons() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real per-season hero artwork")
        continueAfterFailure = false
        let cases: [(query: String, id: String, scheme: String, reduced: Bool, shot: String)] = [
            ("相反的你和我", "bgm-525565", "dark", false, "detail-live-hero-polar-s1-dark"),
            ("相反的你和我 第二季", "bgm-638497", "dark", false, "detail-live-hero-polar-s2-dark"),
            ("为美好的世界献上祝福！", "bgm-135275", "dark", false, "detail-live-hero-konosuba-s1-dark"),
            ("为美好的世界献上祝福！ 第二季", "bgm-174043", "dark", false, "detail-live-hero-konosuba-s2-dark"),
            ("为美好的世界献上祝福！第三季", "bgm-342667", "dark", false, "detail-live-hero-konosuba-s3-dark"),
            ("相反的你和我", "bgm-525565", "light", false, "detail-live-hero-polar-s1-light"),
            ("相反的你和我", "bgm-525565", "dark", true, "detail-live-hero-polar-s1-reduced")
        ]
        for entry in cases {
            let app = XCUIApplication()
            app.launchEnvironment.removeValue(forKey: "DOKI_UI_TESTING")
            app.launchArguments = [
                "--demo-skip-auth", "--demo-tab", "search",
                "--demo-search-query", entry.query, "--demo-hub-url", "", "--demo-\(entry.scheme)"
            ] + (entry.reduced ? ["--demo-reduce-transparency"] : [])
            app.launch(); app.activate()
            let result = app.buttons["search-\(entry.id)"]
            XCTAssertTrue(result.waitForExistence(timeout: 40), "real search result \(entry.id)")
            for _ in 0..<8 where !result.hasFocus { XCUIRemote.shared.press(.down) }
            XCTAssertTrue(result.hasFocus)
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(app.otherElements["search-preview-stage"].waitForExistence(timeout: 15))
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 30))
            // Let the season portrait and the wide backdrop land.
            Thread.sleep(forTimeInterval: 12)
            capture(entry.shot)
            app.terminate()
        }
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-route", "detail"]
            + (extra.contains("--demo-subject") ? [] : ["--demo-subject", "demo-subject-01"])
            + (extra.contains("--demo-light") ? [] : ["--demo-dark"]) + extra
        app.launch(); app.activate()
        return app
    }
    private func expect(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let item = app.buttons[id]
        XCTAssertTrue(item.waitForExistence(timeout: 12), file: file, line: line)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: item)], timeout: 5), .completed, "Focus: \(id)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(item.frame.minX, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(item.frame.maxX, app.frame.maxX, file: file, line: line)
        XCTAssertGreaterThanOrEqual(item.frame.minY, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(item.frame.maxY, app.frame.maxY, file: file, line: line)
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    func testCoverFirstThenEpisodesAndRapidReversals() {
        let app = launch(["--demo-episode-stills"])
        defer { app.terminate() }
        expect(app, "detail-play")
        for id in ["章节列表", "选择章节", "播放源", "detail-back", "episode-watched"] { XCTAssertFalse(app.buttons[id].exists) }
        // The first screen is entirely the cover. Episodes begin below it.
        let first = app.buttons["demo-subject-01-ep-01"]
        XCTAssertTrue(first.exists)
        XCTAssertGreaterThanOrEqual(first.frame.minY, app.frame.maxY)
        capture("detail-dark-full-cover")
        XCUIRemote.shared.press(.down)
        expect(app, "demo-subject-01-ep-01")
        for index in 1...4 {
            let card = app.buttons[String(format: "demo-subject-01-ep-%02d", index)]
            XCTAssertTrue(card.exists)
            XCTAssertLessThanOrEqual(card.frame.maxX, app.frame.maxX - 64)
            XCTAssertLessThanOrEqual(card.frame.maxY, app.frame.maxY - 30)
        }
        capture("detail-down-reveals-episodes")
        for _ in 0..<7 { XCUIRemote.shared.press(.right) }
        expect(app, "demo-subject-01-ep-08")
        capture("detail-horizontal-edge")
        for _ in 0..<7 { XCUIRemote.shared.press(.left) }
        expect(app, "demo-subject-01-ep-01")
        for _ in 0..<3 { XCUIRemote.shared.press(.up); XCUIRemote.shared.press(.down) }
        expect(app, "demo-subject-01-ep-01")
        capture("detail-episode-focus-clearance")
        XCUIRemote.shared.press(.up)
        expect(app, "detail-play")
        XCTAssertGreaterThanOrEqual(first.frame.minY, app.frame.maxY)
        capture("detail-up-restores-full-cover")
    }
    func testEpisodeReadingAndMoreRestoreExactFocus() {
        let app = launch(["--demo-episode-stills"])
        defer { app.terminate() }
        expect(app, "detail-play")
        XCUIRemote.shared.press(.down); XCUIRemote.shared.press(.right)
        expect(app, "demo-subject-01-ep-02")
        XCUIRemote.shared.press(.select, forDuration: 1)
        let details = app.buttons["本集详情"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "第 2 话")).firstMatch.waitForExistence(timeout: 5))
        capture("detail-episode-reading")
        XCUIRemote.shared.press(.menu)
        expect(app, "demo-subject-01-ep-02")
        XCUIRemote.shared.press(.up)
        XCUIRemote.shared.press(.right); XCUIRemote.shared.press(.right)
        expect(app, "detail-more")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["完整简介"].firstMatch.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["detail-reading-title"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["完成"].exists)
        XCUIRemote.shared.press(.menu)
        expect(app, "detail-more")
    }
    func testLightReducedEffectsAndMissingImagesKeepGeometry() {
        let app = launch(["--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"])
        defer { app.terminate() }
        expect(app, "detail-play")
        capture("detail-light-reduced-missing-images")
        XCUIRemote.shared.press(.down)
        expect(app, "demo-subject-01-ep-01")
        for _ in 0..<3 { XCUIRemote.shared.press(.right) }
        expect(app, "demo-subject-01-ep-04")
        let frame = app.buttons["demo-subject-01-ep-04"].frame
        XCUIRemote.shared.press(.select, forDuration: 1)
        XCTAssertTrue(app.buttons["本集详情"].firstMatch.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.menu)
        expect(app, "demo-subject-01-ep-04")
        XCTAssertEqual(frame, app.buttons["demo-subject-01-ep-04"].frame)
        capture("detail-light-reduced-focus")
    }
    func testCommunityReadingRestoresReviewAndCover() {
        let app = launch(["--demo-detail-community", "--demo-episode-stills"])
        defer { app.terminate() }
        expect(app, "detail-play")
        XCUIRemote.shared.press(.down)
        expect(app, "demo-subject-01-ep-01")
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.down)
        expect(app, "detail-comment-1")
        XCUIRemote.shared.press(.right)
        expect(app, "detail-comment-2")
        capture("detail-community-fixture-row")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["演示观众 2 · 自造"].waitForExistence(timeout: 5))
        capture("detail-community-fixture-reading")
        XCUIRemote.shared.press(.menu)
        expect(app, "detail-comment-2")
        XCUIRemote.shared.press(.up)
        XCUIRemote.shared.press(.up)
        expect(app, "demo-subject-01-ep-01")
        XCUIRemote.shared.press(.up)
        expect(app, "detail-play")
    }

    private func sheetRowFocused(_ app: XCUIApplication, _ id: String) -> Bool {
        let button = app.buttons[id]
        if button.exists && button.hasFocus { return true }
        let cell = app.cells.containing(.button, identifier: id).firstMatch
        return cell.exists && cell.hasFocus
    }

    private func focusSheetRow(_ app: XCUIApplication, _ id: String, maxMoves: Int = 14) {
        _ = app.buttons[id].waitForExistence(timeout: 2)
        if sheetRowFocused(app, id) { return }
        for _ in 0..<maxMoves {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.15)
            if sheetRowFocused(app, id) { return }
        }
        for _ in 0..<maxMoves {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.15)
            if sheetRowFocused(app, id) { return }
        }
        XCTAssertTrue(app.buttons[id].exists, "\(id) missing from sheet")
        XCTFail("\(id) must be focusable in sheet")
    }

    func testCollectionEditorPersonalRatingOpensNativeListAndTogglesPrivate() {
        let app = launch(["--demo-detail-community"])
        defer { app.terminate() }
        expect(app, "detail-play")
        XCUIRemote.shared.press(.right)
        expect(app, "detail-follow")
        XCUIRemote.shared.press(.right)
        expect(app, "detail-more")
        XCUIRemote.shared.press(.select)
        let editButton = app.buttons["我的评价"].firstMatch
        XCTAssertTrue(editButton.waitForExistence(timeout: 5))
        for _ in 0..<8 where !editButton.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTAssertTrue(editButton.hasFocus, "我的评价 must be focusable")
        XCUIRemote.shared.press(.select)

        let rateRow = app.buttons["detail-collection-rate"]
        XCTAssertTrue(rateRow.waitForExistence(timeout: 8))
        capture("detail-collection-editor-initial")
        let commentRow = app.buttons["detail-collection-comment"]
        focusSheetRow(app, "detail-collection-comment")
        XCUIRemote.shared.press(.select)
        let textInput = app.textFields["detail-collection-text-input"]
        XCTAssertTrue(textInput.waitForExistence(timeout: 8), "Short review must open the native text input")
        capture("detail-collection-text-input")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(rateRow.waitForExistence(timeout: 8), "Menu must close the input and return to the review form")

        focusSheetRow(app, "detail-collection-rate")
        XCUIRemote.shared.press(.select)

        let zeroRate = app.buttons["detail-collection-rate-0"]
        let nineRate = app.buttons["detail-collection-rate-9"]
        XCTAssertTrue(zeroRate.waitForExistence(timeout: 8), "Personal rating sub-list must render options")
        XCTAssertTrue(nineRate.waitForExistence(timeout: 4))
        capture("detail-collection-rate-list")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(rateRow.waitForExistence(timeout: 8), "Back inside 个人评分 must return to collection editor form")
        focusSheetRow(app, "detail-collection-rate")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(nineRate.waitForExistence(timeout: 8))
        focusSheetRow(app, "detail-collection-rate-9")
        XCUIRemote.shared.press(.select)

        XCTAssertTrue(rateRow.waitForExistence(timeout: 8))
        XCTAssertEqual(rateRow.value as? String, "9 分")

        let privateRow = app.buttons["detail-collection-private"]
        focusSheetRow(app, "detail-collection-private")
        XCTAssertEqual(privateRow.value as? String, "关闭")
        XCUIRemote.shared.press(.select)
        XCTAssertEqual(privateRow.value as? String, "打开")
        capture("detail-collection-editor-updated")

        XCUIRemote.shared.press(.menu)
        expect(app, "detail-more")

        let lightApp = launch(["--demo-detail-community", "--demo-light"])
        defer { lightApp.terminate() }
        expect(lightApp, "detail-play")
        XCUIRemote.shared.press(.right)
        expect(lightApp, "detail-follow")
        XCUIRemote.shared.press(.right)
        expect(lightApp, "detail-more")
        XCUIRemote.shared.press(.select)
        let lightEdit = lightApp.buttons["我的评价"].firstMatch
        XCTAssertTrue(lightEdit.waitForExistence(timeout: 5))
        focusSheetRow(lightApp, "我的评价")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(lightApp.buttons["detail-collection-rate"].waitForExistence(timeout: 8))
        capture("detail-collection-editor-light")
    }
}
