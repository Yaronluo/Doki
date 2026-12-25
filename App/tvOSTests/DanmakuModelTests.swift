import XCTest
import DokiCore
import DokiDanmaku
@testable import Doki
@testable import DokiAppCore

@MainActor
final class DanmakuModelTests: XCTestCase {
    func testPlayerEnableRestoresMutedEpisodeSourcesWithoutResettingOtherPreferences() throws {
        let (model, episode) = try makeModel(subjectName: "Synthetic", episodeNumber: 1, episodeSort: 1)
        installPlayerEnableTimeline(model, episode: episode, sources: [.dandanplay])
        model.danmakuPreferences.enabled = true
        model.danmakuPreferences.setSourceEnabled(.dandanplay, false)
        model.danmakuPreferences.setSourceEnabled(.bilibili, false)
        model.danmakuPreferences.setSourceOffset(.dandanplay, 3)
        model.danmakuPreferences.fontScale = 1.5
        XCTAssertFalse(model.isPlayerDanmakuEnabled(for: episode))

        model.setPlayerDanmakuEnabled(true, for: episode)

        XCTAssertTrue(model.isPlayerDanmakuEnabled(for: episode))
        XCTAssertEqual(model.timeline(for: episode)?.prepared(for: model.danmakuPreferences).items.count, 1)
        XCTAssertFalse(model.danmakuPreferences.isSourceEnabled(.bilibili))
        XCTAssertEqual(model.danmakuPreferences.sourceOffsetSeconds(.dandanplay), 3)
        XCTAssertEqual(model.danmakuPreferences.fontScale, 1.5)
    }

    func testPlayerEnablePreservesPartialSourceFilteringAndDisablePreservesChoices() throws {
        let (model, episode) = try makeModel(subjectName: "Synthetic", episodeNumber: 1, episodeSort: 1)
        installPlayerEnableTimeline(model, episode: episode, sources: [.dandanplay, .bilibili])
        model.danmakuPreferences.setSourceEnabled(.dandanplay, false)
        model.setPlayerDanmakuEnabled(false, for: episode)
        model.setPlayerDanmakuEnabled(true, for: episode)
        XCTAssertTrue(model.isPlayerDanmakuEnabled(for: episode))
        XCTAssertFalse(model.danmakuPreferences.isSourceEnabled(.dandanplay))
        XCTAssertEqual(model.timeline(for: episode)?.prepared(for: model.danmakuPreferences).items.count, 1)
    }

    func testPlayerEnableBeforeCommentsArriveRestoresOnlyTheLoadedEpisodesSources() async throws {
        let (model, episode) = try makeModel(subjectName: "Synthetic", episodeNumber: 1, episodeSort: 1)
        model.danmakuMappings[episode.id] = .init(episodeID: episode.id, danmakuEpisodeID: "1001",
            title: "Synthetic", revision: 1, confirmed: true, provenance: "test")
        model.directDanmaku = StubDanmaku(candidates: [], comments: [
            .init(id: "1", seconds: 1, mode: 1, color: 0xffffff, text: "synthetic")
        ])
        model.danmakuPreferences.setSourceEnabled(.dandanplay, false)
        model.danmakuPreferences.setSourceEnabled(.bilibili, false)
        for source in DanmakuSource.known { model.danmakuPreferences.setSourceEnabled(source, false) }
        model.setPlayerDanmakuEnabled(true, for: episode)
        XCTAssertTrue(model.isPlayerDanmakuEnabled(for: episode), "Pending enable remains cancellable from the player")
        await model.loadRealDanmaku(episode)
        XCTAssertTrue(model.isPlayerDanmakuEnabled(for: episode))
        XCTAssertTrue(model.danmakuPreferences.isSourceEnabled(.dandanplay))
        XCTAssertFalse(model.danmakuPreferences.isSourceEnabled(.bilibili))
        XCTAssertFalse(model.playerDanmakuEnableRequests.contains(episode.id))
    }

    func testLaterSourceChoiceAndDisableCancelPendingPlayerEnable() throws {
        let (model, episode) = try makeModel(subjectName: "Synthetic", episodeNumber: 1, episodeSort: 1)
        model.setPlayerDanmakuEnabled(true, for: episode)
        model.setPlayerDanmakuSourceEnabled(.dandanplay, false, for: episode)
        installPlayerEnableTimeline(model, episode: episode, sources: [.dandanplay])
        model.fulfillPlayerDanmakuEnable(for: episode)
        XCTAssertFalse(model.isPlayerDanmakuEnabled(for: episode))
        XCTAssertFalse(model.playerDanmakuEnableRequests.contains(episode.id))
        model.realTimelines[episode.id] = nil
        model.setPlayerDanmakuEnabled(true, for: episode)
        model.setPlayerDanmakuEnabled(false, for: episode)
        XCTAssertTrue(model.playerDanmakuEnableRequests.isEmpty)
    }

    private func installPlayerEnableTimeline(_ model: AppModel, episode: Episode, sources: [DanmakuSource]) {
        model.danmakuMappings[episode.id] = .init(episodeID: episode.id, danmakuEpisodeID: "1001",
            title: "Synthetic", revision: 1, confirmed: true, provenance: "test")
        model.realTimelines[episode.id] = DanmakuTimeline(items: sources.enumerated().compactMap { index, source in
            DanmakuItem(id: String(index), timeSeconds: 1, mode: .scroll, colorRGB: 0xffffff,
                text: "synthetic", source: source)
        })
        model.danmakuTimelineRevisions[episode.id] = 1
    }

    func testUniqueBangumiMappingIsAutoConfirmedAndLoaded() async throws {
        let (model, episode) = try makeModel(subjectName: "轻音少女 第二季", episodeNumber: 1, episodeSort: 1)
        model.danmakuPreferences.enabled = true
        model.directDanmaku = StubDanmaku(
            candidates: [
                .init(id: "1001", animeTitle: "轻音少女 第二季", episodeTitle: "第1话 废部！",
                      episodeNumber: "1", source: .bangumiMapping)
            ],
            comments: [
                .init(id: "1", seconds: 1, mode: 1, color: 0xFFFFFF, text: "synthetic")
            ]
        )

        await model.loadRealDanmaku(episode)

        let mapping = try XCTUnwrap(model.mapping(for: episode.id))
        XCTAssertEqual(mapping.danmakuEpisodeID, "1001")
        XCTAssertTrue(mapping.provenance.contains("自动确认"))
        XCTAssertEqual(model.timeline(for: episode)?.items.count, 1)
        XCTAssertEqual(model.realDanmakuCandidates[episode.id]?.first?.isRecommended, true)
    }

    func testProbableSearchCandidateIsNotAutoApplied() async throws {
        let (model, episode) = try makeModel(subjectName: "轻音少女 第二季", episodeNumber: 1, episodeSort: 1)
        model.danmakuPreferences.enabled = true
        model.directDanmaku = StubDanmaku(
            candidates: [
                .init(id: "2001", animeTitle: "轻音少女", episodeTitle: "第1话",
                      episodeNumber: "1", source: .search)
            ],
            comments: [.init(id: "1", seconds: 1, mode: 1, color: 0xFFFFFF, text: "synthetic")]
        )

        await model.loadRealDanmaku(episode)

        XCTAssertNil(model.mapping(for: episode.id))
        XCTAssertNil(model.timeline(for: episode))
        let candidate = try XCTUnwrap(model.realDanmakuCandidates[episode.id]?.first)
        XCTAssertEqual(candidate.confidence, .probable)
        XCTAssertFalse(candidate.isRecommended)
    }

    func testTwoDefiniteSearchCandidatesNeedManualChoice() async throws {
        let (model, episode) = try makeModel(subjectName: "轻音少女 第二季", episodeNumber: 1, episodeSort: 1)
        model.danmakuPreferences.enabled = true
        model.directDanmaku = StubDanmaku(
            candidates: [
                .init(id: "3001", animeTitle: "轻音少女 第二季", episodeTitle: "第1话 A",
                      episodeNumber: "1", source: .search),
                .init(id: "3002", animeTitle: "轻音少女 第二季", episodeTitle: "第1话 B",
                      episodeNumber: "1", source: .search),
            ],
            comments: [.init(id: "1", seconds: 1, mode: 1, color: 0xFFFFFF, text: "synthetic")]
        )

        await model.loadRealDanmaku(episode)

        XCTAssertNil(model.mapping(for: episode.id))
        XCTAssertEqual(model.realDanmakuCandidates[episode.id]?.count, 2)
        XCTAssertTrue(model.realDanmakuCandidates[episode.id]?.allSatisfy { !$0.isRecommended } == true)
        XCTAssertNil(model.timeline(for: episode))
    }

    func testSplitSeasonUsesLocalEpisodeNumberForTheMapping() async throws {
        let (model, episode) = try makeModel(subjectName: "无职转生 第二季", episodeNumber: 1, episodeSort: 13)
        model.danmakuPreferences.enabled = true
        model.directDanmaku = StubDanmaku(
            candidates: [
                .init(id: "4001", animeTitle: "无职转生Ⅱ ～到了异世界就拿出真本事～",
                      episodeTitle: "第1话 失意的魔术师", episodeNumber: "1", source: .bangumiMapping)
            ],
            comments: [.init(id: "1", seconds: 1, mode: 1, color: 0xFFFFFF, text: "synthetic")]
        )

        await model.loadRealDanmaku(episode)

        XCTAssertEqual(model.mapping(for: episode.id)?.danmakuEpisodeID, "4001")
        XCTAssertNotNil(model.timeline(for: episode))
    }

    func testAliasSearchFallbackCanStillAutoConfirm() async throws {
        let (model, episode) = try makeModel(subjectName: "轻音少女 第二季", episodeNumber: 1, episodeSort: 1,
                                             aliases: ["K-ON!!"])
        model.danmakuPreferences.enabled = true
        model.directDanmaku = AliasStubDanmaku()

        await model.loadRealDanmaku(episode)

        let mapping = try XCTUnwrap(model.mapping(for: episode.id))
        XCTAssertEqual(mapping.danmakuEpisodeID, "5001")
        XCTAssertTrue(mapping.provenance.contains("自动确认"))
        XCTAssertNotNil(model.timeline(for: episode))
    }


    func testRealLookupCarriesAliasesSplitSeasonAndEpisodeTitle() async throws {
        let (model, episode) = try makeModel(subjectName: "无职转生 第二季", episodeNumber: 1,
                                             episodeSort: 13, aliases: ["無職転生 Ⅱ"])
        model.danmakuPreferences.enabled = true
        let stub = LookupStubDanmaku()
        model.directDanmaku = stub

        await model.loadRealDanmaku(episode)

        let capturedLookup = await stub.lastLookup
        let lookup = try XCTUnwrap(capturedLookup)
        XCTAssertTrue(lookup.aliases.contains("無職転生 Ⅱ"))
        XCTAssertEqual(lookup.episodeTitles, [episode.title])
        XCTAssertTrue(lookup.splitSeason)
        XCTAssertEqual(lookup.seasonNumber, 13)
        XCTAssertEqual(lookup.episodeNumbers, [1, 13])
        XCTAssertEqual(model.mapping(for: episode.id)?.danmakuEpisodeID, "7001")
    }

    func testTextConversionAndSourceArePassedToTheTimeline() async throws {
        let (model, episode) = try makeModel(subjectName: "轻音少女", episodeNumber: 1, episodeSort: 1)
        model.danmakuPreferences.enabled = true
        model.danmakuPreferences.textConversion = .traditional
        model.danmakuMappings[episode.id] = DanmakuMapping(
            episodeID: episode.id,
            danmakuEpisodeID: "8001",
            title: "synthetic",
            revision: 1,
            confirmed: true,
            provenance: "test"
        )
        let stub = ConversionStubDanmaku()
        model.directDanmaku = stub

        await model.loadRealDanmaku(episode)

        let capturedConversion = await stub.lastChConvert
        XCTAssertEqual(capturedConversion, 2)
        let timeline = try XCTUnwrap(model.timeline(for: episode))
        XCTAssertEqual(timeline.items.first?.source, .bilibili)
        XCTAssertEqual(timeline.items.first?.text, "converted")
    }

    func testCacheInfoUsesTheOptionalCacheCapability() async throws {
        let (model, _) = try makeModel(subjectName: "轻音少女", episodeNumber: 1, episodeSort: 1)
        model.directDanmaku = CacheStubDanmaku()
        await model.refreshDanmakuCacheInfo()
        XCTAssertEqual(model.danmakuCacheBytes, 4096)
    }

    func testTransientCommentFailureRetriesOnceAndRecovers() async throws {
        let (model, episode) = try makeModel(subjectName: "轻音少女", episodeNumber: 1, episodeSort: 1)
        model.danmakuPreferences.enabled = true
        model.danmakuMappings[episode.id] = DanmakuMapping(
            episodeID: episode.id,
            danmakuEpisodeID: "9001",
            title: "synthetic",
            revision: 1,
            confirmed: true,
            provenance: "test"
        )
        let stub = TransientCommentStubDanmaku()
        model.directDanmaku = stub

        await model.loadRealDanmaku(episode)

        XCTAssertNil(model.danmakuErrors[episode.id])
        XCTAssertEqual(model.timeline(for: episode)?.items.count, 1)
        let calls = await stub.commentCalls
        XCTAssertEqual(calls, 2, "One automatic retry, then success")
    }

    func testQuotaFailureIsSurfacedWithoutARetry() async throws {
        let (model, episode) = try makeModel(subjectName: "轻音少女", episodeNumber: 1, episodeSort: 1)
        model.danmakuPreferences.enabled = true
        model.danmakuMappings[episode.id] = DanmakuMapping(
            episodeID: episode.id,
            danmakuEpisodeID: "9001",
            title: "synthetic",
            revision: 1,
            confirmed: true,
            provenance: "test"
        )
        let stub = FailingCommentStubDanmaku(error: DirectServiceError("quota exhausted", status: 429))
        model.directDanmaku = stub

        await model.loadRealDanmaku(episode)

        XCTAssertTrue(model.danmakuErrors[episode.id]?.contains("quota") == true)
        XCTAssertNil(model.timeline(for: episode))
        let calls = await stub.commentCalls
        XCTAssertEqual(calls, 1, "A quota failure is deterministic and must not spend another request")
    }

    func testMissingCatalogEntryDoesNotBlameTheCredentials() async throws {
        let (model, _) = try makeModel(subjectName: "轻音少女", episodeNumber: 1, episodeSort: 1)
        model.directDanmaku = StubDanmaku(candidates: [], comments: [])
        let orphan = Episode(
            id: "bgm-ep-9999",
            bgmEpisodeId: 9999,
            subjectID: "bgm-9999",
            number: 1,
            sort: 1,
            title: "第1话",
            synopsis: "",
            durationSeconds: 1440,
            airDate: nil,
            availability: .unavailable
        )

        await model.searchRealDanmaku(orphan, autoConfirm: true)

        let error = try XCTUnwrap(model.danmakuErrors[orphan.id])
        XCTAssertTrue(error.contains("作品资料尚未加载"))
        XCTAssertFalse(error.contains("尚未配置"))
    }

    func testOffsetUsesPerSourceOverrideAndFallsBackToDefault() throws {
        let (model, _) = try makeModel(subjectName: "轻音少女", episodeNumber: 1, episodeSort: 1)
        model.danmakuPreferences.offsetSeconds = 1.5
        XCTAssertEqual(model.danmakuOffset(forSourceID: "media-a"), 1.5)
        XCTAssertEqual(model.danmakuOffset(forSourceID: nil), 1.5)

        model.setDanmakuOffset(2.5, forSourceID: "media-a")
        XCTAssertEqual(model.danmakuOffset(forSourceID: "media-a"), 2.5)
        XCTAssertEqual(model.danmakuOffset(forSourceID: "media-b"), 1.5)

        model.setDanmakuOffset(99, forSourceID: "media-a")
        XCTAssertEqual(model.danmakuOffset(forSourceID: "media-a"), 99)
        model.setDanmakuOffset(999, forSourceID: "media-a")
        XCTAssertEqual(model.danmakuOffset(forSourceID: "media-a"), 300)
        model.setDanmakuOffset(.nan, forSourceID: "media-a")
        XCTAssertEqual(model.danmakuOffset(forSourceID: "media-a"), 300)
    }

    func testCancellingMappingClearsCandidatesAndErrors() throws {
        let (model, episode) = try makeModel(subjectName: "轻音少女", episodeNumber: 1, episodeSort: 1)
        model.danmakuMappings[episode.id] = DanmakuMapping(
            episodeID: episode.id, danmakuEpisodeID: "1001", title: "synthetic",
            revision: 1, confirmed: true, provenance: "test"
        )
        model.realDanmakuCandidates[episode.id] = [
            .init(id: "1", danmakuEpisodeID: "1001", title: "synthetic",
                  detail: "test", isRecommended: true)
        ]
        model.danmakuErrors[episode.id] = "synthetic error"
        model.realTimelines[episode.id] = DanmakuFixture.demoTimeline

        model.clearDanmakuMapping(for: episode)

        XCTAssertNil(model.mapping(for: episode.id))
        XCTAssertNil(model.realDanmakuCandidates[episode.id])
        XCTAssertNil(model.danmakuErrors[episode.id])
        XCTAssertNil(model.timeline(for: episode))
    }

    func testMissingCredentialsWithPersistedMappingShowsAnError() async throws {
        let (model, episode) = try makeModel(subjectName: "轻音少女", episodeNumber: 1, episodeSort: 1)
        model.danmakuPreferences.enabled = true
        model.danmakuMappings[episode.id] = DanmakuMapping(
            episodeID: episode.id, danmakuEpisodeID: "1001", title: "synthetic",
            revision: 1, confirmed: true, provenance: "test"
        )

        await model.loadRealDanmaku(episode)

        XCTAssertTrue(model.danmakuErrors[episode.id]?.contains("尚未配置") == true)
        XCTAssertNil(model.timeline(for: episode))
    }

    func testChangingMappingClearsTheOldTimelineImmediately() async throws {
        let (model, episode) = try makeModel(subjectName: "轻音少女 第二季", episodeNumber: 1, episodeSort: 1)
        model.danmakuPreferences.enabled = true
        model.danmakuMappings[episode.id] = DanmakuMapping(
            episodeID: episode.id, danmakuEpisodeID: "1001", title: "old",
            revision: 1, confirmed: true, provenance: "test"
        )
        model.realTimelines[episode.id] = DanmakuFixture.demoTimeline
        model.danmakuTimelineRevisions[episode.id] = 1
        XCTAssertNotNil(model.timeline(for: episode))

        model.directDanmaku = FailingCommentStubDanmaku(
            error: DirectServiceError("synthetic failure", status: 403)
        )
        let candidate = DanmakuCandidate(
            id: "candidate-new", danmakuEpisodeID: "2002", title: "new",
            detail: "test", isRecommended: true
        )
        model.confirmDanmaku(candidate, for: episode)

        XCTAssertNil(model.timeline(for: episode),
                     "The previous mapping's comments must not stay on screen while the new one loads")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(model.timeline(for: episode),
                     "A failed new mapping must not resurrect the old timeline")
        XCTAssertTrue(model.danmakuErrors[episode.id]?.contains("synthetic") == true)
        XCTAssertFalse(model.isDanmakuLoading(episode))
    }

    func testTimelineOnlyBelongsToTheCurrentMappingRevision() throws {
        let (model, episode) = try makeModel(subjectName: "轻音少女", episodeNumber: 1, episodeSort: 1)
        model.danmakuMappings[episode.id] = DanmakuMapping(
            episodeID: episode.id, danmakuEpisodeID: "1001", title: "current",
            revision: 2, confirmed: true, provenance: "test"
        )
        model.realTimelines[episode.id] = DanmakuFixture.demoTimeline
        model.danmakuTimelineRevisions[episode.id] = 1
        XCTAssertNil(model.timeline(for: episode), "A stale revision must not be rendered under the new mapping")

        model.danmakuTimelineRevisions[episode.id] = 2
        XCTAssertNotNil(model.timeline(for: episode))
    }

    func testDanmakuVideoRectFollowsAspectFitAndIgnoresFill() throws {
        let bounds = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        // 2.35:1 content is letterboxed vertically.
        let wide = DanmakuOverlayGeometry.videoRect(
            in: bounds,
            presentationSize: CGSize(width: 2350, height: 1000),
            gravity: .resizeAspect
        )
        XCTAssertEqual(wide.width, 1920, accuracy: 0.5)
        XCTAssertEqual(wide.height, 1920 * 1000 / 2350, accuracy: 0.5)
        XCTAssertGreaterThan(wide.minY, 0)
        XCTAssertLessThan(wide.maxY, bounds.maxY)

        // A 4:3 video is pillarboxed horizontally.
        let narrow = DanmakuOverlayGeometry.videoRect(
            in: bounds,
            presentationSize: CGSize(width: 1440, height: 1080),
            gravity: .resizeAspect
        )
        XCTAssertEqual(narrow.height, 1080, accuracy: 0.5)
        XCTAssertLessThan(narrow.width, 1920)

        XCTAssertEqual(
            DanmakuOverlayGeometry.videoRect(in: bounds,
                                             presentationSize: CGSize(width: 1, height: 1),
                                             gravity: .resizeAspectFill),
            bounds
        )
        XCTAssertEqual(
            DanmakuOverlayGeometry.videoRect(in: bounds, presentationSize: .zero,
                                             gravity: .resizeAspect),
            bounds
        )
    }

    private func makeModel(subjectName: String, episodeNumber: Int, episodeSort: Double,
                           aliases: [String] = []) throws -> (AppModel, Episode) {
        let defaults = UserDefaults(suiteName: "doki.danmaku-tests.\(UUID().uuidString)")!
        let model = AppModel(defaults: defaults)
        model.progress = ProgressBook()
        var payload: [String: Any] = [
            "id": 1424,
            "type": 2,
            "name": subjectName,
            "name_cn": subjectName,
            "platform": "TV",
            "eps": 12,
        ]
        if !aliases.isEmpty {
            payload["infobox"] = [["key": "别名", "value": aliases]]
        }
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: JSONSerialization.data(withJSONObject: payload)).subject()
        let episode = Episode(
            id: "bgm-ep-\(episodeNumber)",
            bgmEpisodeId: 1000 + episodeNumber,
            subjectID: subject.id,
            number: episodeNumber,
            sort: episodeSort,
            title: "第\(episodeNumber)话",
            synopsis: "",
            durationSeconds: 1440,
            airDate: nil,
            availability: .unavailable
        )
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [episode]
        return (model, episode)
    }
}

private actor StubDanmaku: DirectDanmakuProviding {
    let candidatesResult: [DirectDanmakuCandidate]
    let commentsResult: [DirectDanmakuComment]

    init(candidates: [DirectDanmakuCandidate], comments: [DirectDanmakuComment]) {
        self.candidatesResult = candidates
        self.commentsResult = comments
    }

    func candidates(subjectID: Int, title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        candidatesResult
    }

    func searchCandidates(title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        candidatesResult
    }

    func comments(episodeID: String) async throws -> [DirectDanmakuComment] {
        commentsResult
    }
}

private actor AliasStubDanmaku: DirectDanmakuProviding {
    func candidates(subjectID: Int, title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        []
    }

    func searchCandidates(title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        guard title == "K-ON!!" else { return [] }
        return [
            .init(id: "5001", animeTitle: "K-ON!!", episodeTitle: "第1话",
                  episodeNumber: "1", source: .search)
        ]
    }

    func comments(episodeID: String) async throws -> [DirectDanmakuComment] {
        [.init(id: "1", seconds: 1, mode: 1, color: 0xFFFFFF, text: "synthetic")]
    }
}


private actor LookupStubDanmaku: DirectDanmakuProviding, DirectDanmakuLookupProviding {
    private(set) var lastLookup: DirectDanmakuLookup?

    func candidates(for lookup: DirectDanmakuLookup) async throws -> [DirectDanmakuCandidate] {
        lastLookup = lookup
        return [
            .init(id: "7001", animeTitle: "無職転生 Ⅱ", episodeTitle: "第1话",
                  episodeNumber: "1", source: .bangumiMapping)
        ]
    }

    func candidates(subjectID: Int, title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        []
    }

    func searchCandidates(title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        []
    }

    func comments(episodeID: String) async throws -> [DirectDanmakuComment] {
        [.init(id: "1", seconds: 1, mode: 1, color: 0xFFFFFF, text: "synthetic")]
    }
}

private actor ConversionStubDanmaku: DirectDanmakuProviding, DirectDanmakuTextConversionProviding {
    private(set) var lastChConvert: Int?

    func candidates(subjectID: Int, title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        []
    }

    func searchCandidates(title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        []
    }

    func comments(episodeID: String) async throws -> [DirectDanmakuComment] {
        [.init(id: "1", seconds: 1, mode: 1, color: 0xFFFFFF, text: "original")]
    }

    func comments(episodeID: String, chConvert: Int) async throws -> [DirectDanmakuComment] {
        lastChConvert = chConvert
        return [.init(id: "1", seconds: 1, mode: 1, color: 0xFFFFFF, text: "converted", service: .bilibili)]
    }
}

private actor CacheStubDanmaku: DirectDanmakuProviding, DirectDanmakuCacheProviding {
    func candidates(subjectID: Int, title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        []
    }

    func searchCandidates(title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        []
    }

    func comments(episodeID: String) async throws -> [DirectDanmakuComment] {
        []
    }

    func cacheSize() async -> Int { 4096 }
    func clearCache() async {}
}

private actor TransientCommentStubDanmaku: DirectDanmakuProviding {
    private(set) var commentCalls = 0

    func candidates(subjectID: Int, title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        [.init(id: "9001", animeTitle: title, episodeTitle: "第1话",
               episodeNumber: "1", source: .bangumiMapping)]
    }

    func searchCandidates(title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        [.init(id: "9001", animeTitle: title, episodeTitle: "第1话",
               episodeNumber: "1", source: .search)]
    }

    func comments(episodeID: String) async throws -> [DirectDanmakuComment] {
        commentCalls += 1
        if commentCalls == 1 { throw DirectServiceError("synthetic transient failure") }
        return [.init(id: "1", seconds: 1, mode: 1, color: 0xFFFFFF, text: "synthetic")]
    }
}

private actor FailingCommentStubDanmaku: DirectDanmakuProviding {
    private(set) var commentCalls = 0
    let error: DirectServiceError

    init(error: DirectServiceError) { self.error = error }

    func candidates(subjectID: Int, title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        [.init(id: "9101", animeTitle: title, episodeTitle: "第1话",
               episodeNumber: "1", source: .bangumiMapping)]
    }

    func searchCandidates(title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        [.init(id: "9101", animeTitle: title, episodeTitle: "第1话",
               episodeNumber: "1", source: .search)]
    }

    func comments(episodeID: String) async throws -> [DirectDanmakuComment] {
        commentCalls += 1
        throw error
    }
}
