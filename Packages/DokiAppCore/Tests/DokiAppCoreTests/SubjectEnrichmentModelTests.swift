import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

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

    private func makeModel() -> (
        suite: String,
        defaults: UserDefaults,
        environment: PlatformEnvironment,
        model: AppModel
    ) {
        let suite = "com.doki.subject-enrichment.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let environment = PlatformEnvironment.testing(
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
        title: String = "简称测试"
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
            totalEpisodes: 12,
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
}
