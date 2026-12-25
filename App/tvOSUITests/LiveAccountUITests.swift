import XCTest

/// Read-only UI walkthrough using the tvOS Simulator's signed-in Bangumi
/// Keychain session (`DOKI_LIVE_ACCOUNT=1`). Never clicks follow, episode
/// watch toggles, logout, or sync mutations.
@MainActor
final class LiveAccountUITests: XCTestCase {
    private func requireLiveAccount() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["DOKI_LIVE_ACCOUNT"] == "1",
            "Opt-in live signed-in Bangumi UI walkthrough"
        )
    }

    private func launch(tab: String, dark: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [dark ? "--demo-dark" : "--demo-light", "--demo-tab", tab]
        app.launch(); app.activate()
        return app
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func focus(_ app: XCUIApplication, _ target: XCUIElement, direction: XCUIRemote.Button, steps: Int = 10) {
        for _ in 0..<steps {
            if target.hasFocus { return }
            XCUIRemote.shared.press(direction)
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    func testLiveSignedInDiscoverShowsPersonalShelves() throws {
        try requireLiveAccount()
        continueAfterFailure = false
        let app = launch(tab: "discover", dark: true)
        defer { app.terminate() }

        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 30),
                      "Signed-in discover must enter Discover page without blocking on auth")
        Thread.sleep(forTimeInterval: 3.0)
        capture("live-account-discover-top")

        let genericHeaders: Set<String> = [
            "discovery-header-season",
            "discovery-header-season-0",
            "discovery-header-today",
            "discovery-header-popular",
            "discovery-header-classics",
            "discovery-header-overlooked"
        ]
        var foundPersonalHeader = false
        let deadline = Date().addingTimeInterval(90)
        var downs = 0
        while Date() < deadline {
            let headers = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-header-'"))
            if headers.allElementsBoundByIndex.contains(where: { !genericHeaders.contains($0.identifier) }) {
                foundPersonalHeader = true
                break
            }
            if downs < 14 {
                XCUIRemote.shared.press(.down)
                downs += 1
            }
            Thread.sleep(forTimeInterval: 1.5)
        }
        Thread.sleep(forTimeInterval: 2.0)
        capture("live-account-discover-personal")
        XCTAssertTrue(foundPersonalHeader, "Signed-in discover must render at least one personal shelf header")
    }

    func testLiveSignedInLibraryAndDetailShowRealCollectionsReadOnly() throws {
        try requireLiveAccount()
        continueAfterFailure = false
        let app = launch(tab: "library", dark: true)
        defer { app.terminate() }

        let watching = app.buttons["library-filter-watching"]
        XCTAssertTrue(watching.waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 3.0)
        capture("live-account-library-watching")

        let all = app.buttons["library-filter-all"]
        focus(app, all, direction: .up, steps: 6)
        focus(app, all, direction: .left, steps: 6)
        if all.hasFocus {
            XCUIRemote.shared.press(.select)
            Thread.sleep(forTimeInterval: 1.5)
        }
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library-bgm-'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "Signed-in library must display real Bangumi collections")
        capture("live-account-library-all")

        for _ in 0..<4 where !app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library-bgm-' AND hasFocus == true")).firstMatch.exists {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["profile-preview-stage"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        capture("live-account-library-preview")

        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 2.0)
        capture("live-account-detail")
    }

    func testLiveSignedInProfileAccountManagementAndHistoryReadOnly() throws {
        try requireLiveAccount()
        continueAfterFailure = false
        let app = launch(tab: "profile", dark: false)
        defer { app.terminate() }

        let identity = app.buttons["profile-identity"]
        XCTAssertTrue(identity.waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 3.0)
        capture("live-account-profile-light")

        focus(app, identity, direction: .up, steps: 6)
        focus(app, identity, direction: .left, steps: 6)
        XCTAssertTrue(identity.hasFocus, "profile-identity should receive focus")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["auth-logout"].waitForExistence(timeout: 15),
                      "Selecting profile-identity while signed in must open BangumiAccountManagementView")
        Thread.sleep(forTimeInterval: 1.0)
        capture("live-account-bangumi-manage-light")

        // Back to profile without touching auth-logout, then open playback history.
        XCUIRemote.shared.press(.menu)
        let history = app.buttons["profile-history"]
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        focus(app, history, direction: .right, steps: 4)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["播放历史"].waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1.5)
        capture("live-account-history-light")
    }
}
