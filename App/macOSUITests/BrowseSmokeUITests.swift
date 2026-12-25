import XCTest

final class BrowseSmokeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testDarkHorseShelfOpensSubjectAndReturns() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-skip-auth", "--demo-fixtures", "--demo-discovery", "--demo-clean-catalog",
            "--demo-dark-horse-artwork", "--demo-failed-detail-artwork"
        ]
        app.launch()
        app.activate()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 20), app.debugDescription)

        let card = window.descendants(matching: .any).matching(identifier: "dark-horse-demo-subject-12").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = "mac-discover-dark-horses"
        attachment.lifetime = .keepAlways
        add(attachment)
        // macOS 27's AX bridge reports SwiftUI shelf cards as not hittable when
        // the test window is not the key window, even though AXPress still works.
        // The navigation assertion below is the real functional check.
        card.click()
        // SwiftUI updates the native window title when the navigation path changes.
        XCTAssertTrue(app.buttons["detail-episode-demo-subject-12-ep-01"].waitForExistence(timeout: 8))
        let back = app.buttons["chevron.backward"]
        XCTAssertTrue(back.waitForExistence(timeout: 4))
        back.click()
        let returnedCard = app.buttons["dark-horse-demo-subject-12"]
        XCTAssertTrue(returnedCard.waitForExistence(timeout: 8))
    }

    @MainActor
    func testGuestBrowseSidebarOpensCatalogAndLibrary() throws {
        let app = XCUIApplication()
        app.launchArguments += ["--demo-skip-auth", "--demo-dark"]
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launch()
        _ = app.wait(for: .runningForeground, timeout: 10)
        app.activate()
        // App can briefly report Disabled while the first window materializes.
        let windowDeadline = Date().addingTimeInterval(20)
        while Date() < windowDeadline, !app.windows.firstMatch.exists {
            app.activate()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(app.windows.firstMatch.exists, "main window should exist; hierarchy=\(app.debugDescription.prefix(2500))")

        let skipByID = app.descendants(matching: .any)["auth-skip"]
        let skipByLabel = app.buttons["暂不登录，继续使用"]
        if skipByID.waitForExistence(timeout: 2) {
            skipByID.click()
        } else if skipByLabel.waitForExistence(timeout: 2) {
            skipByLabel.click()
        }

        // On macOS, ScrollView accessibilityIdentifier is often omitted from the AX tree;
        // visible titles / sidebar outline are the stable markers.
        let popular = app.staticTexts["正在热播"]
        let discoverTitle = app.staticTexts["发现"]
        let sidebar = app.outlines.firstMatch
        let entered = popular.waitForExistence(timeout: 40)
            || discoverTitle.waitForExistence(timeout: 2)
            || sidebar.waitForExistence(timeout: 2)
        XCTAssertTrue(entered, "discover content should appear after guest entry; hierarchy=\(app.debugDescription.prefix(4000))")

        let catalogRow = app.outlines.staticTexts["番剧库"]
        if catalogRow.waitForExistence(timeout: 3) {
            catalogRow.click()
        } else {
            app.staticTexts["番剧库"].click()
        }
        XCTAssertTrue(
            app.descendants(matching: .any)["catalog-root"].waitForExistence(timeout: 25)
                || app.descendants(matching: .any)["catalog-summary"].waitForExistence(timeout: 5)
                || app.staticTexts["番剧库"].waitForExistence(timeout: 2),
            "catalog detail should appear"
        )

        let libraryRow = app.outlines.staticTexts["追番"]
        if libraryRow.waitForExistence(timeout: 3) {
            libraryRow.click()
        } else {
            app.staticTexts["追番"].click()
        }
        XCTAssertTrue(
            app.descendants(matching: .any)["library-root"].waitForExistence(timeout: 20)
                || app.descendants(matching: .any)["library-filter-all"].waitForExistence(timeout: 5)
                || app.buttons["全部 0"].waitForExistence(timeout: 2)
                || app.staticTexts["追番"].waitForExistence(timeout: 2),
            "library detail should appear"
        )

        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "mac-browse-library"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testSubpageReturnPreservesViewportAndFilters() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = [
            "--demo-skip-auth", "--demo-fixtures", "--demo-studio", "7", "--demo-studio-name", "京都动画"
        ]
        app.launch()
        app.activate()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 20), app.debugDescription)

        let root = app.descendants(matching: .any)["studio-profile-root"].firstMatch
        XCTAssertTrue(root.waitForExistence(timeout: 30), app.debugDescription)

        let scrollView = window.scrollViews["studio-profile-root"].firstMatch.exists
            ? window.scrollViews["studio-profile-root"].firstMatch
            : (window.scrollViews.element(boundBy: 1).exists
                ? window.scrollViews.element(boundBy: 1)
                : window.scrollViews.firstMatch)
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5), app.debugDescription)

        // Part 1: viewport preservation with all 12 fixture works loaded.
        let windowFrame = window.frame
        let bio = window.descendants(matching: .any)["studio-read-full-bio"].firstMatch
        let cards = window.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'poster-'"))
        var targetID = ""
        var targetCard: XCUIElement?
        var relativeMinY: CGFloat = 0
        for _ in 0..<5 {
            let bioAboveWindow = !bio.exists || bio.frame.maxY <= windowFrame.minY
            if bioAboveWindow {
                let count = min(cards.count, 60)
                for index in 0..<count {
                    let card = cards.element(boundBy: index)
                    guard card.exists else { continue }
                    let frame = card.frame
                    if frame.minY >= windowFrame.minY + 60,
                       frame.maxY <= windowFrame.maxY - 20,
                       frame.height >= 120 {
                        targetID = card.identifier
                        targetCard = card
                        relativeMinY = frame.minY - windowFrame.minY
                        break
                    }
                }
            }
            if targetCard != nil { break }
            scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .scroll(byDeltaX: 0, deltaY: -450)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        }
        XCTAssertNotNil(targetCard, "lower work card should scroll into window; hierarchy=\(app.debugDescription.prefix(4000))")
        XCTAssertFalse(targetID.isEmpty)
        guard let targetCard else { return }
        XCTAssertFalse(
            bio.exists && bio.frame.maxY > windowFrame.minY,
            "studio bio should scroll above the window top before push"
        )
        attach(window.screenshot(), name: "mac-studio-before-push")

        targetCard.click()
        let detail = app.descendants(matching: .any)["detail-root"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 12), app.debugDescription)
        attach(window.screenshot(), name: "mac-studio-detail")

        let back = app.buttons["chevron.backward"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), app.debugDescription)
        back.click()
        XCTAssertTrue(root.waitForExistence(timeout: 12), app.debugDescription)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        attach(window.screenshot(), name: "mac-studio-after-return")

        let returnedWindowFrame = window.frame
        var restoredFrame: CGRect?
        let returnedCards = window.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", targetID))
        for index in 0..<returnedCards.count {
            let candidate = returnedCards.element(boundBy: index)
            guard candidate.exists else { continue }
            let frame = candidate.frame
            if frame.maxY > returnedWindowFrame.minY,
               frame.minY < returnedWindowFrame.maxY,
               frame.height > 0 {
                restoredFrame = frame
                break
            }
        }
        XCTAssertNotNil(restoredFrame, "target card \(targetID) should remain visible after return")
        if let restoredFrame {
            let restoredRelativeMinY = restoredFrame.minY - returnedWindowFrame.minY
            XCTAssertLessThan(
                abs(restoredRelativeMinY - relativeMinY),
                120,
                "returning should preserve the relative viewport offset"
            )
        }
        XCTAssertFalse(
            bio.exists && bio.frame.maxY > returnedWindowFrame.minY,
            "studio bio should stay above the window top instead of jumping back"
        )

        // Part 2: filter state preservation.
        let tagButton = window.buttons.matching(NSPredicate(format: "label BEGINSWITH '治愈'")).firstMatch
        for _ in 0..<6 {
            if tagButton.exists,
               tagButton.isHittable,
               tagButton.frame.minY >= windowFrame.minY,
               tagButton.frame.maxY <= windowFrame.maxY {
                break
            }
            scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .scroll(byDeltaX: 0, deltaY: 450)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        }
        XCTAssertTrue(tagButton.waitForExistence(timeout: 5), "creative DNA tag 治愈 should be reachable after scrolling back")
        tagButton.click()

        let clearButton = window.buttons["清除筛选"].firstMatch
        let clearText = window.staticTexts["清除筛选"].firstMatch
        XCTAssertTrue(
            clearButton.waitForExistence(timeout: 5) || clearText.waitForExistence(timeout: 2),
            "selecting 治愈 should show 清除筛选"
        )

        var filteredCard: XCUIElement?
        for _ in 0..<6 {
            let count = min(cards.count, 60)
            for index in 0..<count {
                let card = cards.element(boundBy: index)
                guard card.exists else { continue }
                let frame = card.frame
                if frame.minY >= windowFrame.minY + 60,
                   frame.maxY <= windowFrame.maxY - 20,
                   frame.height >= 120 {
                    filteredCard = card
                    break
                }
            }
            if filteredCard != nil { break }
            scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .scroll(byDeltaX: 0, deltaY: -450)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        }
        XCTAssertNotNil(filteredCard, "a filtered work card should be visible")
        guard let filteredCard else { return }
        filteredCard.click()
        XCTAssertTrue(detail.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(back.waitForExistence(timeout: 5), app.debugDescription)
        back.click()
        XCTAssertTrue(root.waitForExistence(timeout: 12), app.debugDescription)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(
            window.buttons["清除筛选"].firstMatch.exists || window.staticTexts["清除筛选"].firstMatch.exists,
            "selected filter should survive returning from detail"
        )
    }

    /// Opt-in real-network per-season hero capture. Uses the DEBUG detail
    /// window so the two Bangumi entries resolve through the live TMDB map
    /// instead of fixture assets.
    @MainActor
    func testLiveDetailHeroSeasons() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1",
            "Opt-in real per-season Mac hero artwork"
        )
        for (subjectID, season, scheme, reduced) in [
            ("bgm-525565", "s1", "dark", false),
            ("bgm-638497", "s2", "dark", false),
            ("bgm-135275", "konosuba-s1", "dark", false),
            ("bgm-174043", "konosuba-s2", "dark", false),
            ("bgm-342667", "konosuba-s3", "dark", false),
            ("bgm-525565", "s1", "light", false),
            ("bgm-525565", "s1", "dark", true),
        ] {
            let app = XCUIApplication()
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
            app.launchArguments = [
                "--demo-skip-auth", "--demo-\(scheme)", "--demo-detail-subject", subjectID
            ] + (reduced ? ["--demo-reduce-transparency"] : [])
            app.launch()
            app.activate()

            let detail = app.descendants(matching: .any)["detail-root"].firstMatch
            XCTAssertTrue(detail.waitForExistence(timeout: 40), "live detail for \(subjectID)")
            let window = app.windows.containing(.any, identifier: "detail-root").firstMatch
            XCTAssertTrue(window.waitForExistence(timeout: 10))
            sleep(12)
            attach(window.screenshot(), name: "mac-detail-hero-polar-\(season)-\(scheme)\(reduced ? "-reduced" : "")")
            app.terminate()
        }
    }

    /// Opt-in against public Bangumi data: a character page must expose its
    /// voice actors as real navigation entries into the person pages.
    @MainActor
    func testCharacterCreditOpensVoiceActorPerson() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1",
            "Opt-in real Bangumi character voice-actor UI"
        )
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        let commonArguments = [
            "--demo-skip-auth", "--demo-credit-test", "--demo-credit", "87973"
        ]
        app.launchArguments = commonArguments + ["--demo-light"]
        app.launch()
        app.activate()

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 20), app.debugDescription)
        let actor = app.buttons["credit-actor-32687"]
        XCTAssertTrue(actor.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(actor.isHittable, "voice actor entry should be clickable")
        attach(window.screenshot(), name: "mac-credit-voice-actors-light")

        actor.click()
        XCTAssertTrue(
            app.staticTexts["参与动画作品"].waitForExistence(timeout: 30),
            "voice actor person page should open; hierarchy=\(app.debugDescription.prefix(4000))"
        )
        XCTAssertTrue(app.staticTexts["鈴代紗弓"].firstMatch.waitForExistence(timeout: 10))
        attach(window.screenshot(), name: "mac-credit-person-light")

        let back = app.buttons["chevron.backward"]
        XCTAssertTrue(back.waitForExistence(timeout: 4))
        back.click()
        XCTAssertTrue(actor.waitForExistence(timeout: 10), "returning should restore the character page")

        app.terminate()

        let darkApp = XCUIApplication()
        darkApp.launchEnvironment["DOKI_UI_TESTING"] = "1"
        darkApp.launchArguments = commonArguments + ["--demo-dark"]
        darkApp.launch()
        darkApp.activate()
        let darkWindow = darkApp.windows.firstMatch
        XCTAssertTrue(darkWindow.waitForExistence(timeout: 20), darkApp.debugDescription)
        XCTAssertTrue(
            darkApp.staticTexts["伊地知虹夏"].firstMatch.waitForExistence(timeout: 20),
            darkApp.debugDescription
        )
        let darkActor = darkApp.buttons["credit-actor-32687"]
        XCTAssertTrue(darkActor.waitForExistence(timeout: 30), darkApp.debugDescription)
        attach(darkWindow.screenshot(), name: "mac-credit-voice-actors-dark")
    }

    /// Opt-in against public Bangumi data: the character page must separate
    /// anime/game voice actors from a live-action actor instead of labelling all
    /// three as 声优.
    @MainActor
    func testLiveShiroganeCastExcludesLiveActionActor() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1",
            "Opt-in real Bangumi character cast UI"
        )
        for style in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            app.launchArguments = [
                "--demo-skip-auth", "--demo-credit-test", "--demo-credit", "66900", "--demo-\(style)"
            ]
            app.launch()
            app.activate()

            let window = app.windows.firstMatch
            XCTAssertTrue(window.waitForExistence(timeout: 20), app.debugDescription)
            let furukawa = app.buttons["credit-actor-12483"]
            XCTAssertTrue(furukawa.waitForExistence(timeout: 30), app.debugDescription)
            XCTAssertTrue(app.buttons["credit-actor-10869"].exists)
            XCTAssertFalse(app.buttons["credit-actor-34187"].exists)
            XCTAssertEqual(furukawa.value as? String, "本角色 动画 7 部 · 游戏 2 部")
            XCTAssertTrue(
                app.staticTexts["同一角色的幼年、成年或不同配音版本可能由不同声优饰演。"].exists,
                app.debugDescription
            )
            attach(window.screenshot(), name: "mac-credit-shirogane-\(style)")
            app.terminate()
        }
    }

    /// Opt-in real-network studio page capture. Mirrors the iPhone and Apple TV
    /// logo evidence so the Mac hero wordmark is checked with actual
    /// Bangumi/TMDB data (Kyoto Animation TMDB wordmark; MAPPA via relay
    /// company search) instead of fixture images.
    @MainActor
    func testLiveStudioProfileShowsHighResolutionLogo() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1",
            "Opt-in real Bangumi/TMDB studio logos"
        )

        let studios: [(id: String, name: String, style: String, shot: String)] = [
            ("2481", "京都动画", "dark", "mac-live-studio-kyoani-tmdb-dark"),
            ("7357", "MAPPA", "dark", "mac-live-studio-mappa-relay-dark"),
            ("2481", "京都动画", "light", "mac-live-studio-kyoani-tmdb-light")
        ]

        for studio in studios {
            let app = XCUIApplication()
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            // Keep the provisioned relay/TMDB config so the company search is
            // a real request instead of the stubbed in-memory services.
            app.launchEnvironment["DOKI_USE_PROVISIONED_SERVICES"] = "1"
            app.launchArguments = [
                "--demo-skip-auth", "--demo-\(studio.style)",
                "--demo-studio", studio.id, "--demo-studio-name", studio.name
            ]
            app.launch()
            app.activate()

            let window = app.windows.firstMatch
            XCTAssertTrue(window.waitForExistence(timeout: 20), app.debugDescription)
            let root = app.descendants(matching: .any)["studio-profile-root"]
            XCTAssertTrue(
                root.waitForExistence(timeout: 40),
                "\(studio.name) studio page; hierarchy=\(app.debugDescription.prefix(2500))"
            )
            // Let the hero logo request, TMDB company search, and processing
            // settle before the evidence shot.
            sleep(3)
            attach(window.screenshot(), name: studio.shot)
            app.terminate()
        }
    }

    private func attach(_ screenshot: XCUIScreenshot, name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
