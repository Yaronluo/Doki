import XCTest

final class PlaySmokeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLiveEpisodeHandoffKeepsTheOriginalDetail() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in actual episode playback")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--demo-skip-auth", "--demo-light", "--demo-tab", "search",
                               "--demo-search-query", "学生会也有洞"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "live-watch-handoff"
        app.launchEnvironment["DOKI_ALLOW_BENCHMARK_DNS"] = "1"
        app.launch()
        defer { app.terminate() }

        let result = app.descendants(matching: .any)["poster-bgm-554779"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 35))
        result.tap()
        let detail = app.descendants(matching: .any)["detail-root"]
        XCTAssertTrue(detail.waitForExistence(timeout: 25))
        let rail = app.descendants(matching: .any)["detail-episodes-rail"]
        let allEpisodes = app.buttons["detail-all-episodes-button"]
        for _ in 0..<4 where !allEpisodes.exists || !app.frame.intersects(allEpisodes.frame) {
            app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.35)))
        }
        attachPlayerScreenshot("live-watch-detail")
        XCTAssertTrue(allEpisodes.waitForExistence(timeout: 10))
        allEpisodes.tap()
        XCTAssertTrue(app.buttons["完成"].waitForExistence(timeout: 8))
        let second = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "2. ")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        second.tap()

        let player = app.descendants(matching: .any)["ios-player-root"]
        XCTAssertTrue(player.waitForExistence(timeout: 12))
        let playPause = app.buttons["ios-player-play-pause"]
        XCTAssertTrue(playPause.wait(for: \.label, toEqual: "暂停", timeout: 48))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        attachPlayerScreenshot("live-watch-episode-two")
        let next = app.buttons["ios-player-next-episode"]
        if !next.exists { app.coordinate(withNormalizedOffset: .init(dx: 0.19, dy: 0.45)).tap() }
        XCTAssertTrue(next.waitForExistence(timeout: 7))
        next.tap()

        let third = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "第 3 话")).firstMatch
        XCTAssertTrue(third.waitForExistence(timeout: 45))
        XCTAssertTrue(playPause.wait(for: \.label, toEqual: "暂停", timeout: 45))
        attachPlayerScreenshot("live-watch-episode-three")
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        let close = app.buttons["ios-player-close"]
        if !close.exists { app.coordinate(withNormalizedOffset: .init(dx: 0.19, dy: 0.45)).tap() }
        XCTAssertTrue(close.waitForExistence(timeout: 7))
        close.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 10))
        XCTAssertTrue(app.wait(for: \.frame, toEqual: CGRect(x: 0, y: 0, width: 402, height: 874), timeout: 8))
        XCTAssertTrue(rail.exists)
        attachPlayerScreenshot("live-watch-return-detail")
    }

    @MainActor
    func testMyReviewFromPlayer() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-dark", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "2",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        let more = app.descendants(matching: .any)["ios-player-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 25))
        more.tap()
        let entry = app.buttons["我的评价"]
        XCTAssertTrue(entry.waitForExistence(timeout: 6))
        entry.tap()
        let score = app.staticTexts["collection-review-score"]
        XCTAssertTrue(score.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["收藏状态"].exists)
        attachPlayerScreenshot("iphone-player-my-review-dark")
        app.buttons["取消"].tap()
        XCTAssertTrue(score.waitForNonExistence(timeout: 6))
        XCTAssertTrue(more.waitForExistence(timeout: 6))
    }

    @MainActor
    func testEpisodeSheetLayoutAndSelection() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-clear-history", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "2", "--demo-start-at", "420",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        let openEpisodes = app.buttons["ios-player-episodes"]
        let sheet = app.descendants(matching: .any)["ios-player-episodes-sheet"]
        let first = app.buttons["ios-player-ep-demo-subject-01-ep-01"]
        let current = app.buttons["ios-player-ep-demo-subject-01-ep-02"]
        let next = app.buttons["ios-player-ep-demo-subject-01-ep-03"]
        let sort = app.buttons["ios-player-episodes-sort"]
        let done = app.buttons["ios-player-episodes-done"]
        let rotate = app.buttons["ios-player-rotate"]

        XCTAssertTrue(openEpisodes.waitForExistence(timeout: 25))
        openEpisodes.tap()
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(current.label.contains("当前集"))
        XCTAssertTrue(next.isHittable)
        XCTAssertLessThan(first.frame.minY, 110, "Opening at episode two should start the list under the drawer header")
        XCTAssertGreaterThan(first.frame.minX, app.frame.width * 0.45, "Landscape episode drawer should dock on the right leaving video visible")
        XCTAssertEqual(first.frame.minX, current.frame.minX, accuracy: 1)
        XCTAssertGreaterThan(current.frame.minY, first.frame.minY)
        XCTAssertGreaterThan(next.frame.minY, current.frame.minY)
        let drawerColumnX = first.frame.minX
        attachPlayerScreenshot("episodes-landscape-fixture")

        sort.tap()
        let descending = app.buttons["倒序"]
        XCTAssertTrue(descending.waitForExistence(timeout: 5))
        attachPlayerScreenshot("episodes-native-sort")
        descending.tap()
        let newest = app.buttons["ios-player-ep-demo-subject-01-ep-24"]
        XCTAssertTrue(newest.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(newest.frame.minX, drawerColumnX, accuracy: 1)
        done.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(openEpisodes.waitForExistence(timeout: 5))
        openEpisodes.tap()
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.50)).tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Tapping the left video backdrop should dismiss the landscape episode drawer")
        XCTAssertTrue(openEpisodes.waitForExistence(timeout: 5))
        openEpisodes.tap()
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 5))
        current.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(rotate.waitForExistence(timeout: 5))
        rotate.tap()
        XCTAssertTrue(app.wait(for: \.frame, toEqual: CGRect(x: 0, y: 0, width: 402, height: 874), timeout: 8))

        XCTAssertTrue(openEpisodes.waitForExistence(timeout: 5))
        openEpisodes.tap()
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(first.frame.minX, current.frame.minX, accuracy: 1)
        XCTAssertGreaterThan(current.frame.minY, first.frame.minY)
        attachPlayerScreenshot("episodes-portrait-fixture")

        done.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(openEpisodes.waitForExistence(timeout: 5))
        openEpisodes.tap()
        XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 5))
        next.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "第 3 话"))
            .firstMatch.waitForExistence(timeout: 8))

        app.terminate()
        app.launchArguments += [
            "--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency", "--demo-keep-player-controls",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        XCTAssertTrue(openEpisodes.wait(for: \.isHittable, toEqual: true, timeout: 25))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        openEpisodes.tap()
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(first.frame.minX, current.frame.minX, accuracy: 1)
        XCTAssertGreaterThan(current.frame.minY, first.frame.minY)
        attachPlayerScreenshot("episodes-landscape-largest-type")
    }

    @MainActor
    func testNextEpisodeLoadsItsOwnPosition() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-clear-history", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "1", "--demo-start-at", "420",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        let next = app.buttons["ios-player-next-episode"]
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        let scrubber = app.sliders["ios-player-scrubber"]
        func positionPercent() -> Int? {
            guard scrubber.exists, let value = scrubber.value as? String else { return nil }
            return value.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
        }
        let started = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (positionPercent() ?? 0) >= 25
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 8), .completed)
        next.tap()

        let second = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "第 2 话")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        let restarted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (positionPercent() ?? 100) < 5
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [restarted], timeout: 6), .completed,
                       "Chapter two must start from its own empty history")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "ios-next-episode-own-position"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testRepeatedCanvasSeekFeedbackAndHoldRelease() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-skip-auth", "--demo-fixtures", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "1", "--demo-start-at", "10"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        let playPause = app.buttons["ios-player-play-pause"]
        XCTAssertTrue(playPause.waitForExistence(timeout: 20))
        XCTAssertTrue(playPause.wait(for: \.label, toEqual: "暂停", timeout: 5))
        let side = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.44))
        let seekFeedback = app.descendants(matching: .any)["ios-player-gesture-hud"]
        side.doubleTap()
        XCTAssertTrue(seekFeedback.exists)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        side.doubleTap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(seekFeedback.exists, "the first seek must not clear the next seek's feedback")
        XCTAssertTrue(seekFeedback.waitForNonExistence(timeout: 3))

        side.press(forDuration: 2)
        XCTAssertFalse(app.descendants(matching: .any)["player-hold-fast-forward"].exists)
        XCTAssertEqual(playPause.label, "暂停")
        attachPlayerScreenshot("ios-player-gesture-feedback-released")
    }

    @MainActor
    func testDemoFixturesPlayerOpensFromLaunchRoute() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--demo-skip-auth",
            "--demo-dark",
            "--demo-fixtures",
            "--demo-enable-danmaku",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
            "--demo-start-at", "3",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skipByID = app.descendants(matching: .any)["auth-skip"]
        let skipByLabel = app.buttons["暂不登录，继续使用"]
        if skipByID.waitForExistence(timeout: 2) {
            skipByID.tap()
        } else if skipByLabel.waitForExistence(timeout: 2) {
            skipByLabel.tap()
        }

        let player = app.descendants(matching: .any)["ios-player-root"]
        XCTAssertTrue(
            player.waitForExistence(timeout: 25)
                || app.buttons["ios-player-play-pause"].waitForExistence(timeout: 5)
                || app.sliders["ios-player-scrubber"].waitForExistence(timeout: 5),
            "fixture player should present"
        )

        // Ensure controls are awake before verifying geometry and accessibility IDs.
        let sourceBtn = app.buttons["ios-player-source-menu"]
        if !sourceBtn.waitForExistence(timeout: 6) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(sourceBtn.waitForExistence(timeout: 6), "source menu button")
        XCTAssertLessThanOrEqual(sourceBtn.frame.height, 48, "source button must not stretch vertically")
        XCTAssertLessThanOrEqual(sourceBtn.frame.maxX, app.frame.width, "source button must not clip horizontally")

        let danmakuBtn = app.buttons["ios-player-danmaku-menu"]
        XCTAssertTrue(danmakuBtn.waitForExistence(timeout: 6), "danmaku menu button")
        XCTAssertLessThanOrEqual(danmakuBtn.frame.height, 48, "danmaku button must not stretch vertically")
        XCTAssertLessThanOrEqual(danmakuBtn.frame.maxX, app.frame.width, "danmaku button must not clip horizontally")

        XCTAssertFalse(
            app.buttons["ios-player-send-danmaku"].exists,
            "send danmaku button must be removed"
        )

        let speedBtn = app.descendants(matching: .any)["ios-player-speed"]
        XCTAssertTrue(speedBtn.waitForExistence(timeout: 4), "speed control")

        let scrubber = app.sliders["ios-player-scrubber"]
        XCTAssertTrue(scrubber.waitForExistence(timeout: 4), "cinema seek bar accessibility slider")

        let rotateBtn = app.buttons["ios-player-rotate"]
        XCTAssertTrue(rotateBtn.waitForExistence(timeout: 4), "orientation toggle button")

        let moreBtn = app.descendants(matching: .any)["ios-player-more"]
        XCTAssertTrue(moreBtn.waitForExistence(timeout: 4), "more options menu button")

        XCTAssertFalse(
            app.descendants(matching: .any)["ios-player-portrait-details"].exists,
            "redundant portrait mini-detail page must be removed"
        )

        let playerShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        playerShot.name = "ios-player-demo"
        playerShot.lifetime = .keepAlways
        add(playerShot)

        let episodesBtn = app.buttons["ios-player-episodes"]
        if episodesBtn.waitForExistence(timeout: 3) {
            episodesBtn.tap()
            let sheet = app.descendants(matching: .any)["ios-player-episodes-sheet"]
            XCTAssertTrue(sheet.waitForExistence(timeout: 5), "dark episodes sheet should open")
            let episodesShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            episodesShot.name = "ios-player-episodes-sheet"
            episodesShot.lifetime = .keepAlways
            add(episodesShot)
            let doneBtn = app.buttons["ios-player-episodes-done"]
            if doneBtn.waitForExistence(timeout: 3) {
                doneBtn.tap()
            }
        }

        if app.buttons["ios-player-close"].waitForExistence(timeout: 3) {
            app.buttons["ios-player-close"].tap()
        }
    }

    @MainActor
    func testSideHoldFastForwardAndChromeExclusion() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-skip-auth", "--demo-fixtures", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "1", "--demo-start-at", "3"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let source = app.buttons["ios-player-source-menu"]
        let playPause = app.buttons["ios-player-play-pause"]
        let boost = app.descendants(matching: .any)["player-hold-fast-forward"]
        let holdCount = app.descendants(matching: .any)["player-hold-fast-forward-count"]
        XCTAssertTrue(source.waitForExistence(timeout: 25))
        XCTAssertEqual(playPause.label, "暂停")

        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.44))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.44))
        left.tap()
        XCTAssertTrue(source.waitForNonExistence(timeout: 4))
        XCTAssertFalse(boost.exists)
        left.press(forDuration: 2.5)
        XCTAssertTrue(source.waitForNonExistence(timeout: 3), "holding should not reveal the controls")
        XCTAssertFalse(boost.exists, "the speed indicator should disappear on release")
        XCTAssertEqual(holdCount.label, "1", "holding the picture should enter 2×, saw \(holdCount.label)")

        right.tap()
        XCTAssertTrue(source.waitForExistence(timeout: 4), "a tap should reveal the controls")
        XCTAssertFalse(boost.exists)
        right.press(forDuration: 0.22)
        XCTAssertFalse(boost.exists)
        if source.waitForNonExistence(timeout: 1) { right.tap() }
        XCTAssertTrue(source.waitForExistence(timeout: 4))

        let screenOrigin = app.coordinate(withNormalizedOffset: .zero)
        let topGap = screenOrigin.withOffset(CGVector(dx: app.frame.width * 0.30, dy: source.frame.midY))
        let speedControl = app.buttons["ios-player-speed"]
        let bottomGap = screenOrigin.withOffset(CGVector(dx: app.frame.width * 0.13, dy: speedControl.frame.midY))
        topGap.press(forDuration: 1.5)
        bottomGap.press(forDuration: 1.5)
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
        let holdsBeforeCenter = holdCount.label
        center.press(forDuration: 1.5)
        XCTAssertTrue(source.exists)
        XCTAssertFalse(boost.exists)
        XCTAssertNotEqual(holdCount.label, holdsBeforeCenter, "a long press on the picture should enter 2×")

        playPause.tap()
        XCTAssertEqual(playPause.label, "播放")
        left.press(forDuration: 1.5)
        XCTAssertEqual(playPause.label, "播放", "pressing the video while paused must not resume it")
        XCTAssertFalse(boost.exists)
        attachPlayerScreenshot("ios-player-hold-paused")

        let speed = app.buttons["ios-player-speed"]
        if !speed.exists { center.tap() }
        XCTAssertTrue(speed.waitForExistence(timeout: 5))
        speed.tap()
        let oneAndHalf = menuItem(startingWith: "1.5×", in: app)
        XCTAssertTrue(oneAndHalf.waitForExistence(timeout: 5))
        oneAndHalf.tap()
        XCTAssertTrue(speed.wait(for: \.label, toEqual: "播放速度 1.5×", timeout: 5))

        // Verify the saved speed in a fresh playback session after UIKit's menu closes.
        // This avoids carrying XCTest's lingering menu animation wait into playback.
        app.terminate()
        let launchRequested = ContinuousClock.now
        app.launch()
        XCTAssertTrue(speed.wait(for: \.label, toEqual: "播放速度 1.5×", timeout: 25))
        XCTAssertTrue(playPause.wait(for: \.label, toEqual: "暂停", timeout: 5))
        right.press(forDuration: 2.5)
        XCTAssertFalse(boost.exists)
        if !source.exists {
            XCTAssertGreaterThanOrEqual(launchRequested.duration(to: .now), .seconds(30))
            right.tap()
            XCTAssertTrue(source.waitForExistence(timeout: 5))
        }
        attachPlayerScreenshot("ios-player-hold-released")

        app.buttons["ios-player-rotate"].tap()
        let portrait = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in app.frame.height > app.frame.width },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 5), .completed)
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        let portraitSide = app.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: 0.45))
        portraitSide.press(forDuration: 2.5)
        XCTAssertFalse(boost.exists)
        attachPlayerScreenshot("ios-player-hold-portrait")
    }

    @MainActor
    func testNativePlayerMenusScrollWhileVideoPlays() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-skip-auth", "--demo-fixtures", "--demo-source-catalog",
            "--demo-route", "player", "--demo-subject", "demo-subject-01", "--demo-episode", "1"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let openSource = app.buttons["ios-player-source-menu"]
        let playPause = app.buttons["ios-player-play-pause"]
        XCTAssertTrue(openSource.waitForExistence(timeout: 25))
        XCTAssertEqual(playPause.label, "暂停")

        openSource.tap()
        let firstSource = menuItem(startingWith: "次元番", in: app)
        XCTAssertTrue(firstSource.waitForExistence(timeout: 5))
        // Keep the first popup open past the UI-test auto-hide interval.
        RunLoop.current.run(until: Date().addingTimeInterval(31))
        XCTAssertTrue(firstSource.exists)
        verifyMenuScroll(in: app, firstRow: firstSource, name: "source")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.45)).tap()
        let openDanmaku = app.buttons["ios-player-danmaku-menu"]
        XCTAssertTrue(openDanmaku.waitForExistence(timeout: 5))
        openDanmaku.tap()
        let firstSetting = menuItem(startingWith: "启用弹幕", in: app)
        XCTAssertTrue(firstSetting.waitForExistence(timeout: 5))
        verifyMenuScroll(in: app, firstRow: firstSetting, name: "danmaku")

        let font = menuItem(startingWith: "字号", in: app)
        font.tap()
        let choice = menuItem(startingWith: "1.15x", in: app)
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "the size submenu should stay open")
        attachPlayerScreenshot("ios-player-menu-font-choice")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.45)).tap()
        XCTAssertEqual(playPause.label, "暂停", "menu gestures should preserve playback")
    }

    @MainActor
    func testImmersiveSourcePreparationOverlayOpensAndCancels() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--demo-skip-auth",
            "--demo-dark",
            "--demo-fixtures",
            "--demo-source-catalog",
            "--demo-route", "source-select",
            "--demo-subject", "demo-subject-01",
            "--manual",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let skipByID = app.descendants(matching: .any)["auth-skip"]
        if skipByID.waitForExistence(timeout: 2) { skipByID.tap() }

        let playerRoot = app.descendants(matching: .any)["ios-player-root"]
        XCTAssertTrue(playerRoot.waitForExistence(timeout: 12), "unified player cover should open for source-select")

        let prepState = app.descendants(matching: .any)["playback-preparation-state"]
        XCTAssertTrue(prepState.waitForExistence(timeout: 8), "immersive preparation state should be visible")
        XCTAssertFalse(app.navigationBars["准备播放"].exists, "legacy white Form sheet must not appear")

        let manualBtn = app.buttons["prep-toggle-manual"]
        XCTAssertTrue(manualBtn.waitForExistence(timeout: 4), "manual source menu trigger should exist")

        let prepShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        prepShot.name = "ios-player-prep-manual"
        prepShot.lifetime = .keepAlways
        add(prepShot)

        manualBtn.tap()
        XCTAssertTrue(menuItem(startingWith: "次元番", in: app).waitForExistence(timeout: 5))
        attachPlayerScreenshot("ios-player-menu-preparation")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.45)).tap()

        let cancelBtn = app.buttons["prep-cancel"]
        XCTAssertTrue(cancelBtn.waitForExistence(timeout: 4), "preparation back/cancel button should exist")
        cancelBtn.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 8),
            "canceling preparation should return cleanly to discover"
        )
    }

    @MainActor
    func testSpeedAndMoreMenusOutlastNormalChromeTimer() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-skip-auth", "--demo-dark", "--demo-fixtures",
            "--demo-route", "player", "--demo-subject", "demo-subject-01", "--demo-episode", "1"
        ]
        for (id, row, screenshot) in [
            ("ios-player-speed", "1.25×", "ios-repair-speed-menu"),
            ("ios-player-more", "画面比例", "ios-repair-more-menu")
        ] {
            app.launch()
            let button = app.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout: 25))
            button.tap()
            let firstItem = menuItem(startingWith: row, in: app)
            XCTAssertTrue(firstItem.waitForExistence(timeout: 5))
            RunLoop.current.run(until: Date().addingTimeInterval(7))
            XCTAssertTrue(firstItem.exists, "\(id) should outlast the normal chrome timer")
            attachPlayerScreenshot(screenshot)
            app.terminate()
        }
    }

    @MainActor
    func testPlayerRotationRestoresPortraitTabs() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-skip-auth", "--demo-dark", "--demo-fixtures",
            "--demo-route", "player", "--demo-subject", "demo-subject-01", "--demo-episode", "1"
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        let rotate = app.buttons["ios-player-rotate"]
        XCTAssertTrue(rotate.waitForExistence(timeout: 25))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        attachPlayerScreenshot("ios-repair-landscape-player")
        rotate.tap()
        XCTAssertTrue(app.wait(for: \.frame, toEqual: CGRect(x: 0, y: 0, width: 402, height: 874), timeout: 5))
        attachPlayerScreenshot("ios-repair-portrait-player")
        rotate.tap()
        XCTAssertTrue(app.wait(for: \.frame, toEqual: CGRect(x: 0, y: 0, width: 874, height: 402), timeout: 5))
        app.buttons["ios-player-close"].tap()
        let calendar = app.tabBars.buttons["放送"]
        XCTAssertTrue(calendar.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertLessThan(app.frame.width, app.frame.height)
        attachPlayerScreenshot("ios-repair-return-tabs")
    }

    @MainActor
    func testPlaybackSpeedMemoryHonorsRememberToggle() throws {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        let playerArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "1", "--demo-start-at", "3",
        ]
        let settingsArguments = ["--demo-fixtures", "--demo-skip-auth", "--demo-tab", "settings"]

        func relaunch(_ arguments: [String]) {
            app.terminate()
            app.launchArguments = arguments
            app.launch()
        }
        func openSourceSettings() {
            let row = app.buttons["settings-sources"].exists
                ? app.buttons["settings-sources"]
                : app.descendants(matching: .any)["settings-sources"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
            row.tap()
        }
        func rememberSwitch() -> XCUIElement {
            let toggle = app.switches["remember-playback-speed"]
            return toggle.exists ? toggle : app.descendants(matching: .any)["remember-playback-speed"].firstMatch
        }
        func setRemember(_ enabled: Bool) {
            let target = enabled ? "1" : "0"
            let toggle = rememberSwitch()
            XCTAssertTrue(toggle.waitForExistence(timeout: 10), app.debugDescription)
            if (toggle.value as? String) == target { return }
            for _ in 0..<3 {
                // The accessibility element covers the whole Form row; tapping
                // its center hits the label and does not flip the control.
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
                let expectation = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "value == %@", target), object: toggle)
                if XCTWaiter.wait(for: [expectation], timeout: 2) == .completed { return }
            }
            XCTFail("memory toggle did not reach \(target): \(app.debugDescription)")
        }

        // Pick 1.5× as the configured start speed while memory is still enabled.
        relaunch(settingsArguments)
        openSourceSettings()
        let picker = app.descendants(matching: .any)["default-playback-speed"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 15), app.debugDescription)
        picker.tap()
        let oneAndHalf = app.buttons["1.5×"].firstMatch
        XCTAssertTrue(oneAndHalf.waitForExistence(timeout: 6), app.debugDescription)
        oneAndHalf.tap()

        setRemember(false)
        attachPlayerScreenshot("ios-playback-settings-memory-off")

        // With memory off a fresh player starts at 1× and a manual 2× is not saved.
        relaunch(playerArguments)
        let speed = app.buttons["ios-player-speed"]
        XCTAssertTrue(speed.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertEqual(speed.label, "播放速度 1×", "memory off must ignore the configured 1.5×")
        speed.tap()
        let two = app.buttons["2×"].firstMatch
        XCTAssertTrue(two.waitForExistence(timeout: 6), app.debugDescription)
        two.tap()
        if !speed.waitForExistence(timeout: 3) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.45)).tap()
        }
        XCTAssertTrue(speed.wait(for: \.label, toEqual: "播放速度 2×", timeout: 8))

        relaunch(playerArguments)
        XCTAssertTrue(speed.wait(for: \.label, toEqual: "播放速度 1×", timeout: 25),
                      "2× must not be written back while memory is off")
        attachPlayerScreenshot("ios-player-memory-off-starts-1x")

        // Re-enabling memory reads the 1.5× configured in step one, not the 2×.
        relaunch(settingsArguments)
        openSourceSettings()
        setRemember(true)

        relaunch(playerArguments)
        XCTAssertTrue(speed.wait(for: \.label, toEqual: "播放速度 1.5×", timeout: 25),
                      "memory on must restore the configured start speed")
        attachPlayerScreenshot("ios-player-memory-on-restores-1.5x")
    }

    @MainActor
    func testSkipIntroZeroHidesEntryAndExactSecondsAreUsed() throws {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        let baseArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "1", "--demo-start-at", "3",
        ]

        app.launchArguments = baseArguments + ["--demo-skip-op-seconds", "0"]
        app.launch()
        let playPause = app.buttons["ios-player-play-pause"]
        XCTAssertTrue(playPause.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertFalse(app.buttons["ios-player-skip-intro"].waitForExistence(timeout: 2),
                       "0 秒表示关闭，不应显示跳过片头按钮")
        let more = app.descendants(matching: .any)["ios-player-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 6), app.debugDescription)
        more.tap()
        let skipEntry = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label != %@",
            "跳过片头", "跳过片头与片尾"
        )).firstMatch
        XCTAssertFalse(skipEntry.waitForExistence(timeout: 2), "0 秒时‘更多’菜单也不应有跳过片头")
        attachPlayerScreenshot("ios-player-skip-intro-off")

        app.terminate()
        app.launchArguments = baseArguments + ["--demo-skip-op-seconds", "30"]
        app.launch()
        let skip = app.buttons["ios-player-skip-intro"]
        XCTAssertTrue(skip.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(skip.label.contains("+30"), "非零设置必须使用精确秒数: \(skip.label)")
        skip.tap()
        XCTAssertTrue(app.staticTexts["跳过片头 +30s"].waitForExistence(timeout: 6),
                      "跳过后应显示精确 30 秒的提示")
        attachPlayerScreenshot("ios-player-skip-intro-30s")
    }

    @MainActor
    func testSkipOutroPostCreditsMenuKeepsPlayerResponsive() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "1", "--demo-start-at", "1325",
            "--demo-skip-segments", "--demo-skip-postcredits", "--demo-skip-manual-only",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        let playPause = app.buttons["ios-player-play-pause"]
        XCTAssertTrue(playPause.waitForExistence(timeout: 25), app.debugDescription)
        let more = app.descendants(matching: .any)["ios-player-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 8), app.debugDescription)
        more.tap()
        let skipRoot = app.buttons["跳过片头与片尾"].firstMatch
        XCTAssertTrue(skipRoot.waitForExistence(timeout: 6), app.debugDescription)
        skipRoot.tap()
        let postCredits = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@ AND NOT (identifier == %@)",
            "跳至片尾彩蛋", "ios-player-skip-outro"
        )).firstMatch
        XCTAssertTrue(postCredits.waitForExistence(timeout: 6), app.debugDescription)
        attachPlayerScreenshot("ios-player-skip-postcredits-menu")
        postCredits.tap()

        XCTAssertTrue(postCredits.waitForNonExistence(timeout: 5),
                      "Native menu must dismiss after post-credits skip")
        XCTAssertTrue(app.buttons["ios-player-skip-undo"].waitForExistence(timeout: 5),
                      "Post-credits seek must remain responsive and arm Undo")
        XCTAssertTrue(playPause.waitForExistence(timeout: 4), "Player controls must stay responsive")
        attachPlayerScreenshot("ios-player-skip-postcredits-after")
    }

    @MainActor
    func testRapidTenSecondForwardTapsDoNotFailPlayback() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-clear-history", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "1", "--demo-start-at", "10",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        let forward = app.buttons["快进 10 秒"]
        XCTAssertTrue(forward.waitForExistence(timeout: 25), app.debugDescription)
        for _ in 0..<4 {
            forward.tap()
        }
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertFalse(app.staticTexts["暂时无法播放"].exists, "连续快进 10 秒不得误判为播放失败")
        XCTAssertTrue(app.buttons["ios-player-play-pause"].exists)
        attachPlayerScreenshot("ios-player-rapid-forward-10s")
    }

    @MainActor
    func testSourceMenuShowsShortAvailability() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "1",
            "--demo-source-panel-data", "--demo-audit-states",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        let source = app.buttons["ios-player-source-menu"]
        XCTAssertTrue(source.waitForExistence(timeout: 25))
        source.tap()
        let row = menuItem(startingWith: "可用片源（自造）", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("1080p · 试播成功"))
        XCTAssertFalse(row.label.contains("Mbps"))
        attachPlayerScreenshot("ios-player-source-availability")
    }

    @MainActor
    func testSourceSwitchWhilePlayingShowsProgressAndFailureHUD() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-route", "player",
            "--demo-subject", "demo-subject-01", "--demo-episode", "1",
            "--demo-source-panel-data", "--demo-audit-states",
        ]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        defer { app.terminate() }

        let sourceBtn = app.buttons["ios-player-source-menu"]
        XCTAssertTrue(sourceBtn.waitForExistence(timeout: 25), app.debugDescription)
        sourceBtn.tap()

        let availableRule = menuItem(startingWith: "可用片源（自造）", in: app)
        XCTAssertTrue(availableRule.waitForExistence(timeout: 5), app.debugDescription)
        availableRule.tap()

        let line = menuItem(startingWith: "简中 · 第5话", in: app)
        XCTAssertTrue(line.waitForExistence(timeout: 5), app.debugDescription)
        line.tap()

        let hud = app.descendants(matching: .any)["player-source-switch-hud"]
        XCTAssertTrue(hud.waitForExistence(timeout: 3), "点选换源后应立即出现顶部切换状态胶囊")
        let resolvingLabel = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "正在解析「可用片源（自造）」")).firstMatch
        XCTAssertTrue(resolvingLabel.waitForExistence(timeout: 3), app.debugDescription)
        attachPlayerScreenshot("ios-player-source-switch-resolving")

        let failedLabel = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "「可用片源（自造）」不可用，已保留当前线路")).firstMatch
        XCTAssertTrue(failedLabel.waitForExistence(timeout: 8), "解析失败应可见提示并保留原线路")
        XCTAssertFalse(app.staticTexts["暂时无法播放"].exists, "换源失败不得打断当前播放")
        attachPlayerScreenshot("ios-player-source-switch-failed")

        // Verify cancelling an active source switch clears the HUD immediately.
        if !sourceBtn.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(sourceBtn.waitForExistence(timeout: 4))
        sourceBtn.tap()
        XCTAssertTrue(availableRule.waitForExistence(timeout: 5))
        availableRule.tap()
        let secondLine = menuItem(startingWith: "繁中 · 第1话", in: app)
        XCTAssertTrue(secondLine.waitForExistence(timeout: 5), app.debugDescription)
        secondLine.tap()

        let cancelBtn = app.buttons["ios-player-source-switch-cancel"]
        XCTAssertTrue(cancelBtn.waitForExistence(timeout: 3))
        cancelBtn.tap()
        XCTAssertTrue(hud.waitForNonExistence(timeout: 3), "取消切换后应立即关闭换源 HUD")
    }

    @MainActor
    private func menuItem(startingWith title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    @MainActor
    private func verifyMenuScroll(in app: XCUIApplication, firstRow: XCUIElement, name: String) {
        let original = firstRow.frame
        XCTAssertFalse(original.isEmpty)
        attachPlayerScreenshot("ios-player-menu-\(name)-top")
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let low = origin.withOffset(CGVector(dx: original.midX, dy: app.frame.height * 0.72))
        let high = origin.withOffset(CGVector(dx: original.midX, dy: app.frame.height * 0.28))
        low.press(forDuration: 0.05, thenDragTo: high, withVelocity: .slow, thenHoldForDuration: 0)
        let scrolledY = firstRow.exists ? firstRow.frame.minY : -CGFloat.infinity
        XCTAssertLessThan(scrolledY, original.minY - 15, "\(name) should scroll past the first rows")
        attachPlayerScreenshot("ios-player-menu-\(name)-scrolled")
        high.press(forDuration: 0.05, thenDragTo: low, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(firstRow.exists)
        XCTAssertGreaterThan(firstRow.frame.minY, scrolledY + 15, "\(name) should scroll back")
    }

    @MainActor
    private func attachPlayerScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
