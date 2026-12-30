import SwiftUI
import XCTest
@testable import Doki
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

@MainActor
final class AICompanionTVTests: XCTestCase {
    private func makeFixtureModel() throws -> (AppModel, UserDefaults, String) {
        let suite = "doki.tv.ai.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        return (model, defaults, suite)
    }

    func testWebRemoteAIConfigEndpointUpdatesProviderAndFlags() async throws {
        let (model, defaults, suite) = try makeFixtureModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let payload: [String: Any] = [
            "provider": AIProviderKind.ollama.rawValue,
            "baseURL": "http://127.0.0.1:11434/v1",
            "modelID": "qwen2.5:14b",
            "aiSearchEnabled": true,
            "autoTranslate": true,
            "watchAlong": true
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let (status, _, data) = await LocalWebRemoteServer.shared.processAPI(
            method: "POST",
            path: "/api/ai-config",
            body: body,
            model: model
        )
        XCTAssertEqual(status, "200 OK")
        let response = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(response["ok"] as? Bool, true)
        XCTAssertEqual(model.ai.activeProfile.providerKind, .ollama)
        XCTAssertEqual(model.ai.activeProfile.modelID, "qwen2.5:14b")
        XCTAssertTrue(model.ai.aiSearchEnabled)
        XCTAssertTrue(model.ai.autoTranslateForeignMetadata)
        XCTAssertTrue(model.ai.watchAlongBubblesEnabled)

        let (st2, _, statusData) = await LocalWebRemoteServer.shared.processAPI(
            method: "GET",
            path: "/api/status",
            body: Data(),
            model: model
        )
        XCTAssertEqual(st2, "200 OK")
        let statusObj = try XCTUnwrap(JSONSerialization.jsonObject(with: statusData) as? [String: Any])
        XCTAssertEqual(statusObj["aiConfigured"] as? Bool, true)

        model.ai.messages = [
            AIMessageRecord(
                conversationID: AICompanionModel.unifiedConversationID,
                role: .user,
                content: "这集声优是谁？",
                state: .completed
            ),
            AIMessageRecord(
                conversationID: AICompanionModel.unifiedConversationID,
                role: .assistant,
                content: "<think>思考中</think>主角配音是种崎敦美。",
                personaID: model.ai.activePersona.id,
                state: .completed
            )
        ]
        let (st3, _, latestData) = await LocalWebRemoteServer.shared.processAPI(
            method: "GET",
            path: "/api/ai-latest",
            body: Data(),
            model: model
        )
        XCTAssertEqual(st3, "200 OK")
        let latestObj = try XCTUnwrap(JSONSerialization.jsonObject(with: latestData) as? [String: Any])
        XCTAssertEqual(latestObj["status"] as? String, "completed")
        XCTAssertEqual(latestObj["answer"] as? String, "主角配音是种崎敦美。")

        // Companion HTML inline <script> must escape \n inside JS string literals so browsers never hit a SyntaxError.
        let html = LocalWebRemoteServer.companionHTML(token: "demo1234")
        XCTAssertTrue(html.contains("box.textContent=header+'\\n\\n'+"), "JS newline literal must be escaped as \\n\\n")
        XCTAssertFalse(html.contains("header+'\n"), "JS string literal must never contain a raw unescaped newline")
    }

    func testTVTranslationHelperGlossaryAndFallback() throws {
        let (model, defaults, suite) = try makeFixtureModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let subject = try XCTUnwrap(model.library.subjects.first)
        let characters = [
            CatalogCredit(
                id: 1,
                name: "フリーレン",
                relation: "主角",
                images: nil,
                actors: [CatalogCredit.Actor(id: 2, name: "種崎敦美")]
            )
        ]
        let glossary = TVAITranslationHelper.glossary(for: subject, characters: characters)
        if !subject.originalTitle.isEmpty && subject.originalTitle != subject.title {
            XCTAssertTrue(glossary.contains { $0.source == subject.originalTitle && $0.target == subject.title })
        }
        XCTAssertTrue(glossary.contains { $0.source == "フリーレン" && $0.target == "フリーレン（主角）" })
        XCTAssertTrue(glossary.contains { $0.source == "種崎敦美" && $0.target == "種崎敦美" })

        let original = "これはテストのあらすじです。"
        let displayed = TVAITranslationHelper.displayedText(
            ai: model.ai,
            entityType: .subjectSynopsis,
            entityID: subject.id,
            sourceText: original
        )
        XCTAssertEqual(displayed, original)
    }

    func testTVAISettingsAndPlayerGuideRenderCleanly() throws {
        let (model, defaults, suite) = try makeFixtureModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        model.ai.selectProvider(.ollama)
        model.ai.aiSearchEnabled = true
        model.ai.autoTranslateForeignMetadata = true
        model.ai.watchAlongBubblesEnabled = true

        let subject = try XCTUnwrap(model.library.subjects.first)
        let episode = try XCTUnwrap(model.episodes(for: subject).first)
        model.ai.messages = [
            AIMessageRecord(
                conversationID: AICompanionModel.unifiedConversationID,
                role: .assistant,
                content: "第 1 话开篇以极克制的镜头建立起主角团的日常氛围，配乐与光影转场十分耐看，声优演译自然细腻。",
                personaID: model.ai.activePersona.id,
                state: .completed,
                contextSubjectID: subject.id,
                isPlayerMessage: true
            )
        ]

        func renderPNG<V: View>(_ view: V, size: CGSize, style: UIUserInterfaceStyle, name: String) throws {
            let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height))
            host.overrideUserInterfaceStyle = style
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.overrideUserInterfaceStyle = style
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            let renderer = UIGraphicsImageRenderer(size: size)
            let img = renderer.image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(img.pngData())
            XCTAssertGreaterThan(data.count, 4_000, "Snapshot \(name) should render pixels")
            let att = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            att.name = name
            att.lifetime = .keepAlways
            add(att)
        }

        try renderPNG(
            NavigationStack { TVAISettingsView(model: model) },
            size: CGSize(width: 1920, height: 1080),
            style: .dark,
            name: "tv-ai-settings-dark"
        )
        try renderPNG(
            NavigationStack { TVAISettingsView(model: model) },
            size: CGSize(width: 1920, height: 1080),
            style: .light,
            name: "tv-ai-settings-light"
        )

        let guideData = TVPlayerAIGuidePanelData(
            model: model,
            subject: subject,
            episode: episode,
            allEpisodes: model.episodes(for: subject),
            episodeLabel: "第 1 话",
            currentTimeSecondsProvider: { 120 }
        )
        try renderPNG(
            ZStack {
                Color.black
                VStack {
                    Spacer()
                    HStack {
                        TVPlayerWatchAlongBubble(
                            personaName: model.ai.activePersona.name,
                            text: "这一段镜头调度与配乐配合太绝了！"
                        )
                        Spacer()
                    }
                    .padding(.leading, 64)
                    .padding(.bottom, 360)
                }
                TVPlayerAIGuidePanel(data: guideData)
            },
            size: CGSize(width: 1920, height: 1080),
            style: .dark,
            name: "tv-player-ai-guide-and-bubble"
        )

        // Streaming state: compact "停止" capsule stays cleanly inside the left header without overflowing 308pt height.
        let streamingMsg = AIMessageRecord(
            id: "tv-stream-msg",
            conversationID: AICompanionModel.unifiedConversationID,
            role: .assistant,
            content: "",
            personaID: model.ai.activePersona.id,
            state: .streaming,
            contextSubjectID: subject.id,
            isPlayerMessage: true
        )
        model.ai.messages.append(streamingMsg)
        model.ai.isStreaming = true
        model.ai.activeStream.messageID = streamingMsg.id
        model.ai.activeStream.content = "本集由核心原画师担纲作画监督，配乐在回忆段落采用了极克制的弦乐铺陈……"
        try renderPNG(
            ZStack {
                Color.black
                TVPlayerAIGuidePanel(data: guideData)
            },
            size: CGSize(width: 1920, height: 1080),
            style: .dark,
            name: "tv-player-ai-guide-streaming"
        )
        model.ai.isStreaming = false
    }

    @MainActor
    func testAISyncSettingsAndImportBannerSnapshots() throws {
        let suite = "com.doki.tv.ai-sync-snapshots.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let creds = InMemoryCredentialStore()
        try creds.save(Data("bgm-token-snapshot".utf8), name: "bangumi")
        let model = AppModel(defaults: defaults, environment: .testing(credentials: creds))
        XCTAssertEqual(model.syncCategories.syncAIConfig, true)
        XCTAssertEqual(model.syncCategories.syncAIChatHistory, false)
        XCTAssertEqual(model.syncCategories.syncAIAPIKeys, false)

        model.usesFixtures = false
        model.accountStatus = HubAccountStatus(
            paired: true,
            bangumi: .init(id: 4203, username: "demo", nickname: "Demo", avatar: nil),
            binding: "direct:4203"
        )
        model.directAccountID = 4203
        try model.saveProgressSyncConfiguration(
            enabled: true,
            serverURL: "https://sync.example.com",
            fallbackServerURL: "",
            tokenInput: "doki_demo_token"
        )
        model.setRemoteAIAPIKeysAvailable(true)

        func renderPNG<V: View>(_ view: V, size: CGSize, style: UIUserInterfaceStyle, name: String) throws {
            let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height))
            host.overrideUserInterfaceStyle = style
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.overrideUserInterfaceStyle = style
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            let renderer = UIGraphicsImageRenderer(size: size)
            let img = renderer.image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(img.pngData())
            XCTAssertGreaterThan(data.count, 4_000, "Snapshot \(name) should render pixels")
            let att = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            att.name = name
            att.lifetime = .keepAlways
            add(att)
        }

        try renderPNG(
            NavigationStack { TVAISettingsView(model: model) },
            size: CGSize(width: 1920, height: 1080),
            style: .dark,
            name: "tv-ai-settings-import-banner-dark"
        )
        try renderPNG(
            NavigationStack { TVAISettingsView(model: model) },
            size: CGSize(width: 1920, height: 1080),
            style: .light,
            name: "tv-ai-settings-import-banner-light"
        )

        model.syncCategories.syncAIAPIKeys = true
        try renderPNG(
            NavigationStack { ProgressSyncSettingsView(model: model) },
            size: CGSize(width: 1920, height: 1080),
            style: .dark,
            name: "tv-sync-settings-ai-dark"
        )
        try renderPNG(
            NavigationStack { ProgressSyncSettingsView(model: model) },
            size: CGSize(width: 1920, height: 1080),
            style: .light,
            name: "tv-sync-settings-ai-light"
        )
    }

    @MainActor
    func testBatch3And4TVRouterAndRetranslateSnapshots() throws {
        let (model, defaults, suite) = try makeFixtureModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        _ = model.ai.saveAPIKey("sk-tv-b34-preview", for: model.ai.activeProfile)
        model.ai.recordUsage(category: .translation, inputTokens: 2400, outputTokens: 640)
        model.ai.recordUsage(category: .watchAlong, inputTokens: 900, outputTokens: 180)
        let subject = try XCTUnwrap(model.library.subjects.first)
        let sourceText = "テスト原文あらすじ"
        let key = "\(AITranslationEntityType.subjectSynopsis.rawValue)|\(subject.id)|\(AITranslationLanguageDetector.sourceHash(for: sourceText))"
        model.ai.translationCache[key] = "测试中文译文简介"
        model.ai.translationCacheRevision &+= 1

        func renderPNG<V: View>(_ view: V, size: CGSize, style: UIUserInterfaceStyle, name: String) throws {
            let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height))
            host.overrideUserInterfaceStyle = style
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.overrideUserInterfaceStyle = style
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            let renderer = UIGraphicsImageRenderer(size: size)
            let img = renderer.image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(img.pngData())
            XCTAssertGreaterThan(data.count, 4_000, "Snapshot \(name) should render pixels")
            let att = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            att.name = name
            att.lifetime = .keepAlways
            add(att)
        }

        try renderPNG(
            NavigationStack { TVAISettingsView(model: model) },
            size: CGSize(width: 1920, height: 1080),
            style: .dark,
            name: "tv-b34-settings-router-dark"
        )
        try renderPNG(
            ZStack {
                Color.black
                TVAIMetadataTranslateButton(
                    ai: model.ai,
                    entityType: .subjectSynopsis,
                    entityID: subject.id,
                    sourceText: sourceText,
                    glossary: []
                )
            },
            size: CGSize(width: 960, height: 220),
            style: .dark,
            name: "tv-b34-retranslate-button-dark"
        )
    }
}
