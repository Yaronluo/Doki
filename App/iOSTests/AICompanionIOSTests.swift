import XCTest
import SwiftUI
import UIKit
import Observation
@testable import DokiiOS
import DokiCore
import DokiAI
import DokiAppCore
import DokiUI

@MainActor
final class AICompanionIOSTests: XCTestCase {
    func testAppModelExposesDeepSeekDefaultAndPersistsKeyInCredentialStore() {
        let suite = "doki.ios.ai.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = InMemoryCredentialStore()
        let model = AppModel(defaults: defaults, environment: .testing(credentials: store))

        XCTAssertEqual(model.ai.activeProfile.providerKind, .deepseek)
        XCTAssertEqual(model.ai.activeProfile.modelID, "deepseek-flash")
        XCTAssertEqual(model.settingsAIValue, "未配置")

        XCTAssertNil(model.ai.saveAPIKey("sk-ios-deepseek-test", for: model.ai.activeProfile))
        XCTAssertTrue(model.ai.isActiveProviderReady)
        XCTAssertEqual(model.settingsAIValue, "DeepSeek · deepseek-flash")
    }

    func testAISettingsAndChatRenderInLightAndDarkModes() async throws {
        let suite = "doki.ios.ai.snapshot.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))

        // 1. Settings page (light & dark)
        try await attachSnapshot(
            of: NavigationStack { SharedAISettingsView(model: model) },
            name: "ai-settings-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: NavigationStack { SharedAISettingsView(model: model) },
            name: "ai-settings-dark",
            scheme: .dark
        )

        // 2. Chat unconfigured empty state (light & dark)
        try await attachSnapshot(
            of: IOSAIChatView(model: model, onClose: {}, onOpenSettings: {}),
            name: "ai-chat-unconfigured-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIChatView(model: model, onClose: {}, onOpenSettings: {}),
            name: "ai-chat-unconfigured-dark",
            scheme: .dark
        )

        // 3. Chat ready empty state with DeepSeek configured
        _ = model.ai.saveAPIKey("sk-snapshot-preview", for: model.ai.activeProfile)
        try await attachSnapshot(
            of: IOSAIChatView(model: model, onClose: {}, onOpenSettings: {}),
            name: "ai-chat-ready-dark",
            scheme: .dark
        )

        // 4. Chat with active DeepSeek conversation + Markdown bullets/headings + reasoning + error retry state
        let conv = AIConversationRecord(title: "擅长捉弄的高木同学介绍")
        let conv2 = AIConversationRecord(title: "秋季新番推荐", updatedAt: .now.addingTimeInterval(-3600))
        model.ai.conversations = [conv, conv2]
        model.ai.activeConversationID = conv.id
        model.ai.messages = [
            AIMessageRecord(
                conversationID: conv.id,
                role: .user,
                content: "介绍一下《擅长捉弄的高木同学》吧！"
            ),
            AIMessageRecord(
                conversationID: conv.id,
                role: .assistant,
                content: """
                好啦～《擅长捉弄的高木同学》是山本崇一朗的漫画，2018 年起改编成动画，一共有三季和一部剧场版。

                ### 几个看点

                - **高木同学**：总是笑吟吟的，捉弄人的手法花样百出，其实心思非常细腻。
                - **西片**：老实、好胜、反应大，每次中招的样子是作品最大的笑点与萌点。
                - **氛围**：几乎全是校园日常小片段，没有大冲突，很多人管它叫「纯爱狗粮番」。

                1. 推荐直接按第一季 → 第二季 → 第三季 → 剧场版顺序观看。
                2. 还有一部衍生作《擅长捉弄的（原）高木同学》，讲两人婚后的日常。
                """,
                reasoningContent: "用户想了解《擅长捉弄的高木同学》，简洁介绍基本信息、核心看点和观看顺序即可。",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                state: .completed
            ),
            AIMessageRecord(
                conversationID: conv.id,
                role: .user,
                content: "再推荐几部类似的？"
            ),
            AIMessageRecord(
                conversationID: conv.id,
                role: .assistant,
                content: "",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                state: .failed("网络连接失败：示例弱网报错（可点下方重新生成）")
            )
        ]

        try await attachSnapshot(
            of: IOSAIChatView(model: model, onClose: {}, onOpenSettings: {}),
            name: "ai-chat-conversation-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIChatView(model: model, onClose: {}, onOpenSettings: {}),
            name: "ai-chat-conversation-dark",
            scheme: .dark
        )

        // 5. Inline timeline search overlay over main chat (light & dark)
        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                initiallyOpenSearchOverlay: true,
                initialSearchQuery: "高木",
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-timeline-search-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                initiallyOpenSearchOverlay: true,
                initialSearchQuery: "高木",
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-timeline-search-dark",
            scheme: .dark
        )

        // 6. Settings with saved key + tested connection state
        model.ai.connectionResult = AIConnectionCheckResult(ok: true, latencyMs: 184, detail: "接口正常 · 已拉取 2 个模型 · 184 ms", discoveredModelCount: 2)
        try await attachSnapshot(
            of: NavigationStack { SharedAISettingsView(model: model) },
            name: "ai-settings-configured-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: NavigationStack { SharedAISettingsView(model: model) },
            name: "ai-settings-configured-dark",
            scheme: .dark
        )

        // 7. Batch 2: Persona contract sheet (light & dark)
        let frieren = AIPersona(
            id: "persona-char-frieren",
            name: "芙莉莲",
            sourceCharacterID: 88888,
            workTitle: "葬送的芙莉莲",
            voiceActor: "种崎敦美",
            summary: "活了千年的精灵魔法使。",
            userAddressing: "前辈",
            banterIntensity: .gentle
        )
        model.ai.upsertPersona(frieren, activate: true)
        try await attachSnapshot(
            of: IOSAIPersonaSheet(model: model, onDismiss: {}),
            name: "ai-persona-sheet-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIPersonaSheet(model: model, onDismiss: {}),
            name: "ai-persona-sheet-dark",
            scheme: .dark
        )

        // 8. Batch 2: Chat with contracted persona + tool status pills + native rich cards (light & dark)
        let richConv = AIConversationRecord(title: "查番与制作班底", personaID: frieren.id)
        model.ai.conversations = [richConv]
        model.ai.activeConversationID = richConv.id
        model.ai.activePageContext = .subject(
            id: "bgm-400602",
            title: "葬送的芙莉莲",
            year: 2023,
            rating: 8.6,
            watchedEpisodes: 6,
            totalEpisodes: 28
        )
        model.ai.messages = [
            AIMessageRecord(
                conversationID: richConv.id,
                role: .user,
                content: "帮我查一下这部番的亮点和制作厂牌吧！",
                personaID: frieren.id
            ),
            AIMessageRecord(
                conversationID: richConv.id,
                role: .assistant,
                content: "前辈，已经帮你查好啦：\n\n- **作品亮点**：前几集以悠长的时间尺度描绘回忆与旅途，氛围温柔克制。\n- **制作班底**：由 Madhouse 精良制作，音乐与作画质感非常统一。",
                reasoningContent: "整理《葬送的芙莉莲》的氛围亮点与制作厂牌信息。",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: frieren.id,
                toolStatusNotes: ["已读取《葬送的芙莉莲》档案与进度", "已查询站内「Madhouse」· 1 条结果"],
                richCards: [
                    .subject(AISubjectCardData(id: "bgm-400602", title: "葬送的芙莉莲", subtitle: "奇幻 · 冒险", rating: 8.6, year: 2023, totalEpisodes: 28)),
                    .studio(AIStudioCardData(id: "studio-madhouse", curatedStudioID: "madhouse", bangumiPersonID: 603, name: "MADHOUSE", subtitle: "动画制作公司")),
                    .credit(AICreditCardData(id: "char-88888", bangumiID: 88888, isCharacter: true, name: "芙莉莲", subtitle: "葬送的芙莉莲"))
                ],
                state: .completed
            )
        ]

        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                initialPageContext: model.ai.activePageContext,
                isContextSheet: true,
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-chat-rich-context-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                initialPageContext: model.ai.activePageContext,
                isContextSheet: true,
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-chat-rich-context-dark",
            scheme: .dark
        )

        // 9. Batch 3: Verified Subscription Candidates multi-select card + Source Doctor card (light & dark)
        let sourceConv = AIConversationRecord(title: "联网寻源与片源医生", personaID: frieren.id)
        model.ai.conversations = [sourceConv]
        model.ai.activeConversationID = sourceConv.id
        model.ai.activePageContext = nil
        model.ai.messages = [
            AIMessageRecord(
                conversationID: sourceConv.id,
                role: .user,
                content: "帮我找几个能看新番的聚合订阅链接，再看看为什么《葬送的芙莉莲》搜不到源",
                personaID: frieren.id
            ),
            AIMessageRecord(
                conversationID: sourceConv.id,
                role: .assistant,
                content: "我已经帮你联网检索并在本地跑完格式与可用性校验，淘汰了失效和纯 BT 链接，下面这 2 组聚合订阅实测可用，勾选后点**预览并添加**即可确认导入。",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: frieren.id,
                toolStatusNotes: [
                    "本地实测通过 2 个片源订阅（已过滤 3 个无效链接）",
                    "片源医生：现有站点大多未匹配到《葬送的芙莉莲》"
                ],
                richCards: [
                    .sourceCandidate(AISourceCandidateCardData(
                        url: "https://raw.githubusercontent.com/example/kazumi-rules/main/index.json",
                        suggestedName: "社区 Kazumi 新番规则仓",
                        usableRuleCount: 14,
                        totalRuleCount: 16,
                        formatSummary: "Kazumi 规则仓",
                        skippedSummary: "已跳过 2 条 BT/RSS 等非在线源",
                        sampleSiteNames: ["樱花动漫", "稀饭动漫", "次元城", "AGE动漫"],
                        discoveryOrigin: "DeepSeek 联网",
                        alreadySubscribed: false
                    )),
                    .sourceCandidate(AISourceCandidateCardData(
                        url: "https://sources.example.org/animeko-online.json",
                        suggestedName: "Animeko 在线精选聚合",
                        usableRuleCount: 6,
                        totalRuleCount: 6,
                        formatSummary: "Animeko 在线源",
                        sampleSiteNames: ["蜜柑在线", "风车番剧", "橘子动漫"],
                        discoveryOrigin: "GitHub 公开仓",
                        alreadySubscribed: true
                    ))
                ],
                state: .completed
            )
        ]

        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-chat-source-candidates-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-chat-source-candidates-dark",
            scheme: .dark
        )

        // 10. Batch 3: Standalone Source Doctor diagnostic & keyword retry card (light & dark)
        let doctorConv = AIConversationRecord(title: "片源医生诊断", personaID: frieren.id)
        model.ai.conversations = [doctorConv]
        model.ai.activeConversationID = doctorConv.id
        model.ai.messages = [
            AIMessageRecord(
                conversationID: doctorConv.id,
                role: .user,
                content: "为什么《葬送的芙莉莲》现在搜不到片源呀？",
                personaID: frieren.id
            ),
            AIMessageRecord(
                conversationID: doctorConv.id,
                role: .assistant,
                content: "我刚帮你检查了已启用的 4 个在线站点和本集探测记录，大多数站点是因为站内译名缩写未命中。你可以直接点下面推荐关键词**一键改词重搜**，或让我再去联网找新聚合源。",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: frieren.id,
                toolStatusNotes: ["片源医生：现有站点大多未匹配到《葬送的芙莉莲》"],
                richCards: [
                    .sourceDoctor(AISourceDoctorCardData(
                        subjectID: "bgm-400602",
                        subjectTitle: "葬送的芙莉莲",
                        severity: .warning,
                        headline: "现有站点大多未匹配到《葬送的芙莉莲》",
                        detail: "已有 3/4 个启用站点返回未找到，常见原因是站内片名缩写或季数写法不同；可先尝试一键改词重搜，或联网补充新的聚合订阅。",
                        activeRuleCount: 4,
                        availableCount: 0,
                        failedCount: 3,
                        suggestedKeywords: ["芙莉莲", "葬送のフリーレン", "Frieren"],
                        canTriggerSourceSearch: true
                    ))
                ],
                state: .completed
            )
        ]

        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-chat-source-doctor-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-chat-source-doctor-dark",
            scheme: .dark
        )

        // 11. Batch 4: Inline Japanese metadata translation pills (untranslated / translated / error / season batch)
        let jpSynopsis = "千年以上生きるエルフの魔法使いフリーレンが、人間を知るための旅に出る物語。"
        let jpStudioBio = "京都アニメーションは、京都府宇治市に本社を置く日本のアニメーション制作会社である。"
        let translatedKey = AICompanionModel.translationKey(
            entityType: .subjectSynopsis,
            entityID: "bgm-jp-demo",
            sourceText: jpSynopsis
        )
        model.ai.translationCache[translatedKey] = "活了千年以上的精灵魔法使芙莉莲，为重新认识人类而踏上旅途的奇幻物语。"
        let errorBio = "日本の声優・歌手。透明感のある声質で多くの主役を演じている。"
        let errorKey = AICompanionModel.translationKey(
            entityType: .personBio,
            entityID: "person-err-demo",
            sourceText: errorBio
        )
        model.ai.translationErrors[errorKey] = "网络连接失败：已离线，请稍后重试。"

        let demoSubject = Subject(
            id: "bgm-jp-demo",
            bgmSubjectId: 400602,
            title: "葬送的芙莉莲",
            originalTitle: "葬送のフリーレン",
            tagline: "",
            synopsis: jpSynopsis,
            year: 2023,
            season: "2023秋",
            genres: ["奇幻"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "3B82F6",
            rating: 8.6,
            totalEpisodes: 2,
            weekday: 5,
            broadcastTime: "23:00",
            followState: .watching,
            updateState: .available,
            isSeasonPick: true
        )
        let jpEpisodes = [
            Episode(id: "ep-jp-1", bgmEpisodeId: 1, subjectID: demoSubject.id, number: 1, sort: 1, title: "冒険の終わり", synopsis: "", durationSeconds: 1440, airDate: .now, availability: .available),
            Episode(id: "ep-jp-2", bgmEpisodeId: 2, subjectID: demoSubject.id, number: 2, sort: 2, title: "別に魔法じゃなくたって", synopsis: "", durationSeconds: 1440, airDate: .now, availability: .available)
        ]

        let translationPreview = NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("番剧简介（已译 · 支持一键切回原文）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(model.ai.cachedTranslation(entityType: .subjectSynopsis, entityID: demoSubject.id, sourceText: jpSynopsis) ?? jpSynopsis)
                            .font(.body)
                            .lineSpacing(4)
                        IOSAIMetadataTranslatePill(
                            ai: model.ai,
                            entityType: .subjectSynopsis,
                            entityID: demoSubject.id,
                            sourceText: jpSynopsis,
                            glossary: [],
                            compactLabel: "译简介"
                        )
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.05)))

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("整季日文分集")
                                .font(.headline)
                            Spacer()
                            IOSAISeasonEpisodesTranslatePill(
                                ai: model.ai,
                                subject: demoSubject,
                                episodes: jpEpisodes,
                                glossary: [],
                                episodeNumberLabel: { "第 \($0.number) 话" }
                            )
                        }
                        ForEach(jpEpisodes) { ep in
                            Text("第 \(ep.number) 话 · \(ep.title)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.05)))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("厂商社史（未译 · 原文为日语）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(jpStudioBio)
                            .font(.subheadline)
                        IOSAIMetadataTranslatePill(
                            ai: model.ai,
                            entityType: .studioBio,
                            entityID: "studio-kyoto",
                            sourceText: jpStudioBio,
                            glossary: [],
                            compactLabel: "AI 翻译社史"
                        )
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.05)))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("声优档案（断网报错保留原文 + 就近重试）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(errorBio)
                            .font(.subheadline)
                        IOSAIMetadataTranslatePill(
                            ai: model.ai,
                            entityType: .personBio,
                            entityID: "person-err-demo",
                            sourceText: errorBio,
                            glossary: [],
                            compactLabel: "AI 翻译档案"
                        )
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.05)))
                }
                .padding(16)
            }
            .navigationTitle("资料日语翻译")
        }

        try await attachSnapshot(
            of: translationPreview,
            name: "ai-metadata-translation-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: translationPreview,
            name: "ai-metadata-translation-dark",
            scheme: .dark
        )

        // 12. Batch 5: Creative Cards (Series Roadmap + Cast Overlap + Bangumi Review Draft + Watch Report) & Tea Party
        let takagi = AIPersona(
            id: "persona-char-takagi",
            name: "高木同学",
            sourceCharacterID: 44123,
            workTitle: "擅长捉弄的高木同学",
            banterIntensity: .balanced
        )
        model.ai.upsertPersona(takagi, activate: false)
        model.ai.teaPartySecondPersonaID = takagi.id
        _ = model.ai.addOrUpdateMemory(content: "偏爱温柔治愈日常与高水准演出，讨厌强行发刀", category: "口味偏好")

        let creativeConv = AIConversationRecord(title: "创意看番与茶话会", personaID: frieren.id)
        model.ai.conversations = [creativeConv]
        model.ai.activeConversationID = creativeConv.id
        model.ai.messages = [
            AIMessageRecord(
                conversationID: creativeConv.id,
                role: .user,
                content: "帮我梳理《葬送的芙莉莲》的入坑路线、声优羁绊，顺便给我润色一条 Bangumi 短评！",
                personaID: frieren.id
            ),
            AIMessageRecord(
                conversationID: creativeConv.id,
                role: .assistant,
                content: "前辈，系列路线图、声优羁绊和 ≤380 字短评都整理好了，点下方按钮就能直接填入评价框。",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: frieren.id,
                toolStatusNotes: [
                    "已梳理《葬送的芙莉莲》系列路线图 · 2 部",
                    "发现 1 位声优/Staff 与你看过的番有羁绊",
                    "已生成《葬送的芙莉莲》Bangumi 短评草稿（78/380 字）"
                ],
                richCards: [
                    .seriesRoadmap(AISeriesRoadmapCardData(
                        seriesTitle: "葬送的芙莉莲",
                        steps: [
                            .init(id: "bgm-400602", title: "葬送的芙莉莲 第一季", year: 2023, note: "共 28 话", status: .completed),
                            .init(id: "bgm-515759", title: "葬送的芙莉莲 第二季", year: 2026, note: "共 12 话", status: .watching)
                        ]
                    )),
                    .castOverlap(AICastOverlapCardData(
                        subjectTitle: "葬送的芙莉莲",
                        items: [
                            .init(
                                personID: 13683,
                                personName: "种崎敦美",
                                roleLabel: "声优（饰 芙莉莲）",
                                sharedWorks: [
                                    .init(id: "bgm-329906", title: "间谍过家家"),
                                    .init(id: "bgm-262940", title: "Vivy")
                                ]
                            )
                        ]
                    )),
                    .reviewDraft(AIReviewDraftCardData(
                        subjectID: "bgm-400602",
                        subjectTitle: "葬送的芙莉莲",
                        suggestedRate: 9,
                        draftText: "以打倒魔王后的余生作为起点，把奇幻冒险拍出了散文诗般的温柔质地。Madhouse 顶级的作画与 Evan Call 的配乐相得益彰，每一集都值得静下心细细回味。",
                        tags: ["奇幻", "治愈", "神作"]
                    ))
                ],
                state: .completed
            ),
            AIMessageRecord(
                conversationID: creativeConv.id,
                role: .assistant,
                content: "哇，9 分好评呀～那看完第二季记得也要来跟我打赌谁会先被感动到哦！",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: takagi.id,
                state: .completed
            )
        ]

        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-chat-creative-teaparty-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-chat-creative-teaparty-dark",
            scheme: .dark
        )

        // 13. Batch 5: Player Companion Drawer (dark cinema liquid glass) & Watch Report + Bond Memory Manager
        model.ai.watchAlongBubblesEnabled = true
        try await attachSnapshot(
            of: IOSPlayerAICompanionDrawer(
                model: model,
                subject: demoSubject,
                episode: jpEpisodes[0],
                allEpisodes: jpEpisodes,
                episodeLabel: "第 1 话",
                currentTimeSeconds: 325,
                isDockedLandscape: false,
                containerWidth: 402,
                trailingSafeInset: 0,
                onCaptureFrame: { nil },
                onDismiss: {}
            ),
            name: "ai-player-companion-drawer-dark",
            scheme: .dark
        )

        try await attachSnapshot(
            of: NavigationStack {
                SharedAIMemoriesManagerView(ai: model.ai)
            },
            name: "ai-memories-manager-light",
            scheme: .light
        )

    }

    func testEmptyStateGreetingsOfferMultipleRandomVariants() {
        let builtIn = AIPersona.dokiDefault
        let custom = AIPersona(name: "平沢唯", sourceCharacterID: 88889)

        XCTAssertGreaterThanOrEqual(IOSAIEmptyGreetings.builtInTemplates.count, 8)
        XCTAssertGreaterThanOrEqual(IOSAIEmptyGreetings.personaTemplates.count, 8)
        XCTAssertEqual(Set(IOSAIEmptyGreetings.builtInTemplates).count, IOSAIEmptyGreetings.builtInTemplates.count)
        XCTAssertEqual(Set(IOSAIEmptyGreetings.personaTemplates).count, IOSAIEmptyGreetings.personaTemplates.count)

        for template in IOSAIEmptyGreetings.personaTemplates {
            XCTAssertTrue(template.contains("{name}"), "persona greeting must interpolate the name: \(template)")
            let rendered = IOSAIEmptyGreetings.random(for: custom)
            XCTAssertTrue(rendered.contains("平沢唯"))
            XCTAssertFalse(rendered.contains("{name}"))
        }
        for template in IOSAIEmptyGreetings.builtInTemplates {
            XCTAssertFalse(template.contains("{name}"), "built-in greeting must not depend on a persona name: \(template)")
        }

        // Overwhelmingly likely to hit at least four distinct lines out of ten.
        let personaSamples = Set((0..<80).map { _ in IOSAIEmptyGreetings.random(for: custom) })
        XCTAssertGreaterThanOrEqual(personaSamples.count, 4)
        XCTAssertTrue(personaSamples.allSatisfy { $0.contains("平沢唯") })
        let builtInSamples = Set((0..<80).map { _ in IOSAIEmptyGreetings.random(for: builtIn) })
        XCTAssertGreaterThanOrEqual(builtInSamples.count, 4)
        XCTAssertTrue(builtInSamples.allSatisfy { !$0.contains("{name}") })
    }

    func testAIChatGlassRedesignSnapshots() async throws {
        let suite = "doki.ios.ai.glass.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        _ = model.ai.saveAPIKey("sk-snapshot-preview", for: model.ai.activeProfile)

        let persona = AIPersona(
            id: "persona-char-yui",
            name: "平沢唯",
            sourceCharacterID: 88889,
            customAvatarData: Self.makeSnapshotAvatarData(),
            workTitle: "轻音少女",
            summary: "天然呆的吉他手。",
            userAddressing: "你",
            banterIntensity: .gentle
        )
        model.ai.upsertPersona(persona, activate: true)

        let conv = AIConversationRecord(title: "秋季新番推荐", personaID: persona.id)
        model.ai.conversations = [conv]
        model.ai.activeConversationID = conv.id
        model.ai.messages = [
            AIMessageRecord(
                conversationID: conv.id,
                role: .user,
                content: "今季有什么好看的？顺便说说声优。",
                personaID: persona.id
            ),
            AIMessageRecord(
                conversationID: conv.id,
                role: .assistant,
                content: """
                我挑了两部分数不错的给你：

                - **《大理寺日志 第三季》**：评分 6.1，画风和人设依然很稳。
                - **《狂王 第二季》**：评分 3.0，新一季的讨论度很高。

                想看更细的可以点开下面的作品卡片。
                """,
                reasoningContent: "用户想知道本季新番的口碑，先列出两位主角的作品，再给出声优与角色的小卡片。",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: persona.id,
                toolStatusNotes: ["已读取本季放送表", "已查询站内 2 部作品"],
                richCards: [
                    .subject(AISubjectCardData(id: "bgm-400602", title: "大理寺日志 第三季", subtitle: "古装 · 奇幻 · 悬疑", rating: 6.1, year: 2026, totalEpisodes: 16)),
                    .subject(AISubjectCardData(id: "bgm-400603", title: "狂王 第二季", subtitle: "放送时间未公布", rating: 3.0, year: 2026, totalEpisodes: 12)),
                    .studio(AIStudioCardData(id: "studio-madhouse", curatedStudioID: "madhouse", bangumiPersonID: 603, name: "MADHOUSE", subtitle: "动画制作公司")),
                    .credit(AICreditCardData(id: "char-88888", bangumiID: 88888, isCharacter: true, name: "尾鸟绽", subtitle: "学生会也有洞！"))
                ],
                state: .completed
            )
        ]

        for (label, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            try await attachSnapshot(
                of: ZStack {
                    AIChatSnapshotBackdrop()
                    IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
                },
                name: "ai-chat-glass-backdrop-\(label)",
                scheme: scheme
            )
        }

        try await attachSnapshot(
            of: IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
                .environment(\.dokiVisualEffectsLevel, .minimal),
            name: "ai-chat-glass-reduce-transparency-light",
            scheme: .light
        )

        try await attachSnapshot(
            of: IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
                .environment(\.dynamicTypeSize, .accessibility1),
            name: "ai-chat-glass-large-text-light",
            scheme: .light
        )

        // Conversation history sheet: persona avatars, two-line titles, active row tint.
        let now = Date()
        model.ai.conversations = [
            AIConversationRecord(
                id: "hist-1",
                title: "帮我查查《学生会也有洞！》的系列补番顺序与声优羁绊",
                personaID: persona.id,
                updatedAt: now.addingTimeInterval(-60)
            ),
            AIConversationRecord(
                id: "hist-2",
                title: "帮我联网找几个能看新番的公开聚合订阅链接",
                updatedAt: now.addingTimeInterval(-14 * 3600)
            ),
            AIConversationRecord(
                id: "hist-3",
                title: "无剧透安利一下《轻音少女》，适合什么口味的观众？",
                personaID: AIPersona.defaultBuiltInID,
                updatedAt: now.addingTimeInterval(-15 * 3600)
            ),
            AIConversationRecord(
                id: "hist-4",
                title: "看看我都在追什么番剧",
                updatedAt: now.addingTimeInterval(-26 * 3600)
            )
        ]
        // Unified single timeline: prior chat + player watch-along divider/turns + trailing undoable "新话题" divider
        let mainConvID = AICompanionModel.unifiedConversationID
        model.ai.activeConversationID = mainConvID
        model.ai.messages = [
            AIMessageRecord(
                id: "ut-1",
                conversationID: mainConvID,
                role: .user,
                content: "帮我查一下《轻音少女》适合什么口味的观众？",
                personaID: AIPersona.defaultBuiltInID,
                createdAt: now.addingTimeInterval(-3600)
            ),
            AIMessageRecord(
                id: "ut-2",
                conversationID: mainConvID,
                role: .assistant,
                content: "轻松治愈的放学后喝茶日常番，节奏轻快、角色互动极有温度。",
                personaID: AIPersona.defaultBuiltInID,
                state: .completed,
                createdAt: now.addingTimeInterval(-3580)
            ),
            AIMessageRecord(
                id: "ut-div-player",
                conversationID: mainConvID,
                role: .system,
                content: "陪看 · 《某科学的超电磁炮》第 14 话",
                state: .completed,
                createdAt: now.addingTimeInterval(-900),
                topicDividerKind: .playerWatchAlong,
                resetsModelContext: true,
                contextSubjectID: "bgm-railgun",
                contextEpisodeLabel: "第 14 话",
                isPlayerMessage: true
            ),
            AIMessageRecord(
                id: "ut-3",
                conversationID: mainConvID,
                role: .user,
                content: "这一幕登场的黑长直学姐是谁来着？",
                personaID: persona.id,
                createdAt: now.addingTimeInterval(-890),
                contextSubjectID: "bgm-railgun",
                contextEpisodeLabel: "第 14 话",
                isPlayerMessage: true
            ),
            AIMessageRecord(
                id: "ut-4",
                conversationID: mainConvID,
                role: .assistant,
                content: "是婚后光子，常盘台中学的航空力学能力者，外表傲娇但很讲义气！",
                personaID: persona.id,
                state: .completed,
                createdAt: now.addingTimeInterval(-870),
                contextSubjectID: "bgm-railgun",
                contextEpisodeLabel: "第 14 话",
                isPlayerMessage: true
            ),
            AIMessageRecord(
                id: "ut-div-new",
                conversationID: mainConvID,
                role: .system,
                content: "新话题",
                state: .completed,
                createdAt: now.addingTimeInterval(-10),
                topicDividerKind: .newTopic,
                resetsModelContext: true
            )
        ]

        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-unified-timeline-dividers-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-unified-timeline-dividers-dark",
            scheme: .dark
        )
        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                initiallyOpenSearchOverlay: true,
                initialSearchQuery: "婚后光子",
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-unified-search-hit-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIChatView(
                model: model,
                initiallyOpenSearchOverlay: true,
                initialSearchQuery: "不存在的番名",
                onClose: {},
                onOpenSettings: {}
            ),
            name: "ai-unified-search-empty-light",
            scheme: .light
        )

        // Verify timestamp formatting across today / yesterday / earlier dates.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let anchorNow = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15, minute: 30))!
        XCTAssertEqual(IOSAIChatTimestamp.compact(for: anchorNow.addingTimeInterval(-20), now: anchorNow, calendar: cal), "刚刚")
        XCTAssertEqual(IOSAIChatTimestamp.compact(for: anchorNow.addingTimeInterval(-600), now: anchorNow, calendar: cal), "10 分钟前")
        XCTAssertTrue(
            IOSAIChatTimestamp.compact(
                for: cal.date(byAdding: .day, value: -1, to: anchorNow)!,
                now: anchorNow,
                calendar: cal
            ).hasPrefix("昨天 ")
        )

        // Verify timeline search locates both regular and player watch-along messages.
        XCTAssertEqual(model.ai.searchMessages(query: "轻音").map(\.id), ["ut-1"])
        XCTAssertEqual(model.ai.searchMessages(query: "婚后光子").map(\.id), ["ut-4"])
        XCTAssertEqual(model.ai.playerMessages(forSubjectID: "bgm-railgun").count, 3)

        // Circular custom avatar on the ready empty state (local upload wins over remote artwork).
        model.ai.messages = []
        try await attachSnapshot(
            of: IOSAIChatView(model: model, onClose: {}, onOpenSettings: {}),
            name: "ai-chat-custom-avatar-light",
            scheme: .light
        )

        // Streaming state with active tool status: prose/status renders without premature rich cards.
        let streamingConv = AIConversationRecord(title: "流式查番", personaID: persona.id)
        model.ai.conversations = [streamingConv]
        model.ai.activeConversationID = streamingConv.id
        model.ai.isStreaming = true
        model.ai.activeToolStatus = nil
        model.ai.messages = [
            AIMessageRecord(
                conversationID: streamingConv.id,
                role: .user,
                content: "帮我推荐几部京阿尼代表作",
                personaID: persona.id
            ),
            AIMessageRecord(
                conversationID: streamingConv.id,
                role: .assistant,
                content: "我先按你的口味筛了几部京都动画的代表作，正在整理每部的看点……",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: persona.id,
                toolStatusNotes: ["已查阅京都动画代表作 · 4 部"],
                richCards: [
                    .subject(AISubjectCardData(id: "bgm-1424", title: "轻音少女", rating: 8.5, year: 2009))
                ],
                state: .streaming
            )
        ]
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-chat-streaming-cards-deferred-light",
            scheme: .light
        )
        model.ai.isStreaming = false
    }

    func testAIMarkdownFormattingSnapshotsInLightDarkAndPlayerDrawer() async throws {
        let suite = "doki.ios.ai.markdown.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        _ = model.ai.saveAPIKey("sk-snapshot-preview", for: model.ai.activeProfile)

        let yui = AIPersona(
            id: "persona-yui",
            name: "平沢唯",
            customAvatarData: Self.makeSnapshotAvatarData(),
            workTitle: "轻音少女"
        )
        model.ai.upsertPersona(yui, activate: true)

        let conv = AIConversationRecord(title: "今日放送分类整理", personaID: yui.id)
        model.ai.conversations = [conv]
        model.ai.activeConversationID = conv.id
        model.ai.messages = [
            AIMessageRecord(
                conversationID: conv.id,
                role: .assistant,
                content: """
                我把这几部的类型都查出来了，正好按题材分个类给你看～

                ### 奇幻 / 战斗系（今天的主力）
                | 作品 | 类型标签 | 评分 |
                |---|---|---|
                | 降世神通：七个避风港 第一季 | 战斗、奇幻、原创（元素系新 Avatar 故事） | 6.5 |
                | 桃源暗鬼 ～日光・华严之泷篇～ | 战斗、奇幻、热血、漫画改（鬼与桃太郎之争） | 5.3 |
                | 某暗部的少女共栖 | 战斗、科幻、校园、奇幻、百合（学园都市外传） | 6.8 |

                ### 推理 / 日常 / 治愈系
                - **《药屋少女的呢喃 第三季》**（7.0 分）— 推理、悬疑、恋爱、日常（后宫药师猫猫的故事）
                  - 推荐优先追更，口碑稳居今天第一梯队
                - **《罗小黑战记 学前篇》**（7.7 分）— 原创、战斗、治愈（萌系治愈向）

                ---

                > 小贴士：点击底部卡片可直接进详情页或长按标记追番状态，也可以用 `AVPlayer` 直接起播。
                """,
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: yui.id,
                state: .completed
            )
        ]

        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-markdown-table-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-markdown-table-dark",
            scheme: .dark
        )

        // Bubble rhythm snapshot: user sakura-pink pill + short compact gray bubble + rich list bubble (light & dark)
        let rhythmConv = AIConversationRecord(title: "早报与气泡节奏", personaID: yui.id)
        model.ai.conversations = [rhythmConv]
        model.ai.activeConversationID = rhythmConv.id
        model.ai.messages = [
            AIMessageRecord(
                conversationID: rhythmConv.id,
                role: .user,
                content: "是我刚才切了片源订阅，不用管了",
                personaID: yui.id
            ),
            AIMessageRecord(
                conversationID: rhythmConv.id,
                role: .assistant,
                content: "好，那这条就闭环了，不再提。",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: yui.id,
                state: .completed
            ),
            AIMessageRecord(
                conversationID: rhythmConv.id,
                role: .assistant,
                content: """
                早上好，今天的追番早报来啦。

                - **《药屋少女的呢喃 第三季》**：今晚 23:00 更新第 12 话，推理与日常节奏都很稳，建议优先看。
                - **《罗小黑战记 学前篇》**：新话已上线，温柔治愈系首选。
                - **《某暗部的少女共栖》**：学园都市外传线推进到新篇章，作画状态在线。
                """,
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: yui.id,
                state: .completed
            )
        ]

        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-chat-bubble-style-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-chat-bubble-style-dark",
            scheme: .dark
        )

        // Searchable model picker sheet snapshot (light & dark) for multi-model providers (> 8 models)
        model.ai.selectProvider(.openai)
        model.ai.updateActiveProfile { profile in
            profile.discoveredModels = [
                AIModelDescriptor(id: "gpt-5.4", displayName: "OpenAI GPT-5.4", supportsVision: true, supportsNativeWebSearch: true, supportsThinking: true),
                AIModelDescriptor(id: "gpt-5.4-mini", displayName: "OpenAI GPT-5.4 Mini", supportsVision: true, supportsThinking: true),
                AIModelDescriptor(id: "gpt-5.2", displayName: "OpenAI GPT-5.2", supportsVision: true, supportsThinking: true),
                AIModelDescriptor(id: "gpt-4.1", displayName: "OpenAI GPT-4.1", supportsVision: true, supportsThinking: false),
                AIModelDescriptor(id: "gpt-4.1-mini", displayName: "OpenAI GPT-4.1 Mini", supportsVision: true, supportsThinking: false),
                AIModelDescriptor(id: "o4-mini", displayName: "OpenAI o4-mini", supportsVision: true, supportsThinking: true),
                AIModelDescriptor(id: "o3", displayName: "OpenAI o3", supportsVision: true, supportsThinking: true),
                AIModelDescriptor(id: "gpt-4o", displayName: "OpenAI GPT-4o", supportsVision: true, supportsThinking: false),
                AIModelDescriptor(id: "gpt-4o-mini", displayName: "OpenAI GPT-4o Mini", supportsVision: true, supportsThinking: false)
            ]
            profile.modelID = "gpt-5.4"
        }
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIModelPickerSheet(ai: model.ai, onDismiss: {})
            },
            name: "ai-model-picker-sheet-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIModelPickerSheet(ai: model.ai, onDismiss: {})
            },
            name: "ai-model-picker-sheet-dark",
            scheme: .dark
        )

        // Player watch-along drawer renders the shared compact Markdown view too.
        _ = model.ai.saveAPIKey("sk-demo-player", for: model.ai.activeProfile)
        let subject = Subject(
            id: "bgm-400602",
            bgmSubjectId: 400602,
            title: "葬送的芙莉莲",
            originalTitle: "葬送のフリーレン",
            tagline: "勇者一行讨伐魔王后的旅程。",
            synopsis: "勇者一行讨伐魔王后的旅程。",
            year: 2023,
            season: "2023 秋",
            genres: ["奇幻", "冒险"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "FB7299",
            rating: 8.6,
            totalEpisodes: 28,
            weekday: 5,
            broadcastTime: "23:00",
            followState: .watching,
            updateState: .available,
            isSeasonPick: true
        )
        let episode = Episode(
            id: "ep-1",
            bgmEpisodeId: 1,
            subjectID: subject.id,
            number: 1,
            sort: 1,
            title: "旅程的终点",
            synopsis: "",
            durationSeconds: 1440,
            airDate: .now,
            availability: .available
        )
        let playerConv = AIConversationRecord(id: AICompanionModel.unifiedConversationID, title: "主对话", personaID: yui.id)
        model.ai.conversations = [playerConv]
        model.ai.activeConversationID = playerConv.id
        model.ai.messages = [
            // Unrelated main-chat message that must stay filtered out of the player watch-along slice.
            AIMessageRecord(
                conversationID: playerConv.id,
                role: .user,
                content: "主线里聊过的无关日常话题",
                personaID: yui.id
            ),
            AIMessageRecord(
                conversationID: playerConv.id,
                role: .system,
                content: "陪看 · 《\(subject.title)》第 1 话",
                state: .completed,
                topicDividerKind: .playerWatchAlong,
                resetsModelContext: true,
                contextSubjectID: subject.id,
                contextEpisodeLabel: "第 1 话",
                isPlayerMessage: true
            ),
            AIMessageRecord(
                conversationID: playerConv.id,
                role: .user,
                content: "帮我整理一下本集出场的几位主要角色",
                personaID: yui.id,
                contextSubjectID: subject.id,
                contextEpisodeLabel: "第 1 话",
                isPlayerMessage: true
            ),
            AIMessageRecord(
                conversationID: playerConv.id,
                role: .assistant,
                content: """
                #### 本集出场要点（无后续剧透）
                | 角色 | 定位 | 声优 |
                |---|---|---|
                | **芙莉莲** | 精灵魔法使 | 种崎敦美 |
                | **辛美尔** | 勇者 | 冈本信彦 |

                - **《葬送的芙莉莲》**第一集重点铺垫“时间尺度的差异”。

                ```json
                {"episode": 1, "spoiler_shield": "strict"}
                ```
                """,
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: yui.id,
                state: .completed,
                contextSubjectID: subject.id,
                contextEpisodeLabel: "第 1 话",
                isPlayerMessage: true
            )
        ]

        try await attachSnapshot(
            of: IOSPlayerAICompanionDrawer(
                model: model,
                subject: subject,
                episode: episode,
                allEpisodes: [episode],
                episodeLabel: "第 1 话",
                currentTimeSeconds: 320,
                isDockedLandscape: false,
                containerWidth: 402,
                trailingSafeInset: 0,
                onCaptureFrame: { nil },
                onDismiss: {}
            ),
            name: "ai-player-drawer-markdown-dark",
            scheme: .dark
        )
    }

    func testDetailAndTagBrowseMaintainNeutralTintOutsideTabView() async throws {
        let suite = "doki.ios.tint-consistency.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = true

        func decodeSubject(_ id: Int, _ name: String, _ date: String) throws -> Subject {
            let json = #"{"id":\#(id),"type":2,"name":"\#(name)","name_cn":"\#(name)","date":"\#(date)","platform":"TV","summary":"凯瑟琳一家继续经营闹鬼酒店，与鬼魂及其他超自然存在打交道。","eps":8}"#
            return try JSONDecoder().decode(CatalogSubject.self, from: Data(json.utf8)).subject()
        }

        let s1 = try decodeSubject(990101, "闹鬼酒店", "2025-04-01")
        let s2 = try decodeSubject(990102, "闹鬼酒店 第二季", "2026-04-01")
        model.catalogSubjects[s1.id] = s1
        model.catalogSubjects[s2.id] = s2
        model.catalogEpisodes[s2.id] = [
            Episode(
                id: "bgm-ep-99010201",
                bgmEpisodeId: 99010201,
                subjectID: s2.id,
                number: 1,
                sort: 1,
                title: "第一话",
                synopsis: "酒店迎来新的神秘住客。",
                durationSeconds: 1440,
                airDate: nil,
                availability: .available
            ),
            Episode(
                id: "bgm-ep-99010202",
                bgmEpisodeId: 99010202,
                subjectID: s2.id,
                number: 2,
                sort: 2,
                title: "第二话",
                synopsis: "阁楼传出奇怪的脚步声。",
                durationSeconds: 1440,
                airDate: nil,
                availability: .available
            )
        ]

        var cursor = CatalogSeriesCursor(rootID: 990101)
        cursor.accept(990101, safe: true, isFilm: false, relations: try JSONDecoder().decode(
            [CatalogRelation].self,
            from: Data(#"[{"id":990102,"type":2,"name":"S2","relation":"续集"}]"#.utf8)
        ))
        cursor.accept(990102, safe: true, isFilm: false, relations: [])
        model.subjectSeries[s1.id] = cursor
        model.subjectSeries[s2.id] = cursor
        model.relatedSources[s2.id] = model.catalogReadIdentity

        XCTAssertEqual(
            SubjectSeriesPresentation(
                subject: s2,
                seasonSeries: model.seasonSeries(for: s2.id),
                allSeries: model.series(for: s2.id)
            ).menuTitle,
            "第 2 季"
        )

        // Render inside a bare NavigationStack (no parent TabView .tint) to verify
        // season menu ("第 2 季 v") and episode actions never fall back to system blue.
        try await attachSnapshot(
            of: NavigationStack {
                IOSSubjectDetailView(model: model, subjectID: s2.id)
            },
            name: "tint-detail-season-menu-outside-tabview",
            scheme: .dark,
            size: CGSize(width: 402, height: 1080)
        )

        // Render TagBrowseView inside a bare NavigationStack in both light & dark modes
        // to verify the "形式 v" Menu capsule matches neutral primary styling.
        let tag = model.library.subjects.first?.genres.first ?? "奇幻"
        try await attachSnapshot(
            of: NavigationStack {
                IOSTagBrowseView(model: model, tag: tag)
            },
            name: "tint-tag-browse-outside-tabview-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: NavigationStack {
                IOSTagBrowseView(model: model, tag: tag)
            },
            name: "tint-tag-browse-outside-tabview-dark",
            scheme: .dark
        )

        // Verify Settings Form keeps iOS default system blue tint.
        try await attachSnapshot(
            of: NavigationStack {
                SharedSettingsView(model: model)
            },
            name: "tint-settings-system-blue-light",
            scheme: .light
        )
    }

    func testAIMotionMathAndAnimatedStreamingSnapshots() async throws {
        // 1. Verify gesture dismiss math and stagger bounds
        XCTAssertEqual(IOSAIMotion.dismissProgress(for: -20), 0)
        XCTAssertEqual(IOSAIMotion.dismissProgress(for: 0), 0)
        XCTAssertEqual(IOSAIMotion.dismissProgress(for: 110, threshold: 220), 0.5, accuracy: 0.001)
        XCTAssertEqual(IOSAIMotion.dismissProgress(for: 400, threshold: 220), 1.0, accuracy: 0.001)

        XCTAssertFalse(IOSAIMotion.shouldDismiss(translationY: 40, predictedEndY: 80))
        XCTAssertTrue(IOSAIMotion.shouldDismiss(translationY: 96, predictedEndY: 100))
        XCTAssertTrue(IOSAIMotion.shouldDismiss(translationY: 30, predictedEndY: 170))

        XCTAssertEqual(IOSAIMotion.staggerDelay(index: 0), 0)
        XCTAssertEqual(IOSAIMotion.staggerDelay(index: 2, step: 0.04, maxDelay: 0.2), 0.08, accuracy: 0.0001)
        XCTAssertEqual(IOSAIMotion.staggerDelay(index: 20, step: 0.04, maxDelay: 0.2), 0.2, accuracy: 0.0001)

        // 2. Snapshot live tool-streaming + avatar aura ring + tea-party partner avatar (light, dark, reduceMotion)
        let suite = "doki.ios.ai.motion.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        _ = model.ai.saveAPIKey("sk-motion-preview", for: model.ai.activeProfile)

        let avatarData = Self.makeSnapshotAvatarData()
        let p1 = AIPersona(
            id: "persona-motion-1",
            name: "芙莉莲",
            customAvatarData: avatarData,
            workTitle: "葬送的芙莉莲"
        )
        let p2 = AIPersona(
            id: "persona-motion-2",
            name: "菲伦",
            customAvatarData: avatarData,
            workTitle: "葬送的芙莉莲"
        )
        model.ai.upsertPersona(p1, activate: true)
        model.ai.upsertPersona(p2, activate: false)
        model.ai.teaPartySecondPersonaID = p2.id

        let conv = AIConversationRecord(title: "茶话会实时检索中", personaID: p1.id)
        model.ai.conversations = [conv]
        model.ai.activeConversationID = conv.id
        model.ai.isStreaming = true
        model.ai.activeToolStatus = "正在检索 Bangumi 本季高分新番…"
        model.ai.messages = [
            AIMessageRecord(
                conversationID: conv.id,
                role: .user,
                content: "帮我看看今晚有哪些在追的番更新，顺便聊聊亮点！",
                personaID: p1.id
            ),
            AIMessageRecord(
                conversationID: conv.id,
                role: .assistant,
                content: "",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: p1.id,
                state: .streaming
            )
        ]

        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-motion-streaming-tea-party-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-motion-streaming-tea-party-dark",
            scheme: .dark
        )
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
                    .environment(\.dokiVisualEffectsLevel, .minimal)
            },
            name: "ai-motion-reduce-motion-dark",
            scheme: .dark
        )
    }

    func testStreamingThinkingAndExpandedProcessSnapshots() async throws {
        let suite = "doki.ios.ai.process.ux.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        _ = model.ai.saveAPIKey("sk-process-preview", for: model.ai.activeProfile)

        let avatarData = Self.makeSnapshotAvatarData()
        let persona = AIPersona(
            id: "persona-process-yui",
            name: "平沢唯",
            customAvatarData: avatarData,
            workTitle: "轻音少女"
        )
        model.ai.upsertPersona(persona, activate: true)

        let conv = AIConversationRecord(title: "介绍下御坂美琴", personaID: persona.id)
        model.ai.conversations = [conv]
        model.ai.activeConversationID = conv.id

        let longReasoning = """
        用户想了解御坂美琴，先检索 Bangumi 角色档案确认她的核心定位、所属作品《某科学的超电磁炮》与《魔法禁书目录》，以及声优佐藤利奈的代表性特点。

        已拿到第一轮站内角色档案，需要再核对一下她在超电磁炮系列中的主线出场与口碑评价，避免把剧透信息混进基础介绍里。

        整理输出结构：第一段先给出角色身份与性格反差（学园都市排名第三的 Level 5、表面帅气实则傲娇又喜欢呱太），第二段梳理入坑观看顺序，第三段补上声优与标志性名场面。

        最后检查语气温柔自然，不要堆砌冗长条目，保持手机端一屏内清晰可读。
        """

        // 1. Live deep thinking with 1 completed tool query (collapsed — directly replaces old ugly stacked dual-dots bubble)
        let streamingID = "msg-streaming-thinking"
        model.ai.isStreaming = true
        model.ai.activeToolStatus = nil
        model.ai.messages = [
            AIMessageRecord(
                conversationID: conv.id,
                role: .user,
                content: "介绍下御坂美琴",
                personaID: persona.id
            ),
            AIMessageRecord(
                id: streamingID,
                conversationID: conv.id,
                role: .assistant,
                content: "",
                reasoningContent: longReasoning,
                modelID: "deepseek-reasoner",
                providerKind: .deepseek,
                personaID: persona.id,
                toolStatusNotes: ["已查询站内「御坂美琴」角色档案"],
                state: .streaming
            )
        ]

        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-process-thinking-collapsed-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-process-thinking-collapsed-dark",
            scheme: .dark
        )

        // 2. Expanded reasoning WHILE a second tool query is actively running (reasoning stays visible, bounded height, zero vanishing!)
        model.ai.activeToolStatus = "正在检索《某科学的超电磁炮》剧集资料…"
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(
                    model: model,
                    initiallyExpandedReasoningMessageID: streamingID,
                    onClose: {},
                    onOpenSettings: {}
                )
            },
            name: "ai-process-thinking-expanded-with-tool-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(
                    model: model,
                    initiallyExpandedReasoningMessageID: streamingID,
                    onClose: {},
                    onOpenSettings: {}
                )
            },
            name: "ai-process-thinking-expanded-with-tool-dark",
            scheme: .dark
        )

        // 3. Streaming reply after thinking settles: calm single-line completed header + crisp hairline + live Markdown reply
        model.ai.activeToolStatus = nil
        model.ai.messages[1].toolStatusNotes = [
            "已查询站内「御坂美琴」角色档案",
            "已读取《某科学的超电磁炮》作品信息"
        ]
        model.ai.messages[1].content = """
        **御坂美琴**是《某科学的超电磁炮》的主角（也在《魔法禁书目录》中作为核心角色登场），由**佐藤利奈**配音。

        - **角色定位**：常盘台中学二年级生，学园都市仅有的七位 Level 5 超能力者中排名第三的「电击使」，外号「超电磁炮（Railgun）」。
        - **性格反差**：战斗时果断帅气、正义感极强，私下却是个有点傲娇、超级喜欢青蛙周边「呱太」的普通少女。
        """
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-process-reply-streaming-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-process-reply-streaming-dark",
            scheme: .dark
        )

        model.ai.isStreaming = false
    }

    func testCreditCardLeadsRepresentativeWorksWithSeeAllFooterSnapshots() async throws {
        let suite = "doki.ios.ai.creditcards.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = true
        _ = model.ai.saveAPIKey("sk-test-credit-cards", for: model.ai.activeProfile)
        let subjects = model.library.subjects
        XCTAssertGreaterThanOrEqual(subjects.count, 5)

        let seeAll = AISubjectGroupAction(
            kind: .credit,
            title: "查看高橋李依的全部 142 部作品",
            creditID: 17491,
            isCharacter: false
        )
        var cards: [AIRichCard] = [
            .credit(AICreditCardData(
                id: "person-17491",
                bangumiID: 17491,
                isCharacter: false,
                name: "高橋李依",
                subtitle: "为美好的世界献上祝福！、擅长捉弄的高木同学 等 142 部作品",
                totalWorkCount: 142
            ))
        ]
        let sampleSubtitles = [
            "主角 · 6.9 万人追番",
            "主角 · 6.1 万人追番",
            "主角 · 5.0 万人追番",
            "主角 · 4.3 万人追番",
            "主角 · 3.2 万人追番"
        ]
        for (idx, subject) in subjects.prefix(5).enumerated() {
            cards.append(.subject(AISubjectCardData(
                id: subject.id,
                title: subject.title,
                subtitle: sampleSubtitles[idx],
                posterURL: subject.preferredCardPosterURL?.absoluteString,
                rating: subject.rating,
                year: subject.year > 0 ? subject.year : 2023,
                totalEpisodes: subject.totalEpisodes > 0 ? subject.totalEpisodes : 12,
                section: .credit,
                groupLabel: "高橋李依",
                popularityCount: 69_000 - idx * 8_000,
                groupAction: seeAll
            )))
        }

        let conv = AIConversationRecord(title: "介绍高桥李依")
        model.ai.conversations = [conv]
        model.ai.activeConversationID = conv.id
        model.ai.messages = [
            AIMessageRecord(
                conversationID: conv.id,
                role: .user,
                content: "给我介绍下高桥李依"
            ),
            AIMessageRecord(
                conversationID: conv.id,
                role: .assistant,
                content: "高桥李依（81 Produce 所属）声线跨度很广，从软萌吐槽到中二爆发都能驾驭，下面先附上她的档案和按追番人数排出的代表作：",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                toolStatusNotes: ["已读取「高橋李依」档案与代表作"],
                richCards: cards,
                state: .completed
            )
        ]

        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-credit-cards-order-light",
            scheme: .light,
            size: CGSize(width: 402, height: 1080)
        )
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-credit-cards-order-dark",
            scheme: .dark,
            size: CGSize(width: 402, height: 1080)
        )
    }

    func testConvergedAnimeSearchAndCharacterCardSnapshots() async throws {
        let suite = "doki.ios.ai.converged.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = true
        _ = model.ai.saveAPIKey("sk-test-converged", for: model.ai.activeProfile)
        let subject = try XCTUnwrap(model.library.subjects.first)

        // Simulate multi-round trial-and-error search pruned via selectRelevantCards:
        // Round 0 noisy hits are dropped; only the confirmed anime + enriched character remain.
        let reply = "这个组合一搜就中了：《\(subject.title)》！里面最核心的登场角色是小日向微笑。"
        let rawEntries: [(round: Int, card: AIRichCard)] = [
            (0, .subject(AISubjectCardData(id: "bgm-noise-1", title: "无关试错番剧 A", section: .search, groupLabel: "「樱大」"))),
            (0, .subject(AISubjectCardData(id: "bgm-noise-2", title: "无关试错番剧 B", section: .search, groupLabel: "「樱大」"))),
            (0, .credit(AICreditCardData(id: "character-noise", bangumiID: 9991, isCharacter: true, name: "大门山贯", subtitle: "动画角色", isExploratory: true))),
            (1, .subject(AISubjectCardData(
                id: subject.id,
                title: subject.title,
                subtitle: subject.genres.prefix(2).joined(separator: " · "),
                posterURL: subject.preferredCardPosterURL?.absoluteString,
                rating: subject.rating,
                year: subject.year > 0 ? subject.year : 2026,
                totalEpisodes: subject.totalEpisodes > 0 ? subject.totalEpisodes : 12,
                section: .search,
                groupLabel: "「内部搜索词」"
            ))),
            (1, .credit(AICreditCardData(
                id: "character-9002",
                bangumiID: 9002,
                isCharacter: true,
                name: "小日向微笑",
                subtitle: "《\(subject.title)》 · CV 明智璃子",
                totalWorkCount: 1
            )))
        ]
        let curated = AICompanionModel.selectRelevantCards(rawEntries, replyText: reply, limit: 10)
        XCTAssertEqual(curated.count, 2)

        let conv = AIConversationRecord(title: "按角色找番")
        model.ai.conversations = [conv]
        model.ai.activeConversationID = conv.id
        model.ai.messages = [
            AIMessageRecord(
                conversationID: conv.id,
                role: .user,
                content: "不是，人物的名字是樱大门和小什么"
            ),
            AIMessageRecord(
                conversationID: conv.id,
                role: .assistant,
                content: reply,
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                toolStatusNotes: ["已联网核实并锁定目标作品与角色档案"],
                richCards: curated,
                state: .completed
            )
        ]

        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-converged-search-cards-light",
            scheme: .light,
            size: CGSize(width: 402, height: 874)
        )
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-converged-search-cards-dark",
            scheme: .dark,
            size: CGSize(width: 402, height: 874)
        )
    }

    func testIntegratedCreditWatchedArchiveCardSnapshots() async throws {
        let suite = "doki.ios.ai.integrated.archive.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        _ = model.ai.saveAPIKey("sk-snapshot-preview", for: model.ai.activeProfile)

        let works: [(String, String, Double, Int, Int, String)] = [
            ("bgm-1424", "轻音少女", 8.3, 2009, 13, "主角 · 个人 9 分"),
            ("bgm-2585", "某科学的超电磁炮", 7.6, 2009, 24, "配角 · 个人 8 分"),
            ("bgm-207195", "摇曳露营△", 8.2, 2018, 12, "主角 · 个人 9 分"),
            ("bgm-135275", "为美好的世界献上祝福！", 7.7, 2016, 10, "配角 · 个人 8 分")
        ]
        for (id, title, rating, year, eps, _) in works {
            let bgmID = Int(id.dropFirst(4)) ?? 1
            model.catalogSubjects[id] = Subject(
                id: id, bgmSubjectId: bgmID, title: title, originalTitle: title,
                tagline: "", synopsis: "", year: year, season: "TV", genres: ["日常"],
                posterAsset: nil, backdropAsset: nil, accentHex: "FB7299",
                rating: rating, totalEpisodes: eps, weekday: 1, broadcastTime: "",
                followState: .completed, updateState: .available, isSeasonPick: false
            )
            model.followOverrides[id] = .completed
        }

        let seeAll = AISubjectGroupAction(
            kind: .credit,
            title: "查看豊崎愛生的全部 182 部作品",
            creditID: 5001,
            isCharacter: false
        )
        let rawEntries: [(round: Int, card: AIRichCard)] = [
            (0, .credit(AICreditCardData(
                id: "person-5001",
                bangumiID: 5001,
                isCharacter: false,
                name: "豊崎愛生",
                subtitle: "看过 4 部 · 共 182 部作品",
                totalWorkCount: 182,
                aliases: ["丰崎爱生"]
            )))
        ] + works.map { (id, title, rating, year, eps, sub) in
            (0, AIRichCard.subject(AISubjectCardData(
                id: id,
                title: title,
                subtitle: sub,
                rating: rating,
                year: year,
                totalEpisodes: eps,
                section: .credit,
                groupLabel: "豊崎愛生",
                groupAction: seeAll,
                listHeadline: "我看过的作品"
            )))
        } + [
            // Simulate noisy extra detail & library cards that must fuse cleanly into the single archive card.
            (1, .subject(AISubjectCardData(id: "bgm-1424", title: "轻音少女", rating: 8.3, section: .detail))),
            (1, .subject(AISubjectCardData(id: "bgm-noise", title: "无关追番噪音", section: .library, isBackgroundContext: true)))
        ]

        let reply = """
        在你的追番台账里，你看过 **丰崎爱生** 参与配音的 4 部作品：

        - **《轻音少女》**（平泽唯）— 最具代表性的呆萌主役
        - **《某科学的超电磁炮》**（初春饰利）— 活力满满的风纪委员
        - **《摇曳露营△》**（犬山葵）— 温柔靠谱的关西腔大姐姐
        - **《为美好的世界献上祝福！》**（芸芸）— 让人又心疼又好笑的红魔族少女
        """
        let curated = AICompanionModel.selectRelevantCards(rawEntries, replyText: reply, limit: 10)
        XCTAssertEqual(curated.count, 5, "Expected 1 credit profile + 4 unified watched works")
        if case .credit(let c) = curated.first {
            XCTAssertEqual(c.name, "豊崎愛生")
        } else {
            XCTFail("Expected integrated credit header first")
        }

        let conv = AIConversationRecord(title: "丰崎爱生我看过的作品")
        model.ai.conversations = [conv]
        model.ai.activeConversationID = conv.id
        model.ai.messages = [
            AIMessageRecord(conversationID: conv.id, role: .user, content: "丰崎爱生有哪些作品我看过？"),
            AIMessageRecord(
                conversationID: conv.id,
                role: .assistant,
                content: reply,
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                toolStatusNotes: ["已比对「豊崎愛生」与你的追番台账 · 看过 4 部"],
                richCards: curated,
                state: .completed
            )
        ]

        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-integrated-credit-archive-light",
            scheme: .light,
            size: CGSize(width: 402, height: 874)
        )
        try await attachSnapshot(
            of: ZStack {
                AIChatSnapshotBackdrop()
                IOSAIChatView(model: model, onClose: {}, onOpenSettings: {})
            },
            name: "ai-integrated-credit-archive-dark",
            scheme: .dark,
            size: CGSize(width: 402, height: 874)
        )
    }

    func testFirstEntryScrollPositionAcrossConversationLengths() async throws {
        func findMessageScrollView(in view: UIView) -> UIScrollView? {
            var candidates: [UIScrollView] = []
            func walk(_ v: UIView) {
                if let sv = v as? UIScrollView, sv.bounds.height > 200 {
                    candidates.append(sv)
                }
                for sub in v.subviews { walk(sub) }
            }
            walk(view)
            return candidates.max(by: { $0.bounds.height < $1.bounds.height })
        }

        @discardableResult
        func inspectHost<V: View>(
            name: String,
            rootView: V,
            scheme: ColorScheme = .light,
            expectAnchoredAtBottom: Bool,
            maxExpectedContentHeight: CGFloat? = nil,
            afterMount: (@MainActor () async throws -> Void)? = nil
        ) async throws -> UIScrollView {
            let size = CGSize(width: 402, height: 874)
            let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let host = UIHostingController(rootView: rootView.environment(\.colorScheme, scheme))
            let window = windowScene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: CGRect(origin: .zero, size: size))
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()

            if let afterMount {
                try await afterMount()
            }

            try await Task.sleep(for: .milliseconds(550))
            host.view.layoutIfNeeded()

            let sv = try XCTUnwrap(findMessageScrollView(in: window), "\(name): message ScrollView should exist")
            let minY = -sv.adjustedContentInset.top
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)

            // Never stranded past the bottom of the scroll view (which pushes messages upward into blank space).
            XCTAssertLessThanOrEqual(
                sv.contentOffset.y,
                maxY + 2,
                "\(name): contentOffset.y (\(sv.contentOffset.y)) overshot maxY (\(maxY))"
            )
            XCTAssertGreaterThanOrEqual(
                sv.contentOffset.y,
                minY - 2,
                "\(name): contentOffset.y (\(sv.contentOffset.y)) undershot minY (\(minY))"
            )
            if expectAnchoredAtBottom {
                XCTAssertEqual(
                    sv.contentOffset.y,
                    maxY,
                    accuracy: 16,
                    "\(name): scrollable chat should anchor near bottom (offset=\(sv.contentOffset.y), maxY=\(maxY))"
                )
            } else {
                XCTAssertEqual(
                    sv.contentOffset.y,
                    minY,
                    accuracy: 2,
                    "\(name): short chat should remain top-aligned (offset=\(sv.contentOffset.y), minY=\(minY))"
                )
            }
            if let maxExpectedContentHeight {
                XCTAssertLessThanOrEqual(
                    sv.contentSize.height,
                    maxExpectedContentHeight,
                    "\(name): contentSize.height (\(sv.contentSize.height)) looks inflated by stale LazyVStack estimates"
                )
            }

            let renderer = UIGraphicsImageRenderer(size: size)
            let image = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            // Verify visible rendered message/card contrast in the middle viewport band
            // (a blank frosted stage like the LazyVStack estimation bug has near-zero edge density).
            if let cgImage = image.cgImage {
                let w = cgImage.width
                let h = cgImage.height
                let y0 = Int(Double(h) * 0.22)
                let y1 = Int(Double(h) * 0.80)
                let bytesPerPixel = 4
                let bytesPerRow = w * bytesPerPixel
                var pixels = [UInt8](repeating: 0, count: h * bytesPerRow)
                let colorSpace = CGColorSpaceCreateDeviceRGB()
                if let ctx = CGContext(
                    data: &pixels,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) {
                    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
                    var highContrastEdges = 0
                    for y in stride(from: y0, to: y1, by: 3) {
                        for x in stride(from: 24, to: w - 24, by: 3) {
                            let i = y * bytesPerRow + x * 4
                            let j = y * bytesPerRow + (x + 2) * 4
                            let diff = abs(Int(pixels[i]) - Int(pixels[j]))
                                + abs(Int(pixels[i + 1]) - Int(pixels[j + 1]))
                                + abs(Int(pixels[i + 2]) - Int(pixels[j + 2]))
                            if diff > 45 {
                                highContrastEdges += 1
                            }
                        }
                    }
                    XCTAssertGreaterThan(
                        highContrastEdges,
                        80,
                        "\(name): middle viewport appears visually blank (edges=\(highContrastEdges), offset=\(sv.contentOffset.y), contentSize=\(sv.contentSize.height))"
                    )
                }
            }
            let data = try XCTUnwrap(image.pngData())
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "verify-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            return sv
        }

        let convID = "conv-verify"
        let shortMessages = [
            AIMessageRecord(conversationID: convID, role: .user, content: "你好，今天有什么新番？"),
            AIMessageRecord(conversationID: convID, role: .assistant, content: "你好呀！今晚有几部不错的新番更新，想先看哪一部呢？", state: .completed)
        ]

        let richCards: [AIRichCard] = [
            .credit(AICreditCardData(id: "person-1", bangumiID: 1, isCharacter: false, name: "高桥李依", subtitle: "声优 · 81 Produce", totalWorkCount: 120)),
            .subject(AISubjectCardData(id: "bgm-1", title: "为美好的世界献上祝福！", subtitle: "惠惠 · 2016", rating: 8.1, year: 2016, totalEpisodes: 10, section: .detail, groupLabel: "高桥李依 · 代表作")),
            .subject(AISubjectCardData(id: "bgm-2", title: "Re:从零开始的异世界生活", subtitle: "爱蜜莉雅 · 2016", rating: 7.9, year: 2016, totalEpisodes: 25, section: .detail, groupLabel: "高桥李依 · 代表作")),
            .subject(AISubjectCardData(id: "bgm-3", title: "擅长捉弄的高木同学", subtitle: "高木 · 2018", rating: 7.8, year: 2018, totalEpisodes: 12, section: .detail, groupLabel: "高桥李依 · 代表作")),
            .subject(AISubjectCardData(id: "bgm-4", title: "【我推的孩子】", subtitle: "星野爱 · 2023", rating: 7.7, year: 2023, totalEpisodes: 11, section: .detail, groupLabel: "高桥李依 · 代表作")),
            .subject(AISubjectCardData(id: "bgm-5", title: "摇曳露营△", subtitle: "齐藤惠那 · 2018", rating: 8.2, year: 2018, totalEpisodes: 12, section: .detail, groupLabel: "高桥李依 · 代表作"))
        ]

        var rich12Messages: [AIMessageRecord] = []
        for i in 1...12 {
            rich12Messages.append(AIMessageRecord(conversationID: convID, role: .user, content: "第 \(i) 轮：帮我查一下高桥李依的代表作和角色！"))
            rich12Messages.append(AIMessageRecord(
                conversationID: convID,
                role: .assistant,
                content: "第 \(i) 轮回复：高桥李依是非常活跃的声优，代表角色包括惠惠、爱蜜莉雅、高木同学和星野爱等。",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                toolStatusNotes: ["已查询声优档案"],
                richCards: i <= 11 ? richCards : [],
                state: .completed
            ))
        }

        // 1. Switch from huge 12-turn rich conversation (~9000pt) to 3-turn medium conversation (~700pt).
        // Previously reused LazyVStack height estimates inflated contentSize to ~1946pt & pushed all rows off-screen!
        do {
            let suite = "doki.ios.ai.scroll.1.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
            _ = model.ai.saveAPIKey("sk-scroll-test", for: model.ai.activeProfile)
            let convA = AIConversationRecord(id: "conv-big", title: "大对话")
            let convB = AIConversationRecord(id: "conv-med", title: "中对话")
            model.ai.conversations = [convA, convB]
            model.ai.activeConversationID = convA.id
            model.ai.messages = rich12Messages
            var medMsgs: [AIMessageRecord] = []
            for i in 1...3 {
                medMsgs.append(AIMessageRecord(conversationID: convB.id, role: .user, content: "中对话第 \(i) 轮提问"))
                medMsgs.append(AIMessageRecord(conversationID: convB.id, role: .assistant, content: "中对话第 \(i) 轮回复：这里是一段中等长度的番剧介绍文字，大约占三行高度。", state: .completed))
            }
            let toggle = AIChatDiagToggleState()
            toggle.isPresented = true
            try await inspectHost(
                name: "switch-big-to-med",
                rootView: AIChatDiagOverlayHarness(model: model, toggle: toggle, deferInitialStream: true),
                expectAnchoredAtBottom: true,
                maxExpectedContentHeight: 1100
            ) {
                try await Task.sleep(for: .milliseconds(450))
                model.ai.activeConversationID = convB.id
                model.ai.messages = medMsgs
            }
        }

        // 2. First entry into 12-turn rich conversation with deferInitialStream = false (previously overshot maxY by +106pt)
        do {
            let suite = "doki.ios.ai.scroll.2.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
            _ = model.ai.saveAPIKey("sk-scroll-test", for: model.ai.activeProfile)
            let conv = AIConversationRecord(id: "conv-12-nodefer", title: "12轮无延迟")
            model.ai.conversations = [conv]
            model.ai.activeConversationID = conv.id
            model.ai.messages = rich12Messages
            let toggle = AIChatDiagToggleState()
            try await inspectHost(
                name: "first-entry-12rich-defer-false",
                rootView: AIChatDiagOverlayHarness(model: model, toggle: toggle, deferInitialStream: false),
                expectAnchoredAtBottom: true
            ) {
                try await Task.sleep(for: .milliseconds(80))
                toggle.isPresented = true
            }
        }

        // 3. First entry into 6-turn rich conversation with short tail & deferInitialStream = true (previously +456pt gap)
        do {
            let suite = "doki.ios.ai.scroll.3.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
            _ = model.ai.saveAPIKey("sk-scroll-test", for: model.ai.activeProfile)
            let conv = AIConversationRecord(id: "conv-6-shorttail", title: "6轮短尾")
            model.ai.conversations = [conv]
            model.ai.activeConversationID = conv.id
            var sixTurns = Array(rich12Messages.prefix(10))
            sixTurns.append(contentsOf: rich12Messages.suffix(2))
            model.ai.messages = sixTurns
            let toggle = AIChatDiagToggleState()
            try await inspectHost(
                name: "first-entry-6rich-short-tail",
                rootView: AIChatDiagOverlayHarness(model: model, toggle: toggle, deferInitialStream: true),
                expectAnchoredAtBottom: true
            ) {
                try await Task.sleep(for: .milliseconds(80))
                toggle.isPresented = true
            }
        }

        // 4. First entry into short 2-message conversation stays cleanly top-aligned
        do {
            let suite = "doki.ios.ai.scroll.4.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
            _ = model.ai.saveAPIKey("sk-scroll-test", for: model.ai.activeProfile)
            let conv = AIConversationRecord(id: "conv-short", title: "短对话")
            model.ai.conversations = [conv]
            model.ai.activeConversationID = conv.id
            model.ai.messages = shortMessages
            let toggle = AIChatDiagToggleState()
            try await inspectHost(
                name: "first-entry-short",
                rootView: AIChatDiagOverlayHarness(model: model, toggle: toggle, deferInitialStream: true),
                expectAnchoredAtBottom: false
            ) {
                try await Task.sleep(for: .milliseconds(80))
                toggle.isPresented = true
            }
        }

        // 5. Cold transition from empty state -> 12-turn rich conversation (first launch / >200KB async decode)
        do {
            let suite = "doki.ios.ai.scroll.5.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
            _ = model.ai.saveAPIKey("sk-scroll-test", for: model.ai.activeProfile)
            let conv = AIConversationRecord(id: "conv-async", title: "异步加载长对话")
            model.ai.conversations = [conv]
            model.ai.activeConversationID = nil
            model.ai.messages = []
            let toggle = AIChatDiagToggleState()
            toggle.isPresented = true
            try await inspectHost(
                name: "empty-to-12rich-dark",
                rootView: AIChatDiagOverlayHarness(model: model, toggle: toggle, deferInitialStream: true),
                scheme: .dark,
                expectAnchoredAtBottom: true
            ) {
                try await Task.sleep(for: .milliseconds(250))
                model.ai.activeConversationID = conv.id
                model.ai.messages = rich12Messages
            }
        }

        // 6. Half-screen context sheet (.medium detent) with 12-turn rich conversation
        do {
            let suite = "doki.ios.ai.scroll.6.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
            _ = model.ai.saveAPIKey("sk-scroll-test", for: model.ai.activeProfile)
            let conv = AIConversationRecord(id: "conv-sheet", title: "半屏长对话")
            model.ai.conversations = [conv]
            model.ai.activeConversationID = conv.id
            model.ai.messages = rich12Messages
            let toggle = AIChatDiagToggleState()
            try await inspectHost(
                name: "sheet-medium-12rich-dark",
                rootView: AIChatDiagSheetHarness(model: model, toggle: toggle),
                scheme: .dark,
                expectAnchoredAtBottom: true
            ) {
                try await Task.sleep(for: .milliseconds(80))
                toggle.isPresented = true
                try await Task.sleep(for: .milliseconds(450))
            }
        }

        // 7. Exact shape of real 4-message conversation with huge 6-card & 8-card assistant turns
        do {
            let suite = "doki.ios.ai.scroll.7.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
            _ = model.ai.saveAPIKey("sk-scroll-test", for: model.ai.activeProfile)
            let convA = AIConversationRecord(id: "conv-401", title: "短失败")
            let convB = AIConversationRecord(id: "conv-huge-4", title: "4条巨卡")
            model.ai.conversations = [convA, convB]
            let cards6: [AIRichCard] = (1...6).map { i in
                .subject(AISubjectCardData(id: "bgm-a-\(i)", title: "测试新番作品名称第 \(i) 部", subtitle: "奇幻 · 冒险", rating: 7.5, year: 2026, totalEpisodes: 12, section: .search, groupLabel: "2026 新番"))
            }
            let cards8: [AIRichCard] = (1...8).map { i in
                .subject(AISubjectCardData(id: "bgm-b-\(i)", title: "测试续作动画作品标题第 \(i) 季", subtitle: "战斗 · 科幻", rating: 6.8, year: 2026, totalEpisodes: 12, section: .search, groupLabel: "更多推荐"))
            }
            let longText1 = String(repeating: "这是一段详细的番剧介绍与推荐理由，包含制作信息与亮点点评。\n\n", count: 16)
            let longText2 = String(repeating: "第二轮更详细的番剧分析与对比清单，帮助你挑选今晚要追的新番。\n\n", count: 22)
            let huge4: [AIMessageRecord] = [
                AIMessageRecord(conversationID: convB.id, role: .user, content: "帮我查一下今年有哪些好看的新番推荐一下吧"),
                AIMessageRecord(conversationID: convB.id, role: .assistant, content: longText1, reasoningContent: String(repeating: "思考过程。", count: 120), modelID: "deepseek-flash", providerKind: .deepseek, toolStatusNotes: ["查询1", "查询2"], richCards: cards6, state: .completed),
                AIMessageRecord(conversationID: convB.id, role: .user, content: "还有更多类似的吗"),
                AIMessageRecord(conversationID: convB.id, role: .assistant, content: longText2, reasoningContent: String(repeating: "深度思考。", count: 180), modelID: "deepseek-flash", providerKind: .deepseek, toolStatusNotes: (1...14).map { "查询步骤 \($0)" }, richCards: cards8, state: .completed)
            ]
            let failed2: [AIMessageRecord] = [
                AIMessageRecord(conversationID: convA.id, role: .user, content: "测试一下对话内容"),
                AIMessageRecord(conversationID: convA.id, role: .assistant, content: "", modelID: "deepseek-flash", providerKind: .deepseek, state: .failed("身份验证失败（401），请检查 API Key 是否正确或已过期。"))
            ]

            // 7a: Direct first entry into huge 4-message conversation
            model.ai.activeConversationID = convB.id
            model.ai.messages = huge4
            let toggleA = AIChatDiagToggleState()
            _ = try await inspectHost(
                name: "real-4msg-huge-direct",
                rootView: AIChatDiagOverlayHarness(model: model, toggle: toggleA, deferInitialStream: true),
                expectAnchoredAtBottom: true
            ) {
                try await Task.sleep(for: .milliseconds(80))
                toggleA.isPresented = true
            }

            // 7b: Open failed 2-msg conversation then switch to huge 4-msg conversation
            model.ai.activeConversationID = convA.id
            model.ai.messages = failed2
            let toggleB = AIChatDiagToggleState()
            toggleB.isPresented = true
            _ = try await inspectHost(
                name: "real-2failed-to-4huge",
                rootView: AIChatDiagOverlayHarness(model: model, toggle: toggleB, deferInitialStream: true),
                expectAnchoredAtBottom: true
            ) {
                try await Task.sleep(for: .milliseconds(350))
                model.ai.activeConversationID = convB.id
                model.ai.messages = huge4
            }
        }
    }

    /// Synthetic avatar image to verify the circular crop + custom upload preference in snapshots.
    private static func makeSnapshotAvatarData() -> Data {
        let size = CGSize(width: 180, height: 180)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            UIColor(red: 0.98, green: 0.72, blue: 0.80, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.white.withAlphaComponent(0.92).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 54, y: 34, width: 72, height: 72))
            UIColor(red: 0.30, green: 0.39, blue: 0.58, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 42, y: 102, width: 96, height: 84))
        }
        return image.pngData() ?? Data()
    }

    private func attachSnapshot<V: View>(
        of view: V,
        name: String,
        scheme: ColorScheme,
        size: CGSize = CGSize(width: 402, height: 874)
    ) async throws {
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let host = UIHostingController(rootView: view.environment(\.colorScheme, scheme))
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let window = windowScene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light

        let needsContainerLayout = windowScene != nil && (
            abs(window.bounds.width - size.width) > 1 || abs(window.bounds.height - size.height) > 1
        )
        if needsContainerLayout {
            host.safeAreaRegions = []
            let container = UIViewController()
            container.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            container.view.clipsToBounds = false
            container.addChild(host)
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.autoresizingMask = []
            container.view.addSubview(host.view)
            host.didMove(toParent: container)
            window.rootViewController = container
        } else {
            window.frame = CGRect(origin: .zero, size: size)
            window.rootViewController = host
        }
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(320))

        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            if needsContainerLayout {
                host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            } else {
                window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
        }
        let data = try XCTUnwrap(image.pngData())
        XCTAssertGreaterThan(data.count, 10_000, "Snapshot \(name) appears blank")
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testIOSSearchAISectionAndDynamicStudiosSnapshots() async throws {
        let suiteName = "com.doki.ios.ai-search-snapshots.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true

        struct SearchSnapshotHarness: View {
            @Bindable var model: AppModel
            @Namespace private var zoomNS
            @State private var coordinator = IOSZoomCoordinator()
            var body: some View {
                NavigationStack {
                    IOSSearchView(model: model, zoomNamespace: zoomNS, zoomCoordinator: coordinator)
                }
            }
        }

        // 1. Idle search stage with active persona avatar: AI toggle OFF vs ON
        let avatarPersona = AIPersona(
            id: "persona-search-yui",
            name: "平沢唯",
            sourceCharacterID: 88889,
            customAvatarData: Self.makeSnapshotAvatarData(),
            workTitle: "轻音少女"
        )
        model.ai.upsertPersona(avatarPersona, activate: true)
        model.ai.aiSearchEnabled = false
        model.searchQuery = ""
        try await attachSnapshot(
            of: SearchSnapshotHarness(model: model),
            name: "ios-search-idle-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: SearchSnapshotHarness(model: model),
            name: "ios-search-idle-dark",
            scheme: .dark
        )

        model.ai.aiSearchEnabled = true
        try await attachSnapshot(
            of: SearchSnapshotHarness(model: model),
            name: "ios-search-idle-avatar-on-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: SearchSnapshotHarness(model: model),
            name: "ios-search-idle-avatar-on-dark",
            scheme: .dark
        )

        // 2. Results stage with AI Search ON: dedicated top "AI 搜索结果" row above normal results
        model.ai.aiSearchEnabled = true
        model.searchScope = .all
        model.searchQuery = "兵库北"
        let hanazawa = try XCTUnwrap(
            EntitySearchMatcher.localCuratedMatches(for: "花泽香菜", scope: .voiceActors, limit: 1).first
        )
        let ufotable = try XCTUnwrap(
            EntitySearchMatcher.localCuratedMatches(for: "ufotable", scope: .studios, limit: 1).first
        )
        let sampleSubject = try XCTUnwrap(model.library.subjects.first)
        model.aiSearchSummary = "「兵库北」→ 声优花泽香菜（花澤香菜）及相关代表作"
        model.aiSearchResults = [
            AISearchResultItem(entity: hanazawa, reason: "知名昵称"),
            AISearchResultItem(subject: sampleSubject, reason: "代表主役"),
            AISearchResultItem(entity: ufotable, reason: "合作厂牌")
        ]
        model.completedAISearchKey = AppModel.aiSearchKey(scope: .all, query: "兵库北")
        model.completedSearchQuery = "兵库北"
        model.completedEntitySearchKey = AppModel.entitySearchKey(scope: .all, query: "兵库北")

        try await attachSnapshot(
            of: SearchSnapshotHarness(model: model),
            name: "ios-search-ai-top-row-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: SearchSnapshotHarness(model: model),
            name: "ios-search-ai-top-row-dark",
            scheme: .dark
        )

        // 3. Empty search state with AI Search OFF: guides user to enable AI 聚合搜索 & no duplicate direct-source row
        model.ai.aiSearchEnabled = false
        model.searchScope = .all
        model.searchQuery = "小豆岛"
        model.aiSearchResults = []
        model.aiSearchSummary = nil
        model.completedSearchQuery = "小豆岛"
        model.completedEntitySearchKey = AppModel.entitySearchKey(scope: .all, query: "小豆岛")
        try await attachSnapshot(
            of: SearchSnapshotHarness(model: model),
            name: "ios-search-empty-ai-off-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: SearchSnapshotHarness(model: model),
            name: "ios-search-empty-ai-off-dark",
            scheme: .dark
        )

        // 3b. Empty search state with AI Search ON & completed empty: exposes "重新联想" retry action
        model.ai.aiSearchEnabled = true
        model.searchScope = .all
        model.searchQuery = "未知地名"
        model.aiSearchResults = []
        model.aiSearchSummary = nil
        model.aiSearchError = nil
        model.completedAISearchKey = AppModel.aiSearchKey(scope: .all, query: "未知地名")
        model.completedSearchQuery = "未知地名"
        model.completedEntitySearchKey = AppModel.entitySearchKey(scope: .all, query: "未知地名")
        try await attachSnapshot(
            of: SearchSnapshotHarness(model: model),
            name: "ios-search-empty-ai-on-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: SearchSnapshotHarness(model: model),
            name: "ios-search-empty-ai-on-dark",
            scheme: .dark
        )

        // 4. Settings page includes iOS "智能搜索" section
        try await attachSnapshot(
            of: NavigationStack { SharedAISettingsView(model: model) },
            name: "ios-ai-settings-search-light",
            scheme: .light
        )
    }

    @MainActor
    func testPlayerAICompanionDrawerRedesignSnapshots() async throws {
        let suiteName = "com.doki.ios.player-ai-drawer.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        _ = model.ai.saveAPIKey("sk-player-drawer-snapshot", for: model.ai.activeProfile)

        let persona = AIPersona(
            id: "persona-char-yui-player",
            name: "平沢唯",
            sourceCharacterID: 88889,
            customAvatarData: Self.makeSnapshotAvatarData(),
            workTitle: "轻音少女",
            summary: "天然呆的吉他手。",
            userAddressing: "你",
            banterIntensity: .gentle
        )
        model.ai.upsertPersona(persona, activate: true)
        model.ai.watchAlongBubblesEnabled = true

        let subject = Subject(
            id: "bgm-552001",
            bgmSubjectId: 552001,
            title: "学生会也有洞！",
            originalTitle: "生徒会にも穴はある！",
            tagline: "藤成学园学生会的日常喜剧",
            synopsis: "藤成学园学生会的日常喜剧。",
            year: 2026,
            season: "2026年春季",
            genres: ["喜剧", "校园"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "FB7299",
            rating: 7.9,
            totalEpisodes: 12,
            weekday: 6,
            broadcastTime: "23:30",
            followState: .watching,
            updateState: .available,
            isSeasonPick: true
        )
        let episodes = [
            Episode(
                id: "ep-1",
                bgmEpisodeId: 1001,
                subjectID: subject.id,
                number: 1,
                sort: 1,
                title: "学生会的秘密",
                synopsis: "第一话简介",
                durationSeconds: 1440,
                airDate: Date(),
                availability: .available
            ),
            Episode(
                id: "ep-2",
                bgmEpisodeId: 1002,
                subjectID: subject.id,
                number: 2,
                sort: 2,
                title: "放学后的会议室",
                synopsis: "第二话简介",
                durationSeconds: 1440,
                airDate: Date(),
                availability: .available
            )
        ]

        let landscapeSize = CGSize(width: 874, height: 402)
        let portraitSize = CGSize(width: 402, height: 740)

        // 1. Landscape Empty Welcome State
        let emptyConv = AIConversationRecord(title: "陪看空态", personaID: persona.id)
        model.ai.conversations = [emptyConv]
        model.ai.activeConversationID = emptyConv.id
        model.ai.messages = []

        try await attachSnapshot(
            of: ZStack {
                PlayerVideoSnapshotBackdrop()
                IOSPlayerAICompanionDrawer(
                    model: model,
                    subject: subject,
                    episode: episodes[0],
                    allEpisodes: episodes,
                    episodeLabel: "第 1 话",
                    currentTimeSeconds: 325,
                    isDockedLandscape: true,
                    containerWidth: landscapeSize.width,
                    trailingSafeInset: 24,
                    onCaptureFrame: { nil },
                    onDismiss: {}
                )
            },
            name: "player-ai-landscape-empty",
            scheme: .dark,
            size: landscapeSize
        )

        // 2. Landscape Populated Chat + Collapsible Process + Integrated Credit & Poster Rail
        let chatConv = AIConversationRecord(title: "学生会也有洞陪看", personaID: persona.id)
        model.ai.conversations = [chatConv]
        model.ai.activeConversationID = chatConv.id
        model.ai.messages = [
            AIMessageRecord(
                conversationID: chatConv.id,
                role: .user,
                content: "平冢老师的声优是谁呀？还有什么代表作？",
                personaID: persona.id,
                contextSubjectID: subject.id,
                contextEpisodeLabel: "第 1 话",
                isPlayerMessage: true
            ),
            AIMessageRecord(
                conversationID: chatConv.id,
                role: .assistant,
                content: """
                是**内山夕实**配的哦！她声线跨度很大，既能配飒爽的大姐姐，也能配少年音。

                看《学生会也有洞！》第 1 话，记得别学平冢老师抽烟哦，唯我连乐谱都看不懂，更别学这个了 (>_<)
                """,
                reasoningContent: "用户询问《学生会也有洞！》平冢老师的声优及其代表作。查询人物档案确认是内山夕实，并整理代表作卡片。",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                personaID: persona.id,
                toolStatusNotes: ["已查询声优档案 · 内山夕实", "已整理代表作品 · 3 部"],
                richCards: [
                    .credit(AICreditCardData(
                        id: "person-6560",
                        bangumiID: 6560,
                        isCharacter: false,
                        name: "内山夕実",
                        subtitle: "声优 · 大泽事务所"
                    )),
                    .subject(AISubjectCardData(
                        id: "bgm-552001",
                        title: "学生会也有洞！",
                        rating: 7.9,
                        year: 2026,
                        section: .credit,
                        groupLabel: "内山夕実"
                    )),
                    .subject(AISubjectCardData(
                        id: "bgm-277554",
                        title: "无职转生～到了异世界就拿出真本事～",
                        rating: 8.0,
                        year: 2021,
                        section: .credit,
                        groupLabel: "内山夕実"
                    )),
                    .subject(AISubjectCardData(
                        id: "bgm-386809",
                        title: "【我推的孩子】",
                        rating: 7.4,
                        year: 2023,
                        section: .credit,
                        groupLabel: "内山夕実"
                    ))
                ],
                state: .completed,
                contextSubjectID: subject.id,
                contextEpisodeLabel: "第 1 话",
                isPlayerMessage: true
            )
        ]

        try await attachSnapshot(
            of: ZStack {
                PlayerVideoSnapshotBackdrop()
                IOSPlayerAICompanionDrawer(
                    model: model,
                    subject: subject,
                    episode: episodes[0],
                    allEpisodes: episodes,
                    episodeLabel: "第 1 话",
                    currentTimeSeconds: 325,
                    isDockedLandscape: true,
                    containerWidth: landscapeSize.width,
                    trailingSafeInset: 24,
                    onCaptureFrame: { nil },
                    onDismiss: {}
                )
            },
            name: "player-ai-landscape-chat-cards",
            scheme: .dark,
            size: landscapeSize
        )

        // 3. Landscape Staged Frame Preview + Failed Retry + Reduce Transparency
        let stagedDraft = IOSPlayerAICompanionDraftState()
        stagedDraft.stagedAttachment = AIImageAttachment(
            base64Data: Self.makeSnapshotAvatarData().base64EncodedString(),
            caption: "《学生会也有洞！》第 1 话 05:25"
        )
        stagedDraft.stagedThumbnail = UIImage(data: Self.makeSnapshotAvatarData())
        model.ai.messages.append(
            AIMessageRecord(
                conversationID: chatConv.id,
                role: .assistant,
                content: "",
                personaID: persona.id,
                state: .failed("网络连接超时，请点击重试"),
                contextSubjectID: subject.id,
                contextEpisodeLabel: "第 1 话",
                isPlayerMessage: true
            )
        )

        try await attachSnapshot(
            of: ZStack {
                PlayerVideoSnapshotBackdrop()
                IOSPlayerAICompanionDrawer(
                    model: model,
                    draft: stagedDraft,
                    subject: subject,
                    episode: episodes[0],
                    allEpisodes: episodes,
                    episodeLabel: "第 1 话",
                    currentTimeSeconds: 325,
                    isDockedLandscape: true,
                    containerWidth: landscapeSize.width,
                    trailingSafeInset: 24,
                    onCaptureFrame: { nil },
                    onDismiss: {}
                )
                .environment(\.dokiVisualEffectsLevel, .minimal)
            },
            name: "player-ai-landscape-staged-reduce-transparency",
            scheme: .dark,
            size: landscapeSize
        )

        // 4. Portrait Sheet Layout (populated chat + archive card)
        _ = model.ai.messages.popLast()
        try await attachSnapshot(
            of: IOSPlayerAICompanionDrawer(
                model: model,
                subject: subject,
                episode: episodes[0],
                allEpisodes: episodes,
                episodeLabel: "第 1 话",
                currentTimeSeconds: 325,
                isDockedLandscape: false,
                containerWidth: portraitSize.width,
                trailingSafeInset: 0,
                onCaptureFrame: { nil },
                onDismiss: {}
            ),
            name: "player-ai-portrait-sheet",
            scheme: .dark,
            size: portraitSize
        )
    }

    @MainActor
    func testAISyncSettingsAndImportBannerSnapshots() async throws {
        let suiteName = "com.doki.ios.ai-sync-snapshots.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let creds = InMemoryCredentialStore()
        try creds.save(Data("bgm-token-snapshot".utf8), name: "bangumi")
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: creds)
        )
        model.usesFixtures = false
        model.accountStatus = HubAccountStatus(
            paired: true,
            bangumi: .init(id: 4202, username: "demo", nickname: "Demo", avatar: nil),
            binding: "direct:4202"
        )
        model.directAccountID = 4202
        try model.saveProgressSyncConfiguration(
            enabled: true,
            serverURL: "https://sync.example.com",
            fallbackServerURL: "",
            tokenInput: "doki_demo_token"
        )
        model.setRemoteAIAPIKeysAvailable(true)

        try await attachSnapshot(
            of: NavigationStack { SharedAISettingsView(model: model) },
            name: "ios-ai-settings-import-banner-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: NavigationStack { SharedAISettingsView(model: model) },
            name: "ios-ai-settings-import-banner-dark",
            scheme: .dark
        )

        model.syncCategories.syncAIAPIKeys = true
        try await attachSnapshot(
            of: NavigationStack { SharedProgressSyncSettingsView(model: model) },
            name: "ios-sync-settings-ai-light",
            scheme: .light,
            size: CGSize(width: 393, height: 1460)
        )
        try await attachSnapshot(
            of: NavigationStack { SharedProgressSyncSettingsView(model: model) },
            name: "ios-sync-settings-ai-dark",
            scheme: .dark,
            size: CGSize(width: 393, height: 1460)
        )
    }

    @MainActor
    func testIOSAIContextPickerSheetSnapshots() async throws {
        let suite = "doki.ios.ai.context-picker.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        let activeCtx = model.aiPageContext(for: subject)

        try await attachSnapshot(
            of: IOSAIContextPickerSheet(
                model: model,
                currentContext: activeCtx,
                onSelect: { _ in },
                onClear: {},
                onDismiss: {}
            ),
            name: "ios-ai-context-picker-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIContextPickerSheet(
                model: model,
                currentContext: activeCtx,
                onSelect: { _ in },
                onClear: {},
                onDismiss: {}
            ),
            name: "ios-ai-context-picker-dark",
            scheme: .dark
        )
    }

    func testBatch3And4ActionCardsSpoilerAndSettingsSnapshots() async throws {
        let suite = "doki.ios.ai.b34.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = true
        _ = model.ai.saveAPIKey("sk-ios-b34-preview", for: model.ai.activeProfile)
        model.ai.recordUsage(category: .chat, inputTokens: 8200, outputTokens: 1450)
        model.ai.recordUsage(category: .translation, inputTokens: 1200, outputTokens: 320)
        _ = model.ai.addOrUpdateMemory(content: "最爱治愈日常番，拒绝胃痛党争", category: "口味偏好", isPinned: true, sourceHint: "聊《轻音少女》时记住")

        let pendingProposal = AIActionProposalCardData(
            kind: .updateCollection,
            title: "修改追番状态 · 《轻音少女》",
            summary: "设为「在看」并评分 9 分",
            beforeSummary: "当前：想看",
            afterSummary: "目标：在看 · 9 分",
            subjectID: "bgm-1424",
            subjectTitle: "轻音少女",
            targetFollowStateRaw: "watching",
            targetRating: 9
        )
        let executedProposal = AIActionProposalCardData(
            kind: .toggleReminder,
            title: "开启开播提醒 · 《葬送的芙莉莲》",
            summary: "更新时在本机接收新番开播提醒",
            beforeSummary: "当前：已关闭",
            afterSummary: "目标：开启提醒",
            status: .executed,
            resultMessage: "已开启《葬送的芙莉莲》开播提醒",
            subjectID: "bgm-400602",
            subjectTitle: "葬送的芙莉莲",
            targetReminderEnabled: true,
            previousReminderEnabled: false
        )

        let convID = AICompanionModel.unifiedConversationID
        model.ai.messages = [
            AIMessageRecord(
                conversationID: convID,
                role: .user,
                content: "帮我把《轻音少女》加入在看并打 9 分，再开启《葬送的芙莉莲》开播提醒！"
            ),
            AIMessageRecord(
                conversationID: convID,
                role: .assistant,
                content: "两张确认卡片都准备好啦～另外附上防剧透测试：||阿乌拉最后输给了藏魔力的芙莉莲||，点一下就能展开查看。",
                modelID: "deepseek-flash",
                providerKind: .deepseek,
                richCards: [.actionProposal(pendingProposal), .actionProposal(executedProposal)],
                state: .completed,
                isStarred: true
            )
        ]

        try await attachSnapshot(
            of: IOSAIChatView(model: model, onClose: {}, onOpenSettings: {}),
            name: "ios-b34-action-cards-spoiler-light",
            scheme: .light
        )
        try await attachSnapshot(
            of: IOSAIChatView(model: model, onClose: {}, onOpenSettings: {}),
            name: "ios-b34-action-cards-spoiler-dark",
            scheme: .dark
        )
        try await attachSnapshot(
            of: NavigationStack { SharedAISettingsView(model: model) },
            name: "ios-b34-settings-router-usage-dark",
            scheme: .dark
        )
        try await attachSnapshot(
            of: NavigationStack { SharedAIMemoriesManagerView(ai: model.ai) },
            name: "ios-b34-memories-2-light",
            scheme: .light
        )
    }
}

private struct PlayerVideoSnapshotBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.22, green: 0.30, blue: 0.42),
                    Color(red: 0.72, green: 0.76, blue: 0.80),
                    Color(red: 0.36, green: 0.48, blue: 0.32)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            // Bright diagonal speed lines + subtitles at bottom to stress glass legibility
            VStack {
                Spacer()
                Text("太好了 能在机器人大赛拿大奖了")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 2, y: 1)
                    .padding(.bottom, 18)
            }
        }
        .ignoresSafeArea()
    }
}


private struct AIChatSnapshotBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 1.0, green: 0.78, blue: 0.45),
                    Color(red: 0.98, green: 0.45, blue: 0.55),
                    Color(red: 0.34, green: 0.42, blue: 0.92)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(alignment: .leading, spacing: 14) {
                RoundedRectangle(cornerRadius: 28)
                    .fill(.white.opacity(0.55))
                    .frame(height: 190)
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(.white.opacity(0.42))
                        .frame(width: 110, height: 150)
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.45)).frame(width: 190, height: 18)
                        RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.35)).frame(width: 150, height: 14)
                        RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.35)).frame(width: 170, height: 14)
                    }
                }
                Spacer()
            }
            .padding(20)
            .padding(.top, 44)
        }
        .ignoresSafeArea()
    }
}

@MainActor
@Observable
private final class AIChatDiagToggleState {
    var isPresented = false
}

private struct AIChatDiagOverlayHarness: View {
    @Bindable var model: AppModel
    @Bindable var toggle: AIChatDiagToggleState
    var deferInitialStream: Bool = true
    var body: some View {
        ZStack {
            AIChatSnapshotBackdrop()
            ZStack {
                if toggle.isPresented {
                    NavigationStack {
                        IOSAIChatView(
                            model: model,
                            deferInitialStream: deferInitialStream,
                            onClose: { toggle.isPresented = false },
                            onOpenSettings: {}
                        )
                        .toolbar(.hidden, for: .navigationBar)
                    }
                    .transition(.opacity)
                }
            }
            .animation(IOSAIMotion.animation(.stage, reduceMotion: false), value: toggle.isPresented)
        }
    }
}

private struct AIChatDiagSheetHarness: View {
    @Bindable var model: AppModel
    @Bindable var toggle: AIChatDiagToggleState
    @State private var detent: PresentationDetent = .medium
    var body: some View {
        AIChatSnapshotBackdrop()
            .sheet(isPresented: $toggle.isPresented) {
                NavigationStack {
                    IOSAIChatView(
                        model: model,
                        isContextSheet: detent == .medium,
                        isPresentedInSheet: true,
                        onClose: { toggle.isPresented = false },
                        onOpenSettings: {}
                    )
                    .toolbar(.hidden, for: .navigationBar)
                }
                .presentationDetents([.medium, .large], selection: $detent)
                .presentationDragIndicator(.visible)
                .presentationBackground(.clear)
            }
    }
}
