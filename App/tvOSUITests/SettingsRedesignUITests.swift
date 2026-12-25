import XCTest

/// Acceptance for the five rebuilt settings pages (SETTINGS-IMPL-001).
///
/// These tests drive the real app in the simulator with fixture data only: they
/// check the native presentation is reachable with the remote, that the
/// documented states exist (unconfigured, checking, cancelled, failed, expired,
/// empty), and that selecting/back restores the expected page.
@MainActor
final class SettingsRedesignUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(_ arguments: [String], environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "settings-ui-tests"
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launchArguments = ["--demo-fixtures", "--demo-reduce-motion"] + arguments
        app.launch()
        app.activate()
        return app
    }

    /// Same launch without the reduce-motion override, used only for the
    /// limited screen recording of the real transitions.
    private func launchMotion(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchEnvironment["DOKI_TEST_CREDENTIAL_NAMESPACE"] = "settings-ui-tests"
        app.launchArguments = ["--demo-fixtures"] + arguments
        app.launch()
        app.activate()
        return app
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func systemSheet(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.sheets.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func currentFocus(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
    }

    /// Any accessible element whose label starts with the text.
    private func hasLabel(_ app: XCUIApplication, _ label: String) -> Bool {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", label))
            .firstMatch.waitForExistence(timeout: 3)
    }

    /// Press Down until the focused row carries this label.
    private func focusRow(_ app: XCUIApplication, label: String, moves: Int = 40) -> Bool {
        for _ in 0..<moves {
            let focused = currentFocus(app)
            if focused.exists, focused.label.hasPrefix(label) { return true }
            XCUIRemote.shared.press(.down)
        }
        let focused = currentFocus(app)
        return focused.exists && focused.label.hasPrefix(label)
    }

    private func waitForLabel(_ app: XCUIApplication, _ label: String, timeout: TimeInterval = 8) -> Bool {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", label))
            .firstMatch.waitForExistence(timeout: timeout)
    }

    /// Focus moves top-down through custom settings rows; confirmation dialogs
    /// are a horizontal band, so they move right.
    private func select(_ app: XCUIApplication, _ target: XCUIElement, moves: Int = 18) {
        XCTAssertTrue(target.waitForExistence(timeout: 12))
        if pressIfFocused(app, target) { return }
        let inSheet = app.sheets.count > 0
        for _ in 0..<moves {
            XCUIRemote.shared.press(inSheet ? .right : .down)
            if pressIfFocused(app, target) { return }
        }
        if !inSheet {
            for _ in 0..<moves {
                XCUIRemote.shared.press(.up)
                if pressIfFocused(app, target) { return }
            }
        }
        XCTFail("Cannot focus \(target.identifier)")
    }

    private func pressIfFocused(_ app: XCUIApplication, _ target: XCUIElement) -> Bool {
        if target.hasFocus { XCUIRemote.shared.press(.select); return true }
        return false
    }
    func testServicesOverviewSavesStateAndCheckCanBeCancelled() {
        let app = launch(["--demo-route", "integration", "--demo-dark", "--demo-service-credentials"],
                         environment: ["DOKI_SERVICE_CHECK_SCENARIO": "slow"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["服务与连接"].waitForExistence(timeout: 15))
        XCTAssertTrue(waitForLabel(app, "凭据已保存"))
        capture("services-overview-saved-dark")

        select(app, app.buttons["services-link-tmdb"])
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 10))
        XCTAssertTrue(waitForLabel(app, "尚未检查"))
        capture("service-tmdb-detail-dark")

        select(app, app.buttons["service-tmdb-check"])
        XCTAssertTrue(app.staticTexts["正在检查…"].waitForExistence(timeout: 6))
        capture("service-tmdb-checking")

        select(app, app.buttons["service-tmdb-check"])
        XCTAssertTrue(waitForLabel(app, "尚未检查", timeout: 6),
                      "Cancelling a bounded check returns to the neutral state")
        capture("service-tmdb-cancelled")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["服务与连接"].waitForExistence(timeout: 6))
    }

    func testServiceAuthenticationFailureIsReportedWithoutDroppingCredentials() {
        let app = launch(["--demo-route", "integration", "--demo-dark", "--demo-service-credentials"],
                         environment: ["DOKI_SERVICE_CHECK_SCENARIO": "auth"])
        defer { app.terminate() }
        select(app, app.buttons["services-link-danmaku"])
        XCTAssertTrue(app.staticTexts["弹弹play"].waitForExistence(timeout: 10))
        XCTAssertTrue(waitForLabel(app, "凭据已保存"))
        select(app, app.buttons["service-danmaku-check"])
        XCTAssertTrue(waitForLabel(app, "鉴权失败", timeout: 15),
                      "An authentication failure is its own state")
        XCTAssertTrue(waitForLabel(app, "凭据已保存"),
                      "A failed check must not delete the saved credential")
        capture("service-danmaku-auth-failure")
    }

    func testUnconfiguredServiceCannotBeCheckedAndOffersFields() {
        let app = launch(["--demo-route", "integration", "--demo-light"])
        defer { app.terminate() }
        XCTAssertTrue(waitForLabel(app, "未配置"))
        capture("services-overview-unconfigured-light")
        select(app, app.buttons["services-link-tmdb"])
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 10))
        XCTAssertTrue(waitForLabel(app, "先保存凭据再检查连接。"))
        capture("service-tmdb-detail-light")
        let check = app.buttons["service-tmdb-check"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertFalse(check.isEnabled, "An unconfigured service cannot be checked")
        for _ in 0..<8 where !app.buttons["service-tmdb-edit"].hasFocus { XCUIRemote.shared.press(.down) }
        XCTAssertFalse(app.buttons["service-tmdb-check"].hasFocus,
                       "The disabled row is skipped by the focus engine")
        XCTAssertTrue(waitForLabel(app, "尚未检查"),
                      "A disabled check must not produce a fake result")
        select(app, app.buttons["service-tmdb-edit"])
        XCTAssertTrue(
            app.secureTextFields["service-tmdb-token"].waitForExistence(timeout: 8)
            || app.secureTextFields["粘贴 Read Access Token"].waitForExistence(timeout: 2),
            "TMDB token field"
        )
        capture("service-tmdb-token-form-light")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 6))

        let relayRow = app.buttons["service-tmdb-relay"]
        XCTAssertTrue(relayRow.waitForExistence(timeout: 6), "自建加速域名入口应存在")
        select(app, relayRow)
        XCTAssertTrue(app.staticTexts["TMDB 自建加速"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.textFields["service-tmdb-relay-host"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.secureTextFields["service-tmdb-relay-key"].exists)
        XCTAssertTrue(app.buttons["service-tmdb-relay-save"].exists)
        capture("service-tmdb-relay-form-light")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 6))
    }

    func testServiceDanmakuCredentialFormHasBothFields() {
        let app = launch(["--demo-route", "danmaku-credentials", "--demo-dark"])
        defer { app.terminate() }
        let appID = app.textFields["service-danmaku-appid"]
        XCTAssertTrue(appID.waitForExistence(timeout: 12), "AppId field")
        XCTAssertTrue(app.secureTextFields["service-danmaku-secret"].exists, "AppSecret field")
        capture("service-danmaku-credential-form")

        // Move focus between the two fields and grab frames immediately.
        // A delayed white shell would leave two bright bands for a beat.
        for _ in 0..<5 where !appID.hasFocus { XCUIRemote.shared.press(.up) }
        capture("cred-focus-appid")
        XCUIRemote.shared.press(.down)
        capture("cred-focus-down-immediate")
        XCUIRemote.shared.press(.up)
        capture("cred-focus-up-immediate")
        XCUIRemote.shared.press(.down)
        capture("cred-focus-down-again")

        // Rapid swap so a parallel simctl recording can catch mid-transition frames.
        for _ in 0..<8 {
            XCUIRemote.shared.press(.up)
            XCUIRemote.shared.press(.down)
        }
        capture("cred-focus-after-rapid-swap")
    }

    func testBuiltInServicesShowReadyStateAndAllowCheckInDarkAndLight() {
        let dark = launch(["--demo-route", "integration", "--demo-dark", "--demo-builtin-services"])
        XCTAssertTrue(dark.staticTexts["服务与连接"].waitForExistence(timeout: 15))
        XCTAssertTrue(waitForLabel(dark, "已内置服务"))
        capture("services-overview-builtin-dark")

        select(dark, dark.buttons["services-link-tmdb"])
        XCTAssertTrue(dark.staticTexts["TMDB 图片"].waitForExistence(timeout: 10))
        XCTAssertTrue(waitForLabel(dark, "已内置服务"))
        XCTAssertTrue(waitForLabel(dark, "内置云端加速"))
        capture("service-tmdb-builtin-dark")

        let tmdbCheck = dark.buttons["service-tmdb-check"]
        XCTAssertTrue(tmdbCheck.waitForExistence(timeout: 6))
        XCTAssertTrue(tmdbCheck.isEnabled, "Built-in TMDB service should be checkable without manual token")
        select(dark, tmdbCheck)
        XCTAssertTrue(waitForLabel(dark, "上次通过于", timeout: 12))
        XCTAssertTrue(waitForLabel(dark, "TMDB 云端服务可访问", timeout: 6))
        capture("service-tmdb-builtin-passed-dark")

        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(dark.staticTexts["服务与连接"].waitForExistence(timeout: 6))

        select(dark, dark.buttons["services-link-danmaku"])
        XCTAssertTrue(dark.staticTexts["弹弹play"].waitForExistence(timeout: 10))
        XCTAssertTrue(waitForLabel(dark, "已内置服务"))
        capture("service-danmaku-builtin-dark")

        let danmakuCheck = dark.buttons["service-danmaku-check"]
        XCTAssertTrue(danmakuCheck.waitForExistence(timeout: 6))
        XCTAssertTrue(danmakuCheck.isEnabled, "Built-in Dandanplay service should be checkable without manual secret")
        select(dark, danmakuCheck)
        XCTAssertTrue(waitForLabel(dark, "上次通过于", timeout: 12))
        XCTAssertTrue(waitForLabel(dark, "弹弹play 可访问", timeout: 6))
        capture("service-danmaku-builtin-passed-dark")
        dark.terminate()

        let light = launch(["--demo-route", "integration", "--demo-light", "--demo-builtin-services"])
        defer { light.terminate() }
        XCTAssertTrue(light.staticTexts["服务与连接"].waitForExistence(timeout: 15))
        XCTAssertTrue(waitForLabel(light, "已内置服务"))
        capture("services-overview-builtin-light")
        select(light, light.buttons["services-link-tmdb"])
        XCTAssertTrue(light.staticTexts["TMDB 图片"].waitForExistence(timeout: 10))
        XCTAssertTrue(waitForLabel(light, "已内置服务"))
        capture("service-tmdb-builtin-light")
    }

    /// TMDB「资料语言」：跟随系统 → 英文 → 再回跟随系统，遥控器可进可出。
    func testTMDBLanguagePickerFollowSystemAndManualOverride() {
        let app = launch(["--demo-route", "integration", "--demo-dark", "--demo-service-credentials"])
        defer { app.terminate() }
        select(app, app.buttons["services-link-tmdb"])
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 10))
        capture("service-tmdb-language-row")

        let languageRow = app.descendants(matching: .any)["service-tmdb-language"].firstMatch
        XCTAssertTrue(languageRow.waitForExistence(timeout: 8), "资料语言行必须存在")
        select(app, languageRow)
        XCTAssertTrue(app.buttons["settings-option-跟随系统"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["settings-option-English"].exists)
        capture("service-tmdb-language-list")

        select(app, app.buttons["settings-option-English"])
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 8))
        XCTAssertTrue(languageRowHasValue(app, "English"), "手动选择后行值应显示 English")
        capture("service-tmdb-language-english")

        select(app, languageRow)
        XCTAssertTrue(app.buttons["settings-option-跟随系统"].waitForExistence(timeout: 8))
        select(app, app.buttons["settings-option-跟随系统"])
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 8))
        XCTAssertTrue(languageRowHasValue(app, "跟随系统"), "改回跟随系统后行值应恢复")
        capture("service-tmdb-language-system")
        select(app, languageRow)
        XCTAssertTrue(app.buttons["settings-option-跟随系统"].waitForExistence(timeout: 8))
        capture("service-tmdb-language-system-checked")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["TMDB 图片"].waitForExistence(timeout: 6))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["服务与连接"].waitForExistence(timeout: 6))
    }

    private func languageRowHasValue(_ app: XCUIApplication, _ needle: String) -> Bool {
        let row = app.descendants(matching: .any)["service-tmdb-language"].firstMatch
        guard row.waitForExistence(timeout: 4) else { return false }
        if row.value as? String == needle { return true }
        if (row.value as? String)?.contains(needle) == true { return true }
        if row.label.contains(needle) { return true }
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", needle, needle))
            .firstMatch.waitForExistence(timeout: 4)
    }

    /// Drives the native push/pop and the player cover with motion enabled so a
    /// limited recording can show the transitions instead of still frames.
    func testMotionWithoutReduceMotion() {
        let app = launchMotion(["--demo-route", "danmaku", "--demo-dark"])
        defer { app.terminate() }
        let font = app.buttons["danmaku-row-font"]
        select(app, font)
        XCTAssertTrue(app.buttons["settings-option-标准 · 1.00x"].waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 2.0)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["弹幕"].waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1.0)
        app.terminate()

        let history = launchMotion(["--demo-account", "--demo-route", "history", "--demo-dark"])
        defer { history.terminate() }
        let row = history.buttons.matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", "history-day-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        Thread.sleep(forTimeInterval: 1.5)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(history.staticTexts["player-clock"].waitForExistence(timeout: 25))
        Thread.sleep(forTimeInterval: 2.5)
        XCUIRemote.shared.press(.menu)
        Thread.sleep(forTimeInterval: 2.0)
    }

    // MARK: - 播放历史

    func testHistoryShowsOneDatedRowPerChapterAndStartsOnResumableRow() {
        let app = launch(["--demo-account", "--demo-route", "history", "--demo-dark"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["播放历史"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["继续观看"].exists,
                       "A chapter must not appear in a second continue-watching copy")
        // Day section titles live in TVWall headers with accessibilityElementsHidden,
        // so assert the dated chapter rows themselves rather than "今天"/"昨天" StaticText.
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "history-day-"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8), "Seeded history exposes chapter rows")
        XCTAssertGreaterThanOrEqual(rows.count, 4)
        let focused = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 6), "A chapter row owns the initial focus")
        XCTAssertEqual(focused.label, rows.firstMatch.label,
                       "The most recent resumable chapter is the default entry")
        XCTAssertTrue(focused.label.contains("看到"), focused.label)
        capture("history-default-resumable-dark")

        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["player-clock"].waitForExistence(timeout: 20),
                      "Selecting a history row opens the player")
        capture("history-row-opens-player")
        XCUIRemote.shared.press(.menu)
    }

    func testHistoryLightReducedEffectsAndEmptyState() {
        let app = launch(["--demo-route", "history", "--demo-light",
                          "--demo-reduce-motion", "--demo-reduce-transparency"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["播放历史"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["本机记录 · 登录 Bangumi 后可同步收藏与已看"].exists)
        capture("history-signed-out-light")

        app.terminate()
        let empty = launch(["--demo-account", "--demo-clear-history", "--demo-route", "history", "--demo-dark"])
        defer { empty.terminate() }
        XCTAssertTrue(empty.staticTexts["这台电视上还没有播放记录"].waitForExistence(timeout: 15))
        let action = empty.buttons["history-go-discover"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        capture("history-empty-dark")
        select(empty, action)
        XCTAssertTrue(empty.buttons["hero-primary"].waitForExistence(timeout: 12),
                      "The empty state sends the user to discovery")
    }

    func testHistoryManageClearAllUsesSystemConfirmationForThisTV() {
        let app = launch(["--demo-account", "--demo-route", "history-manage", "--demo-light"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["管理播放记录"].waitForExistence(timeout: 15))
        capture("history-manage-light")
        XCUIRemote.shared.press(.down)
        capture("history-manage-row-focused")
        XCUIRemote.shared.press(.up)
        select(app, app.buttons["history-clear-all"])
        XCTAssertTrue(systemSheet(app, "清除这台电视的全部本机播放记录").waitForExistence(timeout: 6))
        capture("history-clear-confirmation")
        select(app, app.buttons["全部清除"].firstMatch)
        XCTAssertTrue(app.staticTexts["这台电视还没有播放记录。"].waitForExistence(timeout: 6))
        capture("history-manage-empty")
    }

    // MARK: - 弹幕

    func testDanmakuFirstScreenOpensNativeChoiceListAndAdvancedPage() {
        let app = launch(["--demo-route", "danmaku", "--demo-light"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["弹幕"].waitForExistence(timeout: 15))
        for label in ["启用弹幕", "字号", "不透明度", "密度", "显示区域", "更多弹幕设置"] {
            XCTAssertTrue(hasLabel(app, label), label)
        }
        capture("danmaku-first-light")

        select(app, app.buttons["danmaku-row-font"])
        XCTAssertTrue(app.buttons["settings-option-大 · 1.30x"].waitForExistence(timeout: 8))
        capture("danmaku-font-options")
        select(app, app.buttons["settings-option-大 · 1.30x"])
        XCTAssertTrue(waitForLabel(app, "大 · 1.30x"),
                      "Choosing an option applies immediately and returns to the row")

        // Put the default back so later launches/screenshots start neutral.
        select(app, app.buttons["danmaku-row-font"])
        select(app, app.buttons["settings-option-标准 · 1.00x"])
        XCTAssertTrue(waitForLabel(app, "标准 · 1.00x"))

        select(app, app.buttons["danmaku-advanced"])
        XCTAssertTrue(app.staticTexts["更多弹幕设置"].waitForExistence(timeout: 8))
        for label in ["速度", "描边", "字重", "彩色弹幕", "滚动弹幕", "顶部固定", "底部固定"] {
            XCTAssertTrue(hasLabel(app, label), label)
        }
        // The lower sections are reachable by remote: focus moves down through
        // the source rows to the keyword editor and the cache action.
        XCTAssertTrue(focusRow(app, label: "清理弹幕缓存"),
                      "The native form scrolls down to the cache action")
        XCTAssertTrue(hasLabel(app, "已确认匹配"), "匹配 section")
        XCTAssertTrue(app.textFields["danmaku-keyword-input"].waitForExistence(timeout: 3)
                      || hasLabel(app, "输入不想看到的词"),
                      "屏蔽词 input")
        capture("danmaku-advanced-light")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["弹幕"].waitForExistence(timeout: 8))
    }

    // MARK: - 播放源

    func testSourceOverviewCountsSitesAndDetailKeepsEnableSeparateFromRecords() {
        let app = launch(["--demo-route", "source", "--demo-source-catalog", "--demo-dark"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["播放源"].waitForExistence(timeout: 15))
        let summaryElement = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '条规则 · ' AND label CONTAINS '个站点'")).firstMatch
        XCTAssertTrue(summaryElement.waitForExistence(timeout: 6), "Source summary must show rule and station counts")
        let numbers = summaryElement.label.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap(Int.init)
        XCTAssertEqual(numbers.count, 2, "Expected rule count and station count in \(summaryElement.label)")
        XCTAssertGreaterThan(numbers[0], 0, "Expected at least one source rule in \(summaryElement.label)")
        XCTAssertGreaterThanOrEqual(numbers[0], numbers[1], "Station count cannot exceed rule count (\(summaryElement.label))")
        XCTAssertTrue(waitForLabel(app, "已启用"))
        capture("sources-overview-dark")

        let row = app.buttons["sources-row-doki-maintained-7sefun"]
        select(app, row)
        XCTAssertTrue(app.staticTexts["观测记录"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitForLabel(app, "这台电视暂无实播记录"))
        capture("source-detail-empty-records-dark")

        select(app, app.descendants(matching: .any)["source-enabled-toggle"].firstMatch)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(waitForLabel(app, "已停用", timeout: 6),
                      "The enable switch is the user's choice and persists on the list")

        // Restore the fixture switch so later runs start from the default.
        select(app, row)
        select(app, app.descendants(matching: .any)["source-enabled-toggle"].firstMatch)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(waitForLabel(app, "已启用", timeout: 6))
    }

    func testSourceSubscriptionPageKeepsPanelAndMenuBack() {
        let app = launch(["--demo-route", "source", "--demo-source-catalog",
                          "--demo-maintenance-settings", "--demo-light"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["规则订阅"].waitForExistence(timeout: 15))
        XCTAssertTrue(waitForLabel(app, "随包默认"))
        XCTAssertTrue(app.textFields["source-subscription-address"].exists)
        capture("source-subscription-light")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["播放源"].waitForExistence(timeout: 8))
    }

    func testSourceSubscriptionRejectsInvalidAddressAndKeepsPage() {
        let app = launch(["--demo-route", "source", "--demo-source-catalog",
                          "--demo-maintenance-settings", "--demo-maintenance-invalid"])
        defer { app.terminate() }
        let field = app.textFields["source-subscription-address"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertEqual(field.value as? String, "http://invalid.example/catalog.json")
        select(app, app.buttons["source-subscription-save"])
        XCTAssertTrue(app.staticTexts["请输入不含令牌或查询参数的公开 HTTPS 规则文件地址。"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["规则订阅"].exists, "A failed update stays on this page")
        capture("source-subscription-validation-failure")
    }

    // MARK: - Bangumi 账号

    func testLockedSignInChoosesMethodThenSkip() {
        let app = launch(["--demo-auth-required", "--demo-light"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["auth-method-email"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["auth-method-token"].exists)
        XCTAssertTrue(app.buttons["auth-skip"].exists)
        XCTAssertFalse(app.textFields["auth-email"].exists,
                       "The methods are separate entries, not one mixed form")
        capture("auth-choice-locked-light")

        select(app, app.buttons["auth-method-email"])
        XCTAssertTrue(app.textFields["auth-email"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.secureTextFields["auth-password"].exists)
        XCTAssertTrue(app.buttons["auth-refresh-captcha"].exists)
        XCTAssertTrue(app.images["auth-captcha-image"].waitForExistence(timeout: 8),
                      "The fixture captcha group is visible as one block")
        capture("auth-email-form-light")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["auth-method-token"].waitForExistence(timeout: 8))

        select(app, app.buttons["auth-method-token"])
        XCTAssertTrue(app.secureTextFields["auth-token"].waitForExistence(timeout: 8))
        capture("auth-token-form-light")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["auth-skip"].waitForExistence(timeout: 8))
        select(app, app.buttons["auth-skip"])
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 12))
        capture("auth-skipped-home")
    }

    /// Leave the system tvOS keyboard.
    /// Prefer explicit Done; Menu is what users often press and must keep the draft
    /// (LOGIN-INPUT-001). Never bare `.select` — that types the focused letter key.
    private func confirmTVKeyboard(_ app: XCUIApplication) {
        let names = ["完成", "Done", "Continue", "继续"]
        for name in names {
            let matches = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name))
            let button = matches.firstMatch
            if button.exists {
                select(app, button, moves: 40)
                return
            }
        }
        // User-shaped path: Menu cancels the keyboard UI but our field keeps the draft.
        XCUIRemote.shared.press(.menu)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    func testEmailSubmitFailureKeepsFormAndClearsSecret() {
        let app = launch(["--demo-auth-required", "--demo-dark"],
                         environment: ["DOKI_AUTH_TEST_SCENARIO": "invalid"])
        defer { app.terminate() }
        select(app, app.buttons["auth-method-email"])
        let email = app.textFields["auth-email"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        select(app, email)
        email.typeText("user@example.com")
        confirmTVKeyboard(app)
        XCTAssertEqual(app.textFields["auth-email"].value as? String, "user@example.com")
        // Binding must update too — footer hint is driven by the Observable draft,
        // not by UITextField.text alone (LOGIN-INPUT-001 physical wipe regression).
        XCTAssertFalse(
            app.staticTexts["填写 Bangumi 邮箱后可登录"].waitForExistence(timeout: 2),
            "Email draft must clear the missing-email footer after keyboard dismiss"
        )
        let password = app.secureTextFields["auth-password"]
        select(app, password)
        password.typeText("fixture-password")
        confirmTVKeyboard(app)
        XCTAssertNotEqual(app.secureTextFields["auth-password"].value as? String, "密码",
                          "The password field must contain the typed secret")
        let captcha = app.textFields["auth-captcha"]
        select(app, captcha)
        captcha.typeText("7392")
        confirmTVKeyboard(app)
        XCTAssertEqual(app.textFields["auth-captcha"].value as? String, "7392")
        XCTAssertFalse(
            app.staticTexts["填写图片验证码后可登录"].exists,
            "Captcha draft must clear the missing-captcha footer"
        )
        select(app, app.buttons["auth-login"])
        XCTAssertTrue(app.staticTexts["auth-error"].waitForExistence(timeout: 15),
                      "A rejected login reports an error in place")
        XCTAssertTrue(app.textFields["auth-email"].exists, "The form stays available for a retry")
        XCTAssertFalse(app.buttons["hero-primary"].exists, "A failed login never unlocks the app")
        capture("auth-email-rejected")
    }

    func testExpiredSessionShowsNoticeOnChoicePage() {
        let app = launch(["--demo-auth-required", "--demo-auth-saved-session", "--demo-light",
                          "--demo-route", "auth"],
                         environment: ["DOKI_AUTH_TEST_SCENARIO": "invalid"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["auth-expired"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["auth-method-email"].exists)
        XCTAssertFalse(app.buttons["auth-skip"].exists,
                       "An already-open local app continues in place instead of showing launch onboarding")
        capture("auth-expired-choice")
    }

    func testSignedInAccountManagementExplainsLogoutScope() {
        let app = launch(["--demo-account", "--demo-route", "auth", "--demo-light"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Bangumi 账号"].waitForExistence(timeout: 15))
        XCTAssertTrue(waitForLabel(app, "@doki-demo"))
        capture("auth-manage-light")
        select(app, app.buttons["auth-logout"])
        XCTAssertTrue(systemSheet(app, "退出这台电视的 Bangumi 账号").waitForExistence(timeout: 6))
        capture("auth-logout-confirmation")
        select(app, app.buttons["取消"].firstMatch)
        XCTAssertTrue(app.staticTexts["Bangumi 账号"].waitForExistence(timeout: 6))
    }

    func testProgressSyncSettingsScreenNavigationAndPresetLayout() {
        let app = launch(["--demo-route", "integration", "--demo-dark"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["服务与连接"].waitForExistence(timeout: 15))
        let row = app.buttons["services-link-progress-sync"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        capture("integration-with-progress-sync-dark")
        select(app, row)
        XCTAssertTrue(app.staticTexts["进度与偏好同步"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["progress-sync-enabled"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["progress-sync-save"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["progress-sync-check"].isEnabled,
                       "Checking connection without a URL draft stays disabled")
        capture("progress-sync-settings-dark")
        if app.buttons["progress-sync-quick-preset"].exists {
            select(app, app.buttons["progress-sync-quick-preset"])
            XCTAssertTrue(app.buttons["progress-sync-now"].waitForExistence(timeout: 8))
            capture("progress-sync-settings-configured-dark")
        }
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.staticTexts["服务与连接"].waitForExistence(timeout: 6))
    }

    func testProgressSyncSettingsLightAppearance() {
        let app = launch(["--demo-route", "progress-sync", "--demo-light", "--demo-reduce-transparency"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["进度与偏好同步"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["progress-sync-save"].waitForExistence(timeout: 6))
        capture("progress-sync-settings-light")
    }

    func testAboutShowsVersionAndDataSources() {
        let app = launch(["--demo-route", "about", "--demo-dark"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["关于 Doki"].waitForExistence(timeout: 15))
        XCTAssertTrue(waitForLabel(app, "版本"))
        for text in ["Bangumi", "TMDB", "弹弹play", "bgmlist"] {
            XCTAssertTrue(
                app.staticTexts
                    .containing(NSPredicate(format: "label CONTAINS %@", text))
                    .firstMatch
                    .waitForExistence(timeout: 5),
                "About must keep the \(text) attribution"
            )
        }
        capture("about-dark")
    }
}
