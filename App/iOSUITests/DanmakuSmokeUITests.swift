import XCTest

final class DanmakuSmokeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testDemoPlayerShowsDanmakuOverlayAndNativeMenu() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--demo-skip-auth",
            "--demo-dark",
            "--demo-fixtures",
            "--demo-enable-danmaku",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "1",
            "--demo-start-at", "2",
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

        let root = app.descendants(matching: .any)["ios-player-root"]
        let danmakuMenu = app.buttons["ios-player-danmaku-menu"]
        XCTAssertTrue(
            root.waitForExistence(timeout: 25) || danmakuMenu.waitForExistence(timeout: 8),
            "player should open with danmaku menu"
        )
        if !danmakuMenu.waitForExistence(timeout: 3) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(danmakuMenu.waitForExistence(timeout: 8), "danmaku menu control should be visible")
        XCTAssertFalse(
            app.descendants(matching: .any)["ios-player-send-danmaku"].exists,
            "send-danmaku button must stay removed"
        )

        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "ios-danmaku-demo"
        attachment.lifetime = .keepAlways
        add(attachment)

        danmakuMenu.tap()
        let toggleAction = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "启用弹幕")).firstMatch
        let presetAction = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "一键预设")).firstMatch
        XCTAssertTrue(
            toggleAction.waitForExistence(timeout: 5) && presetAction.exists,
            "compact native danmaku menu should open with core controls"
        )
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "弹幕详细设置")).firstMatch.exists,
            "legacy full-screen danmaku sheet entry must be removed"
        )
        let menuShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        menuShot.name = "ios-danmaku-native-menu"
        menuShot.lifetime = .keepAlways
        add(menuShot)

        // Scroll down inside the native UIMenu to verify inline input action is reachable.
        let menuCollection = app.collectionViews.firstMatch
        if menuCollection.waitForExistence(timeout: 2) {
            for _ in 0..<3 where !app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "添加屏蔽词")).firstMatch.exists {
                menuCollection.swipeUp()
            }
        }
        let blockAction = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "添加屏蔽词")).firstMatch
        XCTAssertTrue(blockAction.waitForExistence(timeout: 4), "scrolled native danmaku menu should expose inline block-keyword action")
        let scrolledShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        scrolledShot.name = "ios-danmaku-native-menu-bottom"
        scrolledShot.lifetime = .keepAlways
        add(scrolledShot)
    }

    @MainActor
    func testDanmakuOpacityTwentyFivePercentDoesNotSnapBack() throws {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-tab", "settings",
            "--demo-danmaku-opacity", "0.25",
        ]
        app.launch()

        let row = app.buttons["settings-danmaku"].exists
            ? app.buttons["settings-danmaku"]
            : app.descendants(matching: .any)["settings-danmaku"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
        row.tap()
        let minimum = app.staticTexts["不透明度：25%"]
        if !minimum.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(minimum.waitForExistence(timeout: 6), app.debugDescription)
        let settingsShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        settingsShot.name = "ios-danmaku-opacity-25-settings"
        settingsShot.lifetime = .keepAlways
        add(settingsShot)

        app.terminate()
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-dark", "--demo-enable-danmaku",
            "--demo-danmaku-opacity", "0.25",
            "--demo-route", "player", "--demo-subject", "demo-subject-01",
            "--demo-episode", "1", "--demo-start-at", "2",
        ]
        app.launch()
        let root = app.descendants(matching: .any)["ios-player-root"]
        XCTAssertTrue(root.waitForExistence(timeout: 25), "player should open for opacity review")
        Thread.sleep(forTimeInterval: 6)
        let playerShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        playerShot.name = "ios-danmaku-opacity-25-player"
        playerShot.lifetime = .keepAlways
        add(playerShot)
    }
}
