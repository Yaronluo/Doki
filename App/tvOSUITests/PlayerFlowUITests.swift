import XCTest

@MainActor
final class PlayerFlowUITests: XCTestCase {
    func testNativePauseResumeAndExit() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-route", "player", "--demo-start-at", "120", "--demo-reduce-motion"]
        app.launch(); app.activate()
        defer { app.terminate() }
        let phase = app.staticTexts["player-phase"]
        XCTAssertTrue(phase.waitForExistence(timeout: 20))
        let playing = NSPredicate(format: "label == %@", "playing")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: playing, object: phase)], timeout: 10), .completed)
        let clock = app.staticTexts["player-clock"]
        let before = clock.label
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", before), object: clock)], timeout: 5), .completed)
        XCUIRemote.shared.press(.playPause)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "paused"), object: phase)], timeout: 8), .completed)
        let paused = clock.label
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(clock.label, paused)
        capture("native-player-paused")
        XCUIRemote.shared.press(.playPause)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: playing, object: phase)], timeout: 8), .completed)
        let chrome = app.staticTexts["player-transport-chrome"]
        let chromeVisible = NSPredicate(format: "label == %@", "visible")
        let chromeHidden = NSPredicate(format: "label == %@", "hidden")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeVisible, object: chrome)], timeout: 5), .completed)
        capture("native-player-resumed")

        // First Back press while transport bar is open closes the transport bar instead of exiting playback.
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed)
        XCTAssertTrue(clock.exists, "Closing transport bar must keep player active")
        XCTAssertEqual(phase.label, "playing")
        capture("native-player-toolbar-closed-by-back")

        // Ensure remote Up still reopens the transport bar after closing with Back.
        Thread.sleep(forTimeInterval: 0.3)
        XCUIRemote.shared.press(.up)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeVisible, object: chrome)], timeout: 5), .completed)
        capture("native-player-toolbar-reopened")

        // Close transport bar again with Back, then press Back once more to exit the player.
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed)
        Thread.sleep(forTimeInterval: 0.25)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["本地样片 · 非真实源"].exists)
    }

    func testBackOnlyExitsVideoWhenPureVideoIsVisible() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-start-at", "120",
            "--demo-skip-segments",
            "--demo-reduce-motion",
        ]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let phase = app.staticTexts["player-phase"]
        let clock = app.staticTexts["player-clock"]
        let chrome = app.staticTexts["player-transport-chrome"]
        let chromeVisible = NSPredicate(format: "label == %@", "visible")
        let chromeHidden = NSPredicate(format: "label == %@", "hidden")

        XCTAssertTrue(phase.waitForExistence(timeout: 20))
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "playing"), object: phase)], timeout: 10),
            .completed
        )

        // 1) Pause so the transport bar stays visible with full-screen scrubber focus
        //    (both 章节 and 本集 tabs present, matching real playback).
        //    Pressing Back MUST only hide the toolbar and MUST NOT exit the video.
        XCUIRemote.shared.press(.playPause)
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "paused"), object: phase)], timeout: 8),
            .completed
        )
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeVisible, object: chrome)], timeout: 5), .completed)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed)
        XCTAssertTrue(clock.exists, "Pressing Back while paused with toolbar open must NOT exit the video")
        capture("paused-toolbar-dismissed-by-back")

        // 2) Resume playback via Play/Pause (waking the toolbar), open Info Panel (章节 / 本集) via Down,
        //    then verify strict layered Back dismissal:
        //    Back #1 closes Info Panel -> returns to toolbar (still in player).
        //    Back #2 closes toolbar -> pure video only (still in player).
        //    Back #3 with ONLY pure video visible -> exits player!
        Thread.sleep(forTimeInterval: 0.3)
        XCUIRemote.shared.press(.playPause)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeVisible, object: chrome)], timeout: 5), .completed)
        Thread.sleep(forTimeInterval: 0.4)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.staticTexts["章节"].waitForExistence(timeout: 8), "Expected Info Panel (章节/本集) to open on Down")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.cells["弹幕"].waitForExistence(timeout: 6), "Back #1 from Info Panel must return to toolbar")
        XCTAssertTrue(clock.exists, "Back #1 from Info Panel must NOT exit the video")

        Thread.sleep(forTimeInterval: 0.35)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed)
        XCTAssertTrue(clock.exists, "Back #2 on toolbar must only hide toolbar, NOT exit the video")
        capture("toolbar-dismissed-after-info-panel")

        Thread.sleep(forTimeInterval: 0.35)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 10), "Back #3 on pure video must exit the player")
    }

    func testBackDismissesToolbarFromEveryTriggerAndFocusState() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        // Match real Simulator usage: NO --demo-reduce-motion, WITH chapters (章节 + 本集).
        app.launchArguments = [
            "--demo-fixtures",
            "--demo-route", "player",
            "--demo-start-at", "120",
            "--demo-skip-segments",
        ]
        app.launch()
        app.activate()
        defer { app.terminate() }

        let phase = app.staticTexts["player-phase"]
        let clock = app.staticTexts["player-clock"]
        let chrome = app.staticTexts["player-transport-chrome"]
        let chromeVisible = NSPredicate(format: "label == %@", "visible")
        let chromeHidden = NSPredicate(format: "label == %@", "hidden")

        XCTAssertTrue(phase.waitForExistence(timeout: 20))
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "playing"), object: phase)], timeout: 10),
            .completed
        )

        // Wait for initial auto-hide if toolbar appeared at start, or dismiss it if visible.
        if chrome.label == "visible" {
            XCUIRemote.shared.press(.menu)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed)
            XCTAssertTrue(clock.exists, "Step 0 (initial toolbar): Back must NOT exit video")
        }

        // Case A: While playing (pure video), press Up -> toolbar opens -> press Back -> must NOT exit!
        Thread.sleep(forTimeInterval: 0.5)
        XCUIRemote.shared.press(.up)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeVisible, object: chrome)], timeout: 5), .completed, "Case A: Up should wake toolbar")
        Thread.sleep(forTimeInterval: 0.4)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed, "Case A: Back should hide toolbar")
        XCTAssertTrue(clock.exists, "Case A (Up -> Back while playing): must NOT exit video")

        // Case B: While playing (pure video), press Select (Enter/click) -> toolbar opens / pauses -> press Back -> must NOT exit!
        Thread.sleep(forTimeInterval: 0.5)
        XCUIRemote.shared.press(.select)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeVisible, object: chrome)], timeout: 5), .completed, "Case B: Select should wake toolbar")
        Thread.sleep(forTimeInterval: 0.4)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed, "Case B: Back should hide toolbar")
        XCTAssertTrue(clock.exists, "Case B (Select -> Back): must NOT exit video")

        // Case C: Press Right (scrub/seek) -> toolbar opens with scrubber focus -> press Back -> must NOT exit!
        Thread.sleep(forTimeInterval: 0.5)
        XCUIRemote.shared.press(.right)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeVisible, object: chrome)], timeout: 5), .completed, "Case C: Right should wake toolbar")
        Thread.sleep(forTimeInterval: 0.4)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed, "Case C: Back should hide toolbar")
        XCTAssertTrue(clock.exists, "Case C (Right scrub -> Back): must NOT exit video")

        // Case D: Wake toolbar via Up, move focus onto 弹幕 button (Up again), then press Back -> must NOT exit!
        Thread.sleep(forTimeInterval: 0.5)
        XCUIRemote.shared.press(.up)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeVisible, object: chrome)], timeout: 5), .completed)
        Thread.sleep(forTimeInterval: 0.4)
        XCUIRemote.shared.press(.up)
        Thread.sleep(forTimeInterval: 0.3)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed, "Case D: Back from toolbar button should hide toolbar")
        XCTAssertTrue(clock.exists, "Case D (focused toolbar button -> Back): must NOT exit video")

        // Case E: Natural auto-hide test — wake toolbar via PlayPause (resume playing), let it stay open for 1s, press Back -> must NOT exit!
        // Then on pure video press Back -> MUST exit!
        Thread.sleep(forTimeInterval: 0.5)
        XCUIRemote.shared.press(.playPause)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeVisible, object: chrome)], timeout: 5), .completed)
        Thread.sleep(forTimeInterval: 1.0)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chromeHidden, object: chrome)], timeout: 5), .completed)
        XCTAssertTrue(clock.exists, "Case E (PlayPause -> 1s -> Back): must NOT exit video")

        // Final Back on pure video -> MUST exit player!
        Thread.sleep(forTimeInterval: 0.5)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 10), "Final Back on pure video must exit player")
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
