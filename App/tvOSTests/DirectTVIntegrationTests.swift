import XCTest
import AVFoundation
import AVKit
import UIKit
import DokiCore
import DokiUI
@testable import Doki
@testable import DokiAppCore

@MainActor
final class DirectTVIntegrationTests: XCTestCase {
    func testLiveHomepageNetworkDiagnosis() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in public catalog reads")
        let transport = CatalogDiagnosticTransport()
        let policy = BangumiRoutePolicy(configuration: .init(mode: .official), transport: transport)
        let client = CatalogClient(routePolicy: policy, cacheIdentity: "network-diagnosis-" + UUID().uuidString)
        let initialSuccess = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                do { let count = try await client.calendar(force: true).count; print("CATALOG_DIAG calendar=\(count)"); return count > 0 }
                catch { print("CATALOG_DIAG calendar=failed"); return false }
            }
            group.addTask {
                do { let count = try await client.popular(force: true).data.count; print("CATALOG_DIAG popular=\(count)"); return count > 0 }
                catch { print("CATALOG_DIAG popular=failed"); return false }
            }
            for kind in [DiscoveryKind.season, .classics] {
                group.addTask {
                    do { let count = try await client.discoveryShelf(kind).shelf.picks.count; print("CATALOG_DIAG shelf=\(kind.rawValue) picks=\(count)"); return count > 0 }
                    catch { print("CATALOG_DIAG shelf=\(kind.rawValue) failed"); return false }
                }
            }
            var success = true
            for await result in group { if !result { success = false } }
            return success
        }
        XCTAssertTrue(initialSuccess)
        for kind in DiscoveryKind.allCases where kind.isEditorialSearch && ![.season, .classics].contains(kind) {
            let count = try await client.discoveryShelf(kind).shelf.picks.count
            print("CATALOG_DIAG shelf=\(kind.rawValue) picks=\(count)")
            XCTAssertGreaterThan(count, 0)
        }
    }
    private func liveTMDBToken() -> String? {
        if let env = ProcessInfo.processInfo.environment["TMDB_READ_ACCESS_TOKEN"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !env.isEmpty {
            return env
        }
        let credentials = TVCredentialStore.services(
            importProvisioning: ProcessInfo.processInfo.environment["DOKI_USE_PROVISIONED_SERVICES"] == "1")
        return credentials.hasTMDB ? credentials.tmdb : nil
    }
    func testTVRealEpisodeStillsForStudentCouncil() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real episode artwork")
        let token = try XCTUnwrap(liveTMDBToken(), "Provision TMDB before this explicit live check")
        let model = AppModel(defaults: UserDefaults(suiteName: "episode-art-live.\(UUID().uuidString)")!)
        model.directTMDB = DirectTMDBClient(token: token)
        let detail = try await model.catalogClient.subject(554779)
        let entries = try await model.catalogClient.episodes(554779)
        model.mergeCatalog(detail)
        model.catalogEpisodes["bgm-554779"] = entries.map { $0.episode(subjectID: "bgm-554779") }
        await model.loadEpisodeStills("bgm-554779")
        var count = 0
        for entry in entries where (1...5).contains(entry.sort) {
            let url = try XCTUnwrap(model.episodeStillURL(subjectID: "bgm-554779", episodeID: entry.id))
            try await DokiArtworkView.prefetch(url, orientation: .backdrop)
            count += 1
        }
        XCTAssertEqual(count, 5)
        print("TV_EPISODE_ART subject=554779 decodedLandscapeStills=\(count)")
    }
    /// Formal catalogue headliner (Steins;Gate) — same path as 番剧库 detail.
    func testTVRealEpisodeStillsForCatalogSteinsGate() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real catalogue episode artwork")
        let token = try XCTUnwrap(liveTMDBToken(), "Provision TMDB before this explicit live check")
        let model = AppModel(defaults: UserDefaults(suiteName: "episode-art-catalog.\(UUID().uuidString)")!)
        model.directTMDB = DirectTMDBClient(token: token)
        let detail = try await model.catalogClient.subject(10380)
        let entries = try await model.catalogClient.episodes(10380)
        model.mergeCatalog(detail)
        model.catalogEpisodes["bgm-10380"] = entries.map { $0.episode(subjectID: "bgm-10380") }
        await model.loadEpisodeStills("bgm-10380")
        var count = 0
        for entry in entries where (1...5).contains(entry.sort) {
            let url = try XCTUnwrap(model.episodeStillURL(subjectID: "bgm-10380", episodeID: entry.id))
            try await DokiArtworkView.prefetch(url, orientation: .backdrop)
            count += 1
        }
        XCTAssertEqual(count, 5)
        print("TV_EPISODE_ART subject=10380 decodedLandscapeStills=\(count)")
    }
    /// Split second season whose Bangumi sort continues at 13 while TMDB keeps
    /// one continuous season (`S1E13`). Every chapter must still get its own still.
    func testTVRealEpisodeStillsForContinuingSecondSeason() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real episode artwork")
        let token = try XCTUnwrap(liveTMDBToken(), "Provision TMDB before this explicit live check")
        let model = AppModel(defaults: UserDefaults(suiteName: "episode-art-continuing.\\(UUID().uuidString)")!)
        model.directTMDB = DirectTMDBClient(token: token)
        let detail = try await model.catalogClient.subject(638497)
        let entries = try await model.catalogClient.episodes(638497)
        model.mergeCatalog(detail)
        model.catalogEpisodes["bgm-638497"] = entries.map { $0.episode(subjectID: "bgm-638497") }
        await model.loadEpisodeStills("bgm-638497")
        XCTAssertEqual(entries.count, 13)
        XCTAssertEqual(entries.map(\.sort), (13...25).map(Double.init))
        var paths: [String] = []
        for entry in entries {
            let url = try XCTUnwrap(
                model.episodeStillURL(subjectID: "bgm-638497", episodeID: entry.id),
                "Chapter with sort \(entry.sort) must resolve a TMDB still")
            paths.append(url.lastPathComponent)
            try await DokiArtworkView.prefetch(url, orientation: .backdrop)
        }
        XCTAssertEqual(Set(paths).count, 13, "Every chapter needs its own still, not the finale reused")
        print("TV_EPISODE_ART subject=638497 stills=\(paths.joined(separator: ","))")
    }
    /// Uses the simulator's real app configuration (Keychain + built-in relay)
    /// rather than a test-injected TMDB token, to reproduce what the UI sees.
    func testTVAppConfiguredStillsPathForContinuingSecondSeason() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real app configuration")
        let model = AppModel(defaults: .standard)
        let detail = try await model.catalogClient.subject(638497)
        let entries = try await model.catalogClient.episodes(638497)
        model.mergeCatalog(detail)
        model.catalogEpisodes["bgm-638497"] = entries.map { $0.episode(subjectID: "bgm-638497") }
        await model.loadEpisodeStills("bgm-638497")
        let resolved = entries.filter {
            model.episodeStillURL(subjectID: "bgm-638497", episodeID: $0.id) != nil
        }.count
        let record = model.episodeStillRecords["bgm-638497"]
        print("TV_APP_STILLS directTMDB=\(model.directTMDB != nil) state=\(model.tmdbConfigurationState) resolved=\(resolved)/\(entries.count) version=\(record?.version ?? -1) images=\(record?.images.count ?? -1) mapRef=\(record?.mapRef ?? "nil") relayKeyLen=\(model.serviceCredentials.tmdbRelayKey.count) tmdbLen=\(model.serviceCredentials.tmdb.count) relayHost=\(model.tmdbRelayHost)")
        if let tmdb = model.directTMDB {
            do {
                let direct = try await tmdb.episodeImages(subjectID: 638497, episodes: entries)
                print("TV_APP_STILLS directImages=\(direct.images.count)")
            } catch {
                print("TV_APP_STILLS directError=\(String(describing: error))")
            }
        }
        XCTAssertNotNil(model.directTMDB, "The real app configuration must expose a TMDB client")
        XCTAssertEqual(resolved, 13)
    }

    func testTVAppConfiguredStillsPathForAnimeMovie() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real movie artwork")
        let model = AppModel(defaults: UserDefaults(suiteName: "episode-art-movie.\(UUID().uuidString)")!)
        for subjectID in [160209, 311] {
            let detail = try await model.catalogClient.subject(subjectID)
            let entries = try await model.catalogClient.episodes(subjectID)
            model.mergeCatalog(detail)
            let key = "bgm-\(subjectID)"
            model.catalogEpisodes[key] = entries.map { $0.episode(subjectID: key) }
            await model.loadEpisodeStills(key)
            let first = try XCTUnwrap(entries.first)
            let url = try XCTUnwrap(
                model.episodeStillURL(subjectID: key, episodeID: first.id),
                "Anime movie \(subjectID) main episode must resolve a 16:9 still"
            )
            try await DokiArtworkView.prefetch(url, orientation: .backdrop)
        }
    }
    func testDirectModeIgnoresLegacyHubAndDoesNotUseFixtureForRealEpisode() throws {
        let defaults = UserDefaults(suiteName: "direct-tests.\(UUID().uuidString)")!
        defaults.set("http://127.0.0.1:9", forKey: "doki.hubURL")
        let model = AppModel(defaults: defaults)
        model.hubURLString = "https://legacy.example"
        XCTAssertNil(model.configuredHubURL)
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"Synthetic source target"}"#.utf8)).subject()
        let entry = try JSONDecoder().decode(CatalogEpisode.self, from: Data(#"{"id":4201,"sort":1,"name":"Synthetic episode"}"#.utf8)).episode(subjectID: subject.id)
        model.catalogSubjects[subject.id] = subject; model.catalogEpisodes[subject.id] = [entry]
        model.presentPlayer(for: subject, episode: entry)
        XCTAssertNil(model.playerRoute)
        XCTAssertEqual(model.sourceSelection?.episode.bgmEpisodeId, 4201)
        XCTAssertNil(model.timeline(for: entry))
        XCTAssertTrue(model.danmakuCandidates(for: entry).isEmpty)
    }
    func testUnmappedRealDanmakuNeverUsesSyntheticTimeline() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "direct-tests.\(UUID().uuidString)")!)
        let episode = try JSONDecoder().decode(CatalogEpisode.self, from: Data(#"{"id":4201,"sort":1,"name":"Synthetic episode"}"#.utf8)).episode(subjectID: "bgm-42")
        model.danmakuMappings[episode.id] = .init(episodeID: episode.id, danmakuEpisodeID: "10001", title: "test", revision: 1, confirmed: true, provenance: "synthetic protocol test")
        XCTAssertNil(model.timeline(for: episode))
        model.clearDanmakuMapping(for: episode)
        XCTAssertNil(model.mapping(for: episode.id))
    }
    func testConfirmedSourceBindingControlsResumeAndRejectsLateSession() throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "direct-tests.\(UUID().uuidString)")!)
        model.progress = ProgressBook()
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"type":2,"name":"Synthetic show"}"#.utf8)).subject()
        let episode = try JSONDecoder().decode(CatalogEpisode.self, from: Data(#"{"id":4201,"sort":1,"name":"Synthetic episode","duration":"00:20:00"}"#.utf8)).episode(subjectID: subject.id)
        model.catalogSubjects[subject.id] = subject; model.catalogEpisodes[subject.id] = [episode]
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic rule","searchConfig":{"searchUrl":"https://dilidili.online/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        let sourceSubject = try JSONDecoder().decode(OnlineSourceSubject.self, from: JSONSerialization.data(withJSONObject: ["id": "source-show", "name": "Synthetic show", "url": "https://dilidili.online/show/1", "sourceID": rule.id]))
        let sourceEpisode = try JSONDecoder().decode(OnlineSourceEpisode.self, from: Data(#"{"id":"media-B","number":1,"title":"第1话","channel":"Synthetic","url":"https://dilidili.online/play/1"}"#.utf8))
        let asset = DirectResolvedAsset(mediaID: sourceEpisode.id, url: URL(string: "https://cdn.example/a.m3u8")!, mediaType: "m3u8")
        model.progress.record(subjectID: subject.id, episodeID: episode.id, positionSeconds: 120, durationSeconds: 1200, sourceID: "media-A")
        let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: 120)
        model.sourceSelection = selection
        model.presentDirectAsset(asset, selection: selection, source: rule, sourceEpisode: sourceEpisode, sourceSubject: sourceSubject)
        XCTAssertEqual(model.pendingResolvedRoute?.startAtSeconds, 120, "An explicit continue-watching position survives a different source line; the player clamps it to the real media duration")
        XCTAssertEqual(model.sourceBindings[episode.id]?.episode.id, "media-B")
        model.progress.record(subjectID: subject.id, episodeID: episode.id, positionSeconds: 120, durationSeconds: 1200, sourceID: "media-B")
        model.sourceSelection = selection
        model.presentDirectAsset(asset, selection: selection, source: rule, sourceEpisode: sourceEpisode, sourceSubject: sourceSubject)
        XCTAssertEqual(model.pendingResolvedRoute?.startAtSeconds, 120)
        let old = try XCTUnwrap(model.pendingResolvedRoute)
        model.playerRoute = PlaybackRoute(subject: subject, episode: episode, sourceID: "new-session", startAtSeconds: 0)
        model.recordPlayback(route: old, position: 900, duration: 1200)
        XCTAssertEqual(model.progress.position(for: episode.id)?.positionSeconds, 120, "Late callbacks cannot replace another active session")
        model.recordSourcePlayback(.init(sessionID: UUID(), startupSeconds: 1, playedSeconds: 40), route: old)
        XCTAssertNil(model.sourceHealth[rule.id], "A stale route cannot create successful playback evidence")
    }
    func testKeychainRoundTripUsesDeviceOnlyStorage() throws {
        let name = "synthetic-test-" + UUID().uuidString
        defer { TVCredentialStore.clear(name) }
        let value = Data("synthetic credential".utf8)
        try TVCredentialStore.save(value, name: name)
        XCTAssertEqual(TVCredentialStore.read(name), value)
    }
    func testTVLiveSeekAndLowerCheckpointWithoutHub() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in native online media seek")
        let source = OnlineSourceClient()
        let catalogPath = ProcessInfo.processInfo.environment["DOKI_VALIDATION_CATALOG"] ?? ""
        try XCTSkipIf(catalogPath.isEmpty || !FileManager.default.fileExists(atPath: catalogPath), "Provide DOKI_VALIDATION_CATALOG pointing to an external aggregation JSON")
        let rules = try SourceRuleCatalog.decodeSubscription(Data(contentsOf: URL(fileURLWithPath: catalogPath))).rules
        let probeRuleID = ProcessInfo.processInfo.environment["DOKI_LIVE_SOURCE_ID"] ?? "doki-maintained-7sefun"
        let rule = try XCTUnwrap(rules.first { $0.stableID == probeRuleID })
        let matches = try await source.search("葬送的芙莉莲", rule: rule)
        let subject = try XCTUnwrap(matches.first { $0.name == "葬送的芙莉莲" })
        let episodes = try await source.episodes(subject, rule: rule)
        let candidates = episodes.filter { $0.number == 1 }
        XCTAssertFalse(candidates.isEmpty)
        var resolvedAsset: DirectResolvedAsset?
        for episode in candidates {
            if let resolved = try? await source.resolve(episode, rule: rule) {
                resolvedAsset = resolved
                break
            }
        }
        let asset = try XCTUnwrap(resolvedAsset, "Expected at least one directly playable Episode 1 line for \(rule.name)")
        let player = PlayerViewModel()
        let controller = AVPlayerViewController()
        controller.player = player.player
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        var checkpoints: [Double] = []
        defer {
            player.stop()
            controller.player = nil
            window.isHidden = true
            window.rootViewController = nil
        }
        player.load(url: asset.url, startAt: 0, userAgent: asset.userAgent, headers: asset.headers, durationHint: 1560,
                    onCheckpoint: { position, _, _ in checkpoints.append(position) })
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline, player.currentTime < 2, player.phase != .failed {
            player.videoPresentationChanged(controller.isReadyForDisplay)
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThan(player.currentTime, 1)
        XCTAssertNotEqual(player.phase, .failed)
        player.pause()
        let forward = await player.seek(to: 90)
        XCTAssertTrue(forward)
        XCTAssertEqual(player.currentTime, 90, accuracy: 1)
        let backward = await player.seek(to: 30)
        XCTAssertTrue(backward)
        XCTAssertEqual(player.currentTime, 30, accuracy: 1)
        XCTAssertTrue(checkpoints.contains { $0 >= 89 })
        XCTAssertEqual(try XCTUnwrap(checkpoints.last), 30, accuracy: 1)
        player.play()
        let resumed = Date().addingTimeInterval(10)
        while Date() < resumed, player.currentTime < 31, player.phase != .failed { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertGreaterThan(player.currentTime, 30)
        print("TV_DIRECT_SEEK forward=90 backward=30 checkpoints=\(checkpoints.count) resumed=true")
    }
    func testTVRealServiceReadOnlyIntegration() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live service reads")
        let credentials = TVCredentialStore.services(importProvisioning: false)
        try XCTSkipUnless(credentials.hasTMDB && credentials.hasDanmaku, "Provision simulator Keychain first")
        let artwork = try await DirectTMDBClient(token: credentials.tmdb).search(title: "轻音少女", originalTitle: "けいおん!", year: 2009)
        XCTAssertFalse(artwork.candidates.isEmpty)
        let danmaku = DirectDanmakuClient(appID: credentials.dandanID, secret: credentials.dandanSecret)
        let candidates = try await danmaku.candidates(subjectID: 1424, title: "轻音少女", episode: 1)
        XCTAssertFalse(candidates.isEmpty)
        let comments = try await danmaku.comments(episodeID: candidates[0].id)
        XCTAssertFalse(comments.isEmpty)
        print("TV_DIRECT_LIVE tmdbCandidates=\(artwork.candidates.count) danmakuCandidates=\(candidates.count) comments=\(comments.count)")
    }
    func testLiveUniqueDanmakuMappingIsAutoConfirmedAndLoaded() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live danmaku mapping")
        let credentials = TVCredentialStore.services(importProvisioning: false)
        try XCTSkipUnless(credentials.hasDanmaku, "Provision simulator Keychain first")
        let defaults = UserDefaults(suiteName: "danmaku-live.\(UUID().uuidString)")!
        let model = AppModel(defaults: defaults)
        model.danmakuPreferences.enabled = true
        model.directDanmaku = DirectDanmakuClient(appID: credentials.dandanID, secret: credentials.dandanSecret)
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":1424,"type":2,"name":"けいおん!","name_cn":"轻音少女","platform":"TV","eps":13}"#.utf8)).subject()
        let episode = Episode(id: "bgm-ep-1424-1", bgmEpisodeId: 142401, subjectID: subject.id,
                              number: 1, sort: 1, title: "第1话 废部！", synopsis: "",
                              durationSeconds: 1440, airDate: nil, availability: .unavailable)
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [episode]

        await model.loadRealDanmaku(episode)

        let mapping = try XCTUnwrap(model.mapping(for: episode.id))
        XCTAssertTrue(mapping.provenance.contains("自动确认"))
        XCTAssertFalse(mapping.danmakuEpisodeID.isEmpty)
        let timeline = try XCTUnwrap(model.timeline(for: episode))
        XCTAssertFalse(timeline.items.isEmpty)
        print("DAN_LIVE_AUTO mapped=\(mapping.danmakuEpisodeID) comments=\(timeline.items.count) candidates=\(model.realDanmakuCandidates[episode.id]?.count ?? 0)")
    }
}

private struct CatalogDiagnosticTransport: BangumiTransport {
    private let base = URLSessionBangumiTransport()
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        let start = Date()
        do {
            let result = try await base.send(request)
            print("CATALOG_HTTP path=\(path) status=\(result.statusCode) ms=\(Int(Date().timeIntervalSince(start) * 1000))")
            return result
        } catch {
            let code = (error as? URLError)?.code.rawValue ?? 0
            print("CATALOG_HTTP path=\(path) failed code=\(code) ms=\(Int(Date().timeIntervalSince(start) * 1000))")
            throw error
        }
    }
}
