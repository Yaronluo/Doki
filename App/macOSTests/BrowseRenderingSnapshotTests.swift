import AppKit
import SwiftUI
import XCTest
@testable import DokiMac
import DokiCore
import DokiUI
import DokiAppCore


final class BrowseRenderingSnapshotTests: XCTestCase {
    @MainActor
    func testDarkHorseShelfRendersLandscapeAndPosterFallback() async throws {
        let suite = "doki.mac.dark-horses.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        model.curatedDarkHorseIDs = ["demo-subject-12", "demo-subject-02", "demo-subject-07"]
        let subjects = model.discoverDarkHorses
        guard subjects.count == 3 else { return XCTFail("Expected the three artwork fixtures") }
        XCTAssertEqual(subjects.map(\.id), model.curatedDarkHorseIDs)
        XCTAssertEqual(subjects[0].posterAsset, "poster-12")
        XCTAssertNil(subjects[0].backdropAsset)
        XCTAssertEqual(subjects[1].backdropAsset, "backdrop-02")
        XCTAssertNil(subjects[2].posterAsset)
        var failed = subjects[2]
        failed.backdropURL = URL(string: "http://127.0.0.1:9/doki-missing-artwork.png")
        model.catalogSubjects[failed.id] = failed

        for (size, scheme, name) in [
            (NSSize(width: 960, height: 620), ColorScheme.light, "compact"),
            (NSSize(width: 1200, height: 780), ColorScheme.dark, "wide")
        ] {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let root = NavigationStack {
                MacDiscoverView(model: model, viewportSize: CGSize(width: size.width, height: size.height)).darkHorsesSection
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .tint(DokiTheme.accent)
            .environment(\.colorScheme, scheme)
            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(400))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-dark-horses-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testEditorialCollectionCardRendersPreviewAndFallback() async throws {
        let suiteName = "com.doki.mac.editorial.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)

        let collection = try XCTUnwrap(DiscoveryCuration.collection(id: "weekend-binge-12"))
        let preview = Array(model.library.subjects.prefix(3))
        XCTAssertEqual(preview.count, 3)

        for (subjects, name) in [(preview, "preview"), ([Subject](), "fallback")] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 360),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            let root = NavigationStack {
                SharedEditorialCollectionCard(collection: collection, subjects: subjects, width: 310)
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .dark)
            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(350))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-editorial-collection-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacDiscoverViewRendersLightDarkAndCompact() async throws {
        let suiteName = "com.doki.mac.discover-ui.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        await model.refreshDiscoveryCuration()

        for (size, scheme, name) in [
            (NSSize(width: 1200, height: 780), ColorScheme.light, "light"),
            (NSSize(width: 960, height: 620), ColorScheme.light, "compact-light"),
            (NSSize(width: 1200, height: 780), ColorScheme.dark, "dark")
        ] {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let root = NavigationStack {
                MacDiscoverView(model: model, viewportSize: size)
            }
            .frame(width: size.width, height: size.height)
            .tint(DokiTheme.accent)
            .environment(\.colorScheme, scheme)
            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(350))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-discover-unit-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacHeroStageTransitionRendersWithoutEdgeGaps() async throws {
        let suiteName = "com.doki.mac.hero-transition.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        await model.refreshDiscoveryCuration()

        let subjects = model.discoverHeroSubjects
        XCTAssertGreaterThanOrEqual(subjects.count, 4)

        let stage = MacHeroStageState()
        let size = NSSize(width: 1200, height: 780)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: .aqua)

        let root = NavigationStack {
            MacDiscoverView(model: model, viewportSize: size, heroStage: stage)
        }
        .frame(width: size.width, height: size.height)
        .tint(DokiTheme.accent)
        .environment(\.colorScheme, .light)

        let view = NSHostingView(rootView: root)
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }

        try await Task.sleep(for: .milliseconds(350))
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        func attachFrame(_ name: String) throws {
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        try attachFrame("mac-hero-transition-before")

        withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.62)) {
            _ = stage.select(targetIndex: 3, in: subjects)
        }

        try await Task.sleep(for: .milliseconds(220))
        try attachFrame("mac-hero-transition-mid")

        try await Task.sleep(for: .milliseconds(550))
        stage.finishTransition(sequence: stage.transitionSequence)
        try attachFrame("mac-hero-transition-settled")
    }

    @MainActor
    func testMacCatalogViewRendersLightDarkCompactAndList() async throws {
        let suiteName = "com.doki.mac.catalog.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        model.catalogBrowser.resume()
        for _ in 0..<25 where model.catalogBrowser.subjects.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(model.catalogBrowser.subjects.isEmpty, "Expected fixture catalog subjects to load")

        let configs: [(NSSize, ColorScheme, Bool, String)] = [
            (NSSize(width: 1200, height: 780), .light, false, "light"),
            (NSSize(width: 1200, height: 780), .dark, false, "dark"),
            (NSSize(width: 960, height: 620), .light, false, "compact"),
            (NSSize(width: 1200, height: 780), .light, true, "list")
        ]

        for (size, scheme, listMode, name) in configs {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let root = NavigationStack {
                MacCatalogView(model: model, viewportSize: size, initialListMode: listMode)
            }
            .frame(width: size.width, height: size.height)
            .tint(DokiTheme.accent)
            .environment(\.colorScheme, scheme)

            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)

            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-catalog-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacCalendarViewRendersLightDarkCompactAndList() async throws {
        let suiteName = "com.doki.mac.calendar.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        model.normalizeCalendarSelection()
        let daySubjects = model.calendarSubjects(for: model.selectedCalendarDate)
        XCTAssertFalse(daySubjects.isEmpty, "Expected fixture calendar subjects on selected day")

        let configs: [(NSSize, ColorScheme, Bool, String)] = [
            (NSSize(width: 1200, height: 780), .light, false, "light"),
            (NSSize(width: 1200, height: 780), .dark, false, "dark"),
            (NSSize(width: 960, height: 620), .light, false, "compact"),
            (NSSize(width: 1200, height: 780), .light, true, "matrix-light"),
            (NSSize(width: 1200, height: 780), .dark, true, "matrix-dark")
        ]

        for (size, scheme, listMode, name) in configs {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let root = NavigationStack {
                MacCalendarView(model: model, viewportSize: size, initialListMode: listMode)
            }
            .frame(width: size.width, height: size.height)
            .tint(DokiTheme.accent)
            .environment(\.colorScheme, scheme)

            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)

            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-calendar-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacSearchViewRendersIdleResultsLightDarkAndCompact() async throws {
        let suiteName = "com.doki.mac.search.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        model.searchHistory = ["星海邮差", "科幻", "治愈"]

        let configs: [(NSSize, ColorScheme, String, SearchScope, Bool, String)] = [
            (NSSize(width: 1200, height: 780), .light, "", .all, true, "idle-light"),
            (NSSize(width: 1200, height: 780), .dark, "", .all, true, "idle-dark"),
            (NSSize(width: 1200, height: 780), .light, "治愈", .all, true, "results-list-light"),
            (NSSize(width: 1200, height: 780), .light, "治愈", .subjects, false, "results-grid-light"),
            (NSSize(width: 1200, height: 780), .light, "京都动画", .all, true, "all-studio-light"),
            (NSSize(width: 1200, height: 780), .light, "花泽香菜", .all, true, "all-va-light"),
            (NSSize(width: 1200, height: 780), .dark, "花泽香菜", .all, true, "all-va-dark"),
            (NSSize(width: 1200, height: 780), .dark, "京都", .studios, true, "studios-dark"),
            (NSSize(width: 1200, height: 780), .light, "花泽香菜", .voiceActors, true, "voice-actors-light"),
            (NSSize(width: 1200, height: 780), .dark, "芙莉莲", .characters, false, "characters-grid-dark"),
            (NSSize(width: 1200, height: 780), .light, "不存在的声优", .voiceActors, true, "entity-empty-light"),
            (NSSize(width: 1200, height: 780), .dark, "2026新番", .all, true, "shortcut-empty-dark"),
            (NSSize(width: 960, height: 620), .light, "治愈", .all, true, "compact-light")
        ]

        for (size, scheme, query, scope, listMode, name) in configs {
            model.searchScope = scope
            model.searchQuery = query
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let root = NavigationStack {
                MacSearchView(model: model, viewportSize: size, initialListMode: listMode)
            }
            .frame(width: size.width, height: size.height)
            .tint(DokiTheme.accent)
            .environment(\.colorScheme, scheme)

            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)

            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-search-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacProfileViewRendersLightDarkCompactAndList() async throws {
        let suiteName = "com.doki.mac.profile.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        model.libraryFilter = .watching

        let configs: [(NSSize, ColorScheme, Bool, String)] = [
            (NSSize(width: 1200, height: 780), .light, false, "light"),
            (NSSize(width: 1200, height: 780), .dark, false, "dark"),
            (NSSize(width: 1200, height: 780), .light, true, "list-light"),
            (NSSize(width: 960, height: 620), .light, false, "compact-light")
        ]

        for (size, scheme, listMode, name) in configs {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let root = NavigationStack {
                MacProfileView(model: model, viewportSize: size, initialListMode: listMode)
            }
            .frame(width: size.width, height: size.height)
            .tint(DokiTheme.accent)
            .environment(\.colorScheme, scheme)

            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)

            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-profile-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacProfileTodayEmptyStateRendersLightAndDark() async throws {
        let suiteName = "com.doki.mac.profile-empty.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        model.library.subjects = model.library.subjects.filter { $0.followState == .completed }
        model.progress = ProgressBook()
        model.libraryFilter = .today
        XCTAssertTrue(model.libraryEntries().isEmpty)
        XCTAssertEqual(model.libraryEmptyStateSpec().title, "今天没有追番放送")

        let size = NSSize(width: 1200, height: 780)
        for (name, scheme) in [
            ("mac-profile-empty-today-light", ColorScheme.light),
            ("mac-profile-empty-today-dark", ColorScheme.dark),
        ] {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let root = NavigationStack {
                MacProfileView(model: model, viewportSize: size)
            }
            .frame(width: size.width, height: size.height)
            .tint(DokiTheme.accent)
            .environment(\.colorScheme, scheme)

            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(300))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)

            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacSidebarIconsAccentColorAndRendering() async throws {
        XCTAssertEqual(MacRootView.normalizedSidebarTab(.discover), .discover)
        XCTAssertEqual(MacRootView.normalizedSidebarTab(.catalog), .catalog)
        XCTAssertEqual(MacRootView.normalizedSidebarTab(.calendar), .calendar)
        XCTAssertEqual(MacRootView.normalizedSidebarTab(.search), .search)
        XCTAssertEqual(MacRootView.normalizedSidebarTab(.profile), .profile)
        XCTAssertEqual(MacRootView.normalizedSidebarTab(.library), .profile)
        XCTAssertEqual(MacRootView.normalizedSidebarTab(.settings), .discover)

        XCTAssertEqual(MacRootView.macSidebarTitle(for: .calendar), "放送")
        XCTAssertEqual(MacRootView.macSidebarSystemImage(for: .discover, selected: false), "safari")
        XCTAssertEqual(MacRootView.macSidebarSystemImage(for: .discover, selected: true), "safari.fill")
        XCTAssertEqual(MacRootView.macSidebarSystemImage(for: .catalog, selected: false), "square.stack.3d.up")
        XCTAssertEqual(MacRootView.macSidebarSystemImage(for: .catalog, selected: true), "square.stack.3d.up.fill")
        XCTAssertEqual(MacRootView.macSidebarSystemImage(for: .calendar, selected: false), "calendar")
        XCTAssertEqual(MacRootView.macSidebarSystemImage(for: .calendar, selected: true), "calendar.badge.clock")
        XCTAssertEqual(MacRootView.macSidebarSystemImage(for: .search, selected: false), "magnifyingglass")
        XCTAssertEqual(MacRootView.macSidebarSystemImage(for: .profile, selected: false), "person.crop.circle")
        XCTAssertEqual(MacRootView.macSidebarSystemImage(for: .profile, selected: true), "person.crop.circle.fill")

        let appBundle = Bundle(for: MacDetailBundleAnchor.self)
        let accent = try XCTUnwrap(
            NSColor(named: NSColor.Name("AccentColor"), bundle: appBundle)
                ?? NSColor(named: NSColor.Name("AccentColor"), bundle: .main),
            "DokiMac asset catalog should expose soft sakura AccentColor"
        )
        if let aqua = NSAppearance(named: .aqua) {
            var resolvedAccent: NSColor?
            var resolvedIcon: NSColor?
            aqua.performAsCurrentDrawingAppearance {
                resolvedAccent = accent.usingColorSpace(.sRGB)
                resolvedIcon = MacSidebarPalette.iconAccentNSColor.usingColorSpace(.sRGB)
            }
            let lightAccent = try XCTUnwrap(resolvedAccent)
            XCTAssertEqual(lightAccent.redComponent, 0.941, accuracy: 0.02)
            XCTAssertEqual(lightAccent.greenComponent, 0.569, accuracy: 0.02)
            XCTAssertEqual(lightAccent.blueComponent, 0.600, accuracy: 0.02)

            let lightIcon = try XCTUnwrap(resolvedIcon)
            XCTAssertEqual(lightIcon.redComponent, 0.78, accuracy: 0.02)
            XCTAssertEqual(lightIcon.greenComponent, 0.20, accuracy: 0.02)
            XCTAssertEqual(lightIcon.blueComponent, 0.37, accuracy: 0.02)
        }
        if let darkAqua = NSAppearance(named: .darkAqua) {
            var resolvedIcon: NSColor?
            darkAqua.performAsCurrentDrawingAppearance {
                resolvedIcon = MacSidebarPalette.iconAccentNSColor.usingColorSpace(.sRGB)
            }
            let darkIcon = try XCTUnwrap(resolvedIcon)
            XCTAssertEqual(darkIcon.redComponent, 1.00, accuracy: 0.02)
            XCTAssertEqual(darkIcon.greenComponent, 0.53, accuracy: 0.02)
            XCTAssertEqual(darkIcon.blueComponent, 0.64, accuracy: 0.02)
        }

        for (scheme, selectedTab, name) in [
            (ColorScheme.light, AppTab.discover, "discover-light"),
            (ColorScheme.light, AppTab.catalog, "catalog-light"),
            (ColorScheme.dark, AppTab.discover, "discover-dark"),
            (ColorScheme.dark, AppTab.profile, "profile-dark")
        ] {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: NSSize(width: 240, height: 540)),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let root = MacSidebarView(selectedTab: selectedTab, onSelect: { _ in })
                .frame(width: 240, height: 540)
                .environment(\.colorScheme, scheme)

            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(200))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)

            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-sidebar-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacDesignTokensHistoryFilterSettingsTabsAndSecondaryViewsRender() async throws {
        // 1. Design tokens light/dark/pure-black differentiation
        XCTAssertEqual(MacDesignTokens.canvas(for: .dark, pureBlack: true), Color.black)
        XCTAssertNotEqual(MacDesignTokens.canvas(for: .dark, pureBlack: false), Color.black)
        XCTAssertNotEqual(MacDesignTokens.ctaFill(for: .dark), MacDesignTokens.ctaFill(for: .light))
        XCTAssertEqual(MacDesignTokens.cardPosterPixelLimit, 480)
        XCTAssertGreaterThanOrEqual(MacDesignTokens.hoverDwellMilliseconds, 80)
        XCTAssertNil(MacMotion.resolve(MacMotion.micro, reduceMotion: true))
        XCTAssertNotNil(MacMotion.resolve(MacMotion.micro, reduceMotion: false))
        XCTAssertEqual(MacSettingsTab.allCases.count, 8)
        XCTAssertEqual(MacSettingsRouter.tab(for: .sourceSettings), .playback)
        XCTAssertEqual(MacSettingsRouter.tab(for: .integrationSettings), .services)
        XCTAssertEqual(MacSettingsRouter.tab(for: .progressSyncSettings), .sync)
        XCTAssertEqual(MacSettingsRouter.tab(for: .danmakuSettings), .danmaku)
        XCTAssertEqual(MacSettingsRouter.tab(for: .storageSettings), .storage)
        XCTAssertEqual(MacSettingsRouter.tab(for: .bangumiAuth), .account)
        XCTAssertEqual(MacSettingsRouter.tab(for: nil), .general)

        // 1b. Single-layer row chunking & active-tab subject push
        struct DummyRowItem: Identifiable { let id: String }
        XCTAssertTrue(MacGridRows.chunk([DummyRowItem](), columns: 5).isEmpty)
        let eleven = (0..<11).map { DummyRowItem(id: "s\($0)") }
        let chunks = MacGridRows.chunk(eleven, columns: 5)
        XCTAssertEqual(chunks.count, 3)
        XCTAssertEqual(chunks.map(\.items.count), [5, 5, 1])
        XCTAssertEqual(chunks.map(\.startIndex), [0, 5, 10])
        let sixteen = (0..<16).map { DummyRowItem(id: "s\($0)") }
        let appendedChunks = MacGridRows.chunk(sixteen, columns: 5)
        XCTAssertEqual(appendedChunks[0].id, chunks[0].id)
        XCTAssertEqual(appendedChunks[1].id, chunks[1].id)
        let sixColChunks = MacGridRows.chunk(eleven, columns: 6)
        XCTAssertNotEqual(sixColChunks[0].id, chunks[0].id)

        // 2. Playback history filter logic
        let suiteName = "com.doki.mac.polish.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        model.accountStatus = HubAccountStatus(
            paired: false,
            bangumi: BangumiAccount(id: 1, username: "doki_demo", nickname: "Doki 用户", avatar: nil)
        )
        let subjects = Array(model.library.subjects.prefix(2))
        XCTAssertEqual(subjects.count, 2)
        if let ep0 = model.episodes(for: subjects[0]).first {
            model.progress.record(subjectID: subjects[0].id, episodeID: ep0.id, positionSeconds: 420, durationSeconds: 1440, sourceID: nil)
        }
        if let ep1 = model.episodes(for: subjects[1]).first {
            model.progress.record(subjectID: subjects[1].id, episodeID: ep1.id, positionSeconds: 1435, durationSeconds: 1440, sourceID: nil)
        }
        let items = model.playbackHistoryItems
        XCTAssertEqual(items.filter(MacPlaybackHistoryFilter.all.includes).count, items.count)
        XCTAssertTrue(items.filter(MacPlaybackHistoryFilter.resumable.includes).allSatisfy(\.isResumable))
        XCTAssertFalse(items.filter(MacPlaybackHistoryFilter.watched.includes).isEmpty)

        // 3. Offscreen render verification for new Mac views
        let views: [(String, NSSize, ColorScheme, AnyView)] = [
            ("mac-account-signedin", NSSize(width: 1000, height: 700), .light, AnyView(NavigationStack { MacAccountView(model: model, onboarding: false) })),
            ("mac-account-signedout", NSSize(width: 1000, height: 700), .dark, AnyView(NavigationStack { MacAccountView(model: model, onboarding: true) })),
            ("mac-history-dark", NSSize(width: 1000, height: 700), .dark, AnyView(NavigationStack { MacPlaybackHistoryView(model: model) })),
            ("mac-settings-general-light", NSSize(width: 680, height: 620), .light, AnyView(MacSettingsView(model: model, initialTab: .general))),
            ("mac-settings-services-light", NSSize(width: 680, height: 620), .light, AnyView(MacSettingsView(model: model, initialTab: .services))),
            ("mac-settings-services-dark", NSSize(width: 680, height: 620), .dark, AnyView(MacSettingsView(model: model, initialTab: .services))),
            ("mac-settings-account-light", NSSize(width: 680, height: 620), .light, AnyView(MacSettingsView(model: model, initialTab: .account))),
            ("mac-settings-storage-dark", NSSize(width: 680, height: 620), .dark, AnyView(MacSettingsView(model: model, initialTab: .storage))),
            ("mac-about", NSSize(width: 900, height: 640), .light, AnyView(NavigationStack { MacAboutView(model: model) })),
            ("mac-offline", NSSize(width: 900, height: 640), .dark, AnyView(NavigationStack { MacOfflinePacksView(model: model) }))
        ]
        for (name, size, scheme, content) in views {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let view = NSHostingView(
                rootView: content
                    .frame(width: size.width, height: size.height)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(200))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty, "Expected non-empty render for \(name)")
        }
    }

    @MainActor
    func testCatalogRowAlignmentAndSkeletonRowRenderLightAndDark() async throws {
        let suiteName = "com.doki.mac.grid-align.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true

        // Build 18 subjects (reproducing the exact 18 % 5 == 3 scenario from user screenshot).
        let templates = model.library.subjects
        XCTAssertFalse(templates.isEmpty)
        var subjects18: [Subject] = []
        for idx in 0..<18 {
            let tpl = templates[idx % templates.count]
            subjects18.append(Subject(
                id: "align-\(idx)",
                bgmSubjectId: 990_000 + idx,
                title: tpl.title,
                originalTitle: tpl.originalTitle,
                tagline: tpl.tagline,
                synopsis: tpl.synopsis,
                year: tpl.year,
                season: tpl.season,
                genres: tpl.genres,
                posterAsset: tpl.posterAsset,
                backdropAsset: tpl.backdropAsset,
                accentHex: tpl.accentHex,
                rating: tpl.rating,
                totalEpisodes: tpl.totalEpisodes,
                weekday: tpl.weekday,
                broadcastTime: tpl.broadcastTime,
                followState: tpl.followState,
                updateState: tpl.updateState,
                isSeasonPick: tpl.isSeasonPick
            ))
        }

        let metrics5 = MacCatalogLogic.cardSize(for: 1080)
        XCTAssertEqual(metrics5.columns, 5)

        let visibleWhileMore = GridRowAlignment.visibleItems(subjects18, columns: metrics5.columns, hasMore: true)
        XCTAssertEqual(visibleWhileMore.count, 15, "18 items in 5 columns with hasMore must display 3 full rows (15 items)")
        let chunks = MacGridRows.chunk(visibleWhileMore, columns: metrics5.columns)
        XCTAssertEqual(chunks.count, 3)
        XCTAssertTrue(chunks.allSatisfy { $0.items.count == 5 })

        let visibleAtEnd = GridRowAlignment.visibleItems(subjects18, columns: metrics5.columns, hasMore: false)
        XCTAssertEqual(visibleAtEnd.count, 18, "True end of list must release all 18 items")

        // Render 1 complete 5-col row + 1 aligned 5-col skeleton row + loading caption in light & dark modes,
        // plus 2-column rich list + aligned 2-column skeleton row.
        let sampleRow = Array(visibleWhileMore.prefix(5))
        let renderSpecs: [(String, NSSize, ColorScheme, AnyView)] = [
            (
                "mac-grid-aligned-5col-light",
                NSSize(width: 1080, height: 740),
                .light,
                AnyView(
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .top, spacing: 18) {
                            ForEach(sampleRow) { subject in
                                MacPosterCard(
                                    subject: subject,
                                    width: metrics5.width,
                                    height: metrics5.height,
                                    model: model,
                                    isFollowed: false
                                )
                            }
                            Spacer(minLength: 0)
                        }
                        MacPosterSkeletonRow(
                            columns: metrics5.columns,
                            cardWidth: metrics5.width,
                            cardHeight: metrics5.height
                        )
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在加载更多…").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                    .padding(.vertical, 24)
                    .background(MacDesignTokens.canvas(for: .light, pureBlack: false))
                )
            ),
            (
                "mac-grid-aligned-5col-dark",
                NSSize(width: 1080, height: 740),
                .dark,
                AnyView(
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .top, spacing: 18) {
                            ForEach(sampleRow) { subject in
                                MacPosterCard(
                                    subject: subject,
                                    width: metrics5.width,
                                    height: metrics5.height,
                                    model: model,
                                    isFollowed: false
                                )
                            }
                            Spacer(minLength: 0)
                        }
                        MacPosterSkeletonRow(
                            columns: metrics5.columns,
                            cardWidth: metrics5.width,
                            cardHeight: metrics5.height
                        )
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在加载更多…").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                    .padding(.vertical, 24)
                    .background(MacDesignTokens.canvas(for: .dark, pureBlack: false))
                )
            ),
            (
                "mac-list-aligned-2col-dark",
                NSSize(width: 1080, height: 420),
                .dark,
                AnyView(
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(Array(sampleRow.prefix(2))) { subject in
                                MacCatalogRichCard(subject: subject, model: model)
                            }
                        }
                        MacRichCardSkeletonRow(columns: 2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                    .padding(.vertical, 24)
                    .background(MacDesignTokens.canvas(for: .dark, pureBlack: false))
                )
            )
        ]

        for (name, size, scheme, content) in renderSpecs {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let view = NSHostingView(
                rootView: content
                    .frame(width: size.width, height: size.height)
                    .tint(DokiTheme.accent)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacIntegrationSettingsRendersCollapsedAndExpandedStates() throws {
        let suiteName = "com.doki.mac.integration-disclosure.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        XCTAssertEqual(model.bangumiRouteMode, .cloud)

        for expanded in [false, true] {
            let size = NSSize(width: 620, height: expanded ? 1120 : 680)
            let host = NSHostingView(
                rootView: SharedIntegrationSettingsView(model: model, initialExpandAdvanced: expanded)
                    .frame(width: size.width, height: size.height)
            )
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty, "Expected non-empty render for expanded=\(expanded)")
        }
    }

    @MainActor
    func testMacSidebarScheduleDynamicTitlesSubtitlesAndRendering() async throws {
        let subjects = DemoLibrary().subjects
        let first = try XCTUnwrap(subjects.first)
        let second = try XCTUnwrap(subjects.dropFirst().first)
        let third = try XCTUnwrap(subjects.dropFirst(2).first)

        // 1. Empty schedule returns nil
        XCTAssertNil(MacRootView.makeSidebarSchedule(from: (title: "今日放送时刻", isPersonal: false, items: [])))

        // 2. Tomorrow-only personal schedule uses "明日预告" instead of misleading "今晚放送"
        let tomorrowOnly = MacRootView.makeSidebarSchedule(
            from: (
                title: "追更时刻表",
                isPersonal: true,
                items: [
                    DiscoveryScheduleItem(
                        subject: first,
                        dayLabel: "明天",
                        timeLabel: "明日更新",
                        statusLabel: "明日预告",
                        isNext: true,
                        isFollowed: true
                    )
                ]
            )
        )
        XCTAssertEqual(tomorrowOnly?.sectionTitle, "明日预告")
        XCTAssertEqual(tomorrowOnly?.items.first?.subtitle, "明日更新")
        XCTAssertEqual(tomorrowOnly?.items.first?.isNextUp, true)

        // 3. Mixed today + tomorrow personal schedule uses "追更排期" and formats subtitles cleanly
        let mixedPersonal = MacRootView.makeSidebarSchedule(
            from: (
                title: "追更时刻表",
                isPersonal: true,
                items: [
                    DiscoveryScheduleItem(
                        subject: first,
                        dayLabel: "今天",
                        timeLabel: "20:00",
                        statusLabel: "今日已播",
                        isNext: false,
                        isFollowed: true
                    ),
                    DiscoveryScheduleItem(
                        subject: second,
                        dayLabel: "今天",
                        timeLabel: "23:30",
                        statusLabel: "下一部将播",
                        isNext: true,
                        isFollowed: true
                    ),
                    DiscoveryScheduleItem(
                        subject: third,
                        dayLabel: "明天",
                        timeLabel: "明 00:30",
                        statusLabel: "明日预告",
                        isNext: false,
                        isFollowed: true
                    )
                ]
            )
        )
        XCTAssertEqual(mixedPersonal?.sectionTitle, "追更排期")
        XCTAssertEqual(mixedPersonal?.items.map(\.subtitle), ["20:00 · 已播", "23:30 · 下一部", "明日 00:30"])
        XCTAssertEqual(mixedPersonal?.items.map(\.isNextUp), [false, true, false])

        // 4. Today-only public vs personal section titles
        let todayPublic = MacRootView.makeSidebarSchedule(
            from: (
                title: "今日放送时刻",
                isPersonal: false,
                items: [
                    DiscoveryScheduleItem(
                        subject: first,
                        dayLabel: "今天",
                        timeLabel: "23:00",
                        statusLabel: "今晚待播",
                        isNext: false,
                        isFollowed: false
                    )
                ]
            )
        )
        XCTAssertEqual(todayPublic?.sectionTitle, "今日放送")
        XCTAssertEqual(todayPublic?.items.first?.subtitle, "23:00")

        let todayPersonal = MacRootView.makeSidebarSchedule(
            from: (
                title: "追更时刻表",
                isPersonal: true,
                items: [
                    DiscoveryScheduleItem(
                        subject: first,
                        dayLabel: "今天",
                        timeLabel: "今日更新",
                        statusLabel: "今日在追",
                        isNext: true,
                        isFollowed: true
                    )
                ]
            )
        )
        XCTAssertEqual(todayPersonal?.sectionTitle, "今日追更")
        XCTAssertEqual(todayPersonal?.items.first?.subtitle, "今日更新")

        // 5. Render sidebar with airing items (including long title & missing artwork fallback) in light & dark
        let snapshot = try XCTUnwrap(mixedPersonal)
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: NSSize(width: 206, height: 560)),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let view = NSHostingView(
                rootView: MacSidebarView(
                    selectedTab: .discover,
                    onSelect: { _ in },
                    schedule: snapshot,
                    onOpenSubject: { _ in }
                )
                .frame(width: 206, height: 560)
                .environment(\.colorScheme, scheme)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(150))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = scheme == .dark ? "mac-review-editor-dark" : "mac-review-editor-light"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacFollowStatusChoicesRendersNativeToggleMenuItems() async throws {
        let suiteName = "com.doki.mac.menu-checkmark.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        let subject = Subject(
            id: "bgm-328609",
            bgmSubjectId: 328609,
            title: "孤独摇滚！",
            originalTitle: "ぼっち・ざ・ろっく！",
            tagline: "",
            synopsis: "",
            year: 2022,
            season: "秋",
            genres: ["音乐"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "FB7299",
            rating: 8.4,
            totalEpisodes: 12,
            weekday: 7,
            broadcastTime: "00:00",
            followState: .planned,
            updateState: .scheduled,
            isSeasonPick: false
        )
        model.accountCollectionIDs.insert(subject.id)
        model.accountCollectionTypes[subject.id] = 2 // 已看 (.completed)
        XCTAssertEqual(FollowStatusChoices.checkedState(for: subject, in: model), .completed)

        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: NSSize(width: 240, height: 80)),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let view = NSHostingView(
                rootView: Menu("追番状态") {
                    FollowStatusChoices(model: model, subject: subject, accessibilityIDPrefix: "context-follow-state")
                }
                .padding()
                .frame(width: 240, height: 80)
                .environment(\.colorScheme, scheme)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(120))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = scheme == .dark ? "mac-review-editor-dark" : "mac-review-editor-light"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacAccountViewLightDarkErrorNarrowAndSignedOutSnapshots() async throws {
        let suiteName = "com.doki.mac.account-redesign.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        model.accountStatus = HubAccountStatus(
            paired: false,
            bangumi: BangumiAccount(id: 900001, username: "doki-demo", nickname: "演示账号", avatar: nil)
        )
        model.syncStatus = "上次写回 12月23日 20:11"

        let dumpDir = ProcessInfo.processInfo.environment["DOKI_SNAPSHOT_DUMP_DIR"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        if let dumpDir {
            try? FileManager.default.createDirectory(at: dumpDir, withIntermediateDirectories: true)
        }

        let cases: [(name: String, size: NSSize, scheme: ColorScheme, onboarding: Bool, error: String?)] = [
            ("mac-account-light", NSSize(width: 1000, height: 740), .light, false, nil),
            ("mac-account-dark", NSSize(width: 1000, height: 740), .dark, false, nil),
            ("mac-account-error-light", NSSize(width: 1000, height: 780), .light, false, "请求超时，请稍后重试。"),
            ("mac-account-narrow-light", NSSize(width: 680, height: 740), .light, false, "请求超时，请稍后重试。"),
            ("mac-account-signedout-light", NSSize(width: 1000, height: 680), .light, true, nil),
            ("mac-account-signedout-dark", NSSize(width: 1000, height: 680), .dark, true, nil)
        ]

        for entry in cases {
            model.accountError = entry.error
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: entry.size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: entry.scheme == .dark ? .darkAqua : .aqua)

            let view = NSHostingView(
                rootView: NavigationStack {
                    MacAccountView(model: model, onboarding: entry.onboarding)
                }
                .frame(width: entry.size.width, height: entry.size.height)
                .environment(\.colorScheme, entry.scheme)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(220))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty, "Expected non-empty render for \(entry.name)")

            if let dumpDir {
                try data.write(to: dumpDir.appendingPathComponent("\(entry.name).png"))
            }

            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = entry.name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

private final class MacDetailBundleAnchor {}
