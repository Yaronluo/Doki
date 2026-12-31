import XCTest

/// The same remote command must mean the same thing on an ordinary work
/// poster, independently of the page that supplied it. All data is self-made.
@MainActor
final class PosterInteractionUITests: XCTestCase {
    private func launch(_ tab: String, light: Bool = false, live: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        if live && tab == "library" {
            // Read the user's existing local follows; the isolated UI-test
            // suite intentionally has no real library. This flow never plays,
            // changes follow state or writes remote account data.
            app.launchEnvironment.removeValue(forKey: "DOKI_UI_TESTING")
        }
        app.launchArguments = (live ? [] : ["--demo-fixtures"])
            + (!live && tab == "library" ? ["--demo-clear-history"] : [])
            + ["--demo-tab", tab,
               "--demo-search-query", live ? "葬送的芙莉莲" : "星海", light ? "--demo-light" : "--demo-dark"]
        if light { app.launchArguments += ["--demo-reduce-motion", "--demo-reduce-transparency"] }
        app.launch(); app.activate()
        return app
    }

    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name; image.lifetime = .keepAlways; add(image)
    }

    private func focus(_ app: XCUIApplication, prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", prefix)).firstMatch
    }

    private func expectFocus(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: app.buttons[id])
        let result = XCTWaiter.wait(for: [wait], timeout: 6)
        if result != .completed {
            print("POSTER_FOCUS expected=\(id) actual=\(app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).allElementsBoundByIndex.map(\.identifier))")
            capture("unexpected-\(id)")
        }
        XCTAssertEqual(result, .completed, id, file: file, line: line)
    }

    private func check(_ tab: String, prefix: String, stageID: String, light: Bool = false, live: Bool = false) {
        let app = launch(tab, light: light, live: live)
        defer { app.terminate() }
        if tab == "search" {
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
            XCUIRemote.shared.press(.down)
        }
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: live ? 45 : 15), "\(tab) must have ordinary posters")
        for _ in 0..<12 {
            if focus(app, prefix: prefix).exists { break }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.2)
        }
        let original = focus(app, prefix: prefix)
        XCTAssertTrue(original.exists, "\(tab) must focus a poster")
        let originalID = original.identifier
        capture("\(tab)-wall")

        // First Select previews. It must not navigate or start playback.
        XCUIRemote.shared.press(.select)
        let stage = app.descendants(matching: .any)[stageID].firstMatch
        XCTAssertTrue(stage.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["detail-follow"].exists)
        expectFocus(app, originalID)
        // Regression: a second bottom safe-area reserve used to leave about
        // 100pt below the row, pushing the posters over the upper-right art.
        let bottomAligned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = app.buttons[originalID].frame
            return frame.maxY > app.frame.maxY - 55 && frame.maxY <= app.frame.maxY
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [bottomAligned], timeout: 6), .completed,
                       "Preview row must leave only its focus clearance below it")
        if live { Thread.sleep(forTimeInterval: 3) }
        capture("\(tab)-first-confirm-preview")

        XCTAssertFalse(app.buttons["navigation-avatar"].exists)
        if tab == "catalog" {
            XCTAssertFalse(app.buttons["catalog-tool-filter"].exists)
            XCTAssertFalse(app.buttons["catalog-tool-sort"].exists)
            XCTAssertFalse(app.staticTexts["番剧库"].exists)
        }
        // Vertical movement changes rows while the stage stays open, including
        // at the first/last row. The system search input must stay out of focus.
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(stage.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["navigation-avatar"].exists)
        if tab == "catalog" {
            let next = focus(app, prefix: prefix)
            XCTAssertTrue(next.exists)
            XCTAssertNotEqual(next.identifier, originalID, "Down must reach the next grid row")
            XCTAssertEqual(stage.value as? String, String(next.identifier.dropFirst("catalog-".count)))
        }
        capture("\(tab)-preview-down-row")
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(stage.exists)
        if tab == "catalog" { expectFocus(app, originalID) }
        capture("\(tab)-preview-up-row")
        if tab == "catalog" {
            XCUIRemote.shared.press(.up)
            XCTAssertTrue(stage.exists, "Up at the first row keeps the preview")
            expectFocus(app, originalID)
            XCUIRemote.shared.press(.down)
            XCTAssertTrue(stage.exists)
        }

        // Horizontal navigation stays in preview; the detail must belong to
        // whichever card owns focus after the move.
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(stage.exists)
        let selected = focus(app, prefix: prefix)
        XCTAssertTrue(selected.exists)
        let selectedID = selected.identifier
        capture("\(tab)-preview-right")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        capture("\(tab)-second-confirm-detail")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(stage.waitForExistence(timeout: 8))
        expectFocus(app, selectedID)
        capture("\(tab)-detail-return-preview")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(stage.waitForNonExistence(timeout: 6))
        expectFocus(app, selectedID)
        capture("\(tab)-menu-return-wall")
        // Reversals must preserve the same card and allow another preview.
        for _ in 0..<2 {
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(stage.waitForExistence(timeout: 6))
            XCUIRemote.shared.press(.menu)
            XCTAssertTrue(stage.waitForNonExistence(timeout: 6))
            expectFocus(app, selectedID)
        }
    }

    func testDiscoverPosters() { check("discover", prefix: "season-", stageID: "shelf-preview") }
    func testCatalogPosters() { check("catalog", prefix: "catalog-bgm-", stageID: "catalog-preview-stage") }
    func testLibraryPosters() { check("library", prefix: "library-demo-", stageID: "profile-preview-stage") }
    func testCalendarPosters() { check("calendar", prefix: "calendar-demo-", stageID: "calendar-preview-stage") }
    func testSearchPosters() { check("search", prefix: "search-demo-", stageID: "search-preview-stage") }
    func testSearchPreviewKeepsNativeInputAndSinglePoster() {
        let app = launch("search")
        defer { app.terminate() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        capture("search-native-first-input")
        XCUIRemote.shared.press(.down)
        let card = app.buttons["search-demo-subject-01"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        capture("search-native-input")
        for _ in 0..<8 where !card.hasFocus { XCUIRemote.shared.press(.down) }
        expectFocus(app, card.identifier)
        let ordinaryY = card.frame.minY
        let stage = app.descendants(matching: .any)["search-preview-stage"].firstMatch
        for iteration in 0..<3 {
            XCUIRemote.shared.press(.select)
            if iteration == 0 { capture("search-native-selected") }
            XCTAssertTrue(stage.waitForExistence(timeout: 6))
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            XCTAssertGreaterThan(card.frame.maxY, app.frame.maxY - 55)
            XCTAssertEqual(app.buttons.matching(identifier: card.identifier).count, 1)
            if iteration == 0 { capture("search-stable-preview") }
            XCUIRemote.shared.press(.menu)
            XCTAssertTrue(stage.waitForNonExistence(timeout: 6))
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 6))
            expectFocus(app, card.identifier)
            XCTAssertEqual(card.frame.minY, ordinaryY, accuracy: 3)
        }
        capture("search-stable-return")
    }
    func testProfilePosters() { check("profile", prefix: "library-demo-", stageID: "profile-preview-stage") }
    func testCatalogLightReducedEffects() {
        check("catalog", prefix: "catalog-bgm-", stageID: "catalog-preview-stage", light: true)
    }
    func testSearchLightReducedEffects() {
        check("search", prefix: "search-demo-", stageID: "search-preview-stage", light: true)
    }
    func testDiscoverLightReducedEffects() {
        check("discover", prefix: "season-", stageID: "shelf-preview", light: true)
    }
    func testLibraryLightReducedEffects() {
        check("library", prefix: "library-demo-", stageID: "profile-preview-stage", light: true)
    }
    func testCalendarLightReducedEffects() {
        check("calendar", prefix: "calendar-demo-", stageID: "calendar-preview-stage", light: true)
    }
    func testProfileLightReducedEffects() {
        check("profile", prefix: "library-demo-", stageID: "profile-preview-stage", light: true)
    }

    /// A short, ordinary-motion tour for the bounded simulator recording.
    func testPreviewMotionAcrossSixPages() {
        for (tab, prefix, stageID) in [
            ("discover", "season-", "shelf-preview"),
            ("catalog", "catalog-bgm-", "catalog-preview-stage"),
            ("calendar", "calendar-demo-", "calendar-preview-stage"),
            ("profile", "library-demo-", "profile-preview-stage"),
            ("search", "search-demo-", "search-preview-stage")
        ] {
            let app = launch(tab)
            if tab == "search" {
                XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
                XCUIRemote.shared.press(.down)
            }
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
                .firstMatch.waitForExistence(timeout: 15))
            for _ in 0..<12 {
                if focus(app, prefix: prefix).exists { break }
                XCUIRemote.shared.press(.down)
            }
            let id = focus(app, prefix: prefix).identifier
            XCTAssertFalse(id.isEmpty)
            let stage = app.descendants(matching: .any)[stageID].firstMatch
            for iteration in 0..<2 {
                XCUIRemote.shared.press(.select)
                XCTAssertTrue(stage.waitForExistence(timeout: 6))
                expectFocus(app, id)
                if iteration == 0 { capture("motion-\(tab)-preview") }
                XCUIRemote.shared.press(.menu)
                XCTAssertTrue(stage.waitForNonExistence(timeout: 6))
                expectFocus(app, id)
            }
            capture("motion-\(tab)-closed")
            app.terminate()
        }
    }

    /// Real long-name regression: the title must share discovery's artwork
    /// presentation without pushing the facts or synopsis into the poster row.
    func testLiveCatalogLongTitleArtwork() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real content UI")
        let app = launch("catalog", live: true)
        defer { app.terminate() }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'catalog-bgm-'")).firstMatch.waitForExistence(timeout: 45))
        var found = false
        for _ in 0..<9 {
            for column in 0..<6 {
                let card = focus(app, prefix: "catalog-bgm-")
                if card.exists && card.label.contains("无职转生") { found = true; break }
                if column < 5 { XCUIRemote.shared.press(.right) }
            }
            if found { break }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.3)
            for _ in 0..<5 { XCUIRemote.shared.press(.left) }
        }
        XCTAssertTrue(found, "The real catalogue must reach the reported long-title work")
        let selectedID = focus(app, prefix: "catalog-bgm-").identifier
        XCUIRemote.shared.press(.select)
        let stage = app.descendants(matching: .any)["catalog-preview-stage"].firstMatch
        XCTAssertTrue(stage.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 4)
        let title = app.descendants(matching: .any)["catalog-preview-title"].firstMatch
        XCTAssertTrue(title.label.contains("无职转生"))
        XCTAssertLessThan(title.frame.maxY, app.buttons[selectedID].frame.minY)
        XCTAssertFalse(app.descendants(matching: .any)["catalog-preview-original"].firstMatch.exists)
        capture("catalog-live-long-title-artwork")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(stage.waitForExistence(timeout: 8))
        expectFocus(app, selectedID)
        capture("catalog-live-long-title-return")
    }

    func testLiveCatalogAndDiscoverPreviewPaths() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real content UI")
        check("catalog", prefix: "catalog-bgm-", stageID: "catalog-preview-stage", live: true)
        check("discover", prefix: "season-bgm-", stageID: "shelf-preview", live: true)
    }

    /// Bangumi Japanese kana synopsis should prefer Chinese TMDB overview.
    func testLiveJapaneseBangumiSynopsisPrefersChineseTMDBOnPreview() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real TMDB Chinese overview")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment.removeValue(forKey: "DOKI_UI_TESTING")
        app.launchArguments = ["--demo-tab", "search", "--demo-search-query", "药屋少女的呢喃 第三季", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }

        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 20)
                      || app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-bgm-"))
                        .firstMatch.waitForExistence(timeout: 45))
        if app.keyboards.firstMatch.exists { XCUIRemote.shared.press(.down) }
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-bgm-")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 45), "search must return 药屋少女的呢喃 第三季")
        for _ in 0..<10 {
            if focus(app, prefix: "search-bgm-").exists { break }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(focus(app, prefix: "search-bgm-").exists)
        var choseTarget = false
        for _ in 0..<10 {
            XCUIRemote.shared.press(.select)
            let stage = app.descendants(matching: .any)["search-preview-stage"].firstMatch
            XCTAssertTrue(stage.waitForExistence(timeout: 8))
            let title = app.descendants(matching: .any)["search-preview-title"].firstMatch
            // Must be 第三季 — S1 often already has Chinese Bangumi text.
            if title.waitForExistence(timeout: 4), title.label.contains("第三季") {
                choseTarget = true
                break
            }
            XCUIRemote.shared.press(.menu)
            _ = stage.waitForExistence(timeout: 2)
            Thread.sleep(forTimeInterval: 0.4)
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(choseTarget, "must reach 药屋少女的呢喃 第三季")
        let synopsis = app.staticTexts["search-preview-synopsis"]
        XCTAssertTrue(synopsis.waitForExistence(timeout: 6))
        Thread.sleep(forTimeInterval: 0.5)
        let initial = synopsis.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let initialKana = initial.range(of: #"[ぁ-ゖァ-ヺー]"#, options: .regularExpression) != nil
        let chinese = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let label = synopsis.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, label != "暂无简介" else { return false }
            let kana = label.range(of: #"[ぁ-ゖァ-ヺー]"#, options: .regularExpression) != nil
            let han = label.range(of: #"[\u4E00-\u9FFF]"#, options: .regularExpression) != nil
            let season3 = label.contains("违和") || label.contains("日常") || label.contains("叛乱")
                || label.contains("綠青") || label.contains("绿青") || label.contains("朝餉")
                || label.contains("早饭") || label.contains("朝食")
            let season1Leak = label.contains("后宫") || label.contains("被拐")
            return han && !kana && season3 && !season1Leak
        }, object: synopsis)
        let wait = XCTWaiter.wait(for: [chinese], timeout: 35)
        capture("search-live-apothecary-s3-zh-synopsis")
        let final = synopsis.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalKana = final.range(of: #"[ぁ-ゖァ-ヺー]"#, options: .regularExpression) != nil
        if wait == .completed {
            print("SYNOPSIS_LIVE_JA_TO_ZH label=\(final.prefix(120))")
        } else if initialKana {
            // Started Japanese: must not be replaced by S1 show Chinese.
            XCTAssertFalse(final.contains("后宫") || final.contains("被拐"),
                           "must not leak S1 show overview over S3 Japanese Bangumi: \(final)")
            XCTAssertTrue(finalKana || final == "暂无简介",
                          "without distinct Chinese season overview keep Bangumi Japanese, got \(final)")
            print("SYNOPSIS_LIVE_JA_KEEP label=\(final.prefix(120))")
        } else {
            // Bangumi already Chinese for this search hit — not the user JP case.
            print("SYNOPSIS_LIVE_JA_SKIP_NON_JP initial=\(initial.prefix(80))")
        }
    }

    /// Bangumi empty synopsis should pick up TMDB overview on search preview
    /// after preparePosterPreview finishes the stills/overview pass.
    func testLiveEmptyBangumiSynopsisFallsBackToTMDBOnPreview() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real TMDB overview")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment.removeValue(forKey: "DOKI_UI_TESTING")
        app.launchArguments = ["--demo-tab", "search", "--demo-search-query", "冰之城墙", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }

        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 20)
                      || app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-bgm-"))
                        .firstMatch.waitForExistence(timeout: 45))
        if app.keyboards.firstMatch.exists { XCUIRemote.shared.press(.down) }
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-bgm-")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 45), "search must return 冰之城墙")
        for _ in 0..<10 {
            if focus(app, prefix: "search-bgm-").exists { break }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(focus(app, prefix: "search-bgm-").exists)
        // Prefer 第二季: that is the empty-Bangumi case from the user report.
        var choseSeason2 = false
        for _ in 0..<8 {
            XCUIRemote.shared.press(.select)
            let stage = app.descendants(matching: .any)["search-preview-stage"].firstMatch
            XCTAssertTrue(stage.waitForExistence(timeout: 8))
            let title = app.descendants(matching: .any)["search-preview-title"].firstMatch
            if title.waitForExistence(timeout: 4), title.label.contains("第二季") {
                choseSeason2 = true
                break
            }
            XCUIRemote.shared.press(.menu)
            _ = stage.waitForExistence(timeout: 2)
            Thread.sleep(forTimeInterval: 0.4)
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(choseSeason2, "must reach 冰之城墙 第二季 in search results")
        let synopsis = app.staticTexts["search-preview-synopsis"]
        XCTAssertTrue(synopsis.waitForExistence(timeout: 6))
        // Still/overview network; keep waiting until TMDB text replaces 暂无简介.
        let replaced = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let label = synopsis.label.trimmingCharacters(in: .whitespacesAndNewlines)
            return !label.isEmpty && label != "暂无简介"
        }, object: synopsis)
        let wait = XCTWaiter.wait(for: [replaced], timeout: 35)
        capture("search-live-ice-wall-s2-preview")
        XCTAssertEqual(wait, .completed,
                       "S2 preview must show TMDB overview when Bangumi is empty, got \(synopsis.label)")
        print("SYNOPSIS_LIVE_PREVIEW_S2 label=\(synopsis.label.prefix(120))")
    }

    /// Real 番剧库 → preview → detail: play must appear quickly (not after
    /// comments/series), and the episode row must be reachable. Uses the
    /// ordinary app store (no fixture suite / no DOKI_UI_TESTING isolation).
    func testLiveCatalogDetailPlayAndEpisodes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real catalogue detail")
        continueAfterFailure = false
        let app = XCUIApplication()
        // Match the real daily install: same Keychain/UserDefaults as the user,
        // not the isolated UI-test suite that starts logged-out and empty.
        app.launchEnvironment.removeValue(forKey: "DOKI_UI_TESTING")
        app.launchArguments = ["--demo-tab", "catalog", "--demo-dark"]
        app.launch(); app.activate()
        defer { app.terminate() }
        try openLiveCatalogDetail(app, capturePrefix: "catalog-live")
    }

    /// Formal App：设置改 TMDB 语言 → 番剧库详情剧照 → 改回跟随系统再进详情。
    func testLiveTMDBLanguageSwitchThenCatalogEpisodeStills() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real catalogue + settings")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment.removeValue(forKey: "DOKI_UI_TESTING")
        defer { app.terminate() }

        app.launchArguments = ["--demo-route", "integration", "--demo-dark"]
        app.launch(); app.activate()
        dismissGuestGateIfNeeded(app)
        XCTAssertTrue(app.staticTexts["服务与连接"].waitForExistence(timeout: 20))
        focusAndSelect(app, identifier: "services-link-tmdb")
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 12))
        capture("live-tmdb-detail-before-language")
        focusAndSelect(app, identifier: "service-tmdb-language")
        XCTAssertTrue(app.buttons["settings-option-English"].waitForExistence(timeout: 10))
        capture("live-tmdb-language-list")
        focusAndSelect(app, identifier: "settings-option-English")
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS 'English'")).firstMatch
                .waitForExistence(timeout: 6),
            "Formal settings must show English after override"
        )
        capture("live-tmdb-language-english")
        app.terminate()

        app.launchArguments = ["--demo-tab", "catalog", "--demo-dark"]
        app.launch(); app.activate()
        try openLiveCatalogDetail(app, capturePrefix: "live-en")
        app.terminate()

        app.launchArguments = ["--demo-route", "integration", "--demo-dark"]
        app.launch(); app.activate()
        dismissGuestGateIfNeeded(app)
        focusAndSelect(app, identifier: "services-link-tmdb")
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 12))
        focusAndSelect(app, identifier: "service-tmdb-language")
        XCTAssertTrue(app.buttons["settings-option-跟随系统"].waitForExistence(timeout: 10))
        focusAndSelect(app, identifier: "settings-option-跟随系统")
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 10))
        capture("live-tmdb-language-system-restored")
        app.terminate()

        app.launchArguments = ["--demo-tab", "catalog", "--demo-dark"]
        app.launch(); app.activate()
        try openLiveCatalogDetail(app, capturePrefix: "live-system")
    }

    private func dismissGuestGateIfNeeded(_ app: XCUIApplication) {
        let skipLogin = app.buttons["暂不登录，继续使用"]
        if skipLogin.waitForExistence(timeout: 4) {
            XCUIRemote.shared.press(.select)
            Thread.sleep(forTimeInterval: 1)
        }
    }

    /// Custom settings rows focus the button; fall back to label match.
    private func focusAndSelect(_ app: XCUIApplication, identifier: String, moves: Int = 24) {
        let target = app.buttons[identifier].exists
            ? app.buttons[identifier]
            : app.descendants(matching: .any)[identifier].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 12), identifier)
        if pressFocusedTarget(app, target, identifier: identifier) { return }
        for _ in 0..<moves {
            XCUIRemote.shared.press(.down)
            if pressFocusedTarget(app, target, identifier: identifier) { return }
        }
        for _ in 0..<moves {
            XCUIRemote.shared.press(.up)
            if pressFocusedTarget(app, target, identifier: identifier) { return }
        }
        capture("cannot-focus-\(identifier)")
        XCTFail("Cannot focus \(identifier)")
    }

    private func pressFocusedTarget(_ app: XCUIApplication, _ target: XCUIElement, identifier: String) -> Bool {
        if target.hasFocus {
            XCUIRemote.shared.press(.select)
            return true
        }
        let focused = app.descendants(matching: .any)
            .matching(NSPredicate(format: "hasFocus == true")).firstMatch
        if focused.exists {
            let label = focused.label
            if identifier == "services-link-tmdb", label.contains("TMDB") {
                XCUIRemote.shared.press(.select); return true
            }
            if identifier == "service-tmdb-language", label.contains("资料语言") {
                XCUIRemote.shared.press(.select); return true
            }
            if identifier.hasPrefix("settings-option-"), label.contains(identifier.replacingOccurrences(of: "settings-option-", with: "")) {
                XCUIRemote.shared.press(.select); return true
            }
        }
        return false
    }

    private func openLiveCatalogDetail(_ app: XCUIApplication, capturePrefix: String) throws {
        dismissGuestGateIfNeeded(app)
        let poster = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'catalog-bgm-'")).firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 75), "Real Bangumi catalogue wall must paint")
        for _ in 0..<4 where !focus(app, prefix: "catalog-bgm-").exists {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.25)
        }
        let card = focus(app, prefix: "catalog-bgm-")
        XCTAssertTrue(card.exists, "A catalogue poster must hold focus")
        let selectedID = card.identifier
        XCUIRemote.shared.press(.select)
        let stage = app.descendants(matching: .any)["catalog-preview-stage"].firstMatch
        XCTAssertTrue(stage.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 4.0)
        XCUIRemote.shared.press(.select)
        let play = app.buttons["detail-play"]
        let follow = app.buttons["detail-follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 12), "Detail hero actions must appear")
        capture("\(capturePrefix)-detail-immediate")
        let started = Date()
        XCTAssertTrue(play.waitForExistence(timeout: 12), "Play must not wait behind comments/series on real catalogue titles")
        let elapsed = Date().timeIntervalSince(started)
        print("CATALOG_LIVE_DETAIL_PLAY_SECONDS \(String(format: "%.2f", elapsed)) id=\(selectedID) prefix=\(capturePrefix)")
        capture("\(capturePrefix)-detail-play")
        XCTAssertLessThan(elapsed, 8, "Play should arrive within a few seconds of the detail hero on a warm preview")
        XCUIRemote.shared.press(.down)
        let episode = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bgm-ep-' AND hasFocus == true")).firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 10), "Episode row must be focusable")
        Thread.sleep(forTimeInterval: 8)
        capture("\(capturePrefix)-detail-episodes")
        // Synopsis / airing labels are static text; prove the about block is on screen.
        XCTAssertTrue(
            app.descendants(matching: .any)["detail-meta-pill"].waitForExistence(timeout: 4)
                || app.staticTexts.matching(NSPredicate(format: "label CONTAINS '话'")).firstMatch.exists,
            "Detail meta / about content should be visible with stills"
        )
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(stage.waitForExistence(timeout: 8))
        expectFocus(app, selectedID)
        capture("\(capturePrefix)-detail-return-preview")
    }

    func testLiveSearchAndLibraryPreviewPaths() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real content UI")
        check("search", prefix: "search-bgm-", stageID: "search-preview-stage", live: true)
        check("library", prefix: "library-bgm-", stageID: "profile-preview-stage", live: true)
    }

    func testHeroDetailsAndCategoryFocusSelection() {
        let app = launch("discover")
        // A featured work with seeded progress exposes [继续第 N 话 (hero-primary)]
        // [查看详细 (hero-detail)]; the detail pill is the explicit detail entry.
        XCTAssertTrue(app.buttons["hero-detail"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.buttons["hero-detail"].label, "查看详细")
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 0.4)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 10))
        capture("hero-view-details")
        app.terminate()

        let library = launch("library")
        defer { library.terminate() }
        XCTAssertTrue(library.buttons["library-filter-all"].waitForExistence(timeout: 15))
        // The redesigned page opens on a poster; Up reaches the category rail.
        for _ in 0..<3 where !library.buttons["library-filter-all"].hasFocus { XCUIRemote.shared.press(.up) }
        expectFocus(library, "library-filter-all")
        for _ in 0..<5 { XCUIRemote.shared.press(.right) }
        expectFocus(library, "library-filter-paused")
        XCTAssertTrue(library.buttons["library-empty"].waitForExistence(timeout: 6),
            "Focusing an empty category must apply it without Select")
        capture("library-category-applies-on-focus")
    }
}
