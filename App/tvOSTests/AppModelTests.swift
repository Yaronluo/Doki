import XCTest
import SwiftUI
import UIKit
import DokiCore
import DokiPlayback
import DokiUI
@testable import Doki
@testable import DokiAppCore

@MainActor
final class AppModelTests: XCTestCase {
    func testSourceContextReadsLatestAliasesAfterSelectionSnapshotAndSparseRefresh() throws {
        let app = model()
        let old = try XCTUnwrap(app.library.subjects.first)
        let episode = try XCTUnwrap(app.episodes(for: old).first)
        var fresh = old
        fresh.aliases = ["地区译名", "地域譯名"]
        app.catalogSubjects[old.id] = fresh
        XCTAssertEqual(app.sourceMatchContext(for: old, episode: episode).aliases, ["地区译名", "地域譯名"])
    }

    func testEpisodeSourceEvidenceDoesNotLeakAcrossEpisodesOrAfterStop() throws {
        let app = model()
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episode = try XCTUnwrap(app.episodes(for: subject).first)
        let rule = try XCTUnwrap(app.onlineRules.first)
        app.sourceAuditKey = subject.id + "|" + episode.id + "|" + episode.sort.formatted()
        app.episodeSourceChecks[rule.id] = .init(ruleID: rule.id, status: .ready, probe: .init(height:1080))
        XCTAssertEqual(app.sourceCheck(for: rule, episode: episode).status, .ready)
        let other = Episode(id: "different-episode", bgmEpisodeId: 12345, subjectID:subject.id, number:2, sort:2,
                            title:"Two", synopsis:"", durationSeconds:0, airDate:nil, availability:.unavailable)
        XCTAssertEqual(app.sourceCheck(for: rule, episode: other).status, .untested)
        let oldGeneration = app.sourceAuditGeneration
        app.stopSourceAudit()
        XCTAssertNotEqual(app.sourceAuditGeneration, oldGeneration)
        XCTAssertEqual(app.sourceCheck(for: rule, episode: episode).status, .untested)
        XCTAssertFalse(app.sourceAuditRunning)
    }

    private static let syntheticCatalogJSON = """
    {
      "name": "Synthetic Test Catalog",
      "version": 1,
      "rules": [
        {
          "stableID": "doki-maintained-synth-1",
          "provenance": {"reference": "https://example.com/r1", "revision": "1", "licenseStatus": "synthetic"},
          "factoryId": "web-selector",
          "version": 2,
          "arguments": {
            "name": "Synthetic Direct",
            "tier": 0,
            "searchConfig": {
              "searchUrl": "https://s1.example/search?wd={keyword}",
              "subjectFormatId": "a",
              "channelFormatId": "index-grouped"
            }
          }
        },
        {
          "stableID": "doki-maintained-synth-wk",
          "provenance": {"reference": "https://example.com/r2", "revision": "1", "licenseStatus": "synthetic"},
          "factoryId": "web-selector",
          "version": 2,
          "arguments": {
            "name": "Synthetic WebKit Only",
            "tier": 1,
            "supportedPlatforms": ["ios", "macos"],
            "requiresWebKit": true,
            "searchConfig": {
              "searchUrl": "https://s2.example/search?wd={keyword}",
              "subjectFormatId": "a",
              "channelFormatId": "index-grouped"
            }
          }
        }
      ]
    }
    """

    func testMaintenanceSubscriptionValidatesBeforeReplacingAndSurvivesReload() async throws {
        let app = model()
        defer { app.contentStore.clear() }
        let data = Data(Self.syntheticCatalogJSON.utf8)
        let catalog = try SourceRuleCatalog.decode(data)
        let platformSupported = catalog.rules.filter { $0.isSupported(on: app.environment.platformID) }
        let good = DirectHTTP { request,_ in .init(data:data,status:200,url:request.url!) }
        try await app.updateMaintainedSubscription("https://rules.example/catalog.json", http:good)
        XCTAssertEqual(app.maintainedRules.map(\.id), platformSupported.map(\.id))
        XCTAssertEqual(app.onlineRules.map(\.id), platformSupported.map(\.id))
        XCTAssertEqual(AppModel(defaults:app.defaults).maintainedRules.map(\.id), platformSupported.map(\.id))
        let bad = DirectHTTP { request,_ in .init(data:Data("invalid json".utf8),status:200,url:request.url!) }
        do { try await app.updateMaintainedSubscription("https://rules.example/bad.json", http:bad); XCTFail("Malformed catalog must fail") }
        catch { }
        XCTAssertEqual(app.maintainedRules.map(\.id), platformSupported.map(\.id))
        XCTAssertEqual(app.defaults.string(forKey:"doki.maintained.subscription"), "https://rules.example/catalog.json")
        try await app.updateMaintainedSubscription("")
        XCTAssertNil(app.defaults.string(forKey:"doki.maintained.subscription"))
        XCTAssertTrue(app.maintainedRules.isEmpty)
        XCTAssertTrue(app.onlineRules.isEmpty)
    }

    func testBundledCatalogRefreshIgnoresCacheWithoutExplicitSubscription() async throws {
        let app = model()
        defer { app.contentStore.clear() }
        let data = Data(Self.syntheticCatalogJSON.utf8)
        let good = DirectHTTP { request, _ in .init(data: data, status: 200, url: request.url!) }
        let added = try await app.addOrUpdateSourceSubscription("https://rules.example/catalog.json", http: good)
        XCTAssertEqual(app.onlineRules.map(\.id), ["doki-maintained-synth-1"])
        app.removeSourceSubscription(id: added.id)
        XCTAssertTrue(app.onlineRules.isEmpty, "Removing the only subscription leaves a clean zero-source state")
    }

    func testTVSourceSubscriptionsSettingsRender() throws {
        let app = model()
        defer { app.contentStore.clear() }
        app.sourceSubscriptions = [
            SourceSubscription(
                name: "我的聚合片源",
                url: "https://sources.example.com/doki-sources.json",
                enabled: true,
                isBuiltInDefault: true,
                lastUpdatedAt: .now,
                ruleCount: 18,
                skippedCount: 2,
                skippedSummary: "已跳过 2 条 BT/RSS 等非在线源"
            )
        ]

        let vc = UIHostingController(rootView: NavigationStack { MaintainedSourceSubscriptionView(model: app) })
        vc.overrideUserInterfaceStyle = .dark
        vc.view.frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        vc.view.layoutIfNeeded()
        let renderer = UIGraphicsImageRenderer(size: vc.view.bounds.size)
        let img = renderer.image { _ in vc.view.drawHierarchy(in: vc.view.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(data: try XCTUnwrap(img.pngData()), uniformTypeIdentifier: "public.png")
        attachment.name = "tv-source-sub-populated-dark"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testRejectedMaintenanceURLPreservesSuccessfulRulesAndSubscription() async throws {
        let app = model()
        let before = app.onlineRules.map(\.id)
        let maintained = app.maintainedRules.map(\.id)
        app.defaults.set("https://rules.example/catalog.json", forKey:"doki.maintained.subscription")
        for invalid in ["http://rules.example/a.json", "https://rules.example/a.json?token=example", "https://user:pass@rules.example/a.json"] {
            do { try await app.updateMaintainedSubscription(invalid); XCTFail("Unsafe subscription must fail before request") }
            catch { }
            XCTAssertEqual(app.onlineRules.map(\.id), before)
            XCTAssertEqual(app.maintainedRules.map(\.id), maintained)
            XCTAssertEqual(app.defaults.string(forKey:"doki.maintained.subscription"), "https://rules.example/catalog.json")
        }
    }

    func testLegacyResolutionHealthIsNotPlaybackEvidence() throws {
        let defaults = UserDefaults(suiteName: "quality-migration.\(UUID().uuidString)")!
        defaults.set(try JSONEncoder().encode(["legacy": SourceHealth(attempts: 50, successes: 50)]), forKey: "doki.source-health.v1")
        XCTAssertTrue(AppModel(defaults: defaults).sourceHealth.isEmpty)
        var health = SourceHealth()
        health.recordPlayback(.init(sessionID: UUID(), startupSeconds: 2, playedSeconds: 35, height: 1080))
        defaults.set(try JSONEncoder().encode(["actual": health]), forKey: "doki.source-health.v2")
        XCTAssertEqual(AppModel(defaults: defaults).sourceHealth["actual"]?.successes, 1)
    }

    func testAutomaticPlaybackPublishesOnlyCurrentSelectionAndPersistsSubjectMemory() async throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"Test"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-100", bgmEpisodeId: 100, subjectID: subject.id, number: 1, sort: 1, title: "Test", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}"#.utf8))
        let http = DirectHTTP { request, _ in
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/show'>Test</a>"
            case "/show": text = "<a href='/play'>第1话</a>"
            case "/play": text = "<video src='https://cdn.example/a.m3u8'></video>"
            case "/sample.ts": text = String(repeating: "synthetic-media-", count: 20)
            default: text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            }
            return .init(data: Data(text.utf8), status: 200, url: request.url!)
        }
        app.playbackCoordinator = OnlinePlaybackCoordinator(client: .init(http: http))
        app.onlineRules = [rule]; app.catalogSubjects[subject.id] = subject; app.catalogEpisodes[subject.id] = [episode]
        let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: nil)
        app.sourceSelection = selection
        await app.automaticallyFindPlayback(selection)
        let route = try XCTUnwrap(app.pendingResolvedRoute)
        XCTAssertNil(app.sourceSelection)
        XCTAssertEqual(app.sourceHealth[rule.id]?.successes, 0, "Resolution cannot count as actual playback")
        XCTAssertEqual(route.episodeID, episode.id)
        XCTAssertEqual(app.subjectSourceBindings[subject.id]?.bgmSort, 1)
        XCTAssertEqual(AppModel(defaults: app.defaults).subjectSourceBindings[subject.id]?.binding.ruleID, rule.id)
        app.playerRoute = route
        app.recoverDirectPlayback(route)
        XCTAssertEqual(app.pendingSourceSelection?.recoveryCount, 1)
        XCTAssertEqual(app.pendingSourceSelection?.excludedCandidates.count, 1)
        XCTAssertEqual(app.pendingSourceSelection?.startAt, 0)
        // A late result from this old selection must never open another player.
        app.pendingResolvedRoute = nil
        await app.automaticallyFindPlayback(selection)
        XCTAssertNil(app.pendingResolvedRoute)
    }
    func testManualSelectionWritesMemoryAndRestoresNextEpisodeByPosition() async throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"Test"}"#.utf8)).subject()
        let first = Episode(id: "bgm-ep-100", bgmEpisodeId: 100, subjectID: subject.id, number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let second = Episode(id: "bgm-ep-101", bgmEpisodeId: 101, subjectID: subject.id, number: 2, sort: 2, title: "Two", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"},"matchVideo":{"matchVideoUrl":"(?<v>https://cdn\\.example/[^\" ]+)"}}}}"#.utf8))
        let sourceSubject = OnlineSourceSubject(id: "subject", name: "Test", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let sourceEpisodes = try OnlineSourceClient.parseEpisodes(
            "<a href='/play/1'>第101话</a><a href='/play/2'>第102话</a>",
            url: sourceSubject.url, rule: rule
        )
        app.onlineRules = [rule]
        app.sourceSelection = DirectSourceSelection(subject: subject, episode: first, startAt: nil)
        let asset = DirectResolvedAsset(mediaID: sourceEpisodes[0].id, url: URL(string: "https://cdn.example/one.m3u8")!, mediaType: "m3u8")
        app.presentDirectAsset(asset, selection: try XCTUnwrap(app.sourceSelection), source: rule,
                               sourceEpisode: sourceEpisodes[0], sourceSubject: sourceSubject,
                               provenance: .manual, rememberManual: true, manualEpisodes: sourceEpisodes)
        let memory = try XCTUnwrap(app.manualMemories[subject.id])
        XCTAssertEqual(memory.episodeIndex, 0)
        XCTAssertEqual(memory.playedAsSort, 1)
        XCTAssertEqual(AppModel(defaults: app.defaults).manualMemories[subject.id]?.episodeIndex, 0)

        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/show": return .init(data: Data("<a href='/play/1'>第101话</a><a href='/play/2'>第102话</a>".utf8), status: 200, url: request.url!)
            case "/play/2": return .init(data: Data("<video src='https://cdn.example/two.m3u8'></video>".utf8), status: 200, url: request.url!)
            default: return .init(data: Data((request.url!.path.hasSuffix(".ts") ? String(repeating: "synthetic-media-", count: 20) : "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST").utf8), status: 200, url: request.url!)
            }
        }
        app.playbackCoordinator = OnlinePlaybackCoordinator(client: .init(http: http))
        let nextSelection = DirectSourceSelection(subject: subject, episode: second, startAt: nil)
        app.sourceSelection = nextSelection
        let restored = try await app.restoreManualMemory(nextSelection)
        XCTAssertTrue(restored)
        XCTAssertEqual(app.pendingResolvedRoute?.episodeID, second.id)
        XCTAssertEqual(app.manualMemories[subject.id]?.episodeIndex, 1)
        XCTAssertEqual(app.manualMemories[subject.id]?.playedAsSort, 2)
    }
    func testManualSwitchResumesCurrentPositionOnlyWhenRequested() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":43,"type":2,"name":"Switch"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-200", bgmEpisodeId: 200, subjectID: subject.id, number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a"}}}}"#.utf8))
        let subjectInfo = OnlineSourceSubject(id: "subject", name: "Switch", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let sourceEpisode = OnlineSourceEpisode(id: "new-line", number: 1, title: "第1话", channel: "线路 1", url: URL(string: "https://source.example/play/1")!)
        let asset = DirectResolvedAsset(mediaID: sourceEpisode.id, url: URL(string: "https://cdn.example/new.m3u8")!, mediaType: "m3u8")

        var always = DirectSourceSelection(subject: subject, episode: episode, startAt: 120)
        always.previousSourceID = "old-line"
        always.resumePolicy = .always
        app.sourceSelection = always
        app.presentDirectAsset(asset, selection: always, source: rule, sourceEpisode: sourceEpisode, sourceSubject: subjectInfo)
        XCTAssertEqual(app.pendingResolvedRoute?.startAtSeconds, 120)

        var automatic = DirectSourceSelection(subject: subject, episode: episode, startAt: 120)
        automatic.previousSourceID = "old-line"
        automatic.resumePolicy = .automatic
        app.sourceSelection = automatic
        app.presentDirectAsset(asset, selection: automatic, source: rule, sourceEpisode: sourceEpisode, sourceSubject: subjectInfo)
        XCTAssertEqual(app.pendingResolvedRoute?.startAtSeconds, 120,
                       "An explicit resume position is honoured even on a different line; the player clamps it to the real media")

        var fromBeginning = DirectSourceSelection(subject: subject, episode: episode, startAt: 0)
        fromBeginning.previousSourceID = "old-line"
        fromBeginning.resumePolicy = .automatic
        app.sourceSelection = fromBeginning
        app.presentDirectAsset(asset, selection: fromBeginning, source: rule, sourceEpisode: sourceEpisode, sourceSubject: subjectInfo)
        XCTAssertEqual(app.pendingResolvedRoute?.startAtSeconds, 0,
                       "A source switch that did not ask to keep the position starts from zero")
    }
    func testAutomaticPlaybackPrefersManualMemoryOverSearch() async throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":44,"type":2,"name":"Memory"}"#.utf8)).subject()
        let first = Episode(id: "bgm-ep-300", bgmEpisodeId: 300, subjectID: subject.id, number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let second = Episode(id: "bgm-ep-301", bgmEpisodeId: 301, subjectID: subject.id, number: 2, sort: 2, title: "Two", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"},"matchVideo":{"matchVideoUrl":"(?<v>https://cdn\\.example/[^\" ]+)"}}}}"#.utf8))
        let subjectInfo = OnlineSourceSubject(id: "subject", name: "Memory", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let sourceEpisodes = try OnlineSourceClient.parseEpisodes(
            "<a href='/play/1'>第101话</a><a href='/play/2'>第102话</a>",
            url: subjectInfo.url, rule: rule
        )
        let memory = try XCTUnwrap(ManualSourceMemory.make(subjectID: subject.id, rule: rule, subject: subjectInfo,
                                                           episodes: sourceEpisodes, selected: sourceEpisodes[0], playedAsSort: 1))
        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/show": return .init(data: Data("<a href='/play/1'>第101话</a><a href='/play/2'>第102话</a>".utf8), status: 200, url: request.url!)
            case "/play/2": return .init(data: Data("<video src='https://cdn.example/two.m3u8'></video>".utf8), status: 200, url: request.url!)
            default: return .init(data: Data((request.url!.path.hasSuffix(".ts") ? String(repeating: "synthetic-media-", count: 20) : "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST").utf8), status: 200, url: request.url!)
            }
        }
        app.onlineRules = [rule]
        app.manualMemories[subject.id] = memory
        app.playbackCoordinator = OnlinePlaybackCoordinator(client: .init(http: http))
        let selection = DirectSourceSelection(subject: subject, episode: second, startAt: nil)
        app.sourceSelection = selection
        await app.automaticallyFindPlayback(selection)
        XCTAssertEqual(app.pendingResolvedRoute?.episodeID, second.id)
        XCTAssertEqual(app.manualMemories[subject.id]?.episodeIndex, 1)
        XCTAssertEqual(app.manualMemories[subject.id]?.playedAsSort, 2)
    }
    func testAutomaticSelectionDoesNotOverwriteManualMemory() async throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":45,"type":2,"name":"Keep"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-400", bgmEpisodeId: 400, subjectID: subject.id, number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"},"matchVideo":{"matchVideoUrl":"(?<v>https://cdn\\.example/[^\" ]+)"}}}}"#.utf8))
        let subjectInfo = OnlineSourceSubject(id: "subject", name: "Keep", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let sourceEpisode = OnlineSourceEpisode(id: "manual-line", number: 1, title: "第1话", channel: "线路 1", url: URL(string: "https://source.example/play/1")!)
        let memory = ManualSourceMemory(
            subjectID: subject.id, ruleID: rule.id, ruleHost: "source.example", ruleName: rule.name,
            subject: subjectInfo, channelIndex: 0, channelName: "线路 1", episodeIndex: 0,
            playedAsSort: 1, updatedAt: .now, consecutiveFailures: 0,
            unavailableUntil: Date().addingTimeInterval(600), revision: 7
        )
        app.onlineRules = [rule]
        app.manualMemories[subject.id] = memory
        let http = DirectHTTP { request, _ in
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/show'>Keep</a>"
            case "/show": text = "<a href='/play/1'>第1话</a>"
            case "/play/1": text = "<video src='https://cdn.example/auto.m3u8'></video>"
            case "/sample.ts": text = String(repeating: "synthetic-media-", count: 20)
            default: text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            }
            return .init(data: Data(text.utf8), status: 200, url: request.url!)
        }
        app.playbackCoordinator = OnlinePlaybackCoordinator(client: .init(http: http))
        let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: nil)
        app.sourceSelection = selection
        await app.automaticallyFindPlayback(selection)
        XCTAssertEqual(app.manualMemories[subject.id]?.revision, 7)
        XCTAssertEqual(app.manualMemories[subject.id]?.episodeIndex, 0)
        XCTAssertEqual(app.sourceBindings[episode.id]?.provenance, "auto")
    }

    func testProbableTitleIsNotAutoplayedAndRetainsManualCandidate() async throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":48,"type":2,"name":"Test"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-480", bgmEpisodeId: 480, subjectID: subject.id, number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}"#.utf8))
        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/search": return .init(data: Data("<a href='/show'>Test 2</a>".utf8), status: 200, url: request.url!)
            case "/show": return .init(data: Data("<a href='/play'>第1话</a>".utf8), status: 200, url: request.url!)
            default:
                XCTFail("probable candidate must not be resolved or played")
                throw DirectServiceError("unexpected")
            }
        }
        app.onlineRules = [rule]
        app.playbackCoordinator = OnlinePlaybackCoordinator(client: .init(http: http))
        let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: nil)
        app.sourceSelection = selection
        await app.automaticallyFindPlayback(selection)
        XCTAssertNil(app.pendingResolvedRoute)
        XCTAssertEqual(app.playbackMatches.count, 1)
        XCTAssertEqual(app.playbackMatches.first?.confidence, .probable)
        XCTAssertEqual(app.sourceSearchOutcome(for: rule.id, episodeID: episode.id)?.status, .nameNeedsConfirmation)
        XCTAssertTrue(app.automaticPlaybackError?.contains("请确认是哪部作品") == true)
        XCTAssertTrue(app.automaticPlaybackError?.contains("无准确匹配") == false)
    }

    func testInlineChoiceResolvesOnlyConfirmedEpisodeAndRejectsForeignWork() async throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":46,"type":2,"name":"Chosen"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-460", bgmEpisodeId: 460, subjectID: subject.id, number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        let work = OnlineSourceSubject(id: "confirmed-work", name: "Chosen season", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let item = OnlineSourceEpisode(id: "confirmed-101", number: 101, title: "第101话", channel: "线路 B", url: URL(string: "https://source.example/confirmed")!)
        app.onlineSource = OnlineSourceClient(http: DirectHTTP { request, _ in
            if request.url?.host == "cdn.example", ["/chosen.m3u8", "/sample.ts"].contains(request.url!.path) {
                return .init(data: Data((request.url!.path.hasSuffix(".ts") ? String(repeating: "synthetic-media-", count: 20) : "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST").utf8), status: 200, url: request.url!)
            }
            guard request.url?.path == "/confirmed" else { throw DirectServiceError("Unexpected request: no search or first-result fallback allowed") }
            return .init(data: Data("<video src='https://cdn.example/chosen.m3u8'></video>".utf8), status: 200, url: request.url!)
        })
        let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: 120, autoStart: false)
        let route = try await app.resolveInlineSource(selection: selection, rule: rule, startAt: 0,
            subject: work, sourceEpisode: item, confirmedEpisodes: [item])
        XCTAssertEqual(route.sourceID, item.id)
        XCTAssertEqual(route.startAtSeconds, 0)
        XCTAssertEqual(app.manualMemories[subject.id]?.playedAsSort, 1)
        XCTAssertEqual(app.sourceBindings[episode.id]?.episode.number, 101)
        XCTAssertNil(app.playerRoute)
        let presented = PlaybackRoute(subject: subject, episode: episode, sourceID: "previous", startAtSeconds: 0)
        app.playerRoute = presented
        app.activatePlaybackRoute(route)
        app.recordSourcePlayback(.init(sessionID: UUID(), startupSeconds: 1, playedSeconds: 40), route: route)
        XCTAssertEqual(app.sourceHealth[rule.id]?.successes, 1, "Inline source metrics follow the active item rather than the unchanged cover")
        app.recordPlayback(route: route, position: 15, duration: 1440)
        app.recordPlayback(route: presented, position: 900, duration: 1440)
        XCTAssertEqual(app.progress.position(for: episode.id)?.positionSeconds, 15)
        app.playerRoute = nil
        app.recordSourcePlayback(.init(sessionID: UUID(), startupSeconds: 1, playedSeconds: 40), route: route)
        XCTAssertEqual(app.sourceHealth[rule.id]?.successes, 1, "Dismissed sessions cannot write metrics")
        let revision = app.sourceBindings[episode.id]?.revision
        let foreign = OnlineSourceSubject(id: "foreign", name: "Other", url: work.url, sourceID: "other-rule")
        do {
            _ = try await app.resolveInlineSource(selection: selection, rule: rule, startAt: 120,
                subject: foreign, sourceEpisode: item, confirmedEpisodes: [item])
            XCTFail("Foreign source must fail before media request")
        } catch { }
        XCTAssertEqual(app.sourceBindings[episode.id]?.revision, revision)
        do {
            _ = try await app.resolveInlineSource(selection: selection, rule: rule, startAt: 120,
                subject: work, sourceEpisode: item, confirmedEpisodes: [])
            XCTFail("Unconfirmed episode must fail")
        } catch { }
        XCTAssertEqual(app.sourceBindings[episode.id]?.revision, revision)
    }

    func testSingleEpisodeResolveDoesNotOverwriteExistingMultiEpisodeManualMemory() async throws {
        let app = model()
        installPlayableMediaStub(app)
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":47,"type":2,"name":"PreserveMemory"}"#.utf8)).subject()
        let ep1 = Episode(id: "bgm-ep-470", bgmEpisodeId: 470, subjectID: subject.id, number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let ep2 = Episode(id: "bgm-ep-471", bgmEpisodeId: 471, subjectID: subject.id, number: 2, sort: 2, title: "Two", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        let work = OnlineSourceSubject(id: "preserve-work", name: "PreserveMemory", url: URL(string: "https://source.example/preserve")!, sourceID: rule.id)
        let item1 = OnlineSourceEpisode(id: "p-1", number: 1, title: "第1话", channel: "主线", url: URL(string: "https://source.example/p/1")!)
        let item2 = OnlineSourceEpisode(id: "p-2", number: 2, title: "第2话", channel: "主线", url: URL(string: "https://source.example/p/2")!)
        let item3 = OnlineSourceEpisode(id: "p-3", number: 3, title: "第3话", channel: "主线", url: URL(string: "https://source.example/p/3")!)

        // First resolve with full episode list creates multi-episode memory at index 0.
        _ = try await app.resolveInlineSource(
            selection: DirectSourceSelection(subject: subject, episode: ep1, startAt: 0, autoStart: false),
            rule: rule, startAt: 0, subject: work, sourceEpisode: item1,
            confirmedEpisodes: [item1, item2, item3]
        )
        let baseline = try XCTUnwrap(app.manualMemories[subject.id])
        XCTAssertEqual(baseline.playedAsSort, 1)
        XCTAssertEqual(baseline.episodeIndex, 0)

        // Simulating in-place next episode resolution with single confirmed episode [item2]
        // must preserve the existing series index/anchor instead of resetting episodeIndex to 0.
        _ = try await app.resolveInlineSource(
            selection: DirectSourceSelection(subject: subject, episode: ep2, startAt: 0, autoStart: false),
            rule: rule, startAt: 0, subject: work, sourceEpisode: item2,
            confirmedEpisodes: [item2]
        )
        XCTAssertEqual(app.manualMemories[subject.id]?.playedAsSort, baseline.playedAsSort)
        XCTAssertEqual(app.manualMemories[subject.id]?.episodeIndex, baseline.episodeIndex)
    }

    func testInlineSwitchDoesNotReuseAnotherWorksEpisodesOrPlaybackEvidence() async throws {
        let app = model()
        installPlayableMediaStub(app)
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":49,"type":2,"name":"Version switch"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-490", bgmEpisodeId: 490, subjectID: subject.id, number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Versions","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        let oldWork = OnlineSourceSubject(id: "old-work", name: "Original", url: URL(string: "https://source.example/old")!, sourceID: rule.id)
        let newWork = OnlineSourceSubject(id: "new-work", name: "Other version", url: URL(string: "https://source.example/new")!, sourceID: rule.id)
        let oldEpisode = OnlineSourceEpisode(id: "old-1", number: 1, title: "Original 1", channel: "CHS", url: URL(string: "https://source.example/old/1")!)
        let newEpisode = OnlineSourceEpisode(id: "new-1", number: 1, title: "Other 1", channel: "CHT", url: URL(string: "https://source.example/new/1")!)
        app.sourceAuditKey = subject.id + "|" + episode.id + "|1"
        app.episodeSourceChecks[rule.id] = .init(ruleID: rule.id, status: .played, probe: .init(height: 2160),
            candidate: .init(rule: rule, subject: oldWork, episode: oldEpisode), episodes: [oldEpisode])

        let route = try await app.resolveInlineSource(
            selection: .init(subject: subject, episode: episode, startAt: 0, autoStart: false),
            rule: rule, startAt: 0, subject: newWork, sourceEpisode: newEpisode, confirmedEpisodes: [newEpisode])
        let check = try XCTUnwrap(app.episodeSourceChecks[rule.id])
        XCTAssertEqual(check.candidate?.subject, newWork)
        XCTAssertEqual(check.episodes, [newEpisode], "Never attach another work's episode pages to this candidate")
        XCTAssertEqual(check.status, .sampled, "A bounded media sample is not native trial playback or real playback")
        XCTAssertNil(check.probe?.height, "This synthetic MP4 has no measured or declared resolution")

        app.playerRoute = route
        app.activatePlaybackRoute(route)
        app.recordSourcePlayback(.init(sessionID: UUID(), playedSeconds: 2, height: 720), route: route)
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.status, .played)
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.probe?.height, 720)
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.episodes, [newEpisode])

        // A different channel of the same work also needs its own playback evidence,
        // while the work's full, confirmed episode list remains reusable.
        let otherLine = OnlineSourceEpisode(id: "new-line-1", number: 1, title: "Other line 1", channel: "CHS", url: URL(string: "https://source.example/new/line/1")!)
        app.episodeSourceChecks[rule.id]?.episodes = [newEpisode, otherLine]
        _ = try await app.resolveInlineSource(
            selection: .init(subject: subject, episode: episode, startAt: 0, autoStart: false),
            rule: rule, startAt: 0, subject: newWork, sourceEpisode: otherLine, confirmedEpisodes: [otherLine])
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.episodes, [newEpisode, otherLine])
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.status, .sampled)
        XCTAssertNil(app.episodeSourceChecks[rule.id]?.probe?.height)
    }

    func testPlaybackReportRetainsOnlyEpisodesAndProbeForItsOwnResource() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":50,"type":2,"name":"Playback report"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-500", bgmEpisodeId: 500, subjectID: subject.id, number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Versions","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        let oldWork = OnlineSourceSubject(id: "old-work", name: "Original", url: URL(string: "https://source.example/old")!, sourceID: rule.id)
        let work = OnlineSourceSubject(id: "current-work", name: "Playing version", url: URL(string: "https://source.example/current")!, sourceID: rule.id)
        let oldEpisode = OnlineSourceEpisode(id: "old-1", number: 1, title: "Original 1", channel: "CHS", url: URL(string: "https://source.example/old/1")!)
        let item = OnlineSourceEpisode(id: "current-1", number: 1, title: "Playing 1", channel: "CHT", url: URL(string: "https://source.example/current/1")!)
        let next = OnlineSourceEpisode(id: "current-2", number: 2, title: "Playing 2", channel: "CHT", url: URL(string: "https://source.example/current/2")!)
        let verdict = SourceTitleVerdict(confidence: .definite, reasons: [], matchedName: work.name, pageSeasons: [], ownSeasons: [], pagePart: nil, ownPart: nil)
        let match = OnlinePlaybackMatch(rule: rule, subject: work, titleVerdict: verdict, episodeMapping: .init(), episodes: [item, next], searchKeyword: "Playback report", pageAttempted: true)
        let route = PlaybackRoute(subject: subject, episode: episode, sourceID: item.id, startAtSeconds: 0)
        app.playerRoute = route
        app.activatePlaybackRoute(route)
        app.sourceAuditKey = subject.id + "|" + episode.id + "|1"
        app.directPlaybackOrigins[route.id] = .init(rule: rule, episode: item,
            candidate: .init(rule: rule, subject: work, episode: item))
        // Simulate metadata being replaced by a concurrent audit / another choice.
        app.episodeSourceChecks[rule.id] = .init(ruleID: rule.id, status: .ready, probe: .init(height: 2160),
            candidate: .init(rule: rule, subject: oldWork, episode: oldEpisode), episodes: [oldEpisode], matches: [match])
        var health = SourceHealth()
        health.recordStage(.probe, success: true, probe: .init(height: 2160))
        app.sourceHealth[rule.id] = health
        let sessionID = UUID()
        app.recordSourcePlayback(.init(sessionID: sessionID, playedSeconds: 2), route: route)
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.episodes, [item, next])
        XCTAssertNil(app.episodeSourceChecks[rule.id]?.probe?.height, "Rule-wide history must not supply another resource's resolution")
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.matches.count, 1)

        app.recordSourcePlayback(.init(sessionID: sessionID, playedSeconds: 3, height: 720), route: route)
        app.recordSourcePlayback(.init(sessionID: sessionID, playedSeconds: 4), route: route)
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.probe?.height, 720, "Later reports without dimensions retain this resource's known resolution")

        app.episodeSourceChecks[rule.id] = nil
        app.recordSourcePlayback(.init(sessionID: sessionID, playedSeconds: 5), route: route)
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.episodes, [item], "The actual playing page remains selectable even without a retained work list")
    }

    func testInterruptedForcedAuditResumesDespiteAnOlderFreshCache() throws {
        let app = model()
        app.usesFixtures = false
        app.sourceAuditMayUseNetwork = false // No network work is needed to verify scheduling.
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Site","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        app.onlineRules = [rule]
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episode = try XCTUnwrap(app.episodes(for: subject).first)
        let key = subject.id + "|" + episode.id + "|" + episode.sort.formatted()
        let completed = SourceAuditCacheEntry(checks: [rule.id: .init(ruleID: rule.id, status: .ready)],
            date: .now, rulesSignature: app.sourceRulesSignature)
        app.sourceAuditCache[key] = completed
        app.sourceAuditKey = key
        app.episodeSourceChecks = [rule.id: .init(ruleID: rule.id, status: .checking)]
        app.sourceAuditRunning = true
        app.sourceAuditTask = Task { }

        app.pauseSourceAudit()
        XCTAssertEqual(app.sourceAuditKey, key)
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.status, .untested)
        app.startSourceAudit(subject: subject, episode: episode)
        XCTAssertTrue(app.sourceAuditRunning, "An interrupted forced refresh must not be suppressed by the previous completed scan's ten-minute cache")
        app.stopSourceAudit()

        // Merely opening controls after a completed scan must keep its cache fresh.
        app.sourceAuditCache[key] = completed
        app.sourceAuditKey = key
        app.episodeSourceChecks = completed.checks
        app.sourceAuditTask = Task { }
        app.pauseSourceAudit()
        app.startSourceAudit(subject: subject, episode: episode)
        XCTAssertFalse(app.sourceAuditRunning)
        XCTAssertEqual(app.sourceAuditCache[key]?.date, completed.date)
        app.stopSourceAudit()
    }

    func testNativeSourceMenuChecksPlayingResourceRatherThanOldBinding() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":47,"type":2,"name":"Menu test"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-470", bgmEpisodeId: 470, subjectID: subject.id, number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic menu source","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        let work = OnlineSourceSubject(id: "work", name: "Menu test", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let item = OnlineSourceEpisode(id: "line-B", number: 1, title: "第1话", channel: "B", url: URL(string: "https://source.example/play/1")!)
        app.onlineRules = [rule]
        app.sourceBindings[episode.id] = .init(ruleID: rule.id, subject: work, episode: item, bgmEpisodeID: 470, revision: 1)
        let sourceMenu = PlayerSourceMenu()
        func entry(playing: String) throws -> UIMenuElement {
            let menu = sourceMenu.menu(model: app, subject: subject, episode: episode,
                currentSourceID: playing, onResolved: { _ in })
            let group = try XCTUnwrap(menu.children.first as? UIMenu)
            return try XCTUnwrap(group.children.first)
        }
        let otherLine = try XCTUnwrap(try entry(playing: "line-A") as? UIMenu)
        XCTAssertNotEqual(otherLine.subtitle, "正在播放")
        let activeLine = try XCTUnwrap(try entry(playing: "line-B") as? UIMenu)
        XCTAssertEqual(activeLine.subtitle, "正在播放")
        app.setOnlineRule(rule.id, enabled: false)
        let disabledEntry = try XCTUnwrap(try entry(playing: "line-B") as? UIAction)
        XCTAssertTrue(disabledEntry.attributes.contains(.disabled))
        XCTAssertEqual(disabledEntry.subtitle, "已停用")
        app.setOnlineRule(rule.id, enabled: true)
        app.onlineSource = OnlineSourceClient(http: DirectHTTP { _, _ in
            throw DirectServiceError("Canceled lookup must not start a request")
        })
        XCTAssertTrue(try entry(playing: "line-B") is UIMenu)
        sourceMenu.openRuleForTesting(rule, model: app, subject: subject, episode: episode,
                                      currentSourceID: "line-B", onResolved: { _ in })
        XCTAssertEqual(sourceMenu.status, "正在查询所选片源…")
        sourceMenu.reset()
        XCTAssertNil(sourceMenu.status)
        let reset = sourceMenu.menu(model: app, subject: subject, episode: episode,
            currentSourceID: "line-B", onResolved: { _ in })
        XCTAssertEqual(reset.children.first?.title, "尚未检测（1）")
    }

    func testReadyAndPlayingSourcesStillOpenFineGrainedChannelAndWorkMenu() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":48,"type":2,"name":"Menu test"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-480", bgmEpisodeId: 480, subjectID: subject.id, number: 1, sort: 1, title: "One", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Multi-line source","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        let workCHS = OnlineSourceSubject(id: "work-chs", name: "Menu test", url: URL(string: "https://source.example/chs")!, sourceID: rule.id)
        let workCHT = OnlineSourceSubject(id: "work-cht", name: "Menu test 繁中", url: URL(string: "https://source.example/cht")!, sourceID: rule.id)
        let episodes: [OnlineSourceEpisode] = [
            .init(id: "chs-1", number: 1, title: "第1话", channel: "简中", url: URL(string: "https://source.example/chs/1")!, channelID: "chs"),
            .init(id: "chs-2", number: 2, title: "第2话", channel: "简中", url: URL(string: "https://source.example/chs/2")!, channelID: "chs"),
            .init(id: "cht-1", number: 1, title: "第1话", channel: "繁中", url: URL(string: "https://source.example/cht/1")!, channelID: "cht"),
            .init(id: "cht-2", number: 2, title: "第2话", channel: "繁中", url: URL(string: "https://source.example/cht/2")!, channelID: "cht"),
        ]
        let verdict = SourceTitleVerdict(confidence: .definite, reasons: ["一致"], matchedName: workCHS.name, pageSeasons: [], ownSeasons: [], pagePart: nil, ownPart: nil)
        let matches: [OnlinePlaybackMatch] = [
            .init(rule: rule, subject: workCHS, titleVerdict: verdict, episodeMapping: .init(), episodes: episodes, searchKeyword: "Menu test", pageAttempted: true),
            .init(rule: rule, subject: workCHT, titleVerdict: verdict, episodeMapping: .init(), episodes: [], searchKeyword: "Menu test", pageAttempted: false),
        ]
        app.onlineRules = [rule]
        app.sourceAuditKey = subject.id + "|" + episode.id + "|1"
        app.sourceBindings[episode.id] = .init(ruleID: rule.id, subject: workCHS, episode: episodes[0], bgmEpisodeID: 480, revision: 1)
        app.episodeSourceChecks[rule.id] = .init(
            ruleID: rule.id, status: .ready, probe: .init(height: 1080),
            candidate: .init(rule: rule, subject: workCHS, episode: episodes[0]),
            episodes: episodes, matches: matches
        )
        let route = PlaybackRoute(
            episodeID: episode.id, subjectID: subject.id, subjectTitle: subject.title,
            episodeNumber: 1, episodeTitle: episode.title, sourceID: "chs-1",
            sourceDisplayName: rule.name, startAtSeconds: 0, durationSeconds: 1440,
            mediaURL: URL(string: "https://cdn.example/1.m3u8")!
        )
        app.playerRoute = route
        app.activePlaybackRouteID = route.id
        app.directPlaybackOrigins[route.id] = .init(
            rule: rule, episode: episodes[0],
            candidate: .init(rule: rule, subject: workCHS, episode: episodes[0]),
            excludedCandidates: [], recoveryCount: 0
        )
        app.recordSourcePlayback(
            SourcePlaybackReport(sessionID: UUID(), startupSeconds: 0.4, playedSeconds: 2, height: 1080),
            route: route
        )
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.status, .played)
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.episodes.count, 4)
        XCTAssertEqual(app.episodeSourceChecks[rule.id]?.matches.count, 2)
        app.pauseSourceAudit()
        XCTAssertEqual(app.sourceCheck(for: rule, episode: episode).status, .played)

        let sourceMenu = PlayerSourceMenu()
        var resolvedCount = 0
        let root = sourceMenu.menu(
            model: app, subject: subject, episode: episode,
            currentSourceID: "chs-1",
            keepsMenuPresented: true,
            isCurrentPlaybackActive: { true },
            onResolved: { _ in resolvedCount += 1 }
        )
        let availableGroup = try XCTUnwrap(root.children.compactMap { $0 as? UIMenu }.first { $0.title == "本集可用（1）" })
        let sourceEntry = try XCTUnwrap(availableGroup.children.first as? UIMenu)
        XCTAssertEqual(sourceEntry.identifier, UIMenu.Identifier("doki.source.rule.\(rule.id)"))
        XCTAssertEqual(sourceEntry.subtitle, "正在播放")
        sourceMenu.openRuleForTesting(
            rule, model: app, subject: subject, episode: episode,
            currentSourceID: "chs-1",
            keepsMenuPresented: true,
            isCurrentPlaybackActive: { true },
            onResolved: { _ in resolvedCount += 1 }
        )
        XCTAssertEqual(resolvedCount, 0, "Selecting a ready/playing source must open its fine-grained menu rather than auto-switching")
        XCTAssertEqual(sourceMenu.status, "请在换源菜单中确认线路和集数")

        let rootAfterOpen = sourceMenu.menu(
            model: app, subject: subject, episode: episode,
            currentSourceID: "chs-1",
            keepsMenuPresented: true,
            isCurrentPlaybackActive: { true },
            onResolved: { _ in resolvedCount += 1 }
        )
        let detail = try XCTUnwrap(
            rootAfterOpen.children.compactMap { $0 as? UIMenu }.first { $0.title == "本集可用（1）" }?
                .children.compactMap { $0 as? UIMenu }.first { $0.identifier == UIMenu.Identifier("doki.source.rule.\(rule.id)") }
        )
        let quickSection = try XCTUnwrap(detail.children.compactMap { $0 as? UIMenu }.first { $0.title == "本集线路" })
        let quickTitles = quickSection.children.map(\.title)
        XCTAssertEqual(quickTitles, ["简中 · 第1话", "繁中 · 第1话"])
        XCTAssertEqual((quickSection.children.first as? UIAction)?.state, .on)
        XCTAssertEqual((quickSection.children.last as? UIAction)?.state, .off)
        let playingLine = try XCTUnwrap(quickSection.children.first as? UIAction)
        XCTAssertTrue(playingLine.attributes.contains(.disabled), "The playing line is informational, never an accidental restart")
        UIControl().sendAction(playingLine)
        XCTAssertEqual(sourceMenu.status, "请在换源菜单中确认线路和集数")
        XCTAssertEqual(resolvedCount, 0)
        let retryRoot = sourceMenu.menu(model: app, subject: subject, episode: episode,
            currentSourceID: "chs-1", keepsMenuPresented: true,
            isCurrentPlaybackActive: { false }, onResolved: { _ in })
        let retryDetail = try XCTUnwrap(
            retryRoot.children.compactMap { $0 as? UIMenu }.first { $0.title == "本集可用（1）" }?
                .children.compactMap { $0 as? UIMenu }.first { $0.identifier == UIMenu.Identifier("doki.source.rule.\(rule.id)") }
        )
        let retrySection = try XCTUnwrap(retryDetail.children.compactMap { $0 as? UIMenu }.first { $0.title == "本集线路" })
        XCTAssertFalse(try XCTUnwrap(retrySection.children.first as? UIAction).attributes.contains(.disabled),
                       "After playback failure the same line remains selectable for retry")
        let menuTitles = detail.children.compactMap { $0 as? UIMenu }.map(\.title)
        XCTAssertTrue(menuTitles.contains("简中（2 集）"))
        XCTAssertTrue(menuTitles.contains("繁中（2 集）"))

        let backToWorks = try XCTUnwrap(detail.children.compactMap { $0 as? UIAction }.first { $0.title == "返回作品" })
        UIControl().sendAction(backToWorks)
        let worksRoot = sourceMenu.menu(
            model: app, subject: subject, episode: episode,
            currentSourceID: "chs-1",
            keepsMenuPresented: true,
            isCurrentPlaybackActive: { true },
            onResolved: { _ in }
        )
        let worksMenu = try XCTUnwrap(
            worksRoot.children.compactMap { $0 as? UIMenu }.first { $0.title == "本集可用（1）" }?
                .children.compactMap { $0 as? UIMenu }.first { $0.identifier == UIMenu.Identifier("doki.source.rule.\(rule.id)") }
        )
        let workGroup = try XCTUnwrap(worksMenu.children.compactMap { $0 as? UIMenu }.first { $0.title == "选择作品" })
        XCTAssertEqual(workGroup.children.map(\.title), ["Menu test", "Menu test 繁中"])
        XCTAssertTrue(workGroup.children.allSatisfy { $0 is UIMenu },
                      "Each work entry must be a nested UIMenu so Back pops to the work list")
        XCTAssertNil(worksMenu.children.first { $0.title == "返回片源" },
                     "Nested rule UIMenu must rely on native Back instead of a manual back action")
    }

    func testMediaProxyBindsLoopbackOnTVOS() throws {
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "https://example.com/master.m3u8")!,
            headers: ["Referer": "https://source.example/"],
            validateHost: { _ in }
        )
        defer { proxy.stop() }
        XCTAssertEqual(proxy.localURL.host, "127.0.0.1")
        XCTAssertTrue(proxy.localURL.absoluteString.contains("/s/"))
    }
    func testExplicitFollowStatesPersistForRealCatalog() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"Self-made"}"#.utf8)).subject()
        app.catalogSubjects[subject.id] = subject
        for state in Subject.FollowState.allCases {
            app.setFollowState(subject, state: state)
            XCTAssertEqual(app.subject(id: subject.id)?.followState, state)
            XCTAssertEqual(app.followOverrides[subject.id], state)
            let saved = try XCTUnwrap(app.contentStore.read("catalog"))
            let snapshot = try JSONDecoder().decode(CatalogSnapshot.self, from: saved)
            XCTAssertEqual(snapshot.subjects[subject.id]?.followState, state)
        }
    }
    func testLiveSubjectRecommendations() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in public recommendation protocol")
        let model = model(); model.hubURLString = ""
        let page = try await model.catalogClient.recommendations(1424)
        XCTAssertGreaterThan(page.total, 0)
        XCTAssertFalse(page.data.isEmpty)
        print("LIVE_RECOMMENDATIONS total=\(page.total) ids=\(page.data.map { $0.subject.id })")
    }
    func testRelatedShelvesExcludeSeriesFromRecommendationsAndStayWithReadSource() throws {
        let model = model()
        let root = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"self-made"}"#.utf8)).subject()
        let page = try JSONDecoder().decode(CatalogRecommendationPage.self, from: Data(#"{"total":2,"data":[{"subject":{"id":43,"type":2,"name":"sequel"}},{"subject":{"id":44,"type":2,"name":"recommendation"}}]}"#.utf8))
        model.catalogSubjects[root.id] = root
        for item in page.data { let value = item.subject.catalogSubject.subject(); model.catalogSubjects[value.id] = value }
        var series = CatalogSeriesCursor(rootID: 42)
        let links = try JSONDecoder().decode([CatalogRelation].self, from: Data(#"[{"id":43,"type":2,"name":"sequel","relation":"续集"}]"#.utf8))
        series.accept(42, safe: true, relations: links); series.accept(43, safe: true, relations: [])
        var feed = CatalogRecommendationFeed(); feed.accept(page, at: 0, excluding: 42)
        model.subjectSeries[root.id] = series; model.subjectRecommendations[root.id] = feed
        model.relatedSources[root.id] = model.catalogReadIdentity
        XCTAssertEqual(Set(model.series(for: root.id).map(\.bgmSubjectId)), [42,43])
        XCTAssertEqual(model.recommendations(for: root.id).map(\.bgmSubjectId), [44])
        model.hubURLString = "http://127.0.0.1:18081"
        XCTAssertTrue(model.series(for: root.id).isEmpty)
        XCTAssertTrue(model.recommendations(for: root.id).isEmpty)
    }
    func testSubjectCommentsStayWithTheirReadSource() {
        let model = model()
        model.hubURLString = "http://127.0.0.1:18080"
        let item = CatalogComment(id: 1, user: .init(username: "self-made", nickname: "自造"), rate: 0, comment: "Self-made", updatedAt: 1)
        var feed = CatalogCommentFeed(); feed.accept(.init(total: 1, data: [item]), at: 0)
        model.subjectComments["bgm-42"] = feed
        model.commentSources["bgm-42"] = model.catalogReadIdentity
        XCTAssertEqual(model.comments(for: "bgm-42").first?.id, 1)
        model.hubURLString = "http://127.0.0.1:18081"
        XCTAssertTrue(model.comments(for: "bgm-42").isEmpty)
    }
    func testDirectEpisodeStillsRejectLegacyHubAndRemainAvailableWithoutServer() throws {
        let model = model()
        let first = try XCTUnwrap(URL(string: "http://127.0.0.1:18080"))
        let legacy = try XCTUnwrap(URL(string: "/v1/artwork/tmdb-still/SelfMade.jpg", relativeTo: first)?.absoluteURL)
        model.episodeStills["bgm-42"] = EpisodeStillSnapshot(hubURL: first, images: [101: legacy])
        XCTAssertNil(model.episodeStillURL(subjectID: "bgm-42", episodeID: 101))
        let origin = try XCTUnwrap(URL(string: "https://image.tmdb.org"))
        let image = try XCTUnwrap(URL(string: "https://image.tmdb.org/t/p/w500/SelfMade.jpg"))
        model.episodeStills["bgm-42"] = EpisodeStillSnapshot(hubURL: origin, images: [101: image])
        XCTAssertEqual(model.episodeStillURL(subjectID: "bgm-42", episodeID: 101), image)
        model.hubURLString = first.absoluteString
        XCTAssertNil(model.configuredHubURL)
        XCTAssertEqual(model.episodeStillURL(subjectID: "bgm-42", episodeID: 101), image)
    }
    func testEpisodeStillsRestoreFromDiskWithoutServer() {
        let model = model()
        let stored: [Int: String] = [
            101: "https://image.tmdb.org/t/p/w500/SelfMade.jpg",
            102: "https://example.invalid/SelfMade.jpg",
            103: "https://image.tmdb.org/t/p/w780/NewStill.jpg"
        ]
        model.contentStore.write(stored, key: "episode-stills-bgm-42")
        model.restoreEpisodeStills("bgm-42")
        XCTAssertEqual(model.episodeStillURL(subjectID: "bgm-42", episodeID: 101)?.absoluteString,
                       "https://image.tmdb.org/t/p/w500/SelfMade.jpg")
        // Legacy w780 disk entries are rewritten onto the shared card size.
        XCTAssertEqual(model.episodeStillURL(subjectID: "bgm-42", episodeID: 103)?.absoluteString,
                       "https://image.tmdb.org/t/p/w500/NewStill.jpg")
        XCTAssertNil(model.episodeStillURL(subjectID: "bgm-42", episodeID: 102))
    }
    func testEpisodeStillRecordRestoreAndLanguageChangeForcesRefetchGate() {
        let model = model()
        XCTAssertTrue(model.tmdbLanguageFollowsSystem)
        XCTAssertEqual(model.tmdbLanguage, TMDBLanguage.fromLocale())
        let record = EpisodeStillRecord(
            language: TMDBLanguage.fromLocale(),
            mapRef: "tv/1\t1:S1E1",
            images: [
                101: "https://image.tmdb.org/t/p/w500/SelfMade.jpg",
                102: "https://image.tmdb.org/t/p/w780/Legacy.jpg"
            ],
            newestAirDate: "2026-01-01",
            subjectOverview: "TMDB 季简介"
        )
        model.contentStore.write(record, key: "episode-stills-bgm-42")
        model.restoreEpisodeStills("bgm-42")
        XCTAssertEqual(model.episodeStillURL(subjectID: "bgm-42", episodeID: 101)?.absoluteString,
                       "https://image.tmdb.org/t/p/w500/SelfMade.jpg")
        XCTAssertEqual(model.episodeStillURL(subjectID: "bgm-42", episodeID: 102)?.absoluteString,
                       "https://image.tmdb.org/t/p/w500/Legacy.jpg")
        XCTAssertEqual(model.episodeStillRecords["bgm-42"]?.subjectOverview, "TMDB 季简介")
        XCTAssertEqual(model.tmdbOverviewBySubject["bgm-42"], "TMDB 季简介")
        XCTAssertTrue(model.episodeStillRecords["bgm-42"]?.matches(
            language: model.tmdbLanguage, mapRef: "tv/1\t1:S1E1") == true)
        let before = model.serviceConfigurationRevision
        model.tmdbLanguage = "en-US"
        XCTAssertFalse(model.tmdbLanguageFollowsSystem)
        XCTAssertEqual(model.tmdbLanguage, "en-US")
        XCTAssertEqual(model.tmdbLanguageTitle, "English")
        XCTAssertTrue(model.episodeStills.isEmpty)
        XCTAssertTrue(model.episodeStillRecords.isEmpty)
        XCTAssertTrue(model.tmdbOverviewBySubject.isEmpty)
        XCTAssertEqual(model.serviceConfigurationRevision, before + 1)
        model.restoreEpisodeStills("bgm-42")
        XCTAssertEqual(model.episodeStillURL(subjectID: "bgm-42", episodeID: 101)?.absoluteString,
                       "https://image.tmdb.org/t/p/w500/SelfMade.jpg")
        XCTAssertFalse(model.episodeStillRecords["bgm-42"]?.matches(
            language: model.tmdbLanguage, mapRef: "tv/1\t1:S1E1") == true)
        model.tmdbLanguage = "system"
        XCTAssertTrue(model.tmdbLanguageFollowsSystem)
        XCTAssertEqual(model.tmdbLanguage, TMDBLanguage.fromLocale())
    }
    func testDisplaySynopsisFallsBackToPublishedTMDBOverview() throws {
        let model = model()
        let empty = Subject(
            id: "bgm-999", bgmSubjectId: 999, title: "空简介", originalTitle: "Empty",
            tagline: "", synopsis: "暂无简介", year: 2026, season: "冬", genres: ["科幻"],
            posterAsset: nil, backdropAsset: nil, accentHex: "#888888", rating: 7.5,
            totalEpisodes: 13, weekday: 2, broadcastTime: "00:00",
            followState: .watching, updateState: .available, isSeasonPick: false
        )
        let filled = Subject(
            id: "bgm-998", bgmSubjectId: 998, title: "有简介", originalTitle: "Filled",
            tagline: "", synopsis: "Bangumi 正文简介", year: 2026, season: "冬", genres: ["科幻"],
            posterAsset: nil, backdropAsset: nil, accentHex: "#888888", rating: 8.0,
            totalEpisodes: 12, weekday: 3, broadcastTime: "00:00",
            followState: .watching, updateState: .available, isSeasonPick: false
        )
        XCTAssertEqual(model.displaySynopsis(for: empty), "暂无简介")
        model.publishTMDBOverview(
            from: EpisodeStillRecord(language: "zh-CN", images: [:], subjectOverview: "TMDB 备用简介"),
            subjectID: empty.id
        )
        XCTAssertEqual(model.displaySynopsis(for: empty), "TMDB 备用简介")
        model.publishTMDBOverview(
            from: EpisodeStillRecord(language: "zh-CN", images: [:], subjectOverview: "不应覆盖 Bangumi"),
            subjectID: filled.id
        )
        XCTAssertEqual(model.displaySynopsis(for: filled), "Bangumi 正文简介")
    }

    func testDisplaySynopsisPrefersChineseTMDBOverJapaneseBangumi() throws {
        let model = model()
        let japanese = Subject(
            id: "bgm-997", bgmSubjectId: 997, title: "药屋少女的呢喃 第三季",
            originalTitle: "薬屋のひとりごと 第3期",
            tagline: "", synopsis: "猫猫は花街の薬師としての日常へと戻っていた。",
            year: 2026, season: "冬", genres: ["剧情"],
            posterAsset: nil, backdropAsset: nil, accentHex: "#888888", rating: 7.3,
            totalEpisodes: 12, weekday: 4, broadcastTime: "00:00",
            followState: .watching, updateState: .available, isSeasonPick: false
        )
        let seasonZh = "叛乱平息后，猫猫回到花街药师的日常，却因一顿早饭察觉违和。"
        let showZh = "花街出身的药师少女猫猫被拐入后宫做下人。"
        XCTAssertEqual(model.displaySynopsis(for: japanese), japanese.synopsis)
        // Whole-show Chinese falls back over Japanese Bangumi when no season overview exists.
        model.publishTMDBOverview(
            from: EpisodeStillRecord(language: "zh-CN", images: [:], showOverview: showZh),
            subjectID: japanese.id
        )
        XCTAssertEqual(model.displaySynopsis(for: japanese), showZh)
        // Movie / S1 where subjectOverview equals showOverview also replaces Japanese Bangumi.
        model.publishTMDBOverview(
            from: EpisodeStillRecord(
                language: "zh-CN", images: [:],
                showOverview: showZh, subjectOverview: showZh
            ),
            subjectID: japanese.id
        )
        XCTAssertEqual(model.displaySynopsis(for: japanese), showZh)
        // Season-specific Chinese still takes priority over whole-show Chinese.
        model.publishTMDBOverview(
            from: EpisodeStillRecord(
                language: "zh-CN", images: [:],
                showOverview: showZh, subjectOverview: seasonZh
            ),
            subjectID: japanese.id
        )
        XCTAssertEqual(model.displaySynopsis(for: japanese), seasonZh)
        // English-only TMDB overview must not replace Japanese Bangumi.
        model.tmdbSeasonOverviewBySubject[japanese.id] = "Maomao returns to everyday life."
        model.tmdbShowOverviewBySubject[japanese.id] = "Maomao is kidnapped into the inner palace."
        model.tmdbOverviewBySubject[japanese.id] = "Maomao returns to everyday life."
        XCTAssertEqual(model.displaySynopsis(for: japanese), japanese.synopsis)
    }

    func testTMDBTaglinePublishRestoreAndLanguageReset() {
        let model = model()
        let subject = Subject(
            id: "bgm-555", bgmSubjectId: 555, title: "秒速五厘米",
            originalTitle: "秒速5センチメートル", tagline: "2007-03-03 · 剧场版",
            synopsis: "故事简介", year: 2007, season: "剧场版", genres: ["爱情", "动画"],
            posterAsset: nil, backdropAsset: nil, accentHex: "#62A9DC", rating: 8.3,
            totalEpisodes: 1, weekday: 0, broadcastTime: "00:00",
            followState: .completed, updateState: .available, isSeasonPick: false
        )
        XCTAssertNil(model.displayTagline(for: subject))

        let record = EpisodeStillRecord(
            language: TMDBLanguage.fromLocale(),
            mapRef: "movie/38142\t",
            images: [:],
            tagline: "我该用怎样的速度，才能与你相遇？"
        )
        model.contentStore.write(record, key: "episode-stills-\(subject.id)")
        model.restoreEpisodeStills(subject.id)
        XCTAssertEqual(model.displayTagline(for: subject), "我该用怎样的速度，才能与你相遇？")
        XCTAssertEqual(model.tmdbTaglineBySubject[subject.id], "我该用怎样的速度，才能与你相遇？")

        // Refreshed v3 record with nil tagline clears the published tagline.
        model.publishTMDBOverview(
            from: EpisodeStillRecord(language: TMDBLanguage.fromLocale(), images: [:], tagline: nil),
            subjectID: subject.id
        )
        XCTAssertNil(model.tmdbTaglineBySubject[subject.id])

        // Re-seed and verify language change clears tagline cache alongside overview cache.
        model.publishTMDBOverview(from: record, subjectID: subject.id)
        XCTAssertEqual(model.tmdbTaglineBySubject[subject.id], "我该用怎样的速度，才能与你相遇？")
        model.tmdbLanguage = "en-US"
        XCTAssertTrue(model.tmdbTaglineBySubject.isEmpty)
        model.tmdbLanguage = "system"
    }

    @MainActor
    func testTVDetailAboutAndReadingSheetRenderWithAndWithoutTagline() async throws {
        let model = model()
        let subject = try XCTUnwrap(model.library.subjects.first)
        let size = CGSize(width: 1920, height: 420)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first

        func capture(_ name: String, scheme: ColorScheme, root: AnyView, renderSize: CGSize = size) async throws {
            let host = UIHostingController(rootView: root.environment(\.colorScheme, scheme))
            host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(origin: .zero, size: renderSize))
            window.frame = CGRect(origin: .zero, size: renderSize)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.frame = CGRect(origin: .zero, size: renderSize)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(180))
            let renderer = UIGraphicsImageRenderer(size: renderSize)
            let image = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: renderSize), afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(image.pngData())
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        let withTagline = DetailAboutView(
            subject: subject,
            synopsis: "如果，樱花掉落的速度是每秒5厘米，那么两颗心需要多久才能靠近？少年时贵树与明理相会于大雪之中。",
            tagline: "我该用怎样的速度，才能与你相遇？"
        )
        .frame(width: 1920, height: 280)
        .background(Color.black.opacity(0.001))

        let withoutTagline = DetailAboutView(
            subject: subject,
            synopsis: "如果，樱花掉落的速度是每秒5厘米，那么两颗心需要多久才能靠近？少年时贵树与明理相会于大雪之中。",
            tagline: nil
        )
        .frame(width: 1920, height: 280)

        try await capture("tv-detail-about-tagline-dark", scheme: .dark, root: AnyView(withTagline.background(Color(dokiHex: "151922"))))
        try await capture("tv-detail-about-tagline-light", scheme: .light, root: AnyView(withTagline.background(Color(dokiHex: "F3F4F8"))))
        try await capture("tv-detail-about-no-tagline-dark", scheme: .dark, root: AnyView(withoutTagline.background(Color(dokiHex: "151922"))))
        let sheet = DetailReadingSheet(
            subject: subject,
            episode: nil,
            content: .synopsis,
            synopsisOverride: "如果，樱花掉落的速度是每秒5厘米，那么两颗心需要多久才能靠近？",
            taglineOverride: "我该用怎样的速度，才能与你相遇？"
        )
        try await capture("tv-detail-reading-tagline-dark", scheme: .dark, root: AnyView(sheet), renderSize: CGSize(width: 1280, height: 720))
    }

    func testResolveCatalogEpisodesReusesInMemoryListWithoutNetwork() async throws {
        let model = model()
        let episode = Episode(
            id: "bgm-ep-101", bgmEpisodeId: 101, subjectID: "bgm-42", number: 1, sort: 1,
            title: "Cached", synopsis: "", durationSeconds: 1_440, airDate: nil, availability: .unavailable
        )
        model.catalogEpisodes["bgm-42"] = [episode]
        let resolved = try await model.resolveCatalogEpisodes(subjectID: "bgm-42", bangumiID: 42)
        XCTAssertEqual(resolved.map(\.id), [101])
        XCTAssertEqual(resolved.first?.sort, 1)
        XCTAssertEqual(
            resolved.first?.episode(subjectID: "bgm-42").durationSeconds,
            1_440,
            "The cache round-trip must not erase the episode duration"
        )
        XCTAssertNil(model.episodeListTasks["bgm-42"])
    }

    func testRestoreCatalogDropsLegacyZeroDurationEpisodeLists() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":43,"type":2,"name":"Legacy"}"#.utf8)).subject()
        let zero = Episode(
            id: "bgm-ep-430", bgmEpisodeId: 430, subjectID: subject.id, number: 1, sort: 1,
            title: "Zero", synopsis: "", durationSeconds: 0, airDate: nil, availability: .unavailable
        )
        let legacy = CatalogSnapshot(
            subjects: [subject.id: subject], picks: [], days: [:],
            resumeEpisodes: [subject.id: [zero]], schemaVersion: 1
        )
        app.contentStore.writeSync(legacy, key: "catalog")
        app.restoreCatalog()
        XCTAssertNil(app.catalogEpisodes[subject.id], "Legacy zero-duration lists are refetched once")

        let valid = Episode(
            id: "bgm-ep-431", bgmEpisodeId: 431, subjectID: subject.id, number: 1, sort: 1,
            title: "Valid", synopsis: "", durationSeconds: 1_440, airDate: nil, availability: .unavailable
        )
        let current = CatalogSnapshot(
            subjects: [subject.id: subject], picks: [], days: [:],
            resumeEpisodes: [subject.id: [valid]], schemaVersion: 2
        )
        app.contentStore.writeSync(current, key: "catalog")
        app.restoreCatalog()
        XCTAssertEqual(app.catalogEpisodes[subject.id]?.first?.durationSeconds, 1_440)
    }
    func testHomepageTrendingCacheRejectsLegacyHeatButRetainsNewSource() throws {
        let model = model()
        let subject = try XCTUnwrap(model.library.subjects.first)
        let legacy = CatalogSnapshot(subjects: [subject.id: subject], picks: [subject.id], days: [:], popular: [subject.id])
        model.defaults.set(try JSONEncoder().encode(legacy), forKey: "doki.catalog.snapshot.v1")
        model.restoreCatalog()
        XCTAssertEqual(model.catalogPicks, [subject.id])
        XCTAssertTrue(model.catalogPopular.isEmpty)
        model.catalogPopular = [subject.id]
        model.persistCatalog()
        model.catalogPopular = []
        model.restoreCatalog()
        XCTAssertEqual(model.catalogPopular, [subject.id])
    }

    func testDiscoveryRefreshDefersReplacementUntilHeroAndPersistsNewSnapshot() throws {
        let model = model()
        let old = DiscoveryShelf(kind: .classics, title: "Old", day: "2026-11-01", picks: [])
        let new = DiscoveryShelf(kind: .classics, title: "New", day: "2026-11-02", picks: [])
        model.discoveryShelves = [old]
        model.discoverBrowsingShelf = true
        model.publishDiscovery([new])
        XCTAssertEqual(model.discoveryShelves.first?.title, "Old")
        model.persistDiscovery()
        let stored = try JSONDecoder().decode(DiscoverySnapshot.self, from: XCTUnwrap(model.contentStore.read("discovery")))
        XCTAssertEqual(stored.shelves.first?.title, "New")
        model.applyPendingDiscovery()
        XCTAssertEqual(model.discoveryShelves.first?.title, "Old")
        model.discoverBrowsingShelf = false
        model.applyPendingDiscovery()
        XCTAssertEqual(model.discoveryShelves.first?.title, "New")
        XCTAssertNil(model.pendingDiscoveryShelves)
    }

    func testDiscoveryCacheRetainsSubjectsOutsideSeasonAcrossRestart() throws {
        let model = model()
        let subject = try XCTUnwrap(model.library.subjects.last)
        model.catalogSubjects = [subject.id: subject]
        model.discoveryShelves = [DiscoveryShelf(kind: .classics, title: "Classic", day: "2026-11-02", picks: [DiscoveryPick(subjectID: subject.id, reason: "Self-made", family: 42)])]
        model.persistDiscovery(); model.persistCatalog()
        model.catalogSubjects = [:]; model.discoveryShelves = []
        model.restoreCatalog(); model.restoreDiscovery()
        XCTAssertEqual(model.subject(id: subject.id)?.title, subject.title)
        XCTAssertEqual(model.discoveryShelves.first?.picks.first?.id, subject.id)
    }

    func testPersonalInterestProfileUsesDoneNotUnratedWatching() throws {
        let model = model()
        let watching = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":1,"type":2,"name":"Watching","date":"2026-10-01","rating":{"score":8,"total":5000},"tags":[{"name":"日常"}]}"#.utf8)).subject()
        let done = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":2,"type":2,"name":"Done","date":"2026-10-01","rating":{"score":8,"total":5000},"tags":[{"name":"治愈"}]}"#.utf8)).subject()
        let loved = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":3,"type":2,"name":"Loved","date":"2026-10-01","rating":{"score":9,"total":8000},"tags":[{"name":"日常"}]}"#.utf8)).subject()
        model.catalogSubjects = [watching.id: watching, done.id: done, loved.id: loved]
        model.accountCollectionTypes = [watching.id: 3, done.id: 2, loved.id: 2]
        model.accountCollectionRates = [loved.id: 9]
        let profile = model.personalInterestProfile()
        XCTAssertEqual(profile.seeds.map(\.subjectID), [loved.id, done.id])
        XCTAssertTrue(profile.seeds.first?.explicitlyLiked == true)
        XCTAssertFalse(profile.seeds.contains { $0.subjectID == watching.id })
    }

    func testPersonalInterestProfilePrefersFullCollectionTags() throws {
        let model = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":9,"type":2,"name":"Tagged","name_cn":"标签丰富","date":"2026-10-01","rating":{"score":8,"total":5000},"tags":[{"name":"漫画改"}]}"#.utf8)).subject()
        model.catalogSubjects = [subject.id: subject]
        model.accountCollectionTypes = [subject.id: 2]
        model.accountCollectionRates = [subject.id: 9]
        model.accountCollectionTags = [subject.id: ["日常", "校园", "治愈", "2022年", "漫画改"]]
        let profile = model.personalInterestProfile()
        let liked = Set(profile.likedTags.map(\.name))
        let search = Set(profile.tags.map(\.name))
        XCTAssertTrue(liked.contains("日常") || search.contains("日常"))
        XCTAssertTrue(liked.contains("校园") || search.contains("校园"))
        // likedTags never treat source tags as taste; search tags may keep them for queries.
        XCTAssertFalse(liked.contains("漫画改"))
        XCTAssertFalse(liked.contains("2022年"))
        XCTAssertFalse(search.contains("2022年"))
        XCTAssertEqual(PersonalDiscovery.seriesKey("冰菓 第二季"), PersonalDiscovery.seriesKey("冰菓"))
        model.accountCollectionTypes["bgm-99"] = 2
        model.catalogSubjects["bgm-99"] = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":99,"type":2,"name":"Hyouka S2","name_cn":"冰菓 第二季","date":"2013-01-01"}"#.utf8)).subject()
        XCTAssertTrue(model.personalOwnedSeriesKeys().contains(PersonalDiscovery.seriesKey("冰菓")))
    }

    func testPersonalDiscoveryClearsShelfWhenSeedsDisappear() async {
        let model = model()
        model.usesFixtures = false
        model.discoveryShelves = [
            DiscoveryShelf(kind: .seedForYou, title: "因为你喜欢《X》", day: DiscoveryPolicy.day(.now),
                           picks: (1...4).map { DiscoveryPick(subjectID: "bgm-\($0)", reason: "相关", family: $0) }),
            DiscoveryShelf(kind: .forYouHighRated, title: "符合你口味的高分动画", day: DiscoveryPolicy.day(.now),
                           picks: (5...8).map { DiscoveryPick(subjectID: "bgm-\($0)", reason: "口味", family: $0) }),
            DiscoveryShelf(kind: .classics, title: "经典补番", day: "2026-11-01", picks: [])
        ]
        model.personalDiscoveryFingerprint = "stale"
        await model.refreshPersonalDiscovery(force: true)
        XCTAssertNil(model.discoveryShelves.first { $0.kind == .seedForYou })
        XCTAssertNil(model.discoveryShelves.first { $0.kind == .forYouHighRated })
        XCTAssertEqual(model.discoveryShelves.first { $0.kind == .classics }?.title, "经典补番")
    }

    func testContinueWatchingUsesRecordedDurationWhenCatalogDurationIsZero() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"Self-made","date":"2026-10-01"}"#.utf8)).subject()
        let episode = Episode(
            id: "bgm-ep-100", bgmEpisodeId: 100, subjectID: subject.id, number: 1, sort: 1,
            title: "Self-made", synopsis: "", durationSeconds: 0, airDate: nil, availability: .unavailable
        )
        app.catalogSubjects[subject.id] = subject
        app.catalogEpisodes[subject.id] = [episode]
        app.progress.record(
            subjectID: subject.id,
            episodeID: episode.id,
            positionSeconds: 300,
            durationSeconds: 1_440
        )

        let item = try XCTUnwrap(app.continueWatching.first)
        XCTAssertEqual(item.durationSeconds, 1_440)
        XCTAssertEqual(item.remainingText, "剩 19 分钟")
        XCTAssertEqual(item.fraction, 300.0 / 1_440.0, accuracy: 0.0001)
    }

    func testAnonymousContinueWatchingRetainsEpisodeMetadataAndHonorsManualWatched() throws {
        let model = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"Self-made","date":"2026-10-01"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-100", bgmEpisodeId: 100, subjectID: subject.id, number: 1, sort: 1, title: "Self-made", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .unavailable)
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [episode]
        model.progress.record(subjectID: subject.id, episodeID: episode.id, positionSeconds: 300, durationSeconds: 1440)
        model.persistCatalog()
        model.catalogDB.flush()
        model.catalogSubjects = [:]; model.catalogEpisodes = [:]
        model.restoreCatalog()
        XCTAssertEqual(model.continueWatching.first?.episode.id, episode.id)
        model.manualWatchOverrides[episode.id] = true
        XCTAssertTrue(model.continueWatching.isEmpty)
    }

    func testDiscoveryOfflineRefreshPreservesOldShelfAndOffersRetry() async {
        let model = model()
        model.usesFixtures = false
        let old = DiscoveryShelf(kind: .classics, title: "Cached classics", day: "2026-11-01", picks: [])
        model.discoveryShelves = [old]
        let policy = BangumiRoutePolicy(configuration: .init(mode: .official), transport: OfflineDiscoveryTransport())
        model.cachedCatalogClient = ("direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)", CatalogClient(routePolicy: policy, cacheIdentity: UUID().uuidString))
        await model.refreshDiscovery(force: true)
        XCTAssertEqual(model.discoveryShelves.first?.title, "Cached classics")
        XCTAssertNotNil(model.discoveryError)
        XCTAssertFalse(model.discoveryLoading)
    }

    func testPopularRefreshPublishesBeforeArtworkPreheat() async {
        let app = model()
        app.usesFixtures = false
        app.hubURLString = ""
        defer { app.contentStore.clear() }
        let transport = PopularColdStartTransport()
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        )
        await app.refreshResource(.popular, force: true)
        XCTAssertFalse(app.catalogPopular.isEmpty, "Popular IDs must publish without waiting for poster preheat")
        XCTAssertFalse(app.isResourceRefreshing(.popular))
        XCTAssertNil(app.popularError)
    }

    func testPopularLeadPaintsBeforeDetailsAndDoesNotReplaceTheSnapshot() async throws {
        let app = model()
        app.usesFixtures = false
        app.hubURLString = ""
        defer { app.contentStore.clear() }
        let transport = PopularColdStartTransport(holdDetails: true)
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        )
        let refresh = Task { await app.refreshResource(.popular, force: true) }
        for _ in 0..<100 where app.catalogPopular.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(app.catalogPopular, ["bgm-501"])
        XCTAssertEqual(app.popularSubjects.first?.title, "首屏条目")
        XCTAssertTrue(app.isResourceRefreshing(.popular))
        app.persistCatalog()
        XCTAssertFalse(String(decoding: app.contentStore.read("catalog") ?? Data(), as: UTF8.self).contains("\"popular\":[\"bgm-501\"]"))
        await transport.releaseDetails()
        await refresh.value
        XCTAssertEqual(app.catalogPopular, ["bgm-501", "bgm-502"])
        XCTAssertEqual(app.popularSubjects.first?.originalTitle, "Cold 501")
    }

    func testDiscoveryPublishesFirstBatchOnEmptyWall() async throws {
        let app = model()
        app.usesFixtures = false
        app.hubURLString = ""
        app.discoveryShelves = []
        defer { app.contentStore.clear() }
        let transport = IncrementalDiscoveryTransport()
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        )
        let refresh = Task { await app.refreshDiscovery(force: true) }
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, !app.discoveryShelves.contains(where: { $0.kind == .season && !$0.picks.isEmpty }) {
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertTrue(app.discoveryShelves.contains(where: { $0.kind == .season && !$0.picks.isEmpty }),
                      "First successful batch must paint before later shelves finish")
        XCTAssertTrue(app.discoveryLoading, "Later batches should still be in flight")
        refresh.cancel()
        await refresh.value
        await transport.cancelPending()
    }

    func testColdStartOrdersRecommendationsAfterPrimary() async throws {
        let app = model()
        app.usesFixtures = false
        app.hubURLString = ""
        app.selectedTab = .discover
        defer { app.contentStore.clear() }
        let transport = ColdStartOrderTransport()
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        )
        app.cachedBgmlistClient = DirectBgmlistClient(http: DirectHTTP { request, _ in
            .init(data: Data(#"{"items":[]}"#.utf8), status: 200, url: request.url!)
        })
        await app.refreshCurrentPage(coldStart: true)
        let events = await transport.events()
        let popular = try XCTUnwrap(events.firstIndex(of: "popular"))
        let discovery = try XCTUnwrap(events.firstIndex(of: "discovery"))
        XCTAssertLessThan(popular, discovery, "Heavy discovery must not start before popular on cold start")
    }

    func testDailyShelfKeepsAllEntriesRegardlessOfArtworkProof() throws {
        let model = model()
        let weekday = DiscoveryPolicy.calendar.component(.weekday, from: .now)
        let poster = URL(string: "https://lain.bgm.tv/portrait.jpg")!
        let backdrop = URL(string: "https://image.tmdb.org/t/p/w1280/Landscape.jpg")!
        for id in 1...4 {
            var subject = try JSONDecoder().decode(CatalogSubject.self, from: Data("{\"id\":\(id),\"type\":2,\"name\":\"Self-made\"}".utf8)).subject()
            subject.posterURL = id == 3 ? nil : poster
            subject.backdropURL = id == 4 ? nil : backdrop
            model.catalogSubjects[subject.id] = subject
            if id != 2 { model.dailyArtworkProofs[subject.id] = DailyArtworkProof(poster: poster, backdrop: backdrop, verifiedAt: .now) }
        }
        model.catalogDays[weekday] = (1...4).map { "bgm-\($0)" }
        model.updateDiscoveryToday()
        XCTAssertEqual(model.makeDiscoveryTodayShelf()?.picks.map(\.id), (1...4).map { "bgm-\($0)" })
        model.dailyArtworkProofs = [:]
        XCTAssertEqual(model.discoveryHomepage.first { $0.kind == .today }?.picks.count, 4)
    }

    func testDailyArtworkProofSurvivesRestartAndCannotAuthorizeReplacedCover() throws {
        let model = model()
        var subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"Self-made","images":{"large":"https://lain.bgm.tv/original.jpg"}}"#.utf8)).subject()
        subject.backdropURL = URL(string: "https://image.tmdb.org/t/p/w1280/Hero.jpg")!
        model.catalogSubjects[subject.id] = subject
        model.dailyArtworkProofs[subject.id] = DailyArtworkProof(poster: try XCTUnwrap(subject.posterURL), backdrop: try XCTUnwrap(subject.backdropURL), verifiedAt: .now)
        model.discoveryShelves = [DiscoveryShelf(kind: .today, title: "今日放送", day: DiscoveryPolicy.day(.now), picks: [DiscoveryPick(subjectID: subject.id, reason: "Self-made", family: 42)])]
        model.persistDiscovery()
        model.catalogSubjects = [:]; model.dailyArtworkProofs = [:]; model.discoveryShelves = []
        model.restoreDiscovery()
        XCTAssertTrue(try XCTUnwrap(model.dailyArtworkProofs[subject.id]).matches(try XCTUnwrap(model.catalogSubjects[subject.id])))
        model.catalogSubjects[subject.id]?.posterURL = URL(string: "https://lain.bgm.tv/replacement.jpg")
        XCTAssertFalse(try XCTUnwrap(model.dailyArtworkProofs[subject.id]).matches(try XCTUnwrap(model.catalogSubjects[subject.id])))
        XCTAssertEqual(model.discoveryHomepage.first?.picks.map(\.id), [subject.id])
    }

    func testLiveDailyArtworkCompleteness() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real artwork decode")
        let model = model()
        model.hubURLString = ""
        await model.refreshCatalog()
        let weekday = DiscoveryPolicy.calendar.component(.weekday, from: .now)
        let all = model.catalogDays[weekday] ?? []
        XCTAssertFalse(all.isEmpty)
        let shelf = try XCTUnwrap(model.makeDiscoveryTodayShelf())
        XCTAssertFalse(shelf.picks.isEmpty)
        XCTAssertEqual(Set(shelf.picks.map(\.id)), Set(all))
        XCTAssertEqual(model.discoveryHomepage.first { $0.kind == .today }?.picks.count, all.count)
        let enhanced = shelf.picks.filter { pick in
            guard let subject = model.catalogSubjects[pick.id] else { return false }
            return model.dailyArtworkProofs[pick.id]?.matches(subject) == true
        }
        XCTAssertFalse(enhanced.isEmpty)
        let kept = Set(shelf.picks.map(\.id))
        print("LIVE_DAILY_ARTWORK raw=\(all.count) enhanced=\(enhanced.count) displayed=\(kept.count) ids=\(shelf.picks.map(\.id)) excluded=\(all.filter { !kept.contains($0) })")
    }

    func testReplayCannotReactivateAStoppedPlayer() async {
        let player = PlayerViewModel()
        player.replay()
        player.stop()
        // Let the replay task run after dismissal, as happens when a user
        // presses Replay and Back in quick succession.
        await Task.yield()
        await Task.yield()
        XCTAssertEqual(player.phase, .cancelled)
        XCTAssertNil(player.player.currentItem)
    }

    func testColdStartRefreshesButWarmReturnKeepsFreshResponse() async {
        let app = model(); app.usesFixtures = false; app.hubURLString = ""; app.selectedTab = .search
        app.searchQuery = "reentry"
        let transport = CatalogStub(); install(transport, in: app)
        await app.refreshCurrentPage(force: true)
        await app.refreshCurrentPage()
        let before = await transport.offsets(); XCTAssertEqual(before.count, 1)
        app.lifecycleRefreshSource = app.catalogReadIdentity
        await app.refreshAfterActivation()
        let warm = await transport.offsets(); XCTAssertEqual(warm.count, 1)
        app.lifecycleRefreshSource = nil
        await app.refreshAfterActivation()
        let after = await transport.offsets(); XCTAssertEqual(after.count, 2)
        XCTAssertFalse(app.searchResults.isEmpty)
    }
    func testRefreshWarningIsScopedToTheVisiblePageRouteAndQuery() {
        let app = model()
        app.selectedTab = .discover
        app.resourceFailures[app.refreshKey(.recommendations)] = 1
        XCTAssertEqual(app.refreshNotice, "推荐栏目暂时无法更新，将自动重试")
        app.selectedTab = .calendar
        XCTAssertNil(app.refreshNotice)
        app.selectedTab = .discover
        app.bangumiRouteMode = .official
        XCTAssertNil(app.refreshNotice, "Failures from the old route must not mark the new route as broken")
        app.resourceFailures[app.refreshKey(.account)] = 1
        app.resourceFailures[app.refreshKey(.detail, detailID: "bgm-42")] = 1
        XCTAssertNil(app.refreshNotice, "Account/detail failures have their own entry points")
        app.selectedTab = .search; app.searchQuery = "old"
        app.resourceFailures[app.refreshKey(.search)] = 1
        XCTAssertNotNil(app.refreshNotice)
        app.searchQuery = "new"
        XCTAssertNil(app.refreshNotice)
    }

    func testFailedCalendarRefreshKeepsContentAndRecoveryClearsOnlyItsWarning() async {
        let app = model(); app.usesFixtures = false; app.selectedTab = .calendar
        defer { app.contentStore.clear() }
        app.cachedBgmlistClient = DirectBgmlistClient(http: DirectHTTP { request, _ in
            .init(data: Data(#"{"items":[]}"#.utf8), status: 200, url: request.url!)
        })
        let transport = RecoveringCalendarTransport()
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        )
        await app.refreshResource(.calendar, force: true)
        XCTAssertNil(app.refreshNotice)
        let previous = app.catalogDays
        await transport.setOffline(true)
        await app.refreshResource(.calendar, force: true)
        XCTAssertEqual(app.catalogDays, previous)
        XCTAssertNotNil(app.refreshNotice)
        XCTAssertNotNil(app.resourceRetryAfter[app.refreshKey(.calendar)])
        app.resourceFailures[app.refreshKey(.detail, detailID: "bgm-42")] = 1
        await transport.setOffline(false)
        await app.refreshResource(.calendar, force: true)
        XCTAssertNil(app.refreshNotice, "An unrelated old detail failure cannot keep this warning alive")
        XCTAssertNil(app.resourceRetryAfter[app.refreshKey(.calendar)])
    }
    func testColdEntryJoinsAnInFlightReadWithoutDuplicatingIt() async throws {
        let app = model(); app.usesFixtures = false; app.hubURLString = ""; app.selectedTab = .search
        app.searchQuery = "concurrent-reentry"
        let transport = CatalogStub(); install(transport, in: app)
        let scheduled = Task { await app.refreshCurrentPage() }
        try await Task.sleep(for: .milliseconds(30))
        await app.refreshAfterActivation()
        await scheduled.value
        let offsets = await transport.offsets(); XCTAssertEqual(offsets.count, 1)
        XCTAssertTrue(app.pageRefreshes.isEmpty)
    }
    func testPendingPopularWaitsForSafePageEntryAndSurvivesSnapshot() throws {
        let app = model()
        let old = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"old"}"#.utf8)).subject()
        let new = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":43,"type":2,"name":"new"}"#.utf8)).subject()
        app.catalogSubjects[old.id] = old; app.catalogSubjects[new.id] = new
        app.catalogPopular = [old.id]; app.pendingPopular = [new.id]
        app.discoverBrowsingShelf = true
        app.applyPendingDiscovery(); XCTAssertEqual(app.catalogPopular, [old.id])
        app.persistCatalog()
        let saved = try JSONDecoder().decode(CatalogSnapshot.self, from: XCTUnwrap(app.contentStore.read("catalog")))
        XCTAssertEqual(saved.popular, [new.id])
        XCTAssertNotNil(saved.subjects[new.id])
        app.discoverBrowsingShelf = false
        app.applyPendingDiscovery(); XCTAssertEqual(app.catalogPopular, [new.id])
        XCTAssertNil(app.pendingPopular)
    }
    func testLeavingDiscoverClearsBrowsingShelfAndActivationPublishesPending() async {
        let app = model()
        let old = try! JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"old"}"#.utf8)).subject()
        let new = try! JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":43,"type":2,"name":"new"}"#.utf8)).subject()
        app.catalogSubjects[old.id] = old; app.catalogSubjects[new.id] = new
        app.catalogPopular = [old.id]; app.pendingPopular = [new.id]
        app.selectedTab = .discover
        app.discoverBrowsingShelf = true
        app.selectedTab = .calendar
        XCTAssertFalse(app.discoverBrowsingShelf)
        app.selectedTab = .discover
        app.usesFixtures = true
        await app.refreshAfterActivation(entering: true)
        XCTAssertEqual(app.catalogPopular, [new.id])
        XCTAssertNil(app.pendingPopular)
    }
    func testNetworkRecoveryClearsBackoffAndRetriesFailedVisibleResource() async {
        let app = model(); app.usesFixtures = false; app.selectedTab = .calendar
        defer { app.contentStore.clear() }
        app.cachedBgmlistClient = DirectBgmlistClient(http: DirectHTTP { request, _ in
            .init(data: Data(#"{"items":[]}"#.utf8), status: 200, url: request.url!)
        })
        let transport = RecoveringCalendarTransport()
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        )
        await app.refreshResource(.calendar, force: true)
        await transport.setOffline(true)
        await app.refreshResource(.calendar, force: true)
        let key = app.refreshKey(.calendar)
        XCTAssertNotNil(app.resourceFailures[key])
        app.resourceRetryAfter[key] = Date().addingTimeInterval(600)
        // Mark lifecycle as warm so soft activation cannot cold-force past backoff.
        app.lifecycleRefreshSource = app.catalogReadIdentity
        await transport.setOffline(false)
        // Soft activation while backoff is active must not clear the failure.
        await app.refreshAfterActivation(entering: false)
        XCTAssertNotNil(app.resourceRetryAfter[key])
        // Offline→online recovery clears backoff and force-retries failed rows.
        await app.refreshAfterActivation(entering: false, recoveringNetwork: true)
        XCTAssertNil(app.refreshNotice)
        XCTAssertNil(app.resourceRetryAfter[key])
    }

    func testColdStartPopularDoesNotShowFailureNoticeWhenSubjectDetailCacheIsExpired() async throws {
        let app = model(); app.usesFixtures = false; app.selectedTab = .discover
        defer { app.contentStore.clear() }
        app.cachedBgmlistClient = DirectBgmlistClient(http: DirectHTTP { request, _ in
            .init(data: Data(#"{"items":[]}"#.utf8), status: 200, url: request.url!)
        })
        app.discoveryShelves = [DiscoveryShelf(kind: .season, title: "本季值得追", day: DiscoveryPolicy.day(.now), picks: [])]
        app.defaults.set(Date(), forKey: app.refreshKey(.recommendations))
        let identity = UUID().uuidString
        let cacheKey = "catalog-v1|https://api.bgm.tv|\(identity)|/v0/subjects/42|"
        let cacheFile = ResourceCache.directory("catalog").appendingPathComponent(ResourceCache.digest(cacheKey))
        try FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cacheFile) }
        struct DiskEntry: Codable { let version: Int; let saved: Date; let data: Data }
        let expiredPayload = Data(#"{"id":42,"type":2,"name":"stale-popular"}"#.utf8)
        try JSONEncoder().encode(DiskEntry(version: 1, saved: Date().addingTimeInterval(-7200), data: expiredPayload))
            .write(to: cacheFile, options: .atomic)

        let transport = RecoveringPopularTransport()
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: identity)
        )
        app.lifecycleRefreshSource = nil
        await app.refreshAfterActivation()
        XCTAssertEqual(app.popularSubjects.first?.title, "fresh-popular")
        XCTAssertNil(app.popularError)
        XCTAssertNil(app.resourceFailures[app.refreshKey(.popular)])
        XCTAssertNil(app.refreshNotice)
    }

    func testScheduledPopularRetryRevalidatesPastCacheFailureBackoff() async throws {
        let app = model(); app.usesFixtures = false; app.selectedTab = .discover
        defer { app.contentStore.clear() }
        app.cachedBgmlistClient = DirectBgmlistClient(http: DirectHTTP { request, _ in
            .init(data: Data(#"{"items":[]}"#.utf8), status: 200, url: request.url!)
        })
        app.catalogDays = [1: ["bgm-42"]]
        app.discoveryShelves = [DiscoveryShelf(kind: .season, title: "本季值得追", day: DiscoveryPolicy.day(.now), picks: [])]
        app.defaults.set(Date(), forKey: app.refreshKey(.calendar))
        app.defaults.set(Date(), forKey: app.refreshKey(.recommendations))
        let identity = UUID().uuidString
        let transport = RecoveringPopularTransport()
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: identity)
        )
        await app.refreshResource(.popular, force: true)
        XCTAssertNil(app.refreshNotice)

        await transport.setPopularOffline(true)
        await app.refreshResource(.popular, force: true)
        let key = app.refreshKey(.popular)
        XCTAssertEqual(app.resourceFailures[key], 1)
        XCTAssertEqual(app.refreshNotice, "热播资料暂时无法更新，将自动重试")

        await transport.setPopularOffline(false)
        app.resourceRetryAfter[key] = Date().addingTimeInterval(-1)
        app.lifecycleRefreshSource = app.catalogReadIdentity
        await app.refreshAfterActivation(entering: false)
        XCTAssertNil(app.resourceFailures[key])
        XCTAssertNil(app.resourceRetryAfter[key])
        XCTAssertNil(app.popularError)
        XCTAssertNil(app.refreshNotice)
    }
    func testTodayUpdateCannotPublishPreparedRecommendationsEarly() {
        let app = model()
        app.discoveryShelves = [.init(kind: .classics, title: "old", day: "2026-11-03", picks: [])]
        app.pendingDiscoveryShelves = [.init(kind: .classics, title: "new", day: "2026-11-03", picks: [])]
        app.updateDiscoveryToday()
        XCTAssertEqual(app.discoveryShelves.first?.title, "old")
        XCTAssertEqual(app.pendingDiscoveryShelves?.first?.title, "new")
    }
    func testSearchHistoryIsBoundedAndCanRemoveAnyEntry() {
        let app = model()
        for index in 0..<30 { app.rememberSearch("  Query \(index)  ") }
        app.rememberSearch("Query 15")
        XCTAssertEqual(app.searchHistory.count, 20)
        XCTAssertEqual(app.searchHistory.first, "Query 15")
        app.removeSearch("Query 22")
        XCTAssertFalse(app.searchHistory.contains("Query 22"))
        app.restoreSearchHistory()
        XCTAssertEqual(app.searchHistory.first, "Query 15")
        app.removeSearch(nil); XCTAssertTrue(app.searchHistory.isEmpty)
    }
    func testClearingMetadataPreservesUserRecordsAndQueuedIntent() async {
        let app = model(); app.usesFixtures = true
        let subject = app.library.subjects[0]
        app.setFollowState(subject, state: .watching)
        app.syncQueue.enqueue(scope: "fixture-hub|42:1", entity: "episode:1", value: 0)
        app.persistSyncQueue()
        let progress = app.progress
        await app.clearCatalogCache()
        XCTAssertEqual(app.followOverrides[subject.id], .watching)
        XCTAssertEqual(app.progress.positions.count, progress.positions.count)
        app.restoreSyncQueue(); XCTAssertEqual(app.syncQueue.items.count, 1)
    }
    func testAccountSwitchPartitionsOverridesAndKeepsOldQueue() throws {
        let app = model()
        app.activateDirectAccountScope(42)
        app.followOverrides["bgm-1"] = .watching
        app.manualWatchOverrides["bgm-ep-2"] = false
        app.syncQueue.enqueue(scope: "direct:42", entity: "episode:2", value: 0)
        app.activateDirectAccountScope(99)
        XCTAssertNil(app.followOverrides["bgm-1"])
        XCTAssertNil(app.manualWatchOverrides["bgm-ep-2"],
                     "An unsent manual watch change belongs to the account that made it")
        XCTAssertEqual(app.syncQueue.items.count, 1)
        app.activateDirectAccountScope(42)
        XCTAssertEqual(app.followOverrides["bgm-1"], .watching)
        XCTAssertEqual(app.manualWatchOverrides["bgm-ep-2"], false)
    }
    func testSettingsBackupContainsOnlyOrdinaryPreferences() throws {
        let app = model()
        let data = try app.exportFullBackupData()
        let raw = String(decoding: data, as: UTF8.self)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["version"] as? Int, 2)
        XCTAssertNotNil(json["appearanceMode"])
        XCTAssertNotNil(json["bangumiRouteMode"])
        XCTAssertNotNil(json["artworkBudgetMB"])
        XCTAssertNotNil(json["tmdbLanguageOverride"])
        XCTAssertNotNil(json["playbackPreferences"])
        XCTAssertFalse(raw.contains("bangumiToken"))
        XCTAssertFalse(raw.contains("tmdbToken"))
        XCTAssertFalse(raw.contains("dandanSecret"))
        XCTAssertFalse(raw.contains("progressSyncToken"))
    }

    func testInPlaceEpisodeSwitchWritesProgressForTheNewEpisode() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":71,"type":2,"name":"Inline switch"}"#.utf8)).subject()
        let first = Episode(id: "bgm-ep-710", bgmEpisodeId: 710, subjectID: subject.id, number: 1, sort: 1,
                            title: "One", synopsis: "", durationSeconds: 1_200, airDate: nil, availability: .unavailable)
        let second = Episode(id: "bgm-ep-711", bgmEpisodeId: 711, subjectID: subject.id, number: 2, sort: 2,
                             title: "Two", synopsis: "", durationSeconds: 1_200, airDate: nil, availability: .unavailable)
        app.catalogSubjects[subject.id] = subject
        app.catalogEpisodes[subject.id] = [first, second]
        let cover = PlaybackRoute(subject: subject, episode: first, sourceID: "source-one", startAtSeconds: 0)
        app.playerRoute = cover
        let next = PlaybackRoute(
            episodeID: second.id, subjectID: subject.id, subjectTitle: subject.title,
            episodeNumber: 2, episodeTitle: second.title, sourceID: "source-two",
            sourceDisplayName: "Synthetic", startAtSeconds: 0, durationSeconds: 1_200,
            mediaURL: URL(string: "https://cdn.example/two.mp4")!
        )
        app.activatePlaybackRoute(next)
        app.recordPlayback(route: next, position: 321, duration: 1_200, reason: .periodic)

        XCTAssertEqual(app.progress.position(for: second.id)?.positionSeconds, 321)
        XCTAssertNil(app.progress.position(for: first.id), "The new episode must not write under the old cover episode")
    }

    func testContinueWatchingResumeSurvivesADifferentSourceLine() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":72,"type":2,"name":"Resume"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-720", bgmEpisodeId: 720, subjectID: subject.id, number: 1, sort: 1,
                              title: "One", synopsis: "", durationSeconds: 1_200, airDate: nil, availability: .unavailable)
        app.catalogSubjects[subject.id] = subject
        app.catalogEpisodes[subject.id] = [episode]
        app.progress.record(subjectID: subject.id, episodeID: episode.id, positionSeconds: 600,
                            durationSeconds: 1_200, sourceID: "media-A")
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        let work = OnlineSourceSubject(id: "work", name: "Resume", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let lineB = OnlineSourceEpisode(id: "media-B", number: 1, title: "第1话", channel: "B",
                                        url: URL(string: "https://source.example/play/1")!)
        let asset = DirectResolvedAsset(mediaID: lineB.id, url: URL(string: "https://cdn.example/b.m3u8")!,
                                        mediaType: "m3u8")
        let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: 600)
        app.sourceSelection = selection
        app.presentDirectAsset(asset, selection: selection, source: rule, sourceEpisode: lineB, sourceSubject: work)

        XCTAssertEqual(app.pendingResolvedRoute?.startAtSeconds, 600,
                       "An explicit continue-watching position must not be dropped when the selector picks another line")
        XCTAssertEqual(app.progress.position(for: episode.id)?.sourceID, "media-A",
                       "Presenting a new line must not rewrite the saved progress during resolution")
    }

    func testAutoWatchRequiresPlaybackNotASeek() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":73,"type":2,"name":"Watched"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-730", bgmEpisodeId: 730, subjectID: subject.id, number: 1, sort: 1,
                              title: "One", synopsis: "", durationSeconds: 1_200, airDate: nil, availability: .unavailable)
        app.catalogSubjects[subject.id] = subject
        app.catalogEpisodes[subject.id] = [episode]
        let route = PlaybackRoute(
            episodeID: episode.id, subjectID: subject.id, subjectTitle: subject.title,
            episodeNumber: 1, episodeTitle: episode.title, sourceID: "line",
            sourceDisplayName: "Synthetic", startAtSeconds: 0, durationSeconds: 1_200,
            mediaURL: URL(string: "https://cdn.example/one.mp4")!
        )
        app.playerRoute = route
        app.activatePlaybackRoute(route)
        app.recordPlayback(route: route, position: 1_150, duration: 1_200, reason: .seek)
        XCTAssertFalse(app.automaticallyMarkedSessions.contains(route.id),
                       "A seek position must not auto-mark the episode")
        app.recordPlayback(route: route, position: 1_150, duration: 1_200, reason: .watched)
        XCTAssertTrue(app.automaticallyMarkedSessions.contains(route.id),
                      "A real playback checkpoint inside the final window marks the episode")
    }

    func testShortMediaIsNotAutoWatchedOnTheFirstTick() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":75,"type":2,"name":"Short"}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-750", bgmEpisodeId: 750, subjectID: subject.id, number: 1, sort: 1,
                              title: "PV", synopsis: "", durationSeconds: 80, airDate: nil, availability: .unavailable)
        app.catalogSubjects[subject.id] = subject
        app.catalogEpisodes[subject.id] = [episode]
        let route = PlaybackRoute(
            episodeID: episode.id, subjectID: subject.id, subjectTitle: subject.title,
            episodeNumber: 1, episodeTitle: episode.title, sourceID: "line",
            sourceDisplayName: "Synthetic", startAtSeconds: 0, durationSeconds: 80,
            mediaURL: URL(string: "https://cdn.example/short.mp4")!
        )
        app.playerRoute = route
        app.activatePlaybackRoute(route)
        app.recordPlayback(route: route, position: 5, duration: 80, reason: .periodic)
        XCTAssertFalse(app.automaticallyMarkedSessions.contains(route.id),
                       "A few seconds of a short clip must not mark it watched")
        app.recordPlayback(route: route, position: 72, duration: 80, reason: .watched)
        XCTAssertTrue(app.automaticallyMarkedSessions.contains(route.id))
    }

    func testInPlaceEpisodeSwitchResumesTheSavedPosition() async throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":76,"type":2,"name":"Resume switch"}"#.utf8)).subject()
        let first = Episode(id: "bgm-ep-760", bgmEpisodeId: 760, subjectID: subject.id, number: 1, sort: 1,
                            title: "One", synopsis: "", durationSeconds: 1_200, airDate: nil, availability: .unavailable)
        let second = Episode(id: "bgm-ep-761", bgmEpisodeId: 761, subjectID: subject.id, number: 2, sort: 2,
                             title: "Two", synopsis: "", durationSeconds: 1_200, airDate: nil, availability: .unavailable)
        let finished = Episode(id: "bgm-ep-762", bgmEpisodeId: 762, subjectID: subject.id, number: 3, sort: 3,
                               title: "Three", synopsis: "", durationSeconds: 1_200, airDate: nil, availability: .unavailable)
        app.catalogSubjects[subject.id] = subject
        app.catalogEpisodes[subject.id] = [first, second, finished]
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        app.onlineRules = [rule]
        installPlayableMediaStub(app)
        let work = OnlineSourceSubject(id: "work", name: subject.title, url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        func bind(_ episode: Episode, page: String) {
            let line = OnlineSourceEpisode(id: "media-\(episode.number)", number: Double(episode.number), title: episode.title,
                                           channel: "A", url: URL(string: "https://source.example/\(page)")!)
            app.sourceBindings[episode.id] = DirectSourceBinding(
                ruleID: rule.id, subject: work, episode: line, bgmEpisodeID: episode.bgmEpisodeId, revision: 1
            )
        }
        bind(second, page: "play/2")
        bind(finished, page: "play/3")
        app.progress.record(subjectID: subject.id, episodeID: second.id, positionSeconds: 600, durationSeconds: 1_200)
        app.progress.record(subjectID: subject.id, episodeID: finished.id, positionSeconds: 1_196, durationSeconds: 1_200)

        let resumed = try await app.resolveNextEpisodeInPlace(subject: subject, episode: second, from: first)
        XCTAssertEqual(resumed?.startAtSeconds, 600, "Switching to a partly watched episode must keep its saved position")
        XCTAssertEqual(app.progress.position(for: second.id)?.positionSeconds, 600,
                       "Resolving the line must not rewrite the saved progress")

        let restarted = try await app.resolveNextEpisodeInPlace(subject: subject, episode: finished, from: second)
        XCTAssertEqual(restarted?.startAtSeconds, 0, "An episode already at the end starts over")
    }

    func testInPlaceRefreshFollowsTheActiveRoute() async throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":77,"type":2,"name":"Retry"}"#.utf8)).subject()
        let first = Episode(id: "bgm-ep-770", bgmEpisodeId: 770, subjectID: subject.id, number: 1, sort: 1,
                            title: "One", synopsis: "", durationSeconds: 1_200, airDate: nil, availability: .unavailable)
        let second = Episode(id: "bgm-ep-771", bgmEpisodeId: 771, subjectID: subject.id, number: 2, sort: 2,
                             title: "Two", synopsis: "", durationSeconds: 1_200, airDate: nil, availability: .unavailable)
        app.catalogSubjects[subject.id] = subject
        app.catalogEpisodes[subject.id] = [first, second]
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        installPlayableMediaStub(app)
        let line = OnlineSourceEpisode(id: "media-2", number: 2, title: "第2话", channel: "A",
                                       url: URL(string: "https://source.example/play/2")!)
        let cover = PlaybackRoute(subject: subject, episode: first, sourceID: "cover", startAtSeconds: 0)
        let current = PlaybackRoute(
            episodeID: second.id, subjectID: subject.id, subjectTitle: subject.title,
            episodeNumber: 2, episodeTitle: second.title, sourceID: line.id,
            sourceDisplayName: rule.name, startAtSeconds: 0, durationSeconds: 1_200,
            mediaURL: URL(string: "https://cdn.example/old.mp4")!
        )
        let work = OnlineSourceSubject(id: "work-retry", name: "Retry", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let candidate = OnlinePlaybackCandidate(rule: rule, subject: work, episode: line)
        app.playerRoute = cover
        app.activatePlaybackRoute(current)
        app.directPlaybackOrigins[current.id] = .init(rule: rule, episode: line, candidate: candidate)
        app.directPlaybackOrigins[cover.id] = .init(rule: rule, episode: line, candidate: candidate)

        let refreshed = try await app.refreshDirectMedia(current)
        XCTAssertEqual(refreshed.pathExtension, "mp4",
                       "A retry after an in-place switch must re-resolve the active route")

        do {
            _ = try await app.refreshDirectMedia(cover)
            XCTFail("The cover route is no longer the playing session")
        } catch is CancellationError {
        } catch {
            XCTFail("A replaced route must cancel before resolution, got \(error)")
        }
    }

    func testFreshSourceFailureWinsOverAStaleSearchOutcome() throws {
        let app = model()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":74,"type":2,"name":"Status"}"#.utf8)).subject()
        let first = Episode(id: "bgm-ep-740", bgmEpisodeId: 740, subjectID: subject.id, number: 1, sort: 1,
                            title: "One", synopsis: "", durationSeconds: 1_200, airDate: nil, availability: .unavailable)
        let second = Episode(id: "bgm-ep-741", bgmEpisodeId: 741, subjectID: subject.id, number: 2, sort: 2,
                             title: "Two", synopsis: "", durationSeconds: 1_200, airDate: nil, availability: .unavailable)
        app.catalogSubjects[subject.id] = subject
        app.catalogEpisodes[subject.id] = [first, second]
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        app.onlineRules = [rule]
        app.sourceAuditKey = subject.id + "|" + first.id + "|1"
        app.episodeSourceChecks[rule.id] = .init(ruleID: rule.id, status: .failed, reason: "本集检测失败")
        app.sourceSearchOutcomes[AppModel.sourceOutcomeKey(episodeID: first.id, ruleID: rule.id)] =
            .init(ruleID: rule.id, ruleName: rule.name, status: .ready, detail: "上一集找到线路")

        XCTAssertEqual(app.effectiveSourceStatus(for: rule, episode: first), .failed,
                       "A fresh failed check must beat a ready outcome from the same episode's earlier search")
        XCTAssertEqual(app.effectiveSourceStatus(for: rule, episode: second), .untested,
                       "The previous episode's outcome must not leak into this episode")

        app.sourceSearchOutcomes[AppModel.sourceOutcomeKey(episodeID: second.id, ruleID: rule.id)] =
            .init(ruleID: rule.id, ruleName: rule.name, status: .ready, detail: "本集找到线路")
        XCTAssertEqual(app.effectiveSourceStatus(for: rule, episode: second), .ready,
                       "An unchecked episode may use its own automatic search outcome as context")
    }

    func testProxyFallbackIsRememberedPerRule() throws {
        let app = model()
        XCTAssertFalse(app.ruleRequiresProxy("rule-a"))
        app.markRuleRequiresProxy("rule-a")
        XCTAssertTrue(app.ruleRequiresProxy("rule-a"))
        let reloaded = AppModel(defaults: app.defaults)
        XCTAssertTrue(reloaded.ruleRequiresProxy("rule-a"),
                      "A source that needed the proxy once should not retry the direct path on every play")
    }

    func testAnonymousSessionShowsDevicePlaybackHistory() throws {
        let app = anonymousModel()
        app.usesFixtures = true
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episode = try XCTUnwrap(app.episodes(for: subject).first)
        app.progress.record(subjectID: subject.id, episodeID: episode.id,
                            positionSeconds: 300, durationSeconds: 1440)
        XCTAssertFalse(app.isBangumiSignedIn)
        XCTAssertEqual(app.continueWatching.first?.episode.id, episode.id)
        XCTAssertEqual(app.playbackHistoryItems.count, 1)
        XCTAssertNil(app.activeAccountScope)
    }

    func testAnonymousPlaybackWritesDeviceHistory() throws {
        let app = anonymousModel()
        app.usesFixtures = true
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episode = try XCTUnwrap(app.episodes(for: subject).first)
        let route = PlaybackRoute(subject: subject, episode: episode, sourceID: "source", startAtSeconds: 0)
        app.playerRoute = route
        app.activatePlaybackRoute(route)
        app.recordPlayback(route: route, position: 300, duration: 1_440, reason: .periodic)
        XCTAssertFalse(app.progress.isEmpty)
        XCTAssertEqual(app.progress.position(for: episode.id)?.positionSeconds, 300)
        XCTAssertEqual(app.continueWatching.first?.episode.id, episode.id)
    }

    func testSignOutKeepsDeviceHistoryVisible() throws {
        let app = model()
        app.usesFixtures = true
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episode = try XCTUnwrap(app.episodes(for: subject).first)
        app.progress.record(subjectID: subject.id, episodeID: episode.id,
                            positionSeconds: 300, durationSeconds: 1440)
        XCTAssertTrue(app.isBangumiSignedIn)
        XCTAssertEqual(app.playbackHistoryItems.count, 1)
        app.logoutBangumi()
        XCTAssertFalse(app.isBangumiSignedIn)
        XCTAssertEqual(app.playbackHistoryItems.count, 1)
        XCTAssertEqual(app.progress.position(for: episode.id)?.positionSeconds, 300)
    }

    func testSignOutClearsAccountFollowStateAndPersonalDiscovery() throws {
        let priorNamespace = TVCredentialStore.testingNamespace
        TVCredentialStore.testingNamespace = "logout-cleanup-\(UUID().uuidString)"
        let app = model()
        app.usesFixtures = false
        defer {
            app.contentStore.clear()
            TVCredentialStore.clearAll()
            TVCredentialStore.testingNamespace = priorNamespace
        }

        var completed = try JSONDecoder().decode(
            CatalogSubject.self,
            from: Data(#"{"id":42,"type":2,"name":"Test Show","name_cn":"孤独摇滚！","date":"2022-10-09","platform":"TV"}"#.utf8)
        ).subject()
        completed.followState = .completed
        app.accountCollectionTypes["bgm-42"] = 2
        app.accountCollectionIDs = ["bgm-42"]
        app.catalogSubjects["bgm-42"] = completed
        app.remoteSearchResults = [completed]
        app.discoveryShelves = [
            DiscoveryShelf(kind: .seedForYou, title: "因为你喜欢《你的名字。》", day: DiscoveryPolicy.day(.now),
                           picks: [DiscoveryPick(subjectID: "bgm-42", reason: "相关", family: 42)]),
            DiscoveryShelf(kind: .forYouHighRated, title: "符合你口味的高分动画", day: DiscoveryPolicy.day(.now),
                           picks: [DiscoveryPick(subjectID: "bgm-42", reason: "高分", family: 42)]),
            DiscoveryShelf(kind: .season, title: "本季值得追", day: DiscoveryPolicy.day(.now),
                           picks: [DiscoveryPick(subjectID: "bgm-42", reason: "热播", family: 42)])
        ]
        app.pendingDiscoveryShelves = app.discoveryShelves

        let browser = CatalogLibraryModel(
            app: app,
            fetch: { _, _ in CatalogPage(total: 1, data: []) },
            snapshotsEnabled: true
        )
        app.storedCatalogBrowser = browser
        CatalogLibrarySession.upsert(
            CatalogLibrarySnapshotEntry(query: .initial, subjects: [completed], reportedTotal: 1, savedAt: .now),
            identity: app.catalogReadIdentity,
            into: app.contentStore
        )
        browser.resume()
        XCTAssertEqual(browser.subjects.first?.followState, .completed)

        app.logoutBangumi()

        XCTAssertFalse(app.isBangumiSignedIn)
        XCTAssertEqual(app.catalogSubjects["bgm-42"]?.followState, .planned)
        XCTAssertEqual(app.remoteSearchResults.first?.followState, .planned)
        XCTAssertEqual(browser.subjects.first?.followState, .planned)
        XCTAssertFalse(app.discoveryShelves.contains { $0.kind.isPersonal })
        XCTAssertFalse(app.pendingDiscoveryShelves?.contains { $0.kind.isPersonal } ?? false)
        XCTAssertFalse(app.discoveryHomepage.contains { $0.kind.isPersonal })
        XCTAssertNotNil(app.discoveryShelves.first { $0.kind == .season })
    }

    func testRelaunchAfterLogoutDoesNotRestoreCompletedMarksOrPersonalShelves() throws {
        let priorNamespace = TVCredentialStore.testingNamespace
        TVCredentialStore.testingNamespace = "logout-relaunch-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: "doki.tests.\(UUID().uuidString)")!
        let app = AppModel(defaults: defaults)
        app.usesFixtures = false
        defer {
            app.contentStore.clear()
            TVCredentialStore.clearAll()
            TVCredentialStore.testingNamespace = priorNamespace
        }

        var completed = try JSONDecoder().decode(
            CatalogSubject.self,
            from: Data(#"{"id":42,"type":2,"name":"Test Show","name_cn":"葬送的芙莉莲","date":"2023-09-29","platform":"TV"}"#.utf8)
        ).subject()
        completed.followState = .completed

        // Simulate legacy snapshots saved before logout / from a previous signed-in session.
        let catalogSnapshot = CatalogSnapshot(
            subjects: ["bgm-42": completed],
            picks: ["bgm-42"],
            days: [1: ["bgm-42"]],
            updatedAt: .now,
            popular: ["bgm-42"],
            popularSource: "homepage-trending-v1",
            collectionIDs: ["bgm-42"],
            collectionHub: "direct:900001"
        )
        app.contentStore.writeSync(catalogSnapshot, key: "catalog")

        let discoverySnapshot = DiscoverySnapshot(
            version: 1,
            shelves: [
                DiscoveryShelf(kind: .seedForYou, title: "因为你喜欢《你的名字。》", day: DiscoveryPolicy.day(.now),
                               picks: [DiscoveryPick(subjectID: "bgm-42", reason: "相关", family: 42)]),
                DiscoveryShelf(kind: .forYouHighRated, title: "符合你口味的高分动画", day: DiscoveryPolicy.day(.now),
                               picks: [DiscoveryPick(subjectID: "bgm-42", reason: "高分", family: 42)]),
                DiscoveryShelf(kind: .season, title: "本季值得追", day: DiscoveryPolicy.day(.now),
                               picks: [DiscoveryPick(subjectID: "bgm-42", reason: "热播", family: 42)])
            ],
            subjects: ["bgm-42": completed],
            accountScope: nil
        )
        app.contentStore.writeSync(discoverySnapshot, key: "discovery")

        CatalogLibrarySession.upsert(
            CatalogLibrarySnapshotEntry(query: .initial, subjects: [completed], reportedTotal: 1, savedAt: .now),
            identity: app.catalogReadIdentity,
            into: app.contentStore
        )

        let restarted = AppModel(defaults: defaults)
        restarted.usesFixtures = false
        let browser = CatalogLibraryModel(
            app: restarted,
            fetch: { _, _ in CatalogPage(total: 1, data: []) },
            snapshotsEnabled: true
        )
        restarted.storedCatalogBrowser = browser
        browser.resume()

        XCTAssertFalse(restarted.isBangumiSignedIn)
        XCTAssertEqual(restarted.catalogSubjects["bgm-42"]?.followState, .planned)
        XCTAssertEqual(browser.subjects.first?.followState, .planned)
        XCTAssertFalse(restarted.discoveryShelves.contains { $0.kind.isPersonal })
        XCTAssertFalse(restarted.discoveryHomepage.contains { $0.kind.isPersonal })
        XCTAssertNotNil(restarted.discoveryShelves.first { $0.kind == .season })
    }

    func testLoginBackfillQueuesLocalWatchedAndFollowState() async throws {
        let suite = "doki.guest.import.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        app.usesFixtures = false
        app.progress.record(subjectID: "bgm-42", episodeID: "bgm-ep-2", positionSeconds: 300, durationSeconds: 1440)
        app.manualWatchOverrides["bgm-ep-2"] = true
        app.followOverrides["bgm-42"] = .watching
        app.directAccount = DirectBangumiClient(http: DirectHTTP { request, _ in
            let body = request.url!.path == "/v0/me"
                ? #"{"id":73,"username":"fixture","nickname":"Fixture"}"#
                : #"{"total":0,"data":[]}"#
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        })
        try await app.importBangumiToken("fixture-token-1234567890")
        XCTAssertTrue(app.syncQueue.items.isEmpty, "Login must not upload guest marks")
        XCTAssertEqual(app.guestBangumiImportCount, 2)

        app.backfillLocalIntentsToBangumi()
        XCTAssertTrue(app.syncQueue.items.contains { $0.entity == "episode:2" && $0.value == 1 })
        XCTAssertTrue(app.syncQueue.items.contains { $0.entity == "subject:42" && $0.value == 3 })
    }

    func testResumableHistoryDedupesMultipleEpisodesOfTheSameSubject() throws {
        let app = model()
        app.usesFixtures = true
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episodes = app.episodes(for: subject)
        app.progress.record(subjectID: subject.id, episodeID: episodes[0].id,
                            positionSeconds: 300, durationSeconds: 1440,
                            at: Date(timeIntervalSince1970: 100))
        app.progress.record(subjectID: subject.id, episodeID: episodes[1].id,
                            positionSeconds: 600, durationSeconds: 1440,
                            at: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(app.resumablePlaybackHistory.count, 1)
        XCTAssertEqual(app.resumablePlaybackHistory.first?.episode?.id, episodes[1].id)
    }

    func testHistoryMergePrefersRemoteWatchedAndReportsPendingIntent() throws {
        let app = model()
        app.usesFixtures = true
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episode = try XCTUnwrap(app.episodes(for: subject).first)
        app.progress.record(subjectID: subject.id, episodeID: episode.id,
                            positionSeconds: 300, durationSeconds: 1440)
        app.remoteEpisodeStates[episode.id] = true
        let row = try XCTUnwrap(app.playbackHistoryItems.first)
        XCTAssertTrue(row.watched)
        XCTAssertFalse(row.watchedPending)
    }

    func testDeletingHistoryDoesNotClearManualWatchedState() throws {
        let app = model()
        app.usesFixtures = true
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episode = try XCTUnwrap(app.episodes(for: subject).first)
        app.progress.record(subjectID: subject.id, episodeID: episode.id,
                            positionSeconds: 300, durationSeconds: 1440)
        app.manualWatchOverrides[episode.id] = true
        app.deletePlaybackHistory(episodeID: episode.id)
        XCTAssertNil(app.progress.position(for: episode.id))
        XCTAssertEqual(app.manualWatchOverrides[episode.id], true)
    }

    func testDeviceHistoryIsSharedAcrossAccountScopes() throws {
        let app = model()
        app.usesFixtures = true
        app.activateDirectAccountScope(42)
        app.progress.record(subjectID: "bgm-1", episodeID: "bgm-ep-2",
                            positionSeconds: 120, durationSeconds: 1440)
        XCTAssertNotNil(app.progress.position(for: "bgm-ep-2"))
        app.activateDirectAccountScope(99)
        XCTAssertEqual(app.progress.position(for: "bgm-ep-2")?.positionSeconds, 120,
                       "Playback history is device-local like the reference players")
        app.activateDirectAccountScope(42)
        XCTAssertNotNil(app.progress.position(for: "bgm-ep-2"))
    }

    private func model() -> AppModel {
        let defaults = UserDefaults(suiteName: "doki.tests.\(UUID().uuidString)")!
        let model = AppModel(defaults: defaults)
        model.installFixtureAccount()
        model.progress = ProgressBook()
        model.manualWatchOverrides = [:]
        return model
    }

    /// Episode pages resolve to one synthetic MP4. No public host is contacted.
    private func installPlayableMediaStub(_ app: AppModel) {
        app.onlineSource = OnlineSourceClient(http: DirectHTTP { request, _ in
            let url = request.url!
            if url.pathExtension.lowercased() == "mp4" {
                return DirectResponse(
                    data: Data(repeating: 0x11, count: 64),
                    status: 206,
                    headers: ["content-type": "video/mp4"],
                    url: url
                )
            }
            let html = #"<video src="https://cdn.example/episode.mp4" type="video/mp4"></video>"#
            return DirectResponse(data: Data(html.utf8), status: 200, url: url)
        })
    }

    private func anonymousModel() -> AppModel {
        let defaults = UserDefaults(suiteName: "doki.tests.\(UUID().uuidString)")!
        return AppModel(defaults: defaults)
    }

    private func install(_ transport: CatalogStub, in model: AppModel) {
        let policy = BangumiRoutePolicy(configuration: .init(mode: .official), transport: transport)
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(routePolicy: policy, cacheIdentity: UUID().uuidString)
        )
    }

    func testManualUnwatchedDeterminesNextEpisode() throws {
        let model = model()
        model.usesFixtures = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        let episodes = model.episodes(for: subject)
        model.manualWatchOverrides[episodes[0].id] = false
        model.progress.record(subjectID: subject.id, episodeID: episodes[4].id,
                              positionSeconds: 300, durationSeconds: 1440)
        XCTAssertEqual(model.nextEpisode(for: subject)?.id, episodes[0].id)
    }

    func testManualWatchedRemovesContinueWatchingEntry() throws {
        let model = model()
        model.usesFixtures = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        let episode = model.episodes(for: subject)[0]
        model.progress.record(subjectID: subject.id, episodeID: episode.id,
                              positionSeconds: 300, durationSeconds: 1440)
        model.manualWatchOverrides[episode.id] = true
        XCTAssertFalse(model.continueWatching.contains { $0.episode.id == episode.id })
    }

    func testFinishedEpisodeAdvancesRatherThanRestartingEarlierEpisodes() throws {
        let model = model()
        let subject = try XCTUnwrap(model.library.subjects.first)
        let episodes = model.episodes(for: subject)
        model.progress.record(subjectID: subject.id, episodeID: episodes[1].id,
                              positionSeconds: 1440, durationSeconds: 1440)
        XCTAssertEqual(model.nextEpisode(for: subject)?.id, episodes[2].id)
    }

    func testResetDemoProgressPreservesRealProgressAndClearsDemoOverrides() throws {
        let model = model()
        model.progress.record(subjectID: "real-preview-test", episodeID: "real-episode",
                              positionSeconds: 123, durationSeconds: 1440)
        model.manualWatchOverrides = ["demo-subject-01-ep-01": false, "bgm-ep-42": true]
        model.resetDemoProgress()
        XCTAssertEqual(model.progress.position(for: "real-episode")?.positionSeconds, 123)
        XCTAssertNil(model.manualWatchOverrides["demo-subject-01-ep-01"])
        XCTAssertEqual(model.manualWatchOverrides["bgm-ep-42"], true)
    }

    func testSelectingUserDisabledSourceEnablesIt() throws {
        let model = model()
        let source = try XCTUnwrap(model.sources.first { $0.status != .disabled })
        model.enabledSourceIDs.remove(source.id)
        model.selectSource(source)
        XCTAssertTrue(model.enabledSourceIDs.contains(source.id))
        XCTAssertEqual(model.selectedSourceID, source.id)
    }

    func testDisablingEverySourceLeavesNoSelectedSourceAfterRelaunch() {
        let model = model()
        for source in model.enabledSources { model.toggleSource(source) }
        XCTAssertNil(model.selectedSource)
        let restored = AppModel(defaults: model.defaults)
        XCTAssertTrue(restored.enabledSourceIDs.isEmpty)
        XCTAssertNil(restored.selectedSource)
        if let source = restored.sources.first(where: { $0.status != .disabled }) {
            restored.toggleSource(source)
            XCTAssertEqual(restored.selectedSourceID, source.id)
        }
    }

    func testWatchOverridesUseProvidedStoreAndSurviveRelaunch() {
        let model = model()
        model.manualWatchOverrides["bgm-ep-42"] = false
        XCTAssertEqual(AppModel(defaults: model.defaults).manualWatchOverrides["bgm-ep-42"], false)
    }

    func testNewQueryCannotAppendAtPreviousQueryOffset() async {
        let model = model()
        let stub = CatalogStub()
        install(stub, in: model)
        model.searchQuery = "old"
        await model.searchCatalog()
        model.searchQuery = "new"
        await model.searchCatalog(loadMore: true)
        let offsets = await stub.offsets()
        XCTAssertEqual(offsets, [0, 0])
        XCTAssertEqual(model.remoteSearchResults.map(\.id), ["bgm-200"])
    }

    func testEmptyPageStopsPaginationEvenIfTotalIsStale() async {
        let model = model()
        let stub = CatalogStub(emptySearch: true)
        install(stub, in: model)
        model.searchQuery = "empty"
        await model.searchCatalog()
        XCTAssertFalse(model.searchOffset < model.searchTotal)
    }

    func testClearQueryResetsPagination() async {
        let model = model()
        model.searchOffset = 24; model.searchTotal = 100; model.completedSearchQuery = "old"
        model.searchQuery = "  "
        await model.searchCatalog()
        XCTAssertEqual(model.searchOffset, 0)
        XCTAssertEqual(model.searchTotal, 0)
        XCTAssertEqual(model.completedSearchQuery, "")
    }

    func testLiveTypingSessionReplacesIntermediatePinyinInSearchHistory() async {
        let model = model()
        model.rememberSearch("已有词条")
        let stub = CatalogStub()
        install(stub, in: model)

        for step in ["tianqizhizi", "tian qi zhi zi", "天气之子"] {
            model.searchQuery = step
            await model.searchCatalog()
        }
        XCTAssertEqual(model.searchHistory, ["天气之子", "已有词条"])

        // Clearing the query ends the typing session so a later search keeps both entries.
        model.searchQuery = ""
        await model.searchCatalog()
        model.searchQuery = "星海"
        await model.searchCatalog()
        XCTAssertEqual(model.searchHistory, ["星海", "天气之子", "已有词条"])

        // Empty search results must not overwrite or pollute recent history.
        let emptyStub = CatalogStub(emptySearch: true)
        install(emptyStub, in: model)
        model.commitSearchTypingSession()
        model.searchQuery = "不存在的词"
        await model.searchCatalog()
        XCTAssertEqual(model.searchHistory, ["星海", "天气之子", "已有词条"])
    }

    func testHealthReadsHubContractAndRejectsUnrelated200() throws {
        let valid = Data(#"{"status":"ok","hubVersion":"0.1.0","uptimeSeconds":2,"checkedAt":"2026-11-01T00:00:00Z"}"#.utf8)
        XCTAssertEqual(try HubHealthClient.version(from: valid), "0.1.0")
        XCTAssertThrowsError(try HubHealthClient.version(from: Data("<html>login</html>".utf8)))
        XCTAssertThrowsError(try HubHealthClient.version(from: Data(#"{"status":"error","hubVersion":"0.1.0"}"#.utf8)))
    }

    func testInvalidHubCannotPassHealthValidation() async {
        let model = model()
        for url in ["https://user:password@hub.example.com", "https://hub.example.com?token=test", "https://hub.example.com/path"] {
            model.hubURLString = url
            await model.checkHubConnection()
            if case .failed(let message) = model.hubState {
                XCTAssertTrue(message.contains("根地址"), "Reject invalid configuration before attempting the network")
            } else { XCTFail("Invalid Hub accepted") }
        }
    }

    func testArtworkLoaderRaceFallbackAndHostPreference() async throws {
        let previousAlternate = DokiArtworkView.alternateImageURLProvider
        let previousTransport = DokiArtworkView.imageTransportProvider
        DokiArtworkView.clearMemoryCache()
        await ResourceCache.artwork.clear()
        defer {
            DokiArtworkView.alternateImageURLProvider = previousAlternate
            DokiArtworkView.imageTransportProvider = previousTransport
            DokiArtworkView.clearMemoryCache()
        }

        let runID = UUID().uuidString.lowercased()
        let slowHost = "slow-\(runID).example"
        let fastHost = "fast-\(runID).example"
        let pngData = makeTestPNG(width: 40, height: 60)
        let recorder = ArtworkRaceTransport(slowHost: slowHost, fastHost: fastHost, imageData: pngData)
        DokiArtworkView.alternateImageURLProvider = { url in
            guard url.host == slowHost, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            parts.host = fastHost
            return parts.url
        }
        DokiArtworkView.imageTransportProvider = { _ in recorder }

        let start = ContinuousClock.now
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<10 {
                let url = URL(string: "https://\(slowHost)/cover-\(index).png")!
                group.addTask { try await DokiArtworkView.prefetch(url, pixelLimit: 480) }
            }
            try await group.waitForAll()
        }
        XCTAssertLessThan(start.duration(to: .now), .seconds(2),
                          "Mirror fallback must not starve behind stalled primary requests")

        await recorder.resetCounts()
        await recorder.setFastDelay(milliseconds: 300)
        let nextURL = URL(string: "https://\(slowHost)/next.png")!
        try await DokiArtworkView.prefetch(nextURL, pixelLimit: 480)
        let slowHits = await recorder.hits(for: slowHost)
        let fastHits = await recorder.hits(for: fastHost)
        XCTAssertEqual(fastHits, 1)
        XCTAssertEqual(slowHits, 0, "ArtworkLoader must remember the winning fast host and skip redundant fallback above 200ms")
    }

    func testArtworkLoaderOrientationCheckDoesNotDecodeFullBitmap() async throws {
        let previousAlternate = DokiArtworkView.alternateImageURLProvider
        let previousTransport = DokiArtworkView.imageTransportProvider
        DokiArtworkView.clearMemoryCache()
        await ResourceCache.artwork.clear()
        defer {
            DokiArtworkView.alternateImageURLProvider = previousAlternate
            DokiArtworkView.imageTransportProvider = previousTransport
            DokiArtworkView.clearMemoryCache()
        }

        let portraitData = makeTestPNG(width: 400, height: 600)
        let landscapeData = makeTestPNG(width: 1280, height: 720)
        let host = "orient-\(UUID().uuidString.lowercased()).example"
        let portraitURL = URL(string: "https://\(host)/portrait.png")!
        let landscapeURL = URL(string: "https://\(host)/landscape.png")!
        DokiArtworkView.alternateImageURLProvider = { _ in nil }
        DokiArtworkView.imageTransportProvider = { _ in
            ArtworkStaticTransport(responses: [
                portraitURL.path: portraitData,
                landscapeURL.path: landscapeData
            ])
        }

        try await DokiArtworkView.prefetch(portraitURL, orientation: .poster)
        try await DokiArtworkView.prefetch(landscapeURL, orientation: .backdrop)

        do {
            try await DokiArtworkView.prefetch(portraitURL, orientation: .backdrop)
            XCTFail("Portrait image must be rejected as backdrop")
        } catch {}

        do {
            try await DokiArtworkView.prefetch(landscapeURL, orientation: .poster)
            XCTFail("Landscape image must be rejected as poster")
        } catch {}
    }

    func testCardPosterPixelLimitPreserves4KPosterResolution() {
        XCTAssertEqual(DokiArtworkView.cardPosterPixelLimit(forDisplayScale: 1.0), 480)
        XCTAssertGreaterThanOrEqual(DokiArtworkView.cardPosterPixelLimit(forDisplayScale: 2.0), 800)
    }

    private func makeTestPNG(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }
}

private actor CatalogStub: BangumiTransport {
    let emptySearch: Bool
    private var sentOffsets: [Int] = []
    init(emptySearch: Bool = false) { self.emptySearch = emptySearch }
    func offsets() -> [Int] { sentOffsets }
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path.contains("/v0/subjects/") {
            let id = Int(path.split(separator: "/").last ?? "") ?? 200
            let items = "{\"id\":\(id),\"type\":2,\"name\":\"test\",\"name_cn\":\"test\",\"platform\":\"TV\"}"
            return BangumiHTTPResult(data: Data(items.utf8), statusCode: 200,
                                     headers: ["Content-Type": "application/json"])
        }
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
        sentOffsets.append(Int(query?.first { $0.name == "offset" }?.value ?? "0") ?? 0)
        guard let httpBody = request.httpBody else { throw URLError(.badURL) }
        let body = try JSONSerialization.jsonObject(with: httpBody) as! [String: Any]
        let id = body["keyword"] as? String == "old" ? 100 : 200
        let items = emptySearch ? "[]" : "[{\"id\":\(id),\"type\":2,\"name\":\"test\"}]"
        return BangumiHTTPResult(data: Data("{\"total\":100,\"data\":\(items)}".utf8), statusCode: 200,
                                 headers: ["Content-Type": "application/json"])
    }
}

private actor OfflineDiscoveryTransport: BangumiTransport {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult { throw URLError(.notConnectedToInternet) }
}

private func coldStartSubjectJSON(id: Int, date: String = "2026-10-15", platform: String = "TV") -> String {
    """
    {"id":\(id),"type":2,"nsfw":false,"name":"Cold \(id)","date":"\(date)","platform":"\(platform)","eps":12,"total_episodes":12,"rating":{"score":8.2,"total":1200}}
    """
}

private actor PopularColdStartTransport: BangumiTransport {
    private var holdDetails: Bool
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(holdDetails: Bool = false) { self.holdDetails = holdDetails }

    func releaseDetails() {
        holdDetails = false
        let waiting = waiters
        waiters.removeAll()
        for waiter in waiting { waiter.resume() }
    }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        let parts = path.split(separator: "/").map(String.init)
        if path.contains("/p1/trending/subjects") {
            let data = holdDetails
                ? #"{"data":[{"subject":{"id":501,"type":2,"nsfw":false,"name":"首屏条目"}},{"subject":{"id":502,"type":2}}]}"#
                : #"{"data":[{"subject":{"id":501,"type":2}},{"subject":{"id":502,"type":2}}]}"#
            return .init(data: Data(data.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        // /v0/subjects/{id}
        if parts.count >= 3, parts[parts.count - 2] == "subjects", Int(parts.last!) != nil {
            if holdDetails { await withCheckedContinuation { waiters.append($0) } }
            let id = Int(parts.last!) ?? 0
            return .init(data: Data(coldStartSubjectJSON(id: id).utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        throw URLError(.badURL)
    }
}

private actor IncrementalDiscoveryTransport: BangumiTransport {
    private var laterSearches = 0
    private var pending: [CheckedContinuation<Void, Error>] = []

    func cancelPending() {
        let blocked = pending
        pending.removeAll()
        for item in blocked { item.resume(throwing: CancellationError()) }
    }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path.contains("/v0/search/subjects") {
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
            let filter = body["filter"] as? [String: Any] ?? [:]
            let tags = filter["tag"] as? [String] ?? []
            let ratings = filter["rating"] as? [String] ?? []
            let air = filter["air_date"] as? [String] ?? []
            // First parallel batch: season (heat + quarter air) succeeds; completed fails fast.
            let isSeason = (body["sort"] as? String) == "heat" && air.contains(where: { $0.hasPrefix(">=") })
            let isCompleted = ratings.contains(">=6.8")
            if isSeason {
                let items = (1...12).map { coldStartSubjectJSON(id: 600 + $0) }.joined(separator: ",")
                return .init(data: Data("{\"total\":12,\"data\":[\(items)]}".utf8), statusCode: 200,
                             headers: ["Content-Type": "application/json"])
            }
            if isCompleted {
                return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200,
                             headers: ["Content-Type": "application/json"])
            }
            // Later batches stay blocked so the test can observe the first publish.
            _ = tags
            laterSearches += 1
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                pending.append(cont)
            }
            throw CancellationError()
        }
        let parts = path.split(separator: "/").map(String.init)
        if parts.count >= 4, parts[parts.count - 3] == "subjects", parts.last == "subjects" {
            return .init(data: Data("[]".utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.contains("/v0/episodes") {
            return .init(data: Data(#"{"total":0,"data":[],"limit":100,"offset":0}"#.utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        if parts.count >= 3, parts[parts.count - 2] == "subjects", Int(parts.last ?? "") != nil {
            let id = Int(parts.last!) ?? 0
            return .init(data: Data(coldStartSubjectJSON(id: id).utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        throw URLError(.badURL)
    }
}

private actor ColdStartOrderTransport: BangumiTransport {
    private var timeline: [String] = []
    func events() -> [String] { timeline }
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path.contains("/p1/trending/subjects") {
            timeline.append("popular")
            try await Task.sleep(for: .milliseconds(120))
            return .init(data: Data(#"{"data":[{"subject":{"id":701,"type":2}}]}"#.utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        if path == "/calendar" || path.hasSuffix("/calendar") {
            timeline.append("calendar")
            return .init(data: Data(#"[{"weekday":{"id":1,"en":"Mon","cn":"星期一","ja":"月曜日"},"items":[{"id":42,"type":2,"name":"self-made","date":"2026-10-15","platform":"TV"}]}]"#.utf8),
                         statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.contains("/v0/search/subjects") {
            timeline.append("discovery")
            return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        let parts = path.split(separator: "/").map(String.init)
        // /v0/subjects/{id}/subjects
        if parts.count >= 4, parts[parts.count - 3] == "subjects", parts.last == "subjects" {
            return .init(data: Data("[]".utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        // /v0/subjects/{id}
        if parts.count >= 3, parts[parts.count - 2] == "subjects", Int(parts.last ?? "") != nil {
            let id = Int(parts.last!) ?? 0
            return .init(data: Data(coldStartSubjectJSON(id: max(id, 1)).utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        if path.contains("/v0/episodes") {
            return .init(data: Data(#"{"total":0,"data":[],"limit":100,"offset":0}"#.utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200,
                     headers: ["Content-Type": "application/json"])
    }
}

private actor RecoveringCalendarTransport: BangumiTransport {
    private var offline = false
    func setOffline(_ value: Bool) { offline = value }
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        if offline { throw URLError(.notConnectedToInternet) }
        return .init(data: Data(#"[{"weekday":{"id":1,"en":"Mon","cn":"星期一","ja":"月曜日"},"items":[{"id":42,"type":2,"name":"self-made"}]}]"#.utf8), statusCode: 200)
    }
}

private actor RecoveringPopularTransport: BangumiTransport {
    private var popularOffline = false
    func setPopularOffline(_ value: Bool) { popularOffline = value }
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path.contains("/p1/trending/subjects") {
            if popularOffline { throw URLError(.notConnectedToInternet) }
            return .init(data: Data(#"{"data":[{"subject":{"id":42,"type":2}}]}"#.utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        if path == "/calendar" || path.hasSuffix("/calendar") {
            return .init(data: Data(#"[{"weekday":{"id":1,"en":"Mon","cn":"星期一","ja":"月曜日"},"items":[{"id":42,"type":2,"name":"fresh-popular","date":"2026-10-15","platform":"TV"}]}]"#.utf8),
                         statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path == "/v0/subjects/42" {
            return .init(data: Data(#"{"id":42,"type":2,"name":"fresh-popular","date":"2026-10-15","platform":"TV"}"#.utf8),
                         statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        let parts = path.split(separator: "/").map(String.init)
        if parts.count >= 4, parts[parts.count - 3] == "subjects", parts.last == "subjects" {
            return .init(data: Data("[]".utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if parts.count >= 3, parts[parts.count - 2] == "subjects", let id = Int(parts.last ?? "") {
            return .init(data: Data(coldStartSubjectJSON(id: max(id, 1)).utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        if path.contains("/v0/episodes") {
            return .init(data: Data(#"{"total":0,"data":[],"limit":100,"offset":0}"#.utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        if path.contains("/v0/search/subjects") {
            let items = (1...12).map { coldStartSubjectJSON(id: 800 + $0) }.joined(separator: ",")
            return .init(data: Data("{\"total\":12,\"data\":[\(items)]}".utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200,
                     headers: ["Content-Type": "application/json"])
    }
}

private actor ArtworkRaceTransport: BangumiTransport {
    let slowHost: String
    let fastHost: String
    let imageData: Data
    private var counts: [String: Int] = [:]
    private var fastDelayMilliseconds = 10
    init(slowHost: String, fastHost: String, imageData: Data) {
        self.slowHost = slowHost; self.fastHost = fastHost; self.imageData = imageData
    }
    func resetCounts() { counts.removeAll() }
    func setFastDelay(milliseconds: Int) { fastDelayMilliseconds = milliseconds }
    func hits(for host: String) -> Int { counts[host] ?? 0 }
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let host = request.url?.host ?? ""
        counts[host, default: 0] += 1
        if host == slowHost {
            try await Task.sleep(for: .seconds(10))
        } else {
            try await Task.sleep(for: .milliseconds(fastDelayMilliseconds))
        }
        return BangumiHTTPResult(data: imageData, statusCode: 200, headers: ["Content-Type": "image/png"])
    }
}

private struct ArtworkStaticTransport: BangumiTransport {
    let responses: [String: Data]
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        guard let data = responses[path] else { throw URLError(.fileDoesNotExist) }
        return BangumiHTTPResult(data: data, statusCode: 200, headers: ["Content-Type": "image/png"])
    }
}
