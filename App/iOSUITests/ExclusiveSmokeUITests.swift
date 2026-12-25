import XCTest

final class ExclusiveSmokeUITests: XCTestCase {
    @MainActor
    func testOfflinePacksEntryInstallAndPlay() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["--demo-fixtures", "--demo-skip-auth", "--demo-enable-danmaku"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()

        let discover = app.descendants(matching: .any)["discover-root"]
        XCTAssertTrue(discover.waitForExistence(timeout: 12), "discover should appear")

        let myTab = app.tabBars.firstMatch.buttons["我的"]
        XCTAssertTrue(myTab.waitForExistence(timeout: 5), "My Doki tab")
        myTab.tap()

        let settingsButton = app.descendants(matching: .any)["ios-open-settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 6), "settings gear")
        settingsButton.tap()

        let settings = app.descendants(matching: .any)["settings-root"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8), "settings root")

        let offline = app.descendants(matching: .any)["settings-offline"]
        for _ in 0..<4 where !offline.exists {
            settings.swipeUp()
        }
        XCTAssertTrue(offline.waitForExistence(timeout: 6), "offline entry")
        offline.tap()

        let root = app.descendants(matching: .any)["offline-packs-root"]
        XCTAssertTrue(root.waitForExistence(timeout: 8), "offline packs page")

        let install = app.descendants(matching: .any)["offline-install-demo"]
        XCTAssertTrue(install.waitForExistence(timeout: 4), "install button")
        install.tap()

        let play = app.buttons["offline-play-offline-demo-ep-01"]
        XCTAssertTrue(play.waitForExistence(timeout: 10), "play installed pack")

        let listShot = XCTAttachment(screenshot: app.screenshot())
        listShot.name = "ios-offline-packs"
        listShot.lifetime = .keepAlways
        add(listShot)

        play.tap()

        let playerRoot = app.descendants(matching: .any)["ios-player-root"]
        XCTAssertTrue(playerRoot.waitForExistence(timeout: 15), "offline play must dismiss settings sheet and open IOSPlayerScreen")

        let sourceBtn = app.buttons["ios-player-source-menu"]
        XCTAssertTrue(sourceBtn.waitForExistence(timeout: 8), "source menu button must exist")
        XCTAssertLessThanOrEqual(sourceBtn.frame.height, 48, "IOSGlassMenuButton must remain compact (no 500pt stretch)")

        let danmakuBtn = app.buttons["ios-player-danmaku-menu"]
        XCTAssertTrue(danmakuBtn.waitForExistence(timeout: 6), "danmaku menu button must exist")
        XCTAssertLessThanOrEqual(danmakuBtn.frame.height, 48, "danmaku menu button must remain compact")

        sleep(2)
        let playShot = XCTAttachment(screenshot: app.screenshot())
        playShot.name = "ios-offline-playback"
        playShot.lifetime = .keepAlways
        add(playShot)
    }
}
