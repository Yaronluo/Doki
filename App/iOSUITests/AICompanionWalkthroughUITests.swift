import UIKit
import XCTest

final class AICompanionWalkthroughUITests: XCTestCase {
    private var screenshotDir: String? {
        ProcessInfo.processInfo.environment["DOKI_WALKTHROUGH_SCREENSHOT_DIR"]
    }

    override func setUpWithError() throws {
        continueAfterFailure = true
        if let dir = screenshotDir, !dir.isEmpty {
            try FileManager.default.createDirectory(
                atPath: dir,
                withIntermediateDirectories: true
            )
        }
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = screenshotDir, !dir.isEmpty {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
            try? shot.pngRepresentation.write(to: url)
        }
    }

    private func dismissAuthIfNeeded(_ app: XCUIApplication) {
        let skipByID = app.descendants(matching: .any)["auth-skip"]
        let skipByLabel = app.buttons["暂不登录，继续使用"]
        if skipByID.waitForExistence(timeout: 2.5) {
            skipByID.tap()
        } else if skipByLabel.waitForExistence(timeout: 1.5) {
            skipByLabel.tap()
        }
    }

    private func scrollToElement(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 8) -> Bool {
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable {
                return true
            }
            app.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        }
        return element.exists
    }

    @MainActor
    func testRealUserEndToEndWalkthroughLight() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "ai-walkthrough-live"
        app.launchArguments = ["--demo-skip-auth", "--demo-light"]
        app.launch()
        defer { app.terminate() }

        dismissAuthIfNeeded(app)

        // 1. Discover real home screen
        XCTAssertTrue(
            app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20),
            "Discover root should appear"
        )
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))
        snap("01-discover-home")

        // 2. Tap Discover top-right AI button (or MyDoki if hero not ready)
        let discoverAI = app.buttons["ios-discover-open-ai-chat"].firstMatch
        if discoverAI.waitForExistence(timeout: 4) && discoverAI.isHittable {
            discoverAI.tap()
        } else {
            let profileTab = app.tabBars.buttons["我的"].firstMatch
            XCTAssertTrue(profileTab.waitForExistence(timeout: 6))
            profileTab.tap()
            let myAI = app.buttons["ios-open-ai-chat"].firstMatch
            XCTAssertTrue(myAI.waitForExistence(timeout: 6))
            myAI.tap()
        }

        XCTAssertTrue(
            app.descendants(matching: .any)["ios-ai-chat-root"].waitForExistence(timeout: 8),
            "AI chat should open"
        )
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        snap("02-ai-chat-unconfigured")

        // 3. Tap "前往配置 API Key" -> test PendingRootModal transition!
        let configBtn = app.buttons["ios-ai-configure-button"].firstMatch
        if configBtn.waitForExistence(timeout: 4) {
            configBtn.tap()
            let settingsRoot = app.descendants(matching: .any)["settings-ai-root"]
            let openedSettings = settingsRoot.waitForExistence(timeout: 8)
            snap("03-ai-settings-from-cta")
            XCTAssertTrue(openedSettings, "Tapping configure CTA in AI chat MUST open AI settings")
        } else {
            // Already configured in persistent simulator state; open settings via MyDoki
            app.buttons["ios-ai-close-button"].firstMatch.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            app.tabBars.buttons["我的"].firstMatch.tap()
            app.buttons["ios-open-settings"].firstMatch.tap()
            app.buttons["settings-ai"].firstMatch.tap()
            XCTAssertTrue(app.descendants(matching: .any)["settings-ai-root"].waitForExistence(timeout: 8))
            snap("03-ai-settings-from-cta")
        }

        // 4. Inspect AI Settings top, enter test DeepSeek API key & save
        let keyField = app.descendants(matching: .any)["ai-api-key-field"].firstMatch
        if keyField.waitForExistence(timeout: 5) {
            keyField.tap()
            keyField.typeText("sk-walkthrough-deepseek-test-key-001")
            let saveBtn = app.buttons["ai-save-key-button"].firstMatch
            if saveBtn.waitForExistence(timeout: 3) {
                saveBtn.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            }
        }
        snap("04-ai-settings-key-saved")

        // 5. Scroll down AI Settings to inspect middle and bottom sections
        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        snap("05-ai-settings-mid")

        // 6. Open Memories Manager and add a real memory
        let memoriesLink = app.buttons["ai-memories-link"].firstMatch
        if scrollToElement(memoriesLink, in: app, maxSwipes: 4) {
            memoriesLink.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            snap("06-ai-memories-initial")

            let memField = app.textFields.matching(
                NSPredicate(format: "identifier != 'ios-ai-input-field'")
            ).firstMatch
            if memField.waitForExistence(timeout: 3) {
                memField.tap()
                memField.typeText("喜欢京阿尼和日常治愈番")
                let saveMem = app.buttons["保存记忆"].firstMatch
                if saveMem.waitForExistence(timeout: 3) {
                    saveMem.tap()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                }
            }
            snap("07-ai-memories-added")
            // Back to AI Settings
            app.navigationBars.buttons.element(boundBy: 0).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }

        // Scroll bottom of AI Settings
        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        snap("11-ai-settings-bottom")

        // Close Settings cleanly whether opened inline ("完成") or pushed from Settings ("<" -> "关闭")
        if app.buttons["完成"].firstMatch.waitForExistence(timeout: 1.5) {
            app.buttons["完成"].firstMatch.tap()
        } else if app.buttons["关闭"].firstMatch.waitForExistence(timeout: 1.5) {
            app.buttons["关闭"].firstMatch.tap()
        } else {
            // Pop back to root Settings then tap "关闭"
            app.navigationBars.buttons.element(boundBy: 0).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            if app.buttons["关闭"].firstMatch.waitForExistence(timeout: 3) {
                app.buttons["关闭"].firstMatch.tap()
            }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.7))

        // Open full-screen AI Chat if we returned to MyDoki/Discover
        if !app.descendants(matching: .any)["ios-ai-chat-root"].exists {
            let myAI = app.buttons["ios-open-ai-chat"].firstMatch
            let discoverAIBtn = app.buttons["ios-discover-open-ai-chat"].firstMatch
            if myAI.waitForExistence(timeout: 2) && myAI.isHittable {
                myAI.tap()
            } else if discoverAIBtn.waitForExistence(timeout: 2) && discoverAIBtn.isHittable {
                discoverAIBtn.tap()
            }
        }
        XCTAssertTrue(
            app.descendants(matching: .any)["ios-ai-chat-root"].waitForExistence(timeout: 6),
            "Full AI chat should be open"
        )
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        snap("15-ai-chat-ready-light")

        // 12. Open Header Model & Persona Menu
        let modelMenu = app.buttons["ios-ai-model-menu"].firstMatch
        if modelMenu.waitForExistence(timeout: 4) {
            modelMenu.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            snap("16-ai-chat-header-menu")
            // Dismiss menu by tapping top-left area or empty region
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }

        // 13. Open Persona Sheet from empty state CTA
        let personaCTA = app.buttons["ios-ai-open-persona-cta"].firstMatch
        if personaCTA.waitForExistence(timeout: 4) {
            personaCTA.tap()
            XCTAssertTrue(
                app.descendants(matching: .any)["ios-ai-persona-sheet"].waitForExistence(timeout: 6),
                "Persona sheet should open"
            )
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            snap("17-persona-sheet")

            // Create custom persona
            let addMenu = app.buttons["ios-ai-persona-add-menu"].firstMatch
            if addMenu.waitForExistence(timeout: 3) {
                addMenu.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                snap("18-persona-add-menu")
                let createCustom = app.buttons["新建原创角色"].firstMatch
                if createCustom.waitForExistence(timeout: 3) {
                    createCustom.tap()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                    snap("19-persona-editor")
                    let cancelBtn = app.buttons["取消"].firstMatch
                    if cancelBtn.waitForExistence(timeout: 3) {
                        cancelBtn.tap()
                        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                    }
                }
            }

            // Close Persona sheet
            let closePersona = app.buttons["ios-ai-persona-close-button"].firstMatch
            if closePersona.waitForExistence(timeout: 3) {
                closePersona.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            }
        }

        // 14. Open Inline Timeline Search
        let searchBtn = app.buttons["ios-ai-search-button"].firstMatch
        if searchBtn.waitForExistence(timeout: 4) && searchBtn.isEnabled {
            searchBtn.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            snap("20-timeline-search")
            let cancelBtn = app.buttons["ios-ai-search-cancel-button"].firstMatch
            if cancelBtn.waitForExistence(timeout: 3) {
                cancelBtn.tap()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }

        // 15. Type in composer with keyboard up!
        let inputField = app.descendants(matching: .any)["ios-ai-input-field"].firstMatch
        if inputField.waitForExistence(timeout: 4) {
            inputField.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            inputField.typeText("帮我查一下京阿尼有哪些高分代表作")
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            snap("21-ai-chat-typing-keyboard")
        }

        // Close AI Chat
        let closeAIChat = app.buttons["ios-ai-close-button"].firstMatch
        XCTAssertTrue(closeAIChat.waitForExistence(timeout: 4))
        closeAIChat.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))

        // 16. Broadcast tab + contextual half-screen AI sheet + expand fullscreen
        let calendarTab = app.tabBars.buttons["放送"].firstMatch
        if calendarTab.waitForExistence(timeout: 5) {
            calendarTab.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            snap("25-broadcast-tab")

            let askAI = app.buttons["问看板娘"].firstMatch
            if askAI.waitForExistence(timeout: 5) {
                askAI.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.7))
                snap("26-broadcast-context-sheet")

                let expandFull = app.buttons["ios-ai-expand-fullscreen"].firstMatch
                if expandFull.waitForExistence(timeout: 4) {
                    expandFull.tap()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.8))
                    snap("27-context-expanded-fullscreen")
                    XCTAssertTrue(
                        app.descendants(matching: .any)["ios-ai-chat-root"].exists,
                        "Expand fullscreen from context sheet MUST open full-screen AI chat"
                    )
                    app.buttons["ios-ai-close-button"].firstMatch.tap()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                }
            }
        }

        // 17. MyDoki tab + Real Subject Detail (via Discover Hero)
        let profileTab = app.tabBars.buttons["我的"].firstMatch
        if profileTab.waitForExistence(timeout: 5) {
            profileTab.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            snap("28-mydoki")
        }

        let discoverTab = app.tabBars.buttons["首页"].firstMatch
        if discoverTab.waitForExistence(timeout: 5) {
            discoverTab.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            let heroBtn = app.buttons["hero-detail-button"].firstMatch
            if heroBtn.waitForExistence(timeout: 6) {
                heroBtn.tap()
                if app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 12) {
                    RunLoop.current.run(until: Date().addingTimeInterval(2.0))
                    snap("29-subject-detail-top")
                    let askDetailAI = app.buttons["问看板娘"].firstMatch
                    if askDetailAI.waitForExistence(timeout: 5) {
                        askDetailAI.tap()
                        RunLoop.current.run(until: Date().addingTimeInterval(0.7))
                        snap("30-subject-context-sheet")
                        app.buttons["ios-ai-close-button"].firstMatch.tap()
                        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                    }
                    app.swipeUp()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                    snap("31-subject-detail-mid")
                }
            }
        }
    }

    @MainActor
    func testRealUserWalkthroughPlayerAndDarkMode() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "ai-walkthrough-live"
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-dark",
            "--demo-route", "player",
            "--demo-subject", "demo-subject-01",
            "--demo-episode", "2",
            "--demo-start-at", "120"
        ]
        app.launch()
        defer { app.terminate() }

        let playerRoot = app.descendants(matching: .any)["ios-player-root"]
        XCTAssertTrue(playerRoot.waitForExistence(timeout: 20), "Player should open")
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))

        // Tap screen if controls auto-hid
        let aiPlayerBtn = app.buttons["ios-player-ai-companion"].firstMatch
        if !aiPlayerBtn.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        snap("32-player-hud-dark")
        XCTAssertTrue(aiPlayerBtn.waitForExistence(timeout: 8), "Player AI Companion button should exist in HUD")

        aiPlayerBtn.tap()
        let drawer = app.descendants(matching: .any)["ios-player-ai-drawer"].firstMatch
        let sheet = app.descendants(matching: .any)["ios-player-ai-sheet"].firstMatch
        let opened = drawer.waitForExistence(timeout: 6) || sheet.waitForExistence(timeout: 2)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        snap("33-player-ai-drawer-open")
        XCTAssertTrue(opened, "Player AI drawer should open")

        // Tap Capture Frame button -> verify real frame capture works!
        let captureBtn = app.buttons["ios-player-ai-capture-button"].firstMatch
        if captureBtn.waitForExistence(timeout: 4) {
            captureBtn.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            snap("34-player-ai-frame-captured")
        }

        // Toggle Watch-Along via native overflow menu
        let moreMenuBtn = app.buttons["ios-player-ai-more-menu"].firstMatch
        if moreMenuBtn.waitForExistence(timeout: 4) {
            moreMenuBtn.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            let watchAlongBtn = app.buttons["ios-player-ai-watchalong-toggle"].firstMatch
            if watchAlongBtn.waitForExistence(timeout: 3) {
                watchAlongBtn.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                snap("35-player-ai-watchalong-toggled")
            }
        }
    }

    @MainActor
    func testRealUserWalkthroughDarkModeSurfaces() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "ai-walkthrough-live"
        app.launchArguments = ["--demo-skip-auth", "--demo-dark"]
        app.launch()
        defer { app.terminate() }

        dismissAuthIfNeeded(app)
        XCTAssertTrue(app.descendants(matching: .any)["discover-root"].waitForExistence(timeout: 20))
        RunLoop.current.run(until: Date().addingTimeInterval(2.0))
        snap("36-dark-discover")

        let discoverAI = app.buttons["ios-discover-open-ai-chat"].firstMatch
        if discoverAI.waitForExistence(timeout: 4) && discoverAI.isHittable {
            discoverAI.tap()
        } else {
            app.tabBars.buttons["我的"].firstMatch.tap()
            app.buttons["ios-open-ai-chat"].firstMatch.tap()
        }

        XCTAssertTrue(app.descendants(matching: .any)["ios-ai-chat-root"].waitForExistence(timeout: 8))
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        snap("38-dark-ai-chat-ready")

        let personaCTA = app.buttons["ios-ai-open-persona-cta"].firstMatch
        if personaCTA.waitForExistence(timeout: 3) {
            personaCTA.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            snap("39-dark-persona-sheet")
            let closeDarkPersona = app.buttons["ios-ai-persona-close-button"].firstMatch
            if closeDarkPersona.waitForExistence(timeout: 3) {
                closeDarkPersona.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            }
        }

        let searchBtn = app.buttons["ios-ai-search-button"].firstMatch
        if searchBtn.waitForExistence(timeout: 3) && searchBtn.isEnabled {
            searchBtn.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            snap("40-dark-timeline-search")
        }
    }


    @MainActor
    func testAICardNavigationReturnsToCompanionAndContextClearSticks() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "ai-nav-return"
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-light",
            "--demo-open-ai-chat", "--demo-ai-sample-messages", "--demo-ai-related-cards"
        ]
        app.launch()
        defer { app.terminate() }

        let chatRoot = app.descendants(matching: .any)["ios-ai-chat-root"]
        XCTAssertTrue(chatRoot.waitForExistence(timeout: 15), "AI chat should open with fixture conversation")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        snap("50-ai-grouped-cards-context")
        let banner = app.descendants(matching: .any)["ios-ai-context-banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "Context banner should be visible")

        // Pick a subject row that sits cleanly below the floating header/context banner
        // (matching what a user visibly taps) and opens detail inside the companion's own
        // NavigationStack without exposing the underlying tab bar.
        let subjectRows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'ios-ai-subject-row-'"))
        XCTAssertTrue(subjectRows.firstMatch.waitForExistence(timeout: 5), "Grouped subject card row should exist")
        let topObstructionMaxY = banner.exists ? banner.frame.maxY + 8 : 160
        let tappableRow: XCUIElement = {
            for idx in 0..<subjectRows.count {
                let candidate = subjectRows.element(boundBy: idx)
                if candidate.exists && candidate.isHittable && candidate.frame.minY >= topObstructionMaxY {
                    return candidate
                }
            }
            return subjectRows.firstMatch
        }()
        tappableRow.tap()
        XCTAssertTrue(app.descendants(matching: .any)["detail-root"].waitForExistence(timeout: 12), "Tapping a card should push detail")
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        snap("51-ai-pushed-detail")
        XCTAssertFalse(chatRoot.isHittable, "Companion root should be behind detail inside the navigation stack")
        XCTAssertFalse(app.tabBars.firstMatch.isHittable, "Underlying tab bar must stay covered while navigating from AI chat")

        // Back pops directly to the companion with zero flash of the underlying Discover tab.
        let backButton = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(backButton.waitForExistence(timeout: 5), "Detail should have a back button")
        backButton.tap()
        XCTAssertTrue(chatRoot.waitForExistence(timeout: 8), "Back from detail must restore the companion")
        XCTAssertFalse(app.tabBars.firstMatch.isHittable, "Tab bar must stay hidden after returning to AI chat")
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "Context banner should survive the round trip")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        snap("52-ai-returned-to-companion")

        // Clearing the context must stick (no fallback to initialPageContext).
        let clearButton = app.buttons["ios-ai-clear-context-button"].firstMatch
        XCTAssertTrue(clearButton.waitForExistence(timeout: 4))
        clearButton.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(banner.exists, "Cleared context banner must disappear")
        snap("53-ai-context-cleared")

        // Starting a new topic also clears any page context association without wiping the timeline.
        app.buttons["ios-ai-new-topic-button"].firstMatch.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(banner.exists, "New topic must not inherit the old work context")
    }

    @MainActor
    func testAIUnifiedTimelineSearchAndNewTopic() throws {
        XCUIDevice.shared.orientation = .portrait

        for (modeArg, prefix) in [("--demo-dark", "60-dark"), ("--demo-light", "61-light")] {
            let app = XCUIApplication()
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "ai-unified-check-\(prefix)"
            app.launchArguments = [
                "--demo-fixtures", "--demo-skip-auth", modeArg,
                "--demo-open-ai-chat", "--demo-ai-sample-messages"
            ]
            app.launch()
            defer { app.terminate() }

            XCTAssertTrue(
                app.descendants(matching: .any)["ios-ai-chat-root"].waitForExistence(timeout: 15),
                "AI chat root should appear"
            )

            // 1. Tap top-right "开启新话题" to insert an inline soft divider without wiping history.
            let newTopicBtn = app.buttons["ios-ai-new-topic-button"].firstMatch
            XCTAssertTrue(newTopicBtn.waitForExistence(timeout: 6), "New topic button should exist")
            newTopicBtn.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))

            let undoBtn = app.buttons["ios-ai-undo-new-topic-button"].firstMatch
            XCTAssertTrue(undoBtn.waitForExistence(timeout: 5), "Trailing new topic divider should offer undo")
            snap("\(prefix)-unified-new-topic")

            // Undo removes the unused trailing divider seamlessly.
            undoBtn.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            XCTAssertFalse(undoBtn.exists, "Undo should dismiss trailing topic divider")

            // 2. Tap top-leading search button to open inline liquid-glass timeline search.
            let searchBtn = app.buttons["ios-ai-search-button"].firstMatch
            XCTAssertTrue(searchBtn.waitForExistence(timeout: 5), "Timeline search button should exist")
            searchBtn.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))

            let searchField = app.textFields["ios-ai-timeline-search-field"].firstMatch
            XCTAssertTrue(searchField.waitForExistence(timeout: 5), "Inline search field should appear")
            searchField.tap()
            searchField.typeText("厂牌")
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            snap("\(prefix)-unified-search-hits")

            let firstHit = app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH 'ios-ai-search-hit-'")
            ).firstMatch
            XCTAssertTrue(firstHit.waitForExistence(timeout: 5), "Search hit row should appear")
            firstHit.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertFalse(
                app.descendants(matching: .any)["ios-ai-search-panel"].exists,
                "Selecting a search hit should close the inline search panel"
            )
            snap("\(prefix)-unified-search-jumped")
        }
    }

    @MainActor
    func testSearchAISwitchTopRowAndShuffleFixtures() throws {
        XCUIDevice.shared.orientation = .portrait

        for (modeArg, prefix) in [("--demo-light", "70-light"), ("--demo-dark", "71-dark")] {
            let app = XCUIApplication()
            app.launchEnvironment["DOKI_UI_TESTING"] = "1"
            app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "ai-search-check-\(prefix)"
            app.launchArguments = ["--demo-fixtures", "--demo-skip-auth", modeArg]
            app.launch()
            defer { app.terminate() }

            let tabBar = app.tabBars.firstMatch
            XCTAssertTrue(tabBar.buttons["搜索"].waitForExistence(timeout: 15), "Search tab should exist")
            tabBar.buttons["搜索"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["search-root"].waitForExistence(timeout: 10))
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            snap("\(prefix)-search-idle-before-shuffle")

            // 1. Tap "换一批" to rotate featured studios & creators
            let shuffleBtn = app.buttons["search-idle-entities-shuffle"].firstMatch
            XCTAssertTrue(shuffleBtn.waitForExistence(timeout: 6), "Shuffle button should exist")
            shuffleBtn.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            snap("\(prefix)-search-idle-after-shuffle")

            // 2. Enable AI Search via top-right AI orb toggle button
            let aiToggle = app.buttons["search-ai-toggle"].firstMatch
            XCTAssertTrue(aiToggle.waitForExistence(timeout: 6), "AI search toggle should exist")
            // Capture OFF state before turning ON (reset if persisted from prior loop)
            if (aiToggle.value as? String) == "已开启" {
                aiToggle.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            }
            snap("\(prefix)-search-idle-ai-off")
            aiToggle.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            XCTAssertEqual(aiToggle.value as? String, "已开启", "AI search toggle should switch to enabled")
            snap("\(prefix)-search-idle-ai-on")

            // 3. Search a voice actor nickname ("兵库北") -> verify top "AI 搜索结果" row appears
            let searchField = app.searchFields.firstMatch
            XCTAssertTrue(searchField.waitForExistence(timeout: 6), "Search field should exist")
            searchField.tap()
            searchField.typeText("兵库北\n")
            RunLoop.current.run(until: Date().addingTimeInterval(1.2))
            XCTAssertTrue(
                app.descendants(matching: .any)["search-ai-section"].waitForExistence(timeout: 8),
                "Top AI search section should appear when AI search is enabled"
            )
            snap("\(prefix)-search-ai-top-row")
        }
    }

    @MainActor
    func testIOSEditMessageSheetPrefillsOriginalText() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "ai-edit-sheet-check"
        app.launchArguments = [
            "--demo-fixtures", "--demo-skip-auth", "--demo-light",
            "--demo-open-ai-chat", "--demo-ai-sample-messages", "--demo-ai-related-cards"
        ]
        app.launch()
        defer { app.terminate() }

        XCTAssertTrue(
            app.descendants(matching: .any)["ios-ai-chat-root"].waitForExistence(timeout: 15),
            "AI chat root should appear"
        )
        let originalPrompt = "按本篇→续作→剧场版的顺序帮我梳理一下补番路线"
        let userBubble = app.staticTexts[originalPrompt].firstMatch
        XCTAssertTrue(userBubble.waitForExistence(timeout: 8), "Seeded user message bubble should appear")

        userBubble.press(forDuration: 1.2)
        let editMenuItem = app.buttons["编辑并重发"].firstMatch
        XCTAssertTrue(editMenuItem.waitForExistence(timeout: 5), "Long-press context menu should offer 编辑并重发")
        editMenuItem.tap()

        let sheetNav = app.navigationBars["编辑并重发"].firstMatch
        XCTAssertTrue(sheetNav.waitForExistence(timeout: 5), "Edit message sheet should present")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "TextEditor should appear in edit sheet")
        let editorValue = (editor.value as? String) ?? ""
        XCTAssertEqual(
            editorValue.trimmingCharacters(in: .whitespacesAndNewlines),
            originalPrompt,
            "Edit sheet TextEditor must be prefilled with original user message text"
        )
        let submitBtn = sheetNav.buttons["发送"].firstMatch
        XCTAssertTrue(submitBtn.waitForExistence(timeout: 3), "Submit button should exist")
        XCTAssertTrue(submitBtn.isEnabled, "Submit button must be enabled immediately for prefilled text")
        snap("80-ios-edit-sheet-prefilled")

        let cancelBtn = sheetNav.buttons["取消"].firstMatch
        if cancelBtn.exists { cancelBtn.tap() }
    }
}
