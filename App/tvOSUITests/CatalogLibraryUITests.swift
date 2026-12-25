import XCTest

/// Acceptance coverage for the redesigned 番剧库 (CATALOG-IMPL-002): one-line
/// header, six-column poster wall, the poster → preview → detail path, the
/// single draft-based filter form, applied-condition chips, and every loading /
/// cancel / empty / failure / paging / window / end state.
///
/// Fixtures are self-made (`--demo-fixtures`); screenshots are evidence for the
/// state, not proof of real network data.
@MainActor
final class CatalogLibraryUITests: XCTestCase {
    private func launch(_ extra: [String] = [], light: Bool = false,
                        tab: String = "catalog") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures"]
            + (light ? ["--demo-light"] : ["--demo-dark"])
            + ["--demo-reduce-motion"]
            + (tab.isEmpty ? [] : ["--demo-tab", tab])
            + extra
        app.launch(); app.activate()
        return app
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        Thread.sleep(forTimeInterval: 0.5)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    // MARK: Focus helpers

    private func focusedID(_ app: XCUIApplication) -> String {
        app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch.identifier
    }

    private func focused(_ app: XCUIApplication, _ id: String) -> Bool {
        let button = app.buttons[id]
        if button.exists && button.hasFocus { return true }
        let cell = app.cells.containing(.button, identifier: id).firstMatch
        return cell.exists && cell.hasFocus
    }

    private func waitFocused(_ app: XCUIApplication, _ id: String,
                             timeout: TimeInterval = 8) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if focused(app, id) { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return false
    }

    /// The header line is the wall's first row: up reaches it from anywhere on
    /// the page without opening the sidebar.
    private func focusTool(_ app: XCUIApplication, _ id: String) {
        XCTAssertTrue(app.buttons["catalog-tool-filter"].waitForExistence(timeout: 12))
        for _ in 0..<8 {
            if waitFocused(app, id, timeout: 0.4) { return }
            if focused(app, "catalog-tool-filter") || focused(app, "catalog-tool-sort") {
                XCUIRemote.shared.press(id == "catalog-tool-filter" ? .left : .right)
            } else {
                XCUIRemote.shared.press(.up)
            }
        }
        XCTFail("\(id) must be reachable in the header line")
    }

    private func focusFirstCard(_ app: XCUIApplication, _ prefix: String = "catalog-bgm-") {
        for _ in 0..<5 {
            let card = app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", prefix)).firstMatch
            if card.exists { return }
            XCUIRemote.shared.press(.down)
        }
        XCTFail("The poster wall must own focus after moving down")
    }

    private let chipOrder = [
        "catalog-chip-year", "catalog-chip-season", "catalog-chip-form",
        "catalog-chip-tag", "catalog-chip-sort",
        "catalog-chip-rating", "catalog-chip-votes",
        "catalog-chip-unfollowed",
        "catalog-chip-clear"
    ]

    /// Applied-condition chips live on the row directly under the header line.
    private func focusChip(_ app: XCUIApplication, _ id: String) {
        XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 10), "\(id) missing from the chip row")
        focusTool(app, "catalog-tool-filter")
        XCUIRemote.shared.press(.down)
        let activeChips = chipOrder.filter { app.buttons[$0].exists }
        let current = focusedID(app)
        guard let from = activeChips.firstIndex(of: current), let target = activeChips.firstIndex(of: id) else {
            XCTFail("The chip row must own focus after Down (got \(current))")
            return
        }
        // Never press left at the first chip: that opens the navigation rail.
        for _ in 0..<abs(target - from) {
            XCUIRemote.shared.press(target < from ? .left : .right)
        }
        XCTAssertTrue(waitFocused(app, id, timeout: 4), "\(id) must be focused in the chip row")
    }

    /// Page-footer actions live at the end of the wall; scroll down so offscreen
    /// cells enter the preload window before checking focus/existence.
    private func focusFooterAction(_ app: XCUIApplication, _ id: String) {
        _ = app.buttons[id].waitForExistence(timeout: 1.5)
        for _ in 0..<18 {
            if focused(app, id) { return }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.18)
        }
        XCTAssertTrue(app.buttons[id].exists, "\(id) missing from the footer")
        XCTFail("\(id) must be reachable at the end of the wall")
    }

    /// The single primary action of a short state sits below its message.
    private func focusStateAction(_ app: XCUIApplication, _ id: String) {
        XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 12), "\(id) missing from the state")
        for _ in 0..<6 {
            if focused(app, id) { return }
            let current = focusedID(app)
            if current == "catalog-tool-filter" || current == "catalog-tool-sort"
                || current.hasPrefix("catalog-chip-") {
                XCUIRemote.shared.press(.down)
            } else {
                XCUIRemote.shared.press(.up)
            }
        }
        XCTFail("\(id) must be reachable from the header line")
    }

    private func openFilter(_ app: XCUIApplication) {
        focusTool(app, "catalog-tool-filter")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "形式 ·")).firstMatch
            .waitForExistence(timeout: 10),
                      "筛选 must open the native filter menu")
    }

    /// Native tvOS menus render as focusable cells inside a system popup.
    /// Move Down until the cell whose label contains `text` owns focus.
    private func focusMenuLabel(_ app: XCUIApplication, containing text: String,
                                maxMoves: Int = 22) -> Bool {
        let target = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        guard target.waitForExistence(timeout: 6) else { return false }
        for _ in 0..<maxMoves {
            let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if focused.exists && focused.label.contains(text) { return true }
            if focused.exists && focused.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists { return true }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    @discardableResult
    private func chooseMenuLabel(_ app: XCUIApplication, containing text: String,
                                 maxMoves: Int = 22) -> Bool {
        guard focusMenuLabel(app, containing: text, maxMoves: maxMoves) else { return false }
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.45)
        return true
    }

    /// Opens the native filter menu and walks submenu titles down to `path`.
    /// Intermediate items open submenus; the final item applies and dismisses.
    private func applyFilter(_ app: XCUIApplication, _ path: [String],
                             file: StaticString = #filePath, line: UInt = #line) {
        openFilter(app)
        for (index, label) in path.enumerated() {
            XCTAssertTrue(focusMenuLabel(app, containing: label),
                          "Filter menu item \(label) missing", file: file, line: line)
            XCUIRemote.shared.press(.select)
            Thread.sleep(forTimeInterval: 0.45)
            if index < path.count - 1 {
                XCTAssertTrue(app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
                    .waitForExistence(timeout: 6),
                              "Submenu after \(label) did not open", file: file, line: line)
            }
        }
    }

    private func menuCell(_ app: XCUIApplication, label: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func openQuickSort(_ app: XCUIApplication) {
        focusTool(app, "catalog-tool-sort")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["排序"].firstMatch.waitForExistence(timeout: 10)
                      || app.descendants(matching: .any)
                        .matching(NSPredicate(format: "label == %@", "排序")).firstMatch
                        .waitForExistence(timeout: 2),
                      "The quick sort entry must open a native menu")
    }

    private func dismissMenu(_ app: XCUIApplication) {
        XCUIRemote.shared.press(.menu)
        Thread.sleep(forTimeInterval: 0.5)
    }

    // MARK: Header and wall

    func testCompactHeaderAndPosterWall() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-tool-filter"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["catalog-tool-sort"].exists)
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 8))
        // The default state has no applied chips and no repeated summary.
        XCTAssertFalse(app.buttons["catalog-chip-clear"].exists)
        XCTAssertFalse(app.buttons["catalog-chip-year"].exists)
        // The header line is visible with 筛选 and the current order; the stage
        // screenshots cover its typography.
        XCTAssertEqual(app.buttons["catalog-tool-filter"].label.contains("筛选"), true)
        // The first card owns focus directly on the compact wall.
        XCTAssertTrue(waitFocused(app, "catalog-bgm-700000"), "the wall must open on its first poster")
        // Cards carry only the cover and the name: no per-card year/episode row.
        let card = app.buttons["catalog-bgm-700000"]
        XCTAssertFalse(card.label.contains("话"), "the compact card must not repeat episode counts")
        capture("catalog-wall-dark", app)

        // Six posters share the first row.
        for index in 0..<6 {
            XCTAssertTrue(app.buttons["catalog-bgm-70000\(index)"].exists,
                          "six-column wall is missing card \(index)")
        }
    }

    // MARK: Draft isolation

    func testFilterMenuAppliesImmediatelyAndBackingOutKeepsConditions() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        openFilter(app)
        capture("catalog-native-filter-menu", app)
        XCTAssertTrue(focusMenuLabel(app, containing: "年份"))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(menuCell(app, label: "全部年份").waitForExistence(timeout: 8))
        XCTAssertTrue(focusMenuLabel(app, containing: "2020 年代"))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(menuCell(app, label: "2024 年").waitForExistence(timeout: 8))
        capture("catalog-native-year-decade-menu", app)
        XCTAssertTrue(focusMenuLabel(app, containing: "2024 年"))
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(app.buttons["catalog-chip-year"].waitForExistence(timeout: 10),
                      "Choosing a year applies immediately and shows a chip")
        XCTAssertTrue(app.buttons["catalog-chip-year"].label.contains("2024"))
        XCTAssertTrue(waitFocused(app, "catalog-tool-filter", timeout: 5))
        XCTAssertEqual(app.buttons["catalog-tool-filter"].label, "筛选，已应用 1 项条件")
        capture("catalog-applied-year", app)

        // Opening a submenu and backing out leaves the wall unchanged.
        openFilter(app)
        XCTAssertTrue(focusMenuLabel(app, containing: "形式"))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(menuCell(app, label: "全部形式").waitForExistence(timeout: 8))
        dismissMenu(app)
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "形式 ·")).firstMatch
            .waitForExistence(timeout: 6), "First Menu returns to the root filter menu")
        dismissMenu(app)
        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "catalog-bgm-")).firstMatch
            .waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["catalog-chip-form"].exists,
                       "Backing out must not apply a form")
        XCTAssertTrue(app.buttons["catalog-chip-year"].exists)
        XCTAssertTrue(waitFocused(app, "catalog-tool-filter", timeout: 5))
    }

    func testSubmenuBackReturnsToRootAndResetClearsConditions() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        openFilter(app)
        XCTAssertTrue(focusMenuLabel(app, containing: "形式"))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(menuCell(app, label: "全部形式").waitForExistence(timeout: 8))
        dismissMenu(app)
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "形式 ·")).firstMatch
            .waitForExistence(timeout: 6), "Menu returns to the root filter menu first")
        dismissMenu(app)
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["catalog-chip-form"].exists)

        applyFilter(app, ["年份", "2020 年代", "2023 年"])
        XCTAssertTrue(app.buttons["catalog-chip-year"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["catalog-chip-year"].label.contains("2023"))
        applyFilter(app, ["重置全部筛选"])
        XCTAssertTrue(app.buttons["catalog-chip-year"].waitForNonExistence(timeout: 10),
                      "重置全部筛选 must clear applied conditions")
        XCTAssertEqual(app.buttons["catalog-tool-filter"].label, "筛选")
    }

    func testAppliedChipsRemoveOneConditionAndYearClearsSeason() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        applyFilter(app, ["年份", "2020 年代", "2024 年"])
        XCTAssertTrue(app.buttons["catalog-chip-year"].waitForExistence(timeout: 10))
        applyFilter(app, ["番季", "春 4月"])
        XCTAssertTrue(app.buttons["catalog-chip-season"].waitForExistence(timeout: 10))
        applyFilter(app, ["形式", "OVA"])
        XCTAssertTrue(app.buttons["catalog-chip-form"].waitForExistence(timeout: 10))
        capture("catalog-applied-chips", app)

        focusChip(app, "catalog-chip-form")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["catalog-chip-form"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["catalog-chip-year"].exists)
        XCTAssertTrue(app.buttons["catalog-chip-season"].exists)

        focusChip(app, "catalog-chip-year")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["catalog-chip-year"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["catalog-chip-season"].waitForNonExistence(timeout: 8),
                      "A quarter cannot survive without its year")
        XCTAssertTrue(app.buttons["catalog-tool-filter"].exists)
    }

    func testClearAllRestoresDefaultConditionsAndHeatOrder() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        openQuickSort(app)
        XCTAssertTrue(chooseMenuLabel(app, containing: "评分"))
        XCTAssertTrue(app.buttons["catalog-chip-sort"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["catalog-tool-sort"].label, "排序，评分")
        applyFilter(app, ["形式", "TV"])
        XCTAssertTrue(app.buttons["catalog-chip-form"].waitForExistence(timeout: 10))
        focusChip(app, "catalog-chip-clear")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["catalog-chip-clear"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["catalog-chip-form"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["catalog-chip-sort"].waitForNonExistence(timeout: 8))
        XCTAssertEqual(app.buttons["catalog-tool-sort"].label, "排序，热度")
    }

    func testQuickSortMenuDoesNotOpenNavigationRail() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        openQuickSort(app)
        capture("catalog-native-sort-menu", app)

        XCUIRemote.shared.press(.up)
        Thread.sleep(forTimeInterval: 0.4)
        XCUIRemote.shared.press(.up)
        XCUIRemote.shared.press(.left)
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertFalse(app.buttons["navigation-search"].exists,
                       "A failed move inside the native menu must not open the rail")

        dismissMenu(app)
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["navigation-search"].exists)
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 6),
                      "The page keeps its normal avatar after the menu closes")
        XCTAssertTrue(waitFocused(app, "catalog-tool-sort", timeout: 5))
        capture("catalog-sort-menu-closed", app)
    }

    func testPreviewCollapseRestoresAvatarToHeaderState() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 6))

        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 0.6)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForExistence(timeout: 8),
                      "A lower row opens the shared preview")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForNonExistence(timeout: 8))

        XCTAssertFalse(app.buttons["navigation-avatar"].exists,
                       "The header is still scrolled away, so its avatar must stay hidden")
        capture("catalog-preview-collapse-scrolled-avatar", app)

        XCUIRemote.shared.press(.up)
        XCTAssertTrue(app.buttons["navigation-avatar"].waitForExistence(timeout: 6),
                      "Returning to the first row brings the header avatar back")
    }

    func testLatestOrderIsExplicitAboutFormAndGenreConflicts() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        openQuickSort(app)
        XCTAssertTrue(chooseMenuLabel(app, containing: "最新"))
        XCTAssertTrue(app.buttons["catalog-chip-sort"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["catalog-tool-sort"].label, "排序，最新")

        // Applying a form while 最新 is active flips to 热度 with a visible note.
        applyFilter(app, ["形式", "剧场版"])
        XCTAssertTrue(app.buttons["catalog-chip-form"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["catalog-tool-sort"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["catalog-tool-sort"].label, "排序，热度",
                       "The applied order settles on the compatible value")
        let note = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "已切换到热度排序")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 8), "The switch must explain itself")
        capture("catalog-latest-switch-notice", app)

        openQuickSort(app)
        XCTAssertTrue(menuCell(app, label: "评分").waitForExistence(timeout: 6))
        XCTAssertFalse(menuCell(app, label: "最新").exists,
                       "最新 cannot honour a form condition, so it must not be a dead option")
        capture("catalog-native-sort-no-latest", app)
        dismissMenu(app)
        XCTAssertTrue(app.buttons["catalog-chip-form"].waitForExistence(timeout: 8))
    }

    func testPosterPreviewDetailAndBackPaths() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        focusFirstCard(app)
        let firstCard = focusedID(app)
        XCTAssertTrue(firstCard.hasPrefix("catalog-bgm-"))
        let firstTitle = app.buttons[firstCard].label

        // First confirm opens the work preview, not the detail page.
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["detail-follow"].exists, "One confirm must not jump into the detail")
        let stageTitle = app.descendants(matching: .any)["catalog-preview-title"].firstMatch
        XCTAssertTrue(stageTitle.waitForExistence(timeout: 6))
        XCTAssertTrue(firstTitle.contains(stageTitle.label),
                      "The stage must show the focused work: \(stageTitle.label) vs \(firstTitle)")
        capture("catalog-preview-stage", app)

        // Left/right switches the previewed work inside the same row.
        let firstStageTitle = stageTitle.label
        XCUIRemote.shared.press(.right)
        let second = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", firstStageTitle), object: stageTitle)
        XCTAssertEqual(XCTWaiter.wait(for: [second], timeout: 8), .completed,
                       "Moving right must update the previewed work")
        capture("catalog-preview-second-work", app)
        let secondTitle = stageTitle.label
        XCTAssertNotEqual(secondTitle, firstTitle, "The second work owns a different name")
        XCUIRemote.shared.press(.left)
        let back = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", secondTitle), object: stageTitle)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 8), .completed,
                       "Moving back must restore the first work's preview")
        Thread.sleep(forTimeInterval: 1.0)

        // Second confirm enters the detail, and Menu returns to the same stage.
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 12))
        capture("catalog-preview-detail", app)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForExistence(timeout: 10))
        XCTAssertTrue(focusedID(app).hasPrefix("catalog-bgm-"),
                      "Returning from the detail restores the card that opened it")
        capture("catalog-detail-return-stage", app)

        // Menu collapses the stage first and keeps the card focused.
        let previewedCard = focusedID(app)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForNonExistence(timeout: 8))
        XCTAssertEqual(focusedID(app), previewedCard,
                       "Collapsing the stage must restore the original card")
        capture("catalog-stage-collapsed", app)

        // Down changes rows while the hero remains visible.
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForExistence(timeout: 8))
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].exists)
        XCTAssertTrue(focusedID(app).hasPrefix("catalog-bgm-"))
        XCTAssertNotEqual(focusedID(app), previewedCard)
    }

    /// Driver for the bounded motion recording: the stage opens, collapses,
    /// opens again and closes, with animations enabled (not a reduce-motion
    /// launch). Static frames are captured for the report as well.
    func testPreviewExpandCollapseMotion() {
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-fixtures", "--demo-dark", "--demo-tab", "catalog"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        focusFirstCard(app)
        Thread.sleep(forTimeInterval: 1.2)
        capture("motion-before", app)
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.45)
        capture("motion-opening", app)
        Thread.sleep(forTimeInterval: 2.0)
        capture("motion-open", app)
        XCUIRemote.shared.press(.menu)
        Thread.sleep(forTimeInterval: 0.45)
        capture("motion-closing", app)
        Thread.sleep(forTimeInterval: 1.6)
        capture("motion-closed", app)
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 2.0)
        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 2.0)
        capture("motion-second-work", app)
        XCUIRemote.shared.press(.menu)
        Thread.sleep(forTimeInterval: 1.5)
    }

    /// Visual coverage of the native filter menu and its condition submenus.
    func testAllFiveConditionPickersUseNativeLists() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        openFilter(app)
        capture("catalog-native-filter-menu", app)

        let submenus: [(row: String, firstItem: String, shot: String)] = [
            ("形式", "全部形式", "catalog-native-form-submenu"),
            ("题材", "全部题材", "catalog-native-tag-submenu"),
            ("番季", "全部季度", "catalog-native-season-submenu"),
            ("年份", "全部年份", "catalog-native-year-submenu"),
            ("最低评分", "不限", "catalog-native-rating-submenu"),
            ("最少评分人数", "不限", "catalog-native-votes-submenu"),
        ]
        for entry in submenus {
            XCTAssertTrue(focusMenuLabel(app, containing: entry.row),
                          "\(entry.row) row must be focusable")
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(menuCell(app, label: entry.firstItem).waitForExistence(timeout: 8),
                          "\(entry.row) must open a native submenu")
            capture(entry.shot, app)
            dismissMenu(app)
            XCTAssertTrue(app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", "形式 ·")).firstMatch
                .waitForExistence(timeout: 6),
                          "Menu inside \(entry.row) returns to the root filter menu")
        }
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "隐藏已追番")).firstMatch.exists,
                      "The root menu keeps the follow toggle")
        dismissMenu(app)
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitFocused(app, "catalog-tool-filter", timeout: 5))
    }

    func testRatingVotesFollowedPickersOpenRealListsAndApplyChips() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))

        applyFilter(app, ["最低评分", "8.0+"])
        XCTAssertTrue(app.buttons["catalog-chip-rating"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["catalog-chip-rating"].label.contains("8.0"), true)

        applyFilter(app, ["最少评分人数", "500+"])
        XCTAssertTrue(app.buttons["catalog-chip-votes"].waitForExistence(timeout: 10))

        applyFilter(app, ["隐藏已追番"])
        XCTAssertTrue(app.buttons["catalog-chip-unfollowed"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["catalog-chip-nsfw"].exists)
        capture("catalog-applied-rating-votes-chips", app)

        focusChip(app, "catalog-chip-rating")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["catalog-chip-rating"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["catalog-chip-votes"].exists)
    }

    func testFilterSectionAndSublistInLightAndReducedTransparency() {
        let app = launch(["--demo-reduce-transparency"], light: true)
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        openFilter(app)
        capture("catalog-filter-light-rt-menu", app)
        XCTAssertTrue(chooseMenuLabel(app, containing: "隐藏已追番"),
                      "The root menu keeps the follow toggle")
        XCTAssertTrue(app.buttons["catalog-chip-unfollowed"].waitForExistence(timeout: 10))
        capture("catalog-filter-light-rt-followed-on", app)

        openFilter(app)
        XCTAssertTrue(focusMenuLabel(app, containing: "最低评分"))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(menuCell(app, label: "不限").waitForExistence(timeout: 8))
        capture("catalog-picker-min-rating-light-rt", app)
        dismissMenu(app)
        dismissMenu(app)
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 8))
    }

    // MARK: States

    func testLoadingCancelThenReload() {
        let app = launch(["--demo-catalog-slow"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-load-cancel"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "正在寻找符合条件的作品")).firstMatch.exists)
        capture("catalog-loading", app)
        focusStateAction(app, "catalog-load-cancel")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["catalog-cancel-reload"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "已取消加载")).firstMatch.exists)
        capture("catalog-cancelled", app)
        focusStateAction(app, "catalog-cancel-reload")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 15))
        capture("catalog-reloaded", app)
    }

    func testFirstLoadFailureRetries() {
        let app = launch(["--demo-catalog-fail-first"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-retry"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "目录暂时无法载入")).firstMatch.exists)
        XCTAssertFalse(app.buttons["catalog-bgm-700000"].exists)
        XCTAssertTrue(waitFocused(app, "catalog-retry"), "Focus belongs on the primary action")
        capture("catalog-first-failure", app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["catalog-retry"].exists)
        capture("catalog-first-failure-retried", app)
    }

    func testEmptyStateAndConditionClearing() {
        let app = launch(["--demo-catalog-empty"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-empty-primary"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "没有找到符合条件的番剧")).firstMatch.exists)
        XCTAssertTrue(app.buttons["catalog-empty-primary"].label.contains("重新加载"))
        capture("catalog-empty", app)

        // With conditions applied the same state offers clearing them instead.
        applyFilter(app, ["年份", "2020 年代", "2024 年"])
        XCTAssertTrue(app.buttons["catalog-chip-year"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["catalog-empty-primary"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["catalog-empty-primary"].label.contains("清除条件"))
        capture("catalog-empty-filtered", app)
        focusStateAction(app, "catalog-empty-primary")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["catalog-chip-year"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["catalog-empty-primary"].label.contains("重新加载"))
    }

    func testPagingFailureKeepsRowsAndRetries() {
        let app = launch(["--demo-catalog-fail-more"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        for _ in 0..<14 {
            if app.buttons["catalog-more-retry"].exists { break }
            XCUIRemote.shared.press(.down)
        }
        XCTAssertTrue(app.buttons["catalog-more-retry"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].exists, "A failed page must keep the rows")
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "下一页加载失败")).firstMatch.exists)
        focusFooterAction(app, "catalog-more-retry")
        capture("catalog-paging-failure", app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["catalog-more-retry"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(focusedID(app).hasPrefix("catalog-bgm-"),
                      "Retry must return focus to the card that was on screen")
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons["catalog-bgm-700024"].waitForExistence(timeout: 10),
                      "The retry must load the failed page instead of restarting the list")
        XCTAssertTrue(app.buttons["catalog-bgm-700018"].exists,
                      "The retry must keep existing page 0 rows instead of restarting the list")
    }

    func testEndOfListAndWindowLimitFooters() {
        let end = launch()
        XCTAssertTrue(end.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        let footer = end.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "已显示本次条件的全部结果")).firstMatch
        for _ in 0..<18 {
            if footer.exists { break }
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        capture("catalog-end-footer", end)
        end.terminate()

        let window = launch(["--demo-catalog-window"])
        XCTAssertTrue(window.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        focusFooterAction(window, "catalog-window-adjust")
        XCTAssertTrue(window.buttons["catalog-window-adjust"].exists)
        XCTAssertTrue(window.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "检索窗口上限")).firstMatch.exists)
        capture("catalog-window-limit", window)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(window.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "形式 ·")).firstMatch
            .waitForExistence(timeout: 10),
                      "调整条件 opens the native filter menu")
        dismissMenu(window)
    }

    // MARK: Appearance and navigation

    func testLightAndReducedTransparency() {
        let app = launch(light: true)
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        capture("catalog-light-wall", app)
        openFilter(app)
        capture("catalog-light-filter-menu", app)
        dismissMenu(app)
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 8))
        focusFirstCard(app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForExistence(timeout: 8))
        capture("catalog-light-stage", app)
        app.terminate()

        let reduced = launch(["--demo-reduce-transparency"])
        defer { reduced.terminate() }
        XCTAssertTrue(reduced.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        focusFirstCard(reduced)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(reduced.descendants(matching: .any)["catalog-preview-stage"].waitForExistence(timeout: 8))
        capture("catalog-reduce-transparency-stage", reduced)
    }

    func testSidebarOpenCloseKeepsStageAndCard() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        focusFirstCard(app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForExistence(timeout: 8))
        let card = focusedID(app)
        for _ in 0..<10 where !app.buttons["navigation-catalog"].exists {
            XCUIRemote.shared.press(.left)
        }
        XCTAssertTrue(app.buttons["navigation-catalog"].waitForExistence(timeout: 5))
        capture("catalog-sidebar-over-stage", app)
        XCUIRemote.shared.press(.right)
        XCTAssertFalse(app.buttons["navigation-catalog"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForExistence(timeout: 6))
        XCTAssertEqual(focusedID(app), card)
    }

    // MARK: Cache / session

    /// L1: leaving 番剧库 for another tab and returning must keep the wall —
    /// no empty-stage cancel pill.
    func testTabSwitchKeepsCatalogWallWithoutReloading() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        capture("catalog-cache-session-wall", app)
        openCatalogMenu(app)
        selectCatalogMenuTab(app, "discover", direction: .up, steps: 4)
        XCTAssertTrue(app.buttons["hero-primary"].waitForExistence(timeout: 12)
                      || app.staticTexts["发现"].waitForExistence(timeout: 4))
        capture("catalog-cache-session-discover", app)
        openCatalogMenu(app)
        selectCatalogMenuTab(app, "catalog", direction: .down, steps: 4)
        XCTAssertTrue(app.buttons["catalog-bgm-700000"].waitForExistence(timeout: 4),
                      "Session wall must still be present after a tab round-trip")
        XCTAssertFalse(app.buttons["catalog-load-cancel"].exists,
                       "Returning must not drop into the empty first-load stage")
        capture("catalog-cache-session-return", app)
    }

    /// L2: with snapshots forced under fixtures, a relaunch paints the first
    /// page immediately instead of the empty loading stage.
    func testSnapshotRelaunchPaintsWallWithoutEmptyLoading() {
        let args = ["--demo-catalog-snapshots"]
        let seed = launch(args)
        XCTAssertTrue(seed.buttons["catalog-bgm-700000"].waitForExistence(timeout: 12))
        // Let the first-page persist settle on disk (writeSync is sync, but the
        // model finishes the fetch on the next turn).
        Thread.sleep(forTimeInterval: 0.8)
        capture("catalog-cache-snapshot-seed", seed)
        seed.terminate()

        let again = launch(args)
        defer { again.terminate() }
        XCTAssertTrue(again.buttons["catalog-bgm-700000"].waitForExistence(timeout: 5),
                      "Relaunch must paint the snapshotted first page promptly")
        XCTAssertFalse(again.buttons["catalog-load-cancel"].exists,
                       "Snapshot paint must not show the empty-stage cancel control")
        capture("catalog-cache-snapshot-relaunch", again)
    }

    /// Match the proven Interaction/Catalog UI helpers: walk up to the avatar /
    /// rail instead of relying on a left-edge move from a poster cell.
    private func openCatalogMenu(_ app: XCUIApplication) {
        for _ in 0..<14 {
            if app.buttons["navigation-catalog"].exists
                || app.buttons["navigation-discover"].exists { return }
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 0.2)
        }
        // Fallback: left edge from the avatar / header.
        for _ in 0..<6 where !app.buttons["navigation-catalog"].exists
            && !app.buttons["navigation-discover"].exists {
            XCUIRemote.shared.press(.left)
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(
            app.buttons["navigation-catalog"].waitForExistence(timeout: 5)
                || app.buttons["navigation-discover"].waitForExistence(timeout: 2),
            "Navigation rail must open"
        )
    }

    private func selectCatalogMenuTab(_ app: XCUIApplication, _ name: String,
                                      direction: XCUIRemote.Button, steps: Int) {
        let id = "navigation-\(name)"
        XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5), "Menu must list \(id)")
        for _ in 0..<steps {
            if app.buttons[id].hasFocus { break }
            XCUIRemote.shared.press(direction)
            Thread.sleep(forTimeInterval: 0.35)
        }
        XCTAssertTrue(waitFocused(app, id, timeout: 4), "Menu must focus \(id)")
        XCUIRemote.shared.press(.select)
        Thread.sleep(forTimeInterval: 0.8)
    }

    // MARK: Live

    func testLivePreviewDetailReturnKeepsConditionsAndStage() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1",
                          "Opt-in live network test")
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-dark", "--demo-reduce-motion", "--demo-skip-auth", "--demo-tab", "catalog"]
        app.launch(); app.activate()
        XCTAssertTrue(app.buttons["catalog-tool-filter"].waitForExistence(timeout: 20))
        let poster = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'catalog-bgm-'")).firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 40), "Live Bangumi rows must replace the empty stage")
        Thread.sleep(forTimeInterval: 2)
        capture("catalog-live-wall", app)

        focusFirstCard(app)
        let firstID = focusedID(app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForExistence(timeout: 10))
        GroundTruth.recordStage(app)
        capture("catalog-live-stage", app)

        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 2.5)
        capture("catalog-live-stage-next", app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["detail-follow"].waitForExistence(timeout: 20))
        capture("catalog-live-detail", app)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForExistence(timeout: 15))
        capture("catalog-live-return-stage", app)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.descendants(matching: .any)["catalog-preview-stage"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons[firstID].exists || !focusedID(app).isEmpty)
        capture("catalog-live-wall-return", app)
    }

    /// Live Bangumi: seed the wall, leave to 发现, return, then relaunch to
    /// exercise the first-page snapshot path against the real network.
    func testLiveCatalogCacheTabReturnAndRelaunch() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1",
                          "Opt-in live network test")
        let app = XCUIApplication()
        app.launchEnvironment["DOKI_UI_TESTING"] = "1"
        app.launchArguments = ["--demo-dark", "--demo-reduce-motion", "--demo-skip-auth", "--demo-tab", "catalog"]
        app.launch(); app.activate()
        let poster = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'catalog-bgm-'")).firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 40), "Live catalog must paint a first page")
        Thread.sleep(forTimeInterval: 1.5)
        capture("catalog-live-cache-wall", app)
        XCTAssertFalse(app.buttons["catalog-load-cancel"].exists)

        openCatalogMenu(app)
        selectCatalogMenuTab(app, "discover", direction: .up, steps: 4)
        Thread.sleep(forTimeInterval: 1.0)
        capture("catalog-live-cache-discover", app)
        openCatalogMenu(app)
        selectCatalogMenuTab(app, "catalog", direction: .down, steps: 4)
        XCTAssertTrue(poster.waitForExistence(timeout: 6),
                      "Live session must keep the catalog wall after a tab round-trip")
        XCTAssertFalse(app.buttons["catalog-load-cancel"].exists,
                       "Live tab return must not drop into empty first-load")
        capture("catalog-live-cache-return", app)
        app.terminate()

        let again = XCUIApplication()
        again.launchEnvironment["DOKI_UI_TESTING"] = "1"
        again.launchArguments = ["--demo-dark", "--demo-reduce-motion", "--demo-tab", "catalog"]
        again.launch(); again.activate()
        let againPoster = again.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'catalog-bgm-'")).firstMatch
        XCTAssertTrue(againPoster.waitForExistence(timeout: 12),
                      "Relaunch should paint from the live first-page snapshot quickly")
        // Soft refresh may briefly show a footer; the empty cancel stage must not.
        XCTAssertFalse(again.buttons["catalog-load-cancel"].waitForExistence(timeout: 1.5),
                       "Snapshot relaunch must not present the empty-stage cancel control")
        Thread.sleep(forTimeInterval: 1.0)
        capture("catalog-live-cache-relaunch", again)
        again.terminate()
    }
}

/// Reads the live stage's own reported text into the test log so the evidence
/// shows the real title/meta instead of an assumed one.
private enum GroundTruth {
    static func recordStage(_ app: XCUIApplication) {
        let title = app.descendants(matching: .any)["catalog-preview-title"].firstMatch.label
        // The meta row is a combined accessibility element, not a static text.
        let meta = app.descendants(matching: .any)["catalog-preview-meta"].label
        let synopsis = app.staticTexts["catalog-preview-synopsis"].label
        print("CATALOG_LIVE_STAGE title=\(title) meta=\(meta) synopsis=\(synopsis.prefix(60))")
    }
}
