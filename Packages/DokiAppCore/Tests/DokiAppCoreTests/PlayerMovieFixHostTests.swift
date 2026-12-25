import Foundation
import Testing
@testable import DokiAppCore
import DokiCore
import DokiPlayback

@MainActor
@Suite("Player, Source Audit, and Movie Artwork Fixes", .serialized)
struct PlayerMovieFixHostTests {
    private static var sharedResourcesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/SharedResources", isDirectory: true)
    }

    private static func makeModel(http: DirectHTTP? = nil) -> (suiteName: String, defaults: UserDefaults, model: AppModel) {
        let suiteName = "com.doki.appcore.fix.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)
        model.usesFixtures = false
        if let http {
            model.onlineSource = OnlineSourceClient(http: http)
            model.playbackCoordinator = OnlinePlaybackCoordinator(client: model.onlineSource)
        }
        return (suiteName, defaults, model)
    }

    private static func makeRule(name: String, pathPrefix: String) throws -> OnlineSourceRule {
        let json = """
        {"factoryId":"web-selector","version":2,"arguments":{"name":"\(name)","searchConfig":{"searchUrl":"https://source.example/\(pathPrefix)/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"(?<ep>\\\\d+)"}}}}
        """
        return try JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8))
    }

    private static func waitUntil(_ timeout: TimeInterval = 4, condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        Issue.record("Timed out waiting for condition")
    }

    // MARK: - Bug 1: Source Availability Audit

    @Test func pauseRevertsCheckingAndResumeSkipsCompletedRulesAndAbsorbsOutcomes() async throws {
        actor RequestCounter {
            var paths: [String] = []
            func note(_ path: String) { paths.append(path) }
        }
        let counter = RequestCounter()
        let http = DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            await counter.note(path)
            return .init(data: Data("<html><body></body></html>".utf8), status: 200, url: request.url!)
        }
        let ctx = Self.makeModel(http: http)
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        let model = ctx.model

        let ruleA = try Self.makeRule(name: "SiteA", pathPrefix: "sitea")
        let ruleB = try Self.makeRule(name: "SiteB", pathPrefix: "siteb")
        let ruleC = try Self.makeRule(name: "SiteC", pathPrefix: "sitec")
        model.onlineRules = [ruleA, ruleB, ruleC]

        let subject = try JSONDecoder().decode(
            CatalogSubject.self,
            from: Data(#"{"id":400602,"type":2,"name":"Test Show"}"#.utf8)
        ).subject()
        let episode = Episode(
            id: "bgm-ep-1", bgmEpisodeId: 1, subjectID: subject.id,
            number: 1, sort: 1, title: "第一话", synopsis: "",
            durationSeconds: 1440, airDate: nil, availability: .unavailable
        )

        // Seed an in-flight audit with A finished, B checking, C untested.
        let key = subject.id + "|" + episode.id + "|" + episode.sort.formatted()
        model.sourceAuditKey = key
        model.episodeSourceChecks = [
            ruleA.id: .init(ruleID: ruleA.id, status: .noSearchResults, reason: "搜索无结果"),
            ruleB.id: .init(ruleID: ruleB.id, status: .checking),
            ruleC.id: .init(ruleID: ruleC.id, status: .untested),
        ]
        model.sourceAuditRunning = true
        model.sourceAuditTask = Task { }

        model.pauseSourceAudit()
        #expect(model.episodeSourceChecks[ruleA.id]?.status == .noSearchResults)
        #expect(model.episodeSourceChecks[ruleB.id]?.status == .untested)
        #expect(model.episodeSourceChecks[ruleC.id]?.status == .untested)

        // Also seed a discovery outcome for ruleC from pre-playback find() and an active playing route for ruleB.
        model.sourceSearchOutcomes[AppModel.sourceOutcomeKey(episodeID: episode.id, ruleID: ruleC.id)] =
            SourceSearchOutcome(ruleID: ruleC.id, ruleName: ruleC.name, status: .seasonConflict, detail: "季冲突")
        let activeEpisode = OnlineSourceEpisode(id: "b-1", number: 1, title: "第1话", channel: "主线", url: URL(string: "https://source.example/play/1")!)
        let activeWork = OnlineSourceSubject(id: "w-b", name: "Test Show", url: URL(string: "https://source.example/siteb/show")!, sourceID: ruleB.id)
        let route = PlaybackRoute(subject: subject, episode: episode, sourceID: activeEpisode.id, startAtSeconds: 0)
        model.playerRoute = route
        model.activePlaybackRouteID = route.id
        model.directPlaybackOrigins[route.id] = .init(
            rule: ruleB,
            episode: activeEpisode,
            candidate: OnlinePlaybackCandidate(rule: ruleB, subject: activeWork, episode: activeEpisode)
        )

        model.startSourceAudit(subject: subject, episode: episode)
        #expect(model.episodeSourceChecks[ruleA.id]?.status == .noSearchResults)
        #expect(model.episodeSourceChecks[ruleB.id]?.status == .ready)
        #expect(model.episodeSourceChecks[ruleC.id]?.status == .seasonConflict)
        #expect(!model.sourceAuditRunning)
        #expect((await counter.paths).isEmpty)
        model.stopSourceAudit()
    }

    @Test func resumeSourceAuditOnlyScansRemainingUntestedRules() async throws {
        actor RequestCounter {
            var paths: [String] = []
            func note(_ path: String) { paths.append(path) }
        }
        let counter = RequestCounter()
        let http = DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            await counter.note(path)
            return .init(data: Data("<html><body></body></html>".utf8), status: 200, url: request.url!)
        }
        let ctx = Self.makeModel(http: http)
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        let model = ctx.model

        let doneRule = try Self.makeRule(name: "DoneSite", pathPrefix: "done")
        let pendingRule = try Self.makeRule(name: "PendingSite", pathPrefix: "pending")
        model.onlineRules = [doneRule, pendingRule]

        let subject = try JSONDecoder().decode(
            CatalogSubject.self,
            from: Data(#"{"id":555,"type":2,"name":"Resume Show"}"#.utf8)
        ).subject()
        let episode = Episode(
            id: "bgm-ep-555", bgmEpisodeId: 555, subjectID: subject.id,
            number: 1, sort: 1, title: "第一话", synopsis: "",
            durationSeconds: 1440, airDate: nil, availability: .unavailable
        )
        let key = subject.id + "|" + episode.id + "|" + episode.sort.formatted()
        model.sourceAuditCache[key] = SourceAuditCacheEntry(
            checks: [
                doneRule.id: .init(ruleID: doneRule.id, status: .noSearchResults),
                pendingRule.id: .init(ruleID: pendingRule.id, status: .checking),
            ],
            date: .distantPast,
            rulesSignature: model.sourceRulesSignature
        )

        model.startSourceAudit(subject: subject, episode: episode)
        try await Self.waitUntil { !model.sourceAuditRunning }

        let paths = await counter.paths
        #expect(paths.contains { $0.hasPrefix("/pending/") })
        #expect(!paths.contains { $0.hasPrefix("/done/") })
        #expect(model.episodeSourceChecks[doneRule.id]?.status == .noSearchResults)
        #expect(model.episodeSourceChecks[pendingRule.id]?.status == .noSearchResults)
    }

    // MARK: - Bug 2: Playback Stall & Error Detection

    @Test func stallEvaluatorSeparatesSeekRecoveryAndActiveBufferingFromDeadHangs() {
        var evaluator = PlaybackStallEvaluator()
        let start = Date(timeIntervalSince1970: 1_000)

        // Rapid seek sets 8s post-seek grace and resets timers.
        evaluator.noteSeek(at: start, readyForPlayback: true, bufferedAhead: 0, bytesTransferred: 0)
        for sec in 1...7 {
            let result = evaluator.evaluateTick(.init(
                now: start.addingTimeInterval(Double(sec)),
                interval: 1,
                readyForPlayback: true,
                firstFrameSeen: true,
                hasStartedPlayback: true,
                phase: .buffering,
                isWaitingToPlay: true,
                waitingReasonAllowsStall: true,
                isPlaybackLikelyToKeepUp: false,
                isSceneActive: true,
                isUserScrubbing: false,
                isExternalPlaybackActive: false,
                bufferedAhead: 0,
                bytesTransferred: 0,
                firstFrameBudget: 10
            ))
            #expect(!result.isStalled)
            #expect(!result.shouldFailStall)
        }

        // After grace window: actively downloading bytes every 2s keeps noProgressStallSeconds resetting.
        var bytes: Int64 = 0
        for sec in 8...35 {
            if sec % 2 == 0 { bytes += 32_768 }
            let result = evaluator.evaluateTick(.init(
                now: start.addingTimeInterval(Double(sec)),
                interval: 1,
                readyForPlayback: true,
                firstFrameSeen: true,
                hasStartedPlayback: true,
                phase: .buffering,
                isWaitingToPlay: true,
                waitingReasonAllowsStall: true,
                isPlaybackLikelyToKeepUp: false,
                isSceneActive: true,
                isUserScrubbing: false,
                isExternalPlaybackActive: false,
                bufferedAhead: 0.2,
                bytesTransferred: bytes,
                firstFrameBudget: 10
            ))
            #expect(!result.shouldFailStall, "Active downloading must not fail at \(sec)s")
        }

        // True zero-progress hang fails after 20s without progress.
        var dead = PlaybackStallEvaluator()
        var failedAt: Int?
        for sec in 0...25 {
            let result = dead.evaluateTick(.init(
                now: start.addingTimeInterval(Double(sec)),
                interval: 1,
                readyForPlayback: true,
                firstFrameSeen: true,
                hasStartedPlayback: true,
                phase: .buffering,
                isWaitingToPlay: true,
                waitingReasonAllowsStall: true,
                isPlaybackLikelyToKeepUp: false,
                isSceneActive: true,
                isUserScrubbing: false,
                isExternalPlaybackActive: false,
                bufferedAhead: 0,
                bytesTransferred: 0,
                firstFrameBudget: 10
            ))
            if result.shouldFailStall { failedAt = sec; break }
        }
        #expect(failedAt == 20)
    }

    @Test func stallEvaluatorSuppressesBackgroundScrubAirPlayNonStallReasonAndTracks3xSpeed() {
        var evaluator = PlaybackStallEvaluator()
        let now = Date(timeIntervalSince1970: 2_000)

        // Background, scrubbing, AirPlay, and non-stall wait reasons must not advance first-frame or stall timers.
        for (active, scrub, external, reasonAllows) in [
            (false, false, false, true),
            (true, true, false, true),
            (true, false, true, true),
            (true, false, false, false),
        ] {
            for step in 0..<15 {
                let res = evaluator.evaluateTick(.init(
                    now: now.addingTimeInterval(Double(step)),
                    interval: 1,
                    readyForPlayback: true,
                    firstFrameSeen: false,
                    hasStartedPlayback: true,
                    phase: .buffering,
                    isWaitingToPlay: true,
                    waitingReasonAllowsStall: reasonAllows,
                    isPlaybackLikelyToKeepUp: false,
                    isSceneActive: active,
                    isUserScrubbing: scrub,
                    isExternalPlaybackActive: external,
                    bufferedAhead: 0,
                    bytesTransferred: 0,
                    firstFrameBudget: 10
                ))
                #expect(!res.shouldFailStall)
                if !active || scrub || external {
                    #expect(!res.shouldFailFirstFrame)
                }
            }
        }

        #expect(PlaybackStallEvaluator.maxNormalAdvance(rate: 3.0, interval: 0.7) > 2.5)
    }

    @Test func rapidSeekByCoalescesAndSupersededSeekDoesNotFail() async throws {
        let sample = Self.sharedResourcesURL.appendingPathComponent("DemoMedia/doki-demo-24min.mp4")
        let player = PlayerViewModel()
        defer { player.stop() }
        player.load(url: sample, startAt: 10, durationHint: 1440) { _, _, _ in }
        try await Self.waitUntil { player.phase == .playing }

        // Simulate 3 rapid +10s taps.
        _ = player.seekBy(10)
        _ = player.seekBy(10)
        let coalescedTarget = player.seekBy(10)
        #expect(coalescedTarget >= 39)
        try await Task.sleep(for: .milliseconds(300))
        #expect(player.phase != .failed)
        #expect(player.failure == nil)

        // Superseded seek (`didFinish == false` when another seek overtakes it) must not trigger fatal failure.
        async let first: Bool = player.seek(to: 120)
        try? await Task.sleep(for: .milliseconds(10))
        async let second: Bool = player.seek(to: 240)
        _ = await (first, second)
        #expect(player.phase != .failed)
        #expect(player.failure == nil)
    }

    @Test func userSeekCheckpointsImmediatelyAndClosePreservesTheCommittedTarget() async throws {
        let sample = Self.sharedResourcesURL.appendingPathComponent("DemoMedia/doki-demo-24min.mp4")
        let player = PlayerViewModel()
        defer { player.stop() }
        var checkpoints: [(position: Double, duration: Double, reason: PlaybackCheckpointReason)] = []
        player.load(url: sample, startAt: 10, durationHint: 1440) { position, duration, reason in
            checkpoints.append((position, duration, reason))
        }
        try await Self.waitUntil { player.phase == .playing }

        let seekTask = Task { await player.seek(to: 600, exact: false) }
        try await Self.waitUntil {
            checkpoints.contains { $0.reason == .seek && abs($0.position - 600) < 2 }
        }
        // Closing before AVPlayer's completion callback must keep the user's
        // target instead of rolling history back to the pre-seek clock.
        player.stop(reason: .close)
        _ = await seekTask.value
        let close = try #require(checkpoints.last(where: { $0.reason == .close }))
        #expect(abs(close.position - 600) < 2)
    }

    // MARK: - Bug 3: Anime Movie Episode & Continue-Watching Stills

    @Test func movieEpisodeStillResolvesWithoutTMDBCredentialsAndForUnmappedMovies() async throws {
        let ctx = Self.makeModel()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        let model = ctx.model

        // 1. Mapped anime movie without directTMDB configured still gets w500 still from PublicArtworkMap.
        let movieJSON = #"{"id":160209,"type":2,"name":"君の名は。","name_cn":"你的名字。","platform":"剧场版","eps":1}"#
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(movieJSON.utf8)).subject()
        let episode = Episode(
            id: "bgm-ep-160209", bgmEpisodeId: 16020901, subjectID: subject.id,
            number: 1, sort: 1, title: "你的名字。", synopsis: "",
            durationSeconds: 6360, airDate: nil, availability: .available
        )
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [episode]
        model.directTMDB = nil

        let mapEntry = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n160209\tmovie/372058\t/mMtUybQ6hL24FXo0F3Z4j2KG7kZ.jpg\tmovie/372058\tauto\t\n"
        )[160209])
        await model.loadEpisodeStills(subject.id, artworkMapLookup: { _ in mapEntry })
        #expect(model.episodeStillURL(subjectID: subject.id, episodeID: episode.bgmEpisodeId)?.absoluteString
                == "https://image.tmdb.org/t/p/w500/mMtUybQ6hL24FXo0F3Z4j2KG7kZ.jpg")

        // 2. Unmapped movie with confirmed backdropURL also resolves its single-episode still.
        let unmappedJSON = #"{"id":990011,"type":2,"name":"New Movie","name_cn":"新剧场版","platform":"剧场版","eps":1}"#
        var unmapped = try JSONDecoder().decode(CatalogSubject.self, from: Data(unmappedJSON.utf8)).subject()
        unmapped.backdropURL = URL(string: "https://image.tmdb.org/t/p/w1280/NewMovieHero.jpg")
        let unmappedEp = Episode(
            id: "bgm-ep-990011", bgmEpisodeId: 99001101, subjectID: unmapped.id,
            number: 1, sort: 1, title: "正片", synopsis: "",
            durationSeconds: 5400, airDate: nil, availability: .available
        )
        model.catalogSubjects[unmapped.id] = unmapped
        model.catalogEpisodes[unmapped.id] = [unmappedEp]
        await model.loadEpisodeStills(unmapped.id, artworkMapLookup: { _ in nil })
        #expect(model.episodeStillURL(subjectID: unmapped.id, episodeID: unmappedEp.bgmEpisodeId)?.absoluteString
                == "https://image.tmdb.org/t/p/w500/NewMovieHero.jpg")
    }
}
