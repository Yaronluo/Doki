import AppKit
import SwiftUI
import XCTest
@testable import DokiMac
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

@MainActor
final class AICompanionMacTests: XCTestCase {
    private func makeFixtureModel() throws -> (AppModel, UserDefaults, String) {
        let suite = "doki.mac.ai.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        return (model, defaults, suite)
    }

    func testSettingsRouterMapsAISettingsToAITab() {
        XCTAssertEqual(MacSettingsRouter.tab(for: .aiSettings), .ai)
        XCTAssertTrue(MacSettingsTab.allCases.contains(.ai))
        XCTAssertEqual(MacSettingsTab.ai.title, "看板娘")
    }

    func testSidebarPersonaDisplayNameUsesCurrentPersonaName() {
        XCTAssertEqual(MacSidebarView.personaDisplayName(for: .dokiDefault), "Doki 酱")

        var custom = AIPersona.dokiDefault
        custom.name = "  芙莉莲  "
        XCTAssertEqual(MacSidebarView.personaDisplayName(for: custom), "芙莉莲")

        custom.name = " \n\t "
        XCTAssertEqual(MacSidebarView.personaDisplayName(for: custom), "助手")
    }

    func testSidebarPersonaNameRendersLightAndDark() async throws {
        var longNamePersona = AIPersona.dokiDefault
        longNamePersona.name = "这是一个非常非常长的角色名称用于验证侧栏省略显示"

        let configurations: [(ColorScheme, AIPersona, String)] = [
            (.light, .dokiDefault, "mac-sidebar-persona-default-light"),
            (.dark, longNamePersona, "mac-sidebar-persona-long-dark")
        ]

        for (scheme, persona, name) in configurations {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 206, height: 560),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let root = MacSidebarView(
                selectedTab: .discover,
                aiPersona: persona,
                onSelect: { _ in },
                onSelectAIChat: {}
            )
            .frame(width: 206, height: 560)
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
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testAICompanionHostStateTransitionsCleanly() {
        let host = MacAICompanionHostState()
        XCTAssertFalse(host.isShowingMainChat)
        XCTAssertFalse(host.isContextDrawerVisible)

        let ctx = AIPageContext.broadcast(weekday: 5, dateLabel: "周五", watchingCount: 2)
        host.openContextDrawer(ctx)
        XCTAssertFalse(host.isShowingMainChat)
        XCTAssertTrue(host.isContextDrawerVisible)
        XCTAssertEqual(host.contextDrawerContext, ctx)

        host.openMainChat(preservingContext: ctx)
        XCTAssertTrue(host.isShowingMainChat)
        XCTAssertTrue(host.mainChatPath.isEmpty)
        XCTAssertFalse(host.isContextDrawerVisible)

        // Opening context drawer from a detail page pushed on mainChatPath
        // must keep the pushed detail page visible instead of yanking back to another tab.
        host.mainChatPath = [.subject("bgm-1")]
        host.openContextDrawer(ctx)
        XCTAssertTrue(host.isShowingMainChat)
        XCTAssertEqual(host.mainChatPath, [.subject("bgm-1")])
        XCTAssertTrue(host.isContextDrawerVisible)

        // Expanding back to full-screen main chat clears the pushed detail path.
        host.openMainChat(preservingContext: ctx)
        XCTAssertTrue(host.isShowingMainChat)
        XCTAssertTrue(host.mainChatPath.isEmpty)
        XCTAssertFalse(host.isContextDrawerVisible)

        host.closeContextDrawer()
        XCTAssertNil(host.contextDrawerContext)
        XCTAssertFalse(host.isContextDrawerVisible)

        // Detaching context inside an open drawer clears contextDrawerContext while keeping drawer open.
        host.openContextDrawer(ctx)
        XCTAssertTrue(host.isContextDrawerVisible)
        host.clearContextDrawerBinding()
        XCTAssertNil(host.contextDrawerContext)
        XCTAssertTrue(host.isContextDrawerVisible)
        host.closeContextDrawer()
        XCTAssertFalse(host.isContextDrawerVisible)

        // Discover opens the same floating drawer without inventing a Hero context.
        host.openContextDrawer()
        XCTAssertTrue(host.isContextDrawerVisible)
        XCTAssertNil(host.contextDrawerContext)
        host.closeContextDrawer()

        // Floating glass drawer width stays clamped within 336...384pt across window sizes.
        XCTAssertEqual(MacAICompanionHostState.floatingDrawerWidth(forWindowWidth: 960), 336)
        XCTAssertEqual(MacAICompanionHostState.floatingDrawerWidth(forWindowWidth: 1120), 370)
        XCTAssertEqual(MacAICompanionHostState.floatingDrawerWidth(forWindowWidth: 1440), 384)
    }

    func testDiscoverUnboundAIDrawerClearsStaleContext() async throws {
        let (model, defaults, suite) = try makeFixtureModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let subject = try XCTUnwrap(model.library.subjects.first)
        let context = model.aiPageContext(for: subject)
        model.selectedTab = .discover
        model.ai.stagePageContext(context)
        XCTAssertEqual(model.ai.activePageContext, context)

        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 1180, height: 760),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(
            rootView: MacRootView(model: model)
                .frame(minWidth: 960, minHeight: 620)
        )
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.close() }

        try await Task.sleep(for: .milliseconds(250))
        NotificationCenter.default.post(name: .dokiMacOpenAIContext, object: nil)
        try await Task.sleep(for: .milliseconds(180))

        XCTAssertNil(model.ai.activePageContext)

        model.ai.stagePageContext(context)
        NotificationCenter.default.post(name: .dokiMacOpenAIContext, object: nil)
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertNil(model.ai.activePageContext)
    }

    func testSubjectDetailAIDrawerToggleStressInRealWindowDoesNotCrash() async throws {
        let (model, defaults, suite) = try makeFixtureModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let subject = try XCTUnwrap(model.library.subjects.first)
        model.selectedTab = .catalog
        model.catalogPath = [.subject(subject.id)]

        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 1180, height: 760),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(
            rootView: MacRootView(model: model)
                .frame(minWidth: 960, minHeight: 620)
        )
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.close() }

        try await Task.sleep(for: .milliseconds(250))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let ctx = model.aiPageContext(for: subject)
        for _ in 0..<6 {
            NotificationCenter.default.post(name: .dokiMacOpenAIContext, object: ctx)
            try await Task.sleep(for: .milliseconds(160))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            NotificationCenter.default.post(name: .dokiMacCloseAIContextDrawer, object: nil)
            try await Task.sleep(for: .milliseconds(160))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        // Final settle cycle
        try await Task.sleep(for: .milliseconds(350))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        // Closing drawer must clear activePageContext (no sticky stale context).
        XCTAssertNil(model.ai.activePageContext)

        // Opening main chat directly must also clear any stale page context.
        model.ai.stagePageContext(ctx)
        NotificationCenter.default.post(name: .dokiMacOpenAIChat, object: nil)
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertNil(model.ai.activePageContext)
    }

    func testSharedAIImageCodecEncodesCGImageAndSquareAvatar() throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: 320,
            height: 180,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.98, green: 0.45, blue: 0.60, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        let cg = try XCTUnwrap(ctx.makeImage())

        let attachment = try XCTUnwrap(SharedAIImageCodec.makeAttachment(from: cg, caption: "第 1 话 · 05:20"))
        XCTAssertEqual(attachment.mimeType, "image/jpeg")
        XCTAssertEqual(attachment.caption, "第 1 话 · 05:20")
        let decodedData = try XCTUnwrap(Data(base64Encoded: attachment.base64Data))
        XCTAssertGreaterThan(decodedData.count, 100)

        let avatarData = try XCTUnwrap(SharedAIImageCodec.makeSquareAvatarJPEG(from: decodedData, side: 128))
        let avatarCG = try XCTUnwrap(SharedAIImageCodec.decodeCGImage(from: avatarData))
        XCTAssertEqual(avatarCG.width, 128)
        XCTAssertEqual(avatarCG.height, 128)
    }

    func testAISearchFixtureExpansionPopulatesDisplayedResults() async throws {
        let (model, defaults, suite) = try makeFixtureModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        model.ai.aiSearchEnabled = true
        model.searchQuery = "京阿尼"
        await model.searchWithAI(scope: .all, revalidate: true, debounce: false)
        XCTAssertFalse(model.isSearchingAI)
        XCTAssertEqual(model.completedAISearchKey, AppModel.aiSearchKey(scope: .all, query: "京阿尼"))
    }

    func testOffscreenSnapshotsRenderMacAIMainChatDrawerSettingsAndPlayerDrawer() async throws {
        let (model, defaults, suite) = try makeFixtureModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        model.ai.selectProvider(.ollama) // ready without API key so chat UI shows full stream
        model.ai.aiSearchEnabled = true

        let subject = try XCTUnwrap(model.library.subjects.first)
        let episode = try XCTUnwrap(model.episodes(for: subject).first)
        let convID = AICompanionModel.unifiedConversationID
        model.ai.messages = [
            AIMessageRecord(
                conversationID: convID,
                role: .user,
                content: "帮我推荐几部京阿尼高分作品，并用表格对比一下",
                state: .completed,
                contextSubjectID: subject.id,
                isPlayerMessage: true
            ),
            AIMessageRecord(
                conversationID: convID,
                role: .assistant,
                content: """
                给你整理了几部口碑最稳的京阿尼代表作：

                | 作品 | 类型 | 亮点 |
                | --- | --- | --- |
                | 冰菓 | 日常推理 | 极致的镜头调度与光影质感 |
                | 紫罗兰永恒花园 | 治愈群像 | 电影级作画与细腻情感 |
                """,
                reasoningContent: "先核对站内厂牌作品与评分，再按类型整理简明对比表。",
                personaID: model.ai.activePersona.id,
                toolStatusNotes: ["已检索京都动画站内代表作"],
                richCards: [
                    .subject(AISubjectCardData(
                        id: subject.id,
                        title: subject.title,
                        subtitle: "京都动画代表作",
                        posterURL: nil,
                        rating: subject.rating,
                        year: subject.year,
                        totalEpisodes: subject.totalEpisodes,
                        section: .studio,
                        groupLabel: "京都动画"
                    ))
                ],
                state: .completed,
                contextSubjectID: subject.id,
                isPlayerMessage: true
            )
        ]

        let artifactDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".local/artifacts/MAC-TV-AI-PARITY-001", isDirectory: true)
        try? FileManager.default.createDirectory(at: artifactDir, withIntermediateDirectories: true)

        func snapshot<V: View>(_ view: V, size: NSSize, scheme: ColorScheme, name: String) async throws {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let hosting = NSHostingView(
                rootView: view
                    .frame(width: size.width, height: size.height)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = hosting
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(350))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 5_000, "Snapshot \(name) should contain rendered pixels")
            try? png.write(to: artifactDir.appendingPathComponent("\(name).png"))
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        // 1. Main AI Chat (Dark & Light)
        try await snapshot(
            MacAIChatView(model: model, isContextDrawer: false, onNavigateRoute: { _ in }),
            size: NSSize(width: 980, height: 700),
            scheme: .dark,
            name: "mac-ai-main-dark"
        )
        try await snapshot(
            MacAIChatView(model: model, isContextDrawer: false, onNavigateRoute: { _ in }),
            size: NSSize(width: 980, height: 700),
            scheme: .light,
            name: "mac-ai-main-light"
        )

        // 2. Contextual Right Drawer (396pt)
        try await snapshot(
            MacAIChatView(
                model: model,
                initialPageContext: model.aiPageContext(for: subject),
                isContextDrawer: true,
                onClose: {},
                onExpandFullScreen: {},
                onNavigateRoute: { _ in }
            ),
            size: NSSize(width: 396, height: 700),
            scheme: .dark,
            name: "mac-ai-context-drawer-dark"
        )

        // 3. Settings AI Tab
        try await snapshot(
            MacSettingsView(model: model, initialTab: .ai),
            size: NSSize(width: 680, height: 620),
            scheme: .dark,
            name: "mac-ai-settings-dark"
        )

        // 4. Player AI Companion Drawer + Watch-Along Bubble
        let draft = MacPlayerAICompanionDraftState()
        try await snapshot(
            ZStack(alignment: .trailing) {
                Color.black
                VStack {
                    Spacer()
                    HStack {
                        MacPlayerWatchAlongBubble(
                            persona: model.ai.activePersona,
                            text: "这段作画光影绝了，京阿尼太稳了！",
                            reduceTransparency: false,
                            onTap: {},
                            onDismiss: {}
                        )
                        Spacer()
                    }
                    .padding(24)
                }
                MacPlayerAICompanionDrawer(
                    model: model,
                    draft: draft,
                    subject: subject,
                    episode: episode,
                    allEpisodes: model.episodes(for: subject),
                    episodeLabel: "第 1 话",
                    currentTimeSecondsProvider: { 320 },
                    reduceTransparency: false,
                    onCaptureFrame: { nil },
                    onOpenAISettings: {},
                    onClose: {}
                )
                .frame(width: 380)
                .background(Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.95))
            },
            size: NSSize(width: 1120, height: 680),
            scheme: .dark,
            name: "mac-player-ai-drawer-dark"
        )
    }

    @MainActor
    func testAISyncSettingsAndImportBannerSnapshots() async throws {
        let suite = "com.doki.mac.ai-sync-snapshots.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let creds = InMemoryCredentialStore()
        try creds.save(Data("bgm-token-snapshot".utf8), name: "bangumi")
        let model = AppModel(defaults: defaults, environment: .testing(credentials: creds))
        model.usesFixtures = false
        model.accountStatus = HubAccountStatus(
            paired: true,
            bangumi: .init(id: 4201, username: "demo", nickname: "Demo", avatar: nil),
            binding: "direct:4201"
        )
        model.directAccountID = 4201
        try model.saveProgressSyncConfiguration(
            enabled: true,
            serverURL: "https://sync.example.com",
            fallbackServerURL: "",
            tokenInput: "doki_demo_token"
        )
        model.setRemoteAIAPIKeysAvailable(true)

        let artifactDir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DOKI_AI_SYNC_SNAPSHOT_DIR"]
            ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: artifactDir, withIntermediateDirectories: true)

        func snapshot<V: View>(_ view: V, size: NSSize, scheme: ColorScheme, name: String) async throws {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let hosting = NSHostingView(
                rootView: view
                    .frame(width: size.width, height: size.height)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = hosting
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(350))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 5_000, "Snapshot \(name) should render pixels")
            try? png.write(to: artifactDir.appendingPathComponent("\(name).png"))
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        // 1. AI Settings with 1-tap remote API key import banner (Light & Dark)
        try await snapshot(
            SharedAISettingsView(model: model, showsNavigationTitle: false),
            size: NSSize(width: 680, height: 680),
            scheme: .light,
            name: "mac-ai-settings-import-banner-light"
        )
        try await snapshot(
            SharedAISettingsView(model: model, showsNavigationTitle: false),
            size: NSSize(width: 680, height: 680),
            scheme: .dark,
            name: "mac-ai-settings-import-banner-dark"
        )

        // 2. Sync Center with AI sync toggles, API key sync enabled + risk note + remote clear button
        model.syncCategories.syncAIAPIKeys = true
        try await snapshot(
            SharedProgressSyncSettingsView(model: model, showsNavigationTitle: false),
            size: NSSize(width: 680, height: 1060),
            scheme: .light,
            name: "mac-sync-settings-ai-light"
        )
        try await snapshot(
            SharedProgressSyncSettingsView(model: model, showsNavigationTitle: false),
            size: NSSize(width: 680, height: 1060),
            scheme: .dark,
            name: "mac-sync-settings-ai-dark"
        )
    }

    @MainActor
    func testMacAIContextPickerSheetSnapshots() async throws {
        let (model, defaults, suite) = try makeFixtureModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let subject = try XCTUnwrap(model.library.subjects.first)
        let activeCtx = model.aiPageContext(for: subject)

        let artifactDir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DOKI_AI_CONTEXT_SNAPSHOT_DIR"]
            ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: artifactDir, withIntermediateDirectories: true)

        func snapshot<V: View>(_ view: V, size: NSSize, scheme: ColorScheme, name: String) async throws {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let hosting = NSHostingView(
                rootView: view
                    .frame(width: size.width, height: size.height)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = hosting
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(300))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 5_000)
            try? png.write(to: artifactDir.appendingPathComponent("\(name).png"))
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        try await snapshot(
            MacAIContextPickerSheet(
                model: model,
                currentContext: activeCtx,
                onSelect: { _ in },
                onClear: {},
                onDismiss: {}
            ),
            size: NSSize(width: 560, height: 600),
            scheme: .light,
            name: "mac-ai-context-picker-light"
        )
        try await snapshot(
            MacAIContextPickerSheet(
                model: model,
                currentContext: activeCtx,
                onSelect: { _ in },
                onClear: {},
                onDismiss: {}
            ),
            size: NSSize(width: 560, height: 600),
            scheme: .dark,
            name: "mac-ai-context-picker-dark"
        )
    }
}
