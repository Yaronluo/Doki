import XCTest

/// Captures Apple TV home with Doki focused so static Top Shelf can be verified.
final class BrandTopShelfUITests: XCTestCase {
    func testCaptureHomeTopShelfWithDokiFocused() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-fixtures", "--demo-skip-splash"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 25))
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))

        let artifactBase = ProcessInfo.processInfo.environment["DOKI_ARTIFACT_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("doki-topshelf-artifacts", isDirectory: true)
        let artifactDir = artifactBase.appendingPathComponent("APP-BRAND-009", isDirectory: true)
        try FileManager.default.createDirectory(at: artifactDir, withIntermediateDirectories: true)

        let inAppShot = XCUIScreen.main.screenshot()
        try inAppShot.pngRepresentation.write(to: artifactDir.appendingPathComponent("inapp-discovery-orb.png"))

        XCUIRemote.shared.press(.menu)
        RunLoop.current.run(until: Date().addingTimeInterval(2.2))

        // Dock order observed: Settings (1) | PreviewShell (2) | Doki (3)
        XCUIRemote.shared.press(.left)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCUIRemote.shared.press(.left)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCUIRemote.shared.press(.right)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCUIRemote.shared.press(.right)
        RunLoop.current.run(until: Date().addingTimeInterval(2.0))

        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "homescreen-topshelf-focused"
        attachment.lifetime = .keepAlways
        add(attachment)

        let out = artifactDir.appendingPathComponent("homescreen-topshelf-focused.png")
        try shot.pngRepresentation.write(to: out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
    }
}
