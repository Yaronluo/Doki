import XCTest

@MainActor
final class DirectStandaloneUITests: XCTestCase {
    private func waitForPlaybackPhase(_ app: XCUIApplication, _ value: String, timeout: TimeInterval) -> Bool {
        let phase = app.staticTexts["player-phase"]
        guard phase.waitForExistence(timeout: min(timeout, 10)) else { return false }
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", value), object: phase)
        return XCTWaiter.wait(for: [expected], timeout: timeout) == .completed
    }

    func testLiveGirigiriMovieManualResources() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Explicit live UI")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_ALLOW_BENCHMARK_DNS"] = "1"
        let title = ProcessInfo.processInfo.environment["DOKI_UI_TITLE"] ?? "凉宫春日的消失"
        let source = ProcessInfo.processInfo.environment["DOKI_UI_SOURCE"] ?? "girigiri"
        let workTitle = ProcessInfo.processInfo.environment["DOKI_UI_WORK_TITLE"] ?? title
        let resourceTitle = ProcessInfo.processInfo.environment["DOKI_UI_RESOURCE"] ?? "1080P"
        app.launchArguments = ["--demo-tab", "search", "--demo-search-query", title]
        app.launch()
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
        }
        func choose(_ prefix: String, direction: XCUIRemote.Button = .down, select: Bool = true) {
            let cell = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            func matches() -> Bool {
                cell.exists && (cell.label.hasPrefix(prefix) || cell.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch.exists)
            }
            for _ in 0..<25 {
                if matches() { break }
                XCUIRemote.shared.press(direction)
                Thread.sleep(forTimeInterval: 0.25)
            }
            if !matches() { print(app.debugDescription); capture("girigiri-navigation-failure") }
            XCTAssertTrue(matches(), prefix)
            if select { XCUIRemote.shared.press(.select) }
        }
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-bgm-")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 40))
        capture("girigiri-normal-search")
        for _ in 0..<8 where !result.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(result.hasFocus)
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 30))
        capture("girigiri-normal-detail")
        XCUIRemote.shared.press(.select)
        let manual = app.buttons["playback-manual-selection"]
        XCTAssertTrue(manual.waitForExistence(timeout: 15))
        XCUIRemote.shared.press(.select)
        choose(source)
        let work = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", workTitle)).firstMatch
        XCTAssertTrue(work.waitForExistence(timeout: 45))
        choose(workTitle)
        let resource = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", resourceTitle)).firstMatch
        let resourceExists = resource.waitForExistence(timeout: 30)
        print("GIRIGIRI_RESOURCES", app.debugDescription)
        XCTAssertTrue(resourceExists)
        capture("girigiri-all-resources")
        if source == "girigiri", title == "凉宫春日的消失" {
            for title in ["1080P", "BGMRecording", "Event01", "LocationHunting", "Making01", "Making02"] {
                XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch.exists)
            }
            choose("Making02", select: false)
            capture("girigiri-resource-list-bottom")
            choose(resourceTitle, direction: .up)
        } else { choose(resourceTitle) }
        let clock = app.staticTexts["player-clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 35))
        Thread.sleep(forTimeInterval: 10)
        capture("girigiri-video-ten-seconds")
        let before = clock.label
        Thread.sleep(forTimeInterval: 20)
        capture("manual-video-thirty-seconds")
        XCTAssertNotEqual(clock.label, before)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", source)).firstMatch.exists, "A recovery to another source cannot qualify this sample")
        print("GIRIGIRI_PLAYBACK", app.debugDescription)
    }

    func testLiveStudentCouncilEpisodeArtwork() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real episode artwork")
        let app = XCUIApplication()
        app.launchArguments = ["--direct-episode-art", "--demo-skip-auth"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
        app.launchEnvironment["DOKI_ALLOW_BENCHMARK_DNS"] = "1"
        app.launch()
        let play = app.buttons["detail-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 40))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: play)], timeout: 10), .completed)
        XCUIRemote.shared.press(.down)
        let episode = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "bgm-ep-")).firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 10))
        sleep(15)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "student-council-real-episode-stills"; shot.lifetime = .keepAlways; add(shot)
        XCUIRemote.shared.press(.menu)
    }
    /// Split second season: Bangumi sort 13–25, TMDB one continuous season.
    /// Every chapter must render its own still from the real app cache.
    func testLivePolarOppositesSecondSeasonEpisodeStills() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real episode artwork")
        let app = XCUIApplication()
        app.launchArguments = ["--demo-route", "detail", "--demo-subject", "bgm-638497", "--demo-dark"]
        app.launch()
        defer { app.terminate() }
        let play = app.buttons["detail-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 40))
        let heroFocused = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "detail-")).firstMatch
        XCTAssertTrue(heroFocused.waitForExistence(timeout: 12))
        XCUIRemote.shared.press(.down)
        let episode = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "bgm-ep-")).firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 10))
        sleep(8)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "polar-opposites-s2-real-episode-stills"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testLiveAnimeMovieEpisodeStills() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real movie episode artwork")
        let app = XCUIApplication()
        app.launchArguments = ["--demo-route", "detail", "--demo-subject", "bgm-160209", "--demo-dark"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
        app.launchEnvironment["DOKI_ALLOW_BENCHMARK_DNS"] = "1"
        app.launch()
        defer { app.terminate() }
        let play = app.buttons["detail-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 40))
        let heroFocused = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "detail-")).firstMatch
        XCTAssertTrue(heroFocused.waitForExistence(timeout: 12))
        XCUIRemote.shared.press(.down)
        let episode = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", "bgm-ep-")).firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 12))
        sleep(10)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "your-name-movie-real-episode-stills"
        shot.lifetime = .keepAlways
        add(shot)
    }
    func testLiveDetailAutomaticallyFindsAndPlaysWithoutManualSourceSelection() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in full automatic source pipeline")
        let app = XCUIApplication()
        app.launchArguments = ["--direct-quality-live"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_ALLOW_BENCHMARK_DNS"] = "1"
        app.launch()
        let play = app.buttons["detail-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 40))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: play)], timeout: 10), .completed)
        XCUIRemote.shared.press(.select)
        let clock = app.staticTexts["player-clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 65))
        XCTAssertTrue(waitForPlaybackPhase(app, "playing", timeout: 30), "Wait for actual playback, not a duration-only clock update")
        let before = clock.label
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", before), object: clock)], timeout: 30), .completed, "Actual media time must advance after native preparation")
        XCTAssertFalse((app.staticTexts["player-phase"].label == "failed"))
        XCTAssertTrue(app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "换源")).firstMatch.exists)
        XCTAssertTrue(app.cells["下一集"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "automatic-live-playback"; shot.lifetime = .keepAlways; add(shot)
        XCUIRemote.shared.press(.playPause)
        XCTAssertTrue(waitForPlaybackPhase(app, "paused", timeout: 8))
        let paused = clock.label
        sleep(2)
        XCTAssertEqual(clock.label, paused)
        XCUIRemote.shared.press(.playPause)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", paused), object: clock)], timeout: 30), .completed)
        let sourceAction = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "换源")).firstMatch
        let danmakuCell = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "弹幕")).firstMatch
        let nextCell = app.cells["下一集"]
        if !danmakuCell.hasFocus && !sourceAction.hasFocus && !nextCell.hasFocus { XCUIRemote.shared.press(.up) }
        for _ in 0..<4 where !sourceAction.hasFocus && !danmakuCell.hasFocus && !nextCell.hasFocus { XCUIRemote.shared.press(.up) }
        for _ in 0..<3 where !sourceAction.hasFocus { XCUIRemote.shared.press(.left) }
        for _ in 0..<4 where !sourceAction.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(sourceAction.hasFocus)
        XCUIRemote.shared.press(.select)
        let measured = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "播放成功", "试播成功")).firstMatch
        XCTAssertTrue(measured.waitForExistence(timeout: 8), "Native source menu must show actual playback evidence")
        let qualityShot = XCTAttachment(screenshot: app.screenshot()); qualityShot.name = "automatic-live-source-quality"; qualityShot.lifetime = .keepAlways; add(qualityShot)
        XCUIRemote.shared.press(.menu)
        Thread.sleep(forTimeInterval: 0.45)
        let next = app.cells["下一集"]
        let toolbarHasFocus = {
            app.cells.matching(NSPredicate(format: "hasFocus == true AND label BEGINSWITH %@", "弹幕")).firstMatch.exists
                || app.cells.matching(NSPredicate(format: "hasFocus == true AND label BEGINSWITH %@", "换源")).firstMatch.exists
                || next.hasFocus
        }
        for _ in 0..<4 where !toolbarHasFocus() { XCUIRemote.shared.press(.up) }
        for _ in 0..<4 where !next.hasFocus { XCUIRemote.shared.press(.left) }
        for _ in 0..<8 where !next.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: next)], timeout: 8), .completed)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "第 2 话")).firstMatch.waitForExistence(timeout: 45))
        XCTAssertTrue(clock.waitForExistence(timeout: 15))
        let nextBefore = clock.label
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", nextBefore), object: clock)], timeout: 30), .completed, "Next episode must actually play")
        let nextShot = XCTAttachment(screenshot: app.screenshot()); nextShot.name = "automatic-next-episode"; nextShot.lifetime = .keepAlways; add(nextShot)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(play.waitForExistence(timeout: 15))
    }
    func testLiveCancelAutomaticPreparationWithReducedEffects() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in public details")
        let app = XCUIApplication()
        app.launchArguments = ["--direct-auto-live", "--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_ALLOW_BENCHMARK_DNS"] = "1"
        app.launch()
        let play = app.buttons["detail-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 40))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: play)], timeout: 10), .completed)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["playback-manual-selection"].waitForExistence(timeout: 10))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "automatic-prepare-light-reduced"; shot.lifetime = .keepAlways; add(shot)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        sleep(12)
        XCTAssertTrue(play.exists)
        XCTAssertFalse(app.staticTexts["player-clock"].exists)
    }
    override func setUpWithError() throws { continueAfterFailure = false }
    func testSourceQualitySummaryUsesExistingSourceRows() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-route", "source", "--demo-source-panel-data", "--demo-reduce-motion", "--demo-reduce-transparency"]
        app.launch()
        XCTAssertTrue(app.staticTexts["播放源"].waitForExistence(timeout: 15))
        // The rule list states enable/disable only; the observation record is
        // on the source's own page and says explicitly that nothing was
        // observed yet.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "sources-row-")).firstMatch.waitForExistence(timeout: 10))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "source-quality-unknown-reduced"; shot.lifetime = .keepAlways; add(shot)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "sources-row-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        for _ in 0..<10 where !row.hasFocus {
            XCUIRemote.shared.press(.down)
        }
        XCTAssertTrue(row.hasFocus, "Cannot focus the first source row")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["这台电视暂无实播记录。"].waitForExistence(timeout: 8))
        let detail = XCTAttachment(screenshot: app.screenshot())
        detail.name = "source-detail-no-observation"; detail.lifetime = .keepAlways; add(detail)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["播放源"].waitForExistence(timeout: 8))
        XCUIRemote.shared.press(.menu)
        // The settings list still has a row named 播放源, so the page-level
        // check is its subtitle.
        XCTAssertTrue(app.staticTexts["账号、播放与本机偏好"].waitForExistence(timeout: 8))
    }

    func testStandaloneAccountFormHasNoServerPairingStep() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures", "--demo-route", "auth"]
        app.launch()
        XCTAssertTrue(app.buttons["auth-method-email"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["用浏览器连接这台电视"].exists)
        XCTAssertFalse(app.staticTexts["电视已配对，在 Hub 完成登录"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "standalone-account-method-choice"; shot.lifetime = .keepAlways; add(shot)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.textFields["auth-email"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.secureTextFields["auth-password"].exists)
        let form = XCTAttachment(screenshot: app.screenshot()); form.name = "standalone-account"; form.lifetime = .keepAlways; add(form)
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.menu)
    }
    func testStandaloneSettingsExposeDirectConfiguration() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-fixtures", "--demo-route", "integration"]
        app.launch()
        XCTAssertTrue(app.staticTexts["服务与连接"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["重新加载"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "standalone-services"; shot.lifetime = .keepAlways; add(shot)
        XCUIRemote.shared.press(.menu)
    }
    func testLiveDirectVideoActuallyAdvancesWithoutHub() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in actual online media playback")
        let app = XCUIApplication()
        app.launchArguments = ["--direct-live-play"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
        app.launchEnvironment["DOKI_ALLOW_BENCHMARK_DNS"] = "1"
        app.launchEnvironment["DOKI_LIVE_SOURCE_ID"] =
            ProcessInfo.processInfo.environment["DOKI_LIVE_SOURCE_ID"] ?? "doki-maintained-xifan-next"
        app.launch()
        let authSkip = app.buttons["auth-skip"]
        if authSkip.waitForExistence(timeout: 4) {
            for _ in 0..<6 where !authSkip.hasFocus {
                XCUIRemote.shared.press(.down)
                Thread.sleep(forTimeInterval: 0.25)
            }
            if authSkip.hasFocus {
                XCUIRemote.shared.press(.select)
            }
        }
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "第 1 话")).firstMatch.waitForExistence(timeout: 60))
        XCTAssertTrue(waitForPlaybackPhase(app, "playing", timeout: 45))
        let clock = app.staticTexts["player-clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 15))
        let before = clock.label
        sleep(15)
        XCTAssertNotEqual(clock.label, before, "Actual player media time must advance")
        XCTAssertTrue(app.staticTexts["弹幕已加载"].waitForExistence(timeout: 20))
        XCTAssertFalse((app.staticTexts["player-phase"].label == "failed"))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "live-direct-media"; shot.lifetime = .keepAlways; add(shot)
        XCUIRemote.shared.press(.playPause)
        XCTAssertTrue(waitForPlaybackPhase(app, "paused", timeout: 8))
        let paused = clock.label
        sleep(2)
        XCTAssertEqual(clock.label, paused, "Pause freezes media time")
        XCUIRemote.shared.press(.playPause)
        XCTAssertTrue(waitForPlaybackPhase(app, "playing", timeout: 8))
        sleep(3)
        XCTAssertNotEqual(clock.label, paused, "Resume continues media time")

        // tvOS seek: left/right on the remote skips through the media while the
        // transport bar is not focus-locked. The danmaku layer must survive the
        // reset/backfill and keep rendering on the media clock.
        let beforeSeek = clock.label
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.right)
        sleep(2)
        XCTAssertNotEqual(clock.label, beforeSeek, "Seeking must advance media time")
        XCTAssertTrue(app.staticTexts["弹幕已加载"].waitForExistence(timeout: 10))
        XCTAssertFalse((app.staticTexts["player-phase"].label == "failed"))
        let seekShot = XCTAttachment(screenshot: app.screenshot())
        seekShot.name = "live-direct-seek-danmaku"
        seekShot.lifetime = .keepAlways
        add(seekShot)
        XCUIRemote.shared.press(.menu)

        // Real third-party stream: jump to the post-credits window through the
        // actual settings drawer and verify the drawer closes and media advances.
        app.terminate()
        app.launchArguments = [
            "--direct-live-play", "--demo-start-at", "1310",
            "--demo-skip-segments", "--demo-skip-postcredits", "--demo-skip-manual-only", "--demo-dark",
        ]
        app.launch()
        let authSkipAgain = app.buttons["auth-skip"]
        if authSkipAgain.waitForExistence(timeout: 4) {
            for _ in 0..<6 where !authSkipAgain.hasFocus {
                XCUIRemote.shared.press(.down)
                Thread.sleep(forTimeInterval: 0.25)
            }
            if authSkipAgain.hasFocus { XCUIRemote.shared.press(.select) }
        }
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "第 1 话")).firstMatch.waitForExistence(timeout: 60))
        XCTAssertTrue(waitForPlaybackPhase(app, "playing", timeout: 45))
        let liveClock = app.staticTexts["player-clock"]
        XCTAssertTrue(liveClock.waitForExistence(timeout: 15))
        let beforeJump = liveClock.label
        ensureLiveToolbarVisible(app)
        openLiveToolbarAction(app, prefix: "更多")
        XCTAssertTrue(focusLiveMenuLabel(app, containing: "片头片尾"), app.debugDescription)
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.45)
        let liveOutro = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "彩蛋")).firstMatch
        XCTAssertTrue(liveOutro.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(liveOutro.label.contains("彩蛋"), "Expected real-stream post-credits action, got \(liveOutro.label)")
        XCTAssertTrue(focusLiveMenuLabel(app, containing: "彩蛋"), "Cannot focus real-stream post-credits action\n\(app.debugDescription)")
        let liveSkipShot = XCTAttachment(screenshot: app.screenshot())
        liveSkipShot.name = "live-direct-postcredits-menu"
        liveSkipShot.lifetime = .keepAlways
        add(liveSkipShot)
        XCUIRemote.shared.press(.select)
        let landed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", beforeJump),
            object: liveClock
        )
        XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: 10), .completed,
                       "Real-stream post-credits skip must move the media clock")
        XCTAssertFalse(app.staticTexts["player-phase"].label == "failed")
        let landedLabel = liveClock.label
        sleep(2)
        XCTAssertNotEqual(liveClock.label, landedLabel, "Real-stream playback must keep advancing after skip")
        let postCreditsShot = XCTAttachment(screenshot: app.screenshot())
        postCreditsShot.name = "live-direct-postcredits-after"
        postCreditsShot.lifetime = .keepAlways
        add(postCreditsShot)
    }

    private func ensureLiveToolbarVisible(_ app: XCUIApplication) {
        let chrome = app.staticTexts["player-transport-chrome"]
        for _ in 0..<4 {
            if chrome.exists, chrome.label == "visible",
               app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "更多")).firstMatch.exists { return }
            XCUIRemote.shared.press(.up)
            _ = XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "visible"), object: chrome)],
                timeout: 2.5
            )
        }
    }

    private func liveToolbarHasFocus(_ app: XCUIApplication) -> Bool {
        ["选集", "下一集", "换源", "弹幕", "画面", "播放速度", "更多"].contains {
            app.cells.matching(NSPredicate(format: "hasFocus == true AND label BEGINSWITH %@", $0)).firstMatch.exists
        }
    }

    private func liveToolbarCell(_ app: XCUIApplication, prefix: String) -> XCUIElement {
        app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func openLiveToolbarAction(_ app: XCUIApplication, prefix: String) {
        ensureLiveToolbarVisible(app)
        let target = liveToolbarCell(app, prefix: prefix)
        XCTAssertTrue(target.waitForExistence(timeout: 6), "Toolbar cell \(prefix) not found\n\(app.debugDescription)")
        for _ in 0..<5 where !liveToolbarHasFocus(app) {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.15)
        }
        for _ in 0..<14 {
            if target.hasFocus { break }
            let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if focused.exists, target.exists, focused.frame.width > 0, target.frame.width > 0,
               abs(target.frame.midX - focused.frame.midX) > 4 {
                XCUIRemote.shared.press(target.frame.midX > focused.frame.midX ? .right : .left)
            } else {
                XCUIRemote.shared.press(.right)
            }
            Thread.sleep(forTimeInterval: 0.12)
        }
        XCTAssertTrue(target.hasFocus, "Could not focus toolbar action \(prefix)\n\(app.debugDescription)")
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.5)
    }

    private func focusLiveMenuLabel(_ app: XCUIApplication, containing text: String, maxMoves: Int = 24) -> Bool {
        let target = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        guard target.waitForExistence(timeout: 8) else { return false }
        for _ in 0..<maxMoves {
            let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if focused.exists, focused.label.contains(text) { return true }
            if focused.exists, target.exists, focused.frame.height > 0, target.frame.height > 0,
               abs(focused.frame.midY - target.frame.midY) > 12 {
                XCUIRemote.shared.press(target.frame.midY > focused.frame.midY ? .down : .up)
            } else {
                XCUIRemote.shared.press(.down)
            }
            Thread.sleep(forTimeInterval: 0.18)
        }
        return false
    }

    private func focusAndSelectLiveButton(_ app: XCUIApplication, id: String) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 6), "Missing button \(id)\n\(app.debugDescription)")
        for _ in 0..<6 where !button.hasFocus {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.10)
        }
        for _ in 0..<4 where !button.hasFocus {
            XCUIRemote.shared.press(.left)
            Thread.sleep(forTimeInterval: 0.10)
        }
        for _ in 0..<6 where !button.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 0.10)
        }
        XCTAssertTrue(button.hasFocus, "Failed to focus \(id)\n\(app.debugDescription)")
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.25)
    }

    func testLiveDetailOpensAllOnlineSources() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real catalog detail and subscription")
        let app = XCUIApplication()
        app.launchArguments = ["--direct-live-select"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_ALLOW_BENCHMARK_DNS"] = "1"
        app.launch()
        let play = app.buttons["detail-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 40))
        let focus = NSPredicate(format: "hasFocus == true")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focus, object: play)], timeout: 10), .completed)
        XCUIRemote.shared.press(.select)
        let manual = app.buttons["playback-manual-selection"]
        XCTAssertTrue(manual.waitForExistence(timeout: 15))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focus, object: manual)], timeout: 10), .completed)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["选择播放源"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["米粒动漫"].waitForExistence(timeout: 30))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "real-detail-source-selection"; shot.lifetime = .keepAlways; add(shot)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(play.waitForExistence(timeout: 10))
    }
}
