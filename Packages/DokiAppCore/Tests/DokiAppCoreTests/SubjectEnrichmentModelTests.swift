import Foundation
import Testing
@testable import DokiAppCore
import DokiCore
import DokiAI

private final class MockBangumiSubjectTransport: BangumiTransport, @unchecked Sendable {
    private let handler: @Sendable (URLRequest) async throws -> BangumiHTTPResult
    init(handler: @escaping @Sendable (URLRequest) async throws -> BangumiHTTPResult) {
        self.handler = handler
    }
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        try await handler(request)
    }
}

private struct MockBangumiTransportFactory: BangumiTransportFactory {
    let transport: any BangumiTransport
    func makeTransport() -> any BangumiTransport { transport }
}

private actor EnrichmentResponseGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}

private actor EnrichmentRequestCounter {
    private var count = 0

    func increment() -> Int {
        count += 1
        return count
    }

    func value() -> Int {
        count
    }
}

@MainActor
@Suite("Subject enrichment model", .serialized)
struct SubjectEnrichmentModelTests {
    private static var sharedResourcesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/SharedResources", isDirectory: true)
    }

    private func makeModel(
        bangumiTransport: (any BangumiTransport)? = nil
    ) -> (
        suite: String,
        defaults: UserDefaults,
        environment: PlatformEnvironment,
        model: AppModel
    ) {
        let suite = "com.doki.subject-enrichment.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let environment = bangumiTransport.map {
            PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL,
                transportFactory: MockBangumiTransportFactory(transport: $0)
            )
        } ?? PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: environment)
        model.usesFixtures = false
        return (suite, defaults, environment, model)
    }

    private func cleanup(
        _ model: AppModel,
        suite: String,
        defaults: UserDefaults
    ) {
        model.catalogDB.clear()
        model.contentStore.clear()
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeSubject(
        id: Int,
        synopsis: String,
        title: String = "简称测试",
        totalEpisodes: Int = 12
    ) -> Subject {
        Subject(
            id: "bgm-\(id)",
            bgmSubjectId: id,
            title: title,
            originalTitle: "Enrichment Test",
            tagline: "",
            synopsis: synopsis,
            year: 2024,
            season: "TV",
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FF2D55",
            rating: nil,
            totalEpisodes: totalEpisodes,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            posterURL: nil,
            airDate: "2024-01-01"
        )
    }

    private func showMapping(subjectID: Int, tvID: Int) throws -> MappedArtwork {
        try #require(try ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n\(subjectID)\ttv/\(tvID)\t/Hero.jpg\t\tauto\t\n"
        )[subjectID])
    }

    private func showBody(overview: String, tagline: String? = nil) -> Data {
        var payload: [String: Any] = [
            "name": "Show",
            "overview": overview,
            "translations": ["translations": []],
            "first_air_date": "2024-01-01",
        ]
        if let tagline { payload["tagline"] = tagline }
        return try! JSONSerialization.data(withJSONObject: payload)
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool
    ) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func coldStartRestoreHydratesEnrichmentWithoutDetailOrStillLoads() async throws {
        let (suite, defaults, environment, model) = makeModel()
        defer { cleanup(model, suite: suite, defaults: defaults) }
        model.usesFixtures = false

        let subject = makeSubject(id: 9201, synopsis: "暂无简介")
        model.catalogSubjects[subject.id] = subject
        model.catalogDB.upsertSubjects([subject], pinnedIDs: [], sync: true)
        let record = SubjectTMDBEnrichment(
            language: model.tmdbLanguage,
            mapRef: "show-map",
            tmdbMediaType: "tv",
            tmdbID: 12345,
            tmdbSeason: 2,
            subjectOverview: "这是已持久化的中文简介。",
            showOverview: "整部剧中文简介。",
            tagline: "已持久化的标语",
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        model.catalogDB.saveSubjectEnrichment(record, for: subject.id, sync: true)

        // Reload through the same defaults/storage namespace: restoreCatalog()
        // hydrates SQLite enrichments before the first frame.
        let reloaded = AppModel(defaults: defaults, environment: environment)
        defer {
            reloaded.catalogDB.clear()
            reloaded.contentStore.clear()
        }
        let hydrated = try #require(reloaded.subject(id: subject.id))
        #expect(reloaded.subjectEnrichments[subject.id] == record)
        #expect(reloaded.displaySynopsis(for: hydrated) == "这是已持久化的中文简介。")
        #expect(reloaded.tmdbSeasonOverviewBySubject[subject.id] == "这是已持久化的中文简介。")
        #expect(reloaded.tmdbShowOverviewBySubject[subject.id] == "整部剧中文简介。")
        #expect(reloaded.tmdbTagline(for: subject.id) == "已持久化的标语")
        #expect(reloaded.episodeStillRecords.isEmpty)
        #expect(reloaded.catalogEpisodes.isEmpty)
        #expect(reloaded.episodeStills.isEmpty)
        #expect(!reloaded.needsChineseSynopsis(for: hydrated))
    }

    @Test func enrichUpgradesEmptySynopsisTracksResolvingAndDeduplicatesConcurrentCalls() async throws {
        let (suite, defaults, _, model) = makeModel()
        defer { cleanup(model, suite: suite, defaults: defaults) }

        let bgmID = Int.random(in: 1_000_000...9_999_999)
        let tvID = bgmID + 1
        let mapping = try showMapping(subjectID: bgmID, tvID: tvID)
        let subject = makeSubject(id: bgmID, synopsis: "暂无简介")
        model.catalogSubjects[subject.id] = subject
        let gate = EnrichmentResponseGate()
        let counter = EnrichmentRequestCounter()
        let body = showBody(overview: "这是 TMDB 中文简介。", tagline: "TMDB 标语")
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            _ = await counter.increment()
            #expect(request.url?.path == "/3/tv/\(tvID)")
            await gate.wait()
            return .init(data: body, status: 200, url: request.url!)
        }, artworkMap: { id in id == bgmID ? mapping : nil })

        #expect(model.needsChineseSynopsis(for: subject))
        #expect(!model.isSynopsisResolving(for: subject))

        let first = Task { await model.enrichSubjectMetadataIfNeeded(subject.id) }
        try await waitUntil {
            model.enrichingSynopsisSubjectIDs.contains(subject.id)
        }
        #expect(model.isSynopsisResolving(for: subject))
        #expect(await counter.value() == 1)

        let second = Task { await model.enrichSubjectMetadataIfNeeded(subject.id) }
        try await Task.sleep(for: .milliseconds(30))
        await gate.open()
        await first.value
        await second.value

        #expect(await counter.value() == 1)
        #expect(!model.isSynopsisResolving(for: subject))
        #expect(model.enrichingSynopsisSubjectIDs.isEmpty)
        #expect(model.synopsisEnrichmentSettledIDs.contains(subject.id))
        #expect(model.displaySynopsis(for: subject) == "这是 TMDB 中文简介。")
        #expect(model.tmdbTagline(for: subject.id) == "TMDB 标语")
        #expect(!model.needsChineseSynopsis(for: subject))
        let stored = try #require(model.subjectEnrichments[subject.id])
        #expect(stored.preferredOverview == "这是 TMDB 中文简介。")
        #expect(stored.tagline == "TMDB 标语")
        #expect(stored.tmdbMediaType == "tv")
        #expect(stored.tmdbID == tvID)

        model.catalogDB.flush()
        let persisted = try #require(model.catalogDB.subjectEnrichment(for: subject.id))
        #expect(persisted.preferredOverview == "这是 TMDB 中文简介。")
    }

    @Test func enrichUpgradesJapaneseBangumiSynopsisToChineseTMDBOverview() async throws {
        let (suite, defaults, _, model) = makeModel()
        defer { cleanup(model, suite: suite, defaults: defaults) }

        let bgmID = Int.random(in: 1_000_000...9_999_999)
        let tvID = bgmID + 2
        let mapping = try showMapping(subjectID: bgmID, tvID: tvID)
        let japaneseSynopsis = "これは日本語のあらすじです。主人公が冒険に出かけます。"
        let chineseOverview = "这是一个中文简介，讲述主角踏上冒险旅程。"
        let subject = makeSubject(id: bgmID, synopsis: japaneseSynopsis)
        model.catalogSubjects[subject.id] = subject
        let body = showBody(overview: chineseOverview)
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            .init(data: body, status: 200, url: request.url!)
        }, artworkMap: { id in id == bgmID ? mapping : nil })

        #expect(model.displaySynopsis(for: subject) == japaneseSynopsis)
        #expect(model.needsChineseSynopsis(for: subject))

        await model.enrichSubjectMetadataIfNeeded(subject.id)

        #expect(model.displaySynopsis(for: subject) == chineseOverview)
        #expect(model.subjectEnrichments[subject.id]?.preferredOverview == chineseOverview)
        #expect(model.synopsisEnrichmentSettledIDs.contains(subject.id))
        #expect(!model.needsChineseSynopsis(for: subject))
    }

    @Test func enrichSkipsAlreadyChineseBangumiSynopsisWithoutNetwork() async throws {
        let (suite, defaults, _, model) = makeModel()
        defer { cleanup(model, suite: suite, defaults: defaults) }

        let bgmID = Int.random(in: 1_000_000...9_999_999)
        let tvID = bgmID + 3
        let mapping = try showMapping(subjectID: bgmID, tvID: tvID)
        let chineseSynopsis = "这是 Bangumi 自带的中文简介。"
        let subject = makeSubject(id: bgmID, synopsis: chineseSynopsis)
        model.catalogSubjects[subject.id] = subject
        let counter = EnrichmentRequestCounter()
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            _ = await counter.increment()
            return .init(data: Data(), status: 500, url: request.url!)
        }, artworkMap: { id in id == bgmID ? mapping : nil })

        #expect(model.displaySynopsis(for: subject) == chineseSynopsis)
        #expect(!model.needsChineseSynopsis(for: subject))

        await model.enrichSubjectMetadataIfNeeded(subject.id)

        #expect(await counter.value() == 0)
        #expect(model.displaySynopsis(for: subject) == chineseSynopsis)
        #expect(model.subjectEnrichments[subject.id] == nil)
        #expect(!model.isSynopsisResolving(for: subject))
    }

    @Test func transientFailureDoesNotSettleAndAllowsRetry() async throws {
        let (suite, defaults, _, model) = makeModel()
        defer { cleanup(model, suite: suite, defaults: defaults) }
        model.subjectEnrichmentRetryCooldown = 0

        let bgmID = Int.random(in: 1_000_000...9_999_999)
        let tvID = bgmID + 4
        let mapping = try showMapping(subjectID: bgmID, tvID: tvID)
        let subject = makeSubject(id: bgmID, synopsis: "")
        model.catalogSubjects[subject.id] = subject
        let counter = EnrichmentRequestCounter()
        let body = showBody(overview: "重试后成功的中文简介。")
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let attempt = await counter.increment()
            if attempt == 1 {
                return .init(data: Data(), status: 503, url: request.url!)
            }
            return .init(data: body, status: 200, url: request.url!)
        }, artworkMap: { id in id == bgmID ? mapping : nil })

        await model.enrichSubjectMetadataIfNeeded(subject.id)
        #expect(await counter.value() == 1)
        #expect(model.enrichingSynopsisSubjectIDs.isEmpty)
        #expect(!model.synopsisEnrichmentSettledIDs.contains(subject.id))
        #expect(model.needsChineseSynopsis(for: subject))
        #expect(model.subjectEnrichments[subject.id] == nil)
        #expect(model.subjectEnrichmentTasks[subject.id] == nil)
        #expect(model.subjectEnrichmentTokens[subject.id] == nil)
        #expect(model.subjectEnrichmentFailures[subject.id] != nil)
        #expect(model.subjectEnrichmentRetryCooldown == 0)
        // ResourceCache applies its own 30s failure backoff for the same URL;
        // clear it to simulate a later retry without waiting.
        await ResourceCache.catalog.clear()

        await model.enrichSubjectMetadataIfNeeded(subject.id)
        #expect(await counter.value() == 2)
        #expect(model.displaySynopsis(for: subject) == "重试后成功的中文简介。")
        #expect(model.synopsisEnrichmentSettledIDs.contains(subject.id))
    }

    @Test func unmappedCalendarSubjectFallsBackToBangumiDetailForSynopsisAndEpisodes() async throws {
        let bgmID = Int.random(in: 1_000_000...9_999_999)
        let bgmCounter = EnrichmentRequestCounter()
        let bgmPayload = try JSONSerialization.data(withJSONObject: [
            "id": bgmID,
            "type": 2,
            "name": "宝可梦动画图鉴 第六季 云岫寻踪",
            "name_cn": "宝可梦动画图鉴 第六季 云岫寻踪",
            "summary": "《宝可梦动画图鉴》第六季即将和大家见面！亲爱的训练家，做好准备吧。",
            "date": "2026-10-12",
            "eps": 10,
            "platform": "WEB",
            "tags": [["name": "奇幻", "count": 20], ["name": "冒险", "count": 15]],
        ])
        let transport = MockBangumiSubjectTransport { request in
            _ = await bgmCounter.increment()
            return BangumiHTTPResult(data: bgmPayload, statusCode: 200, headers: [:])
        }

        let (suite, defaults, _, model) = makeModel(bangumiTransport: transport)
        defer { cleanup(model, suite: suite, defaults: defaults) }

        let subject = makeSubject(
            id: bgmID,
            synopsis: "暂无简介",
            title: "宝可梦动画图鉴 第六季 云岫寻踪",
            totalEpisodes: 0
        )
        model.catalogSubjects[subject.id] = subject
        // TMDB is configured, but this subject has NO TMDB mapping (returns nil).
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            .init(data: Data(), status: 404, url: request.url!)
        }, artworkMap: { _ in nil })

        #expect(model.needsChineseSynopsis(for: subject))
        await model.enrichSubjectMetadataIfNeeded(subject.id)

        #expect(await bgmCounter.value() == 1)
        let updated = try #require(model.subject(id: subject.id))
        #expect(model.displaySynopsis(for: updated) == "《宝可梦动画图鉴》第六季即将和大家见面！亲爱的训练家，做好准备吧。")
        #expect(updated.totalEpisodes == 10)
        #expect(updated.genres.contains("奇幻"))
        #expect(model.synopsisEnrichmentSettledIDs.contains(subject.id))
        #expect(!model.needsChineseSynopsis(for: updated))
    }

    @Test func missingSynopsisEnrichesFromBangumiEvenWithoutTMDBConfigured() async throws {
        let bgmID = Int.random(in: 1_000_000...9_999_999)
        let bgmCounter = EnrichmentRequestCounter()
        let bgmPayload = try JSONSerialization.data(withJSONObject: [
            "id": bgmID,
            "type": 2,
            "name": "测试新番",
            "name_cn": "测试新番",
            "summary": "没有配置 TMDB 时也能从 Bangumi 补齐的中文简介。",
            "date": "2026-04-01",
            "eps": 12,
        ])
        let transport = MockBangumiSubjectTransport { _ in
            _ = await bgmCounter.increment()
            return BangumiHTTPResult(data: bgmPayload, statusCode: 200, headers: [:])
        }

        let (suite, defaults, _, model) = makeModel(bangumiTransport: transport)
        defer { cleanup(model, suite: suite, defaults: defaults) }
        model.directTMDB = nil

        let subject = makeSubject(id: bgmID, synopsis: "暂无简介")
        model.catalogSubjects[subject.id] = subject

        #expect(model.needsChineseSynopsis(for: subject))
        await model.enrichSubjectMetadataIfNeeded(subject.id)

        #expect(await bgmCounter.value() == 1)
        let updated = try #require(model.subject(id: subject.id))
        #expect(model.displaySynopsis(for: updated) == "没有配置 TMDB 时也能从 Bangumi 补齐的中文简介。")
        #expect(!model.needsChineseSynopsis(for: updated))
    }

    @Test func displayHelpersSurfaceCachedAITranslationsGloballyAndRespectToggle() async throws {
        let (suite, defaults, _, model) = makeModel()
        defer { cleanup(model, suite: suite, defaults: defaults) }

        let bgmID = Int.random(in: 1_000_000...9_999_999)
        let jpSynopsis = "魔法の世界で少女たちが不思議な冒険を繰り広げる物語です。"
        let jpTagline = "奇跡の物語が始まる"
        let subject = makeSubject(id: bgmID, synopsis: jpSynopsis)
        model.catalogSubjects[subject.id] = subject
        model.tmdbTaglineBySubject[subject.id] = jpTagline

        let ep = Episode(
            id: "ep-\(bgmID)-1",
            bgmEpisodeId: bgmID * 10 + 1,
            subjectID: subject.id,
            number: 1,
            sort: 1,
            title: "旅立ちの朝",
            synopsis: "主人公が故郷を離れ、新しい仲間と出会う。",
            durationSeconds: 1440,
            airDate: nil,
            availability: .available
        )

        // Seed AI translation cache directly (same store/keys used by Detail page translation).
        let synKey = AICompanionModel.translationKey(
            entityType: .subjectSynopsis,
            entityID: subject.id,
            sourceText: jpSynopsis
        )
        let tagKey = AICompanionModel.translationKey(
            entityType: .subjectTagline,
            entityID: subject.id,
            sourceText: jpTagline
        )
        let epSource = "\(ep.title)\n---\n\(ep.synopsis)"
        let epJSON = try String(
            data: JSONEncoder().encode(
                AITranslationEpisodeResult(
                    id: ep.id,
                    title: "启程之晨",
                    synopsis: "主角离开故乡，与新伙伴相遇。"
                )
            ),
            encoding: .utf8
        )!
        model.userDB.upsertAITranslation(
            entityType: AITranslationEntityType.subjectSynopsis.rawValue,
            entityID: subject.id,
            sourceHash: AITranslationLanguageDetector.sourceHash(for: jpSynopsis),
            translatedText: "在魔法世界中，少女们展开奇妙冒险的故事。"
        )
        model.userDB.upsertAITranslation(
            entityType: AITranslationEntityType.subjectTagline.rawValue,
            entityID: subject.id,
            sourceHash: AITranslationLanguageDetector.sourceHash(for: jpTagline),
            translatedText: "奇迹的故事就此开启"
        )
        model.userDB.upsertAITranslation(
            entityType: AITranslationEntityType.episodeMeta.rawValue,
            entityID: ep.id,
            sourceHash: AITranslationLanguageDetector.sourceHash(for: epSource),
            translatedText: epJSON
        )
        model.ai.translationCacheRevision &+= 1
        _ = (synKey, tagKey)

        // 1. Default display helpers return translated Chinese globally (outside Detail too).
        #expect(model.displaySynopsis(for: subject) == "在魔法世界中，少女们展开奇妙冒险的故事。")
        #expect(model.displayTagline(for: subject) == "奇迹的故事就此开启")
        #expect(model.displayEpisodeTitle(for: ep, subjectID: subject.id) == "启程之晨")
        #expect(model.displayEpisodeSynopsis(for: ep, subjectID: subject.id) == "主角离开故乡，与新伙伴相遇。")

        // 2. Raw helpers still return original foreign text so Detail translation pills stay visible & hash-aligned.
        #expect(model.rawDisplaySynopsis(for: subject) == jpSynopsis)
        #expect(model.rawDisplayTagline(for: subject) == jpTagline)
        #expect(model.rawDisplayEpisodeTitle(for: ep, subjectID: subject.id) == "旅立ちの朝")
        #expect(model.rawDisplayEpisodeSynopsis(for: ep, subjectID: subject.id) == "主人公が故郷を離れ、新しい仲間と出会う。")

        // 3. Toggling back to original immediately switches displaySynopsis back to Japanese everywhere.
        model.ai.toggleMetadataTranslationDisplay(
            entityType: .subjectSynopsis,
            entityID: subject.id,
            sourceText: jpSynopsis
        )
        #expect(model.displaySynopsis(for: subject) == jpSynopsis)

        // 4. Toggling again restores Chinese translation.
        model.ai.toggleMetadataTranslationDisplay(
            entityType: .subjectSynopsis,
            entityID: subject.id,
            sourceText: jpSynopsis
        )
        #expect(model.displaySynopsis(for: subject) == "在魔法世界中，少女们展开奇妙冒险的故事。")
    }
}
