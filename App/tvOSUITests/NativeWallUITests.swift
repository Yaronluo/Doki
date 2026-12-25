import XCTest

@MainActor
final class NativeWallUITests: XCTestCase {
    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-clear-history", "--demo-dense-shelves", "--demo-dark"] + arguments
        app.launch(); app.activate()
        return app
    }
    private func expect(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let item = app.buttons[id]
        XCTAssertTrue(item.waitForExistence(timeout: 12), file: file, line: line)
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: item)
        let result = XCTWaiter.wait(for: [focused], timeout: 5)
        if result != .completed {
            capture("focus-failure-\(id)")
            print("FOCUSED_BUTTONS \(app.buttons.allElementsBoundByIndex.filter(\.hasFocus).map(\.identifier))")
        }
        XCTAssertEqual(result, .completed, "Expected \(id)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(item.frame.minX, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(item.frame.maxX, app.frame.maxX, file: file, line: line)
        XCTAssertGreaterThanOrEqual(item.frame.minY, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(item.frame.maxY, app.frame.maxY, file: file, line: line)
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testHeroLeftRightAndRapidSidebarBoundary() {
        checkHeroLeftRightAndRapidSidebarBoundary([])
    }
    func testReducedHeroLeftRightAndRapidSidebarBoundary() {
        checkHeroLeftRightAndRapidSidebarBoundary(["--demo-reduce-motion"])
    }
    private func checkHeroLeftRightAndRapidSidebarBoundary(_ arguments: [String]) {
        let app = launch(arguments)
        defer { app.terminate() }
        expect(app, "hero-primary")
        let dots = app.otherElements["hero-page"]
        XCTAssertTrue(dots.exists)
        let original = dots.value as? String
        XCUIRemote.shared.press(.left)
        expect(app, "hero-primary")
        XCTAssertNotEqual(dots.value as? String, original)
        capture("tv-hero-two-buttons-play-focus")
        // Right from hero-primary moves to the secondary "查看详细" pill; right at the
        // right edge of the hero action row advances the hero carousel back to original.
        XCUIRemote.shared.press(.right)
        expect(app, "hero-detail")
        capture("tv-hero-two-buttons-detail-focus")
        XCUIRemote.shared.press(.right)
        expect(app, "hero-detail")
        XCTAssertEqual(dots.value as? String, original)
        XCUIRemote.shared.press(.left)
        expect(app, "hero-primary")
        XCUIRemote.shared.press(.down)
        expect(app, "season-demo-subject-01")
        XCUIRemote.shared.press(.down); XCUIRemote.shared.press(.down)
        let bottom = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'today-' AND hasFocus == true")).firstMatch
        XCTAssertTrue(bottom.exists)
        let bottomID = bottom.identifier
        for _ in 0..<4 { XCUIRemote.shared.press(.left) }
        expect(app, "navigation-discover")
        capture("sidebar-rapid-left-stays-discover")
        for _ in 0..<4 { XCUIRemote.shared.press(.left) }
        expect(app, "navigation-discover")
        XCUIRemote.shared.press(.right)
        expect(app, bottomID)
        capture("sidebar-content-focus-restored")
    }

    /// Closing the rail from a deep discover shelf must not scroll up through
    /// the hero and back down. Screenshots are written to a fixed artifacts
    /// path for pixel/motion review (accessibility frames alone can miss springs).
    func testDiscoverSidebarCloseDoesNotJitterViewportThroughHero() {
        let app = launch()
        defer { app.terminate() }
        let artifactBase = ProcessInfo.processInfo.environment["DOKI_ARTIFACT_DIR"]
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("doki-wall-artifacts").path
        let repro = "\(artifactBase)/FOCUS-SIDEBAR-001/repro/frames"
        try? FileManager.default.removeItem(atPath: repro)
        try? FileManager.default.createDirectory(atPath: repro, withIntermediateDirectories: true)
        expect(app, "hero-primary")
        XCUIRemote.shared.press(.down)
        expect(app, "season-demo-subject-01")
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.down)
        let bottom = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'today-' AND hasFocus == true")).firstMatch
        XCTAssertTrue(bottom.waitForExistence(timeout: 5), "Need a deep shelf row before opening the rail")
        let posterID = bottom.identifier
        let before = bottom.frame
        for _ in 0..<4 { XCUIRemote.shared.press(.left) }
        expect(app, "navigation-discover")
        capture("sidebar-open-from-deep-shelf")
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: "\(repro)/00-open.png"))
        XCUIRemote.shared.press(.right)
        var focusedIDs: [String] = []
        var heroFrames = 0
        for index in 0..<30 {
            Thread.sleep(forTimeInterval: 0.03)
            let focused = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if focused.exists {
                focusedIDs.append(focused.identifier)
                if focused.identifier == "hero-primary" { heroFrames += 1 }
            }
            try? XCUIScreen.main.screenshot().pngRepresentation
                .write(to: URL(fileURLWithPath: String(format: "%@/close-%02d.png", repro, index)))
        }
        expect(app, posterID)
        capture("sidebar-close-deep-shelf-stable")
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: "\(repro)/99-settled.png"))
        let poster = app.buttons[posterID]
        let summary = "poster=\(posterID) beforeY=\(before.minY) afterY=\(poster.frame.minY) heroFrames=\(heroFrames) focused=\(focusedIDs)\n"
        try? summary.write(toFile: "\(repro)/summary.txt", atomically: true, encoding: .utf8)
        XCTAssertEqual(heroFrames, 0, "Sidebar close must not briefly focus the hero: \(focusedIDs)")
        XCTAssertEqual(focusedIDs.last, posterID,
                       "Focus must settle on the original shelf card: \(focusedIDs)")
        XCTAssertLessThan(abs(poster.frame.minY - before.minY), 48,
                          "Poster settled more than a spring settle away from its pre-rail position")
    }

    /// Sidebar tab switch must hand a usable focus to the new page. A stale
    /// return id from the previous page used to lock requestedID onto a missing
    /// cell, after which every remote press did nothing.
    func testSidebarTabSwitchRestoresContentFocus() {
        let app = launch()
        defer { app.terminate() }
        expect(app, "hero-primary")
        XCUIRemote.shared.press(.down)
        expect(app, "season-demo-subject-01")
        for _ in 0..<4 { XCUIRemote.shared.press(.left) }
        expect(app, "navigation-discover")
        let catalog = app.buttons["navigation-catalog"]
        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
        for _ in 0..<4 where !catalog.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(catalog.hasFocus, "Sidebar must reach 番剧库 before select")
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertFalse(app.buttons["navigation-catalog"].exists, "Selecting a tab must close the rail")
        let focused = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 8), "New page must own focus after the tab switch")
        let firstID = focused.identifier
        XCTAssertFalse(firstID.hasPrefix("navigation-"), "Focus must leave the rail: \(firstID)")
        capture("sidebar-tab-switch-catalog-focused")
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 0.35)
        let afterRight = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(afterRight.exists, "Right must still move focus on the new page")
        XCTAssertNotEqual(afterRight.identifier, firstID,
                          "Direction input must not be dead after a sidebar tab switch")
        capture("sidebar-tab-switch-catalog-moved")

        // Second hop: catalog → profile must also keep a live focus graph.
        for _ in 0..<8 where !app.buttons["navigation-catalog"].exists
            && !app.buttons["navigation-avatar"].hasFocus {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.2)
        }
        for _ in 0..<6 where !app.buttons["navigation-catalog"].exists {
            XCUIRemote.shared.press(.left)
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(app.buttons["navigation-catalog"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["navigation-library"].exists)
        let profile = app.buttons["navigation-profile"]
        for _ in 0..<4 where !profile.hasFocus {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(profile.hasFocus, "Sidebar must reach 我的")
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.8)
        let profileFocus = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(profileFocus.waitForExistence(timeout: 8), "我的 must own focus after the tab switch")
        XCTAssertFalse(profileFocus.identifier.hasPrefix("navigation-"))
        let profileID = profileFocus.identifier
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 0.35)
        let profileMoved = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(profileMoved.exists)
        XCTAssertNotEqual(profileMoved.identifier, profileID,
                          "我的 must accept direction input after arriving via the rail")
        capture("sidebar-tab-switch-library-moved")
    }

    func testHomePreviewReturnDotsAndPrimaryDetail() {
        let app = launch()
        defer { app.terminate() }
        expect(app, "hero-primary")
        XCUIRemote.shared.press(.left)
        expect(app, "hero-primary")
        XCTAssertFalse(app.buttons["navigation-discover"].isHittable)
        for _ in 0..<2 {
            XCUIRemote.shared.press(.down)
            expect(app, "season-demo-subject-01")
            capture("home-focused-poster-title-clearance")
            XCUIRemote.shared.press(.select)
            expect(app, "season-demo-subject-01")
            // ADR-106: Up at the first preview row keeps the preview open; the
            // preview is closed with Menu before the hero returns.
            XCUIRemote.shared.press(.up)
            expect(app, "season-demo-subject-01")
            XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].exists)
            XCUIRemote.shared.press(.menu)
            // Menu closes the preview and keeps the current shelf card focused.
            expect(app, "season-demo-subject-01")
            XCUIRemote.shared.press(.up)
            expect(app, "hero-primary")
            XCTAssertTrue(app.otherElements["hero-page"].exists)
            capture("home-dots-after-preview-return")
        }
        XCUIRemote.shared.press(.right)
        expect(app, "hero-detail")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        capture("home-primary-opens-detail")
        XCUIRemote.shared.press(.menu)
        expect(app, "hero-detail")
    }

    func testHorizontalPagingAndRapidVerticalReversals() {
        let app = launch()
        defer { app.terminate() }
        expect(app, "hero-primary")
        XCUIRemote.shared.press(.down)
        for _ in 0..<7 { XCUIRemote.shared.press(.right) }
        expect(app, "season-demo-subject-08")
        capture("wall-horizontal-edge")
        XCUIRemote.shared.press(.down)
        expect(app, "season-demo-subject-12")
        XCUIRemote.shared.press(.up)
        expect(app, "season-demo-subject-06")
        for _ in 0..<5 { XCUIRemote.shared.press(.left) }
        expect(app, "season-demo-subject-01")
        for _ in 0..<4 {
            XCUIRemote.shared.press(.down); XCUIRemote.shared.press(.down)
            XCUIRemote.shared.press(.up); XCUIRemote.shared.press(.up)
        }
        expect(app, "season-demo-subject-01")
        XCUIRemote.shared.press(.select)
        for _ in 0..<3 {
            XCUIRemote.shared.press(.down); XCUIRemote.shared.press(.up)
        }
        expect(app, "season-demo-subject-01")
        capture("wall-rapid-preview-reversal")
    }

    func testSidebarAndTabSwitchRestoreCurrentRootFocus() {
        let app = launch(["--demo-clear-history"])
        defer { app.terminate() }
        expect(app, "hero-primary")
        XCUIRemote.shared.press(.down)
        for _ in 0..<7 { XCUIRemote.shared.press(.right) }
        expect(app, "season-demo-subject-08")
        XCUIRemote.shared.press(.up)
        expect(app, "hero-primary")
        XCUIRemote.shared.press(.up)
        expect(app, "navigation-discover")
        XCUIRemote.shared.press(.right)
        expect(app, "hero-primary")
        XCUIRemote.shared.press(.up)
        expect(app, "navigation-discover")
        // Rail order: 搜索, 发现, 番剧库, 追番, 日历, 我的, ─, 设置
        XCUIRemote.shared.press(.down); XCUIRemote.shared.press(.down); XCUIRemote.shared.press(.down)
        expect(app, "navigation-calendar")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["放送日历"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.up)
        expect(app, "navigation-calendar")
        for _ in 0..<5 where !app.buttons["navigation-discover"].hasFocus { XCUIRemote.shared.press(.up) }
        expect(app, "navigation-discover")
        XCUIRemote.shared.press(.select)
        expect(app, "hero-primary")
        capture("wall-tab-return-to-root-control")
    }

    func testDetailReturnRestoresHorizontallyScrolledCard() {
        let app = launch()
        defer { app.terminate() }
        expect(app, "hero-primary")
        XCUIRemote.shared.press(.down)
        for _ in 0..<7 { XCUIRemote.shared.press(.right) }
        expect(app, "season-demo-subject-08")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        expect(app, "season-demo-subject-08")
        capture("wall-detail-return-at-horizontal-edge")
    }

    func testLightReducedMotionAndTransparencyKeepFocus() {
        let app = launch(["--demo-light", "--demo-reduce-motion", "--demo-reduce-transparency"])
        defer { app.terminate() }
        expect(app, "hero-primary")
        XCUIRemote.shared.press(.down); XCUIRemote.shared.press(.right)
        expect(app, "season-demo-subject-02")
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.down)
        expect(app, "season-demo-subject-10")
        XCUIRemote.shared.press(.up)
        expect(app, "season-demo-subject-02")
        capture("wall-light-reduced-preview")
        XCUIRemote.shared.press(.up)
        expect(app, "hero-primary")
        XCUIRemote.shared.press(.up)
        expect(app, "navigation-discover")
        capture("wall-light-reduced-sidebar")
    }

    func testNativeAppearancePickerReturnsToItsRow() {
        let app = launch(["--demo-tab", "settings"])
        defer { app.terminate() }
        let row = app.buttons["settings-row-外观"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        for _ in 0..<10 where !row.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(row.hasFocus)
        XCUIRemote.shared.press(.select)
        let light = app.buttons["appearance-light"]
        XCTAssertTrue(light.waitForExistence(timeout: 6))
        for _ in 0..<6 where !light.hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(light.hasFocus)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.menu)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 6), .completed,
                       "The appearance page must return focus to its row")
        capture("settings-appearance-return")
    }

    func testNativePosterContextMenuReturnsToItsCard() {
        let app = launch(["--demo-tab", "library", "--demo-clear-history"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["library-filter-all"].waitForExistence(timeout: 12))
        // The redesigned page opens on its first poster.
        let focusedCard = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'library-demo-' AND hasFocus == true")
        ).firstMatch
        XCTAssertTrue(focusedCard.waitForExistence(timeout: 6))
        let cardID = focusedCard.identifier
        XCUIRemote.shared.press(.select, forDuration: 1)
        XCTAssertTrue(app.buttons.matching(identifier: "查看详情").firstMatch.waitForExistence(timeout: 6))
        capture("wall-native-poster-context-menu")
        XCUIRemote.shared.press(.menu)
        expect(app, cardID)
    }

    /// Closing the sidebar from a state where the collapsed avatar chip is hidden
    /// (Discover's Continue Watching shelf and Poster Preview mode) must still
    /// animate out smoothly instead of vanishing on frame 1.
    func testHiddenAvatarSidebarCloseAnimatesSmoothly() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dense-shelves", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }

        expect(app, "hero-primary")
        XCTAssertTrue(app.staticTexts["继续观看"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.down)
        let continueCard = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'continue-' AND hasFocus == true")
        ).firstMatch
        XCTAssertTrue(continueCard.waitForExistence(timeout: 6), "Down from hero must focus continue watching")
        let continueID = continueCard.identifier
        XCTAssertFalse(app.buttons["navigation-avatar"].exists, "Avatar chip must be hidden while browsing shelves")
        Thread.sleep(forTimeInterval: 0.65)
        let preOpenImage = XCUIScreen.main.screenshot().image

        XCUIRemote.shared.press(.left)
        expect(app, "navigation-discover")
        XCUIRemote.shared.press(.down)
        expect(app, "navigation-catalog")
        Thread.sleep(forTimeInterval: 0.60)
        capture("hidden-avatar-sidebar-open")
        let openImage = XCUIScreen.main.screenshot().image

        XCUIRemote.shared.press(.right, forDuration: 0.01)
        var closeTransitionFrames: [UIImage] = []
        for index in 0..<5 {
            closeTransitionFrames.append(XCUIScreen.main.screenshot().image)
            if index < 4 { Thread.sleep(forTimeInterval: 0.02) }
        }
        Thread.sleep(forTimeInterval: 0.80)
        let settledImage = XCUIScreen.main.screenshot().image
        capture("hidden-avatar-sidebar-closed")

        XCTAssertFalse(app.buttons["navigation-discover"].exists)
        XCTAssertFalse(app.buttons["navigation-avatar"].exists)
        expect(app, continueID)

        let openDiff = Self.meanSidebarRegionDiff(openImage, settledImage)
        let transitionDiffs = closeTransitionFrames.map { Self.meanSidebarRegionDiff($0, settledImage) }
        let settledDrift = Self.meanSidebarRegionDiff(preOpenImage, settledImage)
        print("HIDDEN_SIDEBAR_MOTION openDiff=\(openDiff) transitionDiffs=\(transitionDiffs) settledDrift=\(settledDrift)")
        XCTAssertGreaterThan(openDiff, 10, "Open sidebar must be visually distinct from closed state")
        XCTAssertLessThan(settledDrift, 1.5, "Closed sidebar must settle back cleanly")

        // Verify poster preview mode also animates sidebar close and preserves preview/focus.
        XCUIRemote.shared.press(.down)
        let poster = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'season-' AND hasFocus == true")
        ).firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 6))
        let posterID = poster.identifier
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["navigation-avatar"].exists)
        Thread.sleep(forTimeInterval: 0.65)
        let previewPreOpen = XCUIScreen.main.screenshot().image

        XCUIRemote.shared.press(.left)
        expect(app, "navigation-discover")
        Thread.sleep(forTimeInterval: 0.60)
        capture("preview-sidebar-open")
        let previewOpen = XCUIScreen.main.screenshot().image

        XCUIRemote.shared.press(.right, forDuration: 0.01)
        var previewTransitionFrames: [UIImage] = []
        for index in 0..<5 {
            previewTransitionFrames.append(XCUIScreen.main.screenshot().image)
            if index < 4 { Thread.sleep(forTimeInterval: 0.02) }
        }
        Thread.sleep(forTimeInterval: 0.80)
        let previewSettled = XCUIScreen.main.screenshot().image
        capture("preview-sidebar-closed")

        XCTAssertFalse(app.buttons["navigation-discover"].exists)
        XCTAssertFalse(app.buttons["navigation-avatar"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["shelf-preview"].firstMatch.exists)
        expect(app, posterID)

        let previewOpenDiff = Self.meanSidebarRegionDiff(previewOpen, previewSettled)
        let previewTransitions = previewTransitionFrames.map { Self.meanSidebarRegionDiff($0, previewSettled) }
        let previewSettledDrift = Self.meanSidebarRegionDiff(previewPreOpen, previewSettled)
        print("PREVIEW_SIDEBAR_MOTION openDiff=\(previewOpenDiff) transitionDiffs=\(previewTransitions) settledDrift=\(previewSettledDrift)")
        XCTAssertGreaterThan(previewOpenDiff, 10)
        XCTAssertLessThan(previewSettledDrift, 1.5)
    }

    private static func meanSidebarRegionDiff(_ lhs: UIImage, _ rhs: UIImage) -> Double {
        guard let cgA = lhs.cgImage, let cgB = rhs.cgImage else { return 0 }
        let cropRect = CGRect(
            x: Int(Double(cgA.width) * 0.025),
            y: Int(Double(cgA.height) * 0.035),
            width: Int(Double(cgA.width) * 0.19),
            height: Int(Double(cgA.height) * 0.56)
        )
        guard let cropA = cgA.cropping(to: cropRect),
              let cropB = cgB.cropping(to: cropRect) else { return 0 }
        let width = 64
        let height = 96
        let bytesPerRow = width * 4
        var bufA = [UInt8](repeating: 0, count: height * bytesPerRow)
        var bufB = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctxA = CGContext(data: &bufA, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo),
              let ctxB = CGContext(data: &bufB, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo) else { return 0 }
        ctxA.draw(cropA, in: CGRect(x: 0, y: 0, width: width, height: height))
        ctxB.draw(cropB, in: CGRect(x: 0, y: 0, width: width, height: height))
        var total = 0
        let count = width * height * 3
        for pixel in 0..<(width * height) {
            let offset = pixel * 4
            total += abs(Int(bufA[offset]) - Int(bufB[offset]))
            total += abs(Int(bufA[offset + 1]) - Int(bufB[offset + 1]))
            total += abs(Int(bufA[offset + 2]) - Int(bufB[offset + 2]))
        }
        return Double(total) / Double(max(1, count))
    }
}
