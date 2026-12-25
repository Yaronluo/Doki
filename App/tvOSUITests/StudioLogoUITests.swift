import XCTest

/// Opt-in real-network Apple TV studio-page captures. Mirrors the iPhone
/// `testLiveStudioProfileShowsHighResolutionLogo` evidence so the tvOS hero
/// logo is checked against actual TMDB/Bangumi data instead of fixtures.
/// Run with `DOKI_LIVE_UI=1`.
@MainActor
final class StudioLogoUITests: XCTestCase {
    private func capture(_ name: String) {
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }

    func testLiveStudioProfileShowsHighResolutionLogo() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1",
            "Opt-in real Bangumi/TMDB studio logos"
        )

        let studios: [(id: String, name: String, dark: Bool, shot: String)] = [
            ("2481", "京都动画", true, "tv-live-studio-kyoani-tmdb-dark"),
            ("7357", "MAPPA", true, "tv-live-studio-mappa-relay-dark"),
            ("2481", "京都动画", false, "tv-live-studio-kyoani-tmdb-light"),
            ("1307", "集英社", false, "tv-live-studio-shueisha-light")
        ]

        for studio in studios {
            let app = XCUIApplication()
            app.launchArguments = [
                "--demo-studio", studio.id,
                "--demo-studio-name", studio.name,
                studio.dark ? "--demo-dark" : "--demo-light"
            ]
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            // Keep the provisioned relay/TMDB config so the company search is
            // a real request instead of the stubbed in-memory services.
            app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
            app.launch()
            app.activate()
            defer { app.terminate() }

            let root = app.descendants(matching: .any)["studio-profile-root"]
            XCTAssertTrue(
                root.waitForExistence(timeout: 40),
                "\(studio.name) studio page; hierarchy=\(app.debugDescription.prefix(2500))"
            )
            // Let the hero logo request, TMDB company search, and processing
            // settle before the evidence shot.
            sleep(3)
            capture(studio.shot)
        }
    }
}
