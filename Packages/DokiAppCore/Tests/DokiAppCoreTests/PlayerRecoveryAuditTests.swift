import Foundation
import Testing
@testable import DokiAppCore
import DokiCore
import DokiPlayback

@MainActor
@Suite("Player Recovery and Source Audit Tests", .serialized)
struct PlayerRecoveryAuditTests {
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
        let suiteName = "com.doki.appcore.recovery.\(UUID().uuidString)"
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

    private static func makeRule(host: String, name: String) throws -> OnlineSourceRule {
        let json = """
        {"factoryId":"web-selector","version":2,"arguments":{"name":"\(name)","searchConfig":{"searchUrl":"https://\(host)/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}
        """
        return try JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8))
    }

    private static func makeSubject(id: Int = 999_999_001, title: String = "Test") throws -> Subject {
        let json = #"{"id":\#(id),"type":2,"name":"\#(title)","infobox":[{"key":"别名","value":[{"v":"\#(title)"}]}]}"#
        var s = try JSONDecoder().decode(CatalogSubject.self, from: Data(json.utf8)).subject()
        s.aliases = [title]
        return s
    }

    private static func makeEpisode(subjectID: String = "bgm-400602", id: Int = 1001, number: Int = 1) -> Episode {
        Episode(
            id: "bgm-ep-\(id)",
            bgmEpisodeId: id,
            subjectID: subjectID,
            number: number,
            sort: Double(number),
            title: "第 \(number) 话",
            synopsis: "",
            durationSeconds: 1440,
            airDate: nil,
            availability: .available
        )
    }

    @Test func continueWatchingFallbackPreservesResumeWhenDurationUnknown() throws {
        let ctx = Self.makeModel()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        let model = ctx.model

        let subject = try Self.makeSubject(id: 400602, title: "Test")
        let zeroDurationEpisode = Episode(
            id: "bgm-ep-1001",
            bgmEpisodeId: 1001,
            subjectID: subject.id,
            number: 1,
            sort: 1,
            title: "第一话",
            synopsis: "",
            durationSeconds: 0,
            airDate: nil,
            availability: .available
        )
        let item = ContinueWatchingItem(
            subject: subject,
            episode: zeroDurationEpisode,
            positionSeconds: 315,
            durationSeconds: 0,
            updatedAt: .now
        )
        model.resume(item)
        #expect(model.sourceSelection?.startAt == 315)

        let route = PlaybackRoute(
            episodeID: zeroDurationEpisode.id,
            subjectID: subject.id,
            subjectTitle: "Test",
            episodeNumber: 1,
            episodeTitle: "第一话",
            sourceID: "ep-1",
            sourceDisplayName: "SiteA",
            startAtSeconds: 315,
            durationSeconds: 0,
            mediaURL: URL(string: "https://cdn.example/a.m3u8")!
        )
        // Cold start: catalogSubjects and catalogEpisodes are empty, yet playbackSubject/playbackEpisode stay non-nil.
        #expect(model.subject(id: route.subjectID) == nil)
        #expect(model.episode(id: route.episodeID) == nil)
        let fallbackSubject = try #require(model.playbackSubject(for: route))
        let fallbackEpisode = try #require(model.playbackEpisode(for: route))
        #expect(fallbackSubject.bgmSubjectId == 400602)
        #expect(fallbackEpisode.bgmEpisodeId == 1001)
    }

    @Test func failedPlaybackMarksSourceFailedAndClearsBadBinding() async throws {
        let ctx = Self.makeModel()
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        let model = ctx.model

        let ruleA = try Self.makeRule(host: "a.example", name: "SiteA")
        let ruleB = try Self.makeRule(host: "b.example", name: "SiteB")
        model.onlineRules = [ruleA, ruleB]

        let subject = try Self.makeSubject()
        let episode = Self.makeEpisode(subjectID: subject.id)
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [episode]

        let siteSubject = OnlineSourceSubject(id: "s-a", name: "Test", url: URL(string: "https://a.example/show")!, sourceID: ruleA.id)
        let siteEp = OnlineSourceEpisode(id: "ep-a-1", number: 1, title: "第1话", channel: "主线", url: URL(string: "https://a.example/play")!)
        let candidate = OnlinePlaybackCandidate(rule: ruleA, subject: siteSubject, episode: siteEp)

        let route = PlaybackRoute(
            episodeID: episode.id,
            subjectID: subject.id,
            subjectTitle: subject.title,
            episodeNumber: 1,
            episodeTitle: episode.title,
            sourceID: siteEp.id,
            sourceDisplayName: ruleA.name,
            startAtSeconds: 120,
            durationSeconds: 1440,
            mediaURL: URL(string: "https://cdn.example/a.m3u8")!
        )
        model.playerRoute = route
        model.activePlaybackRouteID = route.id
        model.directPlaybackOrigins[route.id] = .init(rule: ruleA, episode: siteEp, candidate: candidate)
        model.sourceBindings[episode.id] = DirectSourceBinding(
            ruleID: ruleA.id, subject: siteSubject, episode: siteEp,
            bgmEpisodeID: episode.bgmEpisodeId, revision: 1, provenance: "auto"
        )

        var report = SourcePlaybackReport(sessionID: route.id)
        report.failureStage = "preparing"
        model.recordSourcePlayback(report, route: route)

        #expect(model.directPlaybackOrigins[route.id]?.playbackFailed == true)
        #expect(model.sourceBindings[episode.id] == nil)
        #expect(model.episodeFailedRuleIDs[episode.id]?.contains(ruleA.id) == true)

        model.sourceAuditMayUseNetwork = false
        model.startSourceAudit(subject: subject, episode: episode)
        #expect(model.episodeSourceChecks[ruleA.id]?.status == .failed)
        #expect(model.episodeSourceChecks[ruleA.id]?.status != .ready)
        model.stopSourceAudit()
    }

    @Test func findAlternativeRouteInPlaceExcludesFailedAndCapsAtTwoAttempts() async throws {
        let http = DirectHTTP { request, _ in
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/show'>Test</a>"
            case "/show": text = "<a href='/play'>第1话</a>"
            case "/play": text = "<video src='https://cdn.example/\(request.url!.host ?? "x").m3u8'></video>"
            case "/sample.ts": text = String(repeating: "synthetic-media-", count: 20)
            default: text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            }
            return .init(data: Data(text.utf8), status: 200, url: request.url!)
        }
        let ctx = Self.makeModel(http: http)
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        let model = ctx.model

        let ruleA = try Self.makeRule(host: "a.example", name: "SiteA")
        let ruleB = try Self.makeRule(host: "b.example", name: "SiteB")
        let ruleC = try Self.makeRule(host: "c.example", name: "SiteC")
        model.onlineRules = [ruleA, ruleB, ruleC]
        model.sourceSelectionPreferences.orderedRuleIDs = [ruleA.id, ruleB.id, ruleC.id]

        let subject = try Self.makeSubject()
        let episode = Self.makeEpisode(subjectID: subject.id)
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [episode]

        let initial = try await model.playbackCoordinator.find(
            titles: [subject.title],
            number: episode.sort,
            rules: [ruleA],
            context: model.sourceMatchContext(for: subject, episode: episode)
        )
        let candA = initial.candidate

        let route1 = PlaybackRoute(
            episodeID: episode.id,
            subjectID: subject.id,
            subjectTitle: subject.title,
            episodeNumber: 1,
            episodeTitle: episode.title,
            sourceID: candA.episode.id,
            sourceDisplayName: ruleA.name,
            startAtSeconds: 420,
            durationSeconds: 1440,
            mediaURL: initial.asset.url
        )
        model.playerRoute = route1
        model.activePlaybackRouteID = route1.id
        model.directPlaybackOrigins[route1.id] = .init(rule: ruleA, episode: candA.episode, candidate: candA)

        let recovered1 = try #require(await model.findAlternativeRouteInPlace(after: route1, startAt: 420))
        #expect(recovered1.startAtSeconds == 420)
        #expect(recovered1.sourceDisplayName != ruleA.name)
        let origin1 = try #require(model.directPlaybackOrigins[recovered1.id])
        #expect(origin1.recoveryCount == 1)
        #expect(origin1.excludedCandidates.contains(candA.key))

        model.playerRoute = recovered1
        model.activePlaybackRouteID = recovered1.id
        let recovered2 = try #require(await model.findAlternativeRouteInPlace(after: recovered1, startAt: 420))
        #expect(recovered2.startAtSeconds == 420)
        #expect(recovered2.sourceDisplayName != ruleA.name)
        #expect(recovered2.sourceDisplayName != recovered1.sourceDisplayName)
        let origin2 = try #require(model.directPlaybackOrigins[recovered2.id])
        #expect(origin2.recoveryCount == 2)

        model.playerRoute = recovered2
        model.activePlaybackRouteID = recovered2.id
        let recovered3 = try await model.findAlternativeRouteInPlace(after: recovered2, startAt: 420)
        #expect(recovered3 == nil)
    }

    @Test func findAlternativeRouteInPlaceReusesAuditedCandidateFirst() async throws {
        let http = DirectHTTP { request, _ in
            let host = request.url?.host ?? ""
            if host == "c.example" && request.url?.path == "/search" {
                Issue.record("Should reuse already audited candidate on SiteB without searching SiteC")
            }
            let text: String
            switch request.url!.path {
            case "/play-b": text = "<video src='https://cdn.example/b.m3u8'></video>"
            case "/sample.ts": text = String(repeating: "synthetic-media-", count: 20)
            default: text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            }
            return .init(data: Data(text.utf8), status: 200, url: request.url!)
        }
        let ctx = Self.makeModel(http: http)
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        let model = ctx.model

        let ruleA = try Self.makeRule(host: "a.example", name: "SiteA")
        let ruleB = try Self.makeRule(host: "b.example", name: "SiteB")
        let ruleC = try Self.makeRule(host: "c.example", name: "SiteC")
        model.onlineRules = [ruleA, ruleB, ruleC]

        let subject = try Self.makeSubject()
        let episode = Self.makeEpisode(subjectID: subject.id)
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [episode]

        let siteSubjectA = OnlineSourceSubject(id: "s-a", name: "Test", url: URL(string: "https://a.example/show")!, sourceID: ruleA.id)
        let siteEpA = OnlineSourceEpisode(id: "ep-a", number: 1, title: "第1话", channel: "主线", url: URL(string: "https://a.example/play")!)
        let siteSubjectB = OnlineSourceSubject(id: "s-b", name: "Test", url: URL(string: "https://b.example/show")!, sourceID: ruleB.id)
        let siteEpB = OnlineSourceEpisode(id: "ep-b", number: 1, title: "第1话", channel: "主线", url: URL(string: "https://b.example/play-b")!)
        let candB = OnlinePlaybackCandidate(rule: ruleB, subject: siteSubjectB, episode: siteEpB)

        model.sourceAuditKey = subject.id + "|" + episode.id + "|" + episode.sort.formatted()
        model.episodeSourceChecks[ruleB.id] = .init(
            ruleID: ruleB.id,
            status: .sampled,
            candidate: candB,
            episodes: [siteEpB]
        )

        let route = PlaybackRoute(
            episodeID: episode.id,
            subjectID: subject.id,
            subjectTitle: subject.title,
            episodeNumber: 1,
            episodeTitle: episode.title,
            sourceID: siteEpA.id,
            sourceDisplayName: ruleA.name,
            startAtSeconds: 180,
            durationSeconds: 1440,
            mediaURL: URL(string: "https://cdn.example/a.m3u8")!
        )
        model.playerRoute = route
        model.activePlaybackRouteID = route.id
        model.directPlaybackOrigins[route.id] = .init(
            rule: ruleA,
            episode: siteEpA,
            candidate: OnlinePlaybackCandidate(rule: ruleA, subject: siteSubjectA, episode: siteEpA)
        )

        let recovered = try #require(await model.findAlternativeRouteInPlace(after: route, startAt: 180))
        #expect(recovered.sourceDisplayName == "SiteB")
        #expect(recovered.startAtSeconds == 180)
    }

    @Test func ensureSourceAuditStartedRunsWhenKeyNilOrPending() async throws {
        let http = DirectHTTP { request, _ in
            .init(data: Data("<html><body></body></html>".utf8), status: 200, url: request.url!)
        }
        let ctx = Self.makeModel(http: http)
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        let model = ctx.model

        let rule = try Self.makeRule(host: "audit.example", name: "AuditSite")
        model.onlineRules = [rule]
        let subject = try Self.makeSubject()
        let episode = Self.makeEpisode(subjectID: subject.id)

        model.sourceAuditMayUseNetwork = false
        #expect(model.sourceAuditKey == nil)
        model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true)
        #expect(model.sourceAuditMayUseNetwork)
        #expect(model.sourceAuditKey == subject.id + "|" + episode.id + "|" + episode.sort.formatted())

        let deadline = Date().addingTimeInterval(4)
        while model.sourceAuditRunning && Date() < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!model.sourceAuditRunning)
        #expect(model.episodeSourceChecks[rule.id]?.status == .noSearchResults)

        // Calling again when all rules are already terminal must not start another scan.
        model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true)
        #expect(!model.sourceAuditRunning)
    }

    @Test func sourceSwitchFeedbackAutoRecoveryPhase() {
        let feedback = SourceSwitchFeedback()
        let token = feedback.beginAutoRecovery(attempt: 1, maxAttempts: 2, detail: "正在寻找其他可用片源")
        #expect(feedback.isInProgress)
        #expect(feedback.titleText == "当前线路加载失败，正在自动换源（1/2）…")
        #expect(feedback.detailText == "正在寻找其他可用片源")

        feedback.cancel(token: UUID())
        #expect(feedback.isInProgress)

        feedback.cancel(token: token)
        #expect(!feedback.isInProgress)
        #expect(feedback.titleText == nil)
    }

    @Test func ensureSourceAuditStartedPrioritizesUserOpenedMenuDuringBuffering() async throws {
        let http = DirectHTTP { request, _ in
            .init(data: Data("<html><body></body></html>".utf8), status: 200, url: request.url!)
        }
        let ctx = Self.makeModel(http: http)
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        let model = ctx.model

        let rule = try Self.makeRule(host: "priority.example", name: "PrioritySite")
        model.onlineRules = [rule]
        let subject = try Self.makeSubject()
        let episode = Self.makeEpisode(subjectID: subject.id)
        model.sourceSeriesHints[subject.id] = SourceSeriesHints(ownNames: [subject.title], relatedNames: [])

        model.sourceAuditMayUseNetwork = false
        model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
        #expect(model.sourceAuditPriorityRequested)
        // Simulate playback phase changing to buffering and resetting passive network flag.
        model.sourceAuditMayUseNetwork = false

        let deadline = Date().addingTimeInterval(4)
        while model.sourceAuditRunning && Date() < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!model.sourceAuditRunning)
        #expect(!model.sourceAuditPriorityRequested)
        #expect(model.episodeSourceChecks[rule.id]?.status == .noSearchResults)

        model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
        model.pauseSourceAudit()
        #expect(!model.sourceAuditPriorityRequested)
    }

    @Test func syncSourceAuditNetworkAccessRecoversAfterBufferingDropAndStopClearsChecks() async throws {
        actor Gate {
            var count = 0
            func hit() { count += 1 }
        }
        let gate = Gate()
        let http = DirectHTTP { request, _ in
            await gate.hit()
            return .init(data: Data("<html><body></body></html>".utf8), status: 200, url: request.url!)
        }
        let ctx = Self.makeModel(http: http)
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        let model = ctx.model

        let ruleA = try Self.makeRule(host: "recover-a.example", name: "RecoverA")
        let ruleB = try Self.makeRule(host: "recover-b.example", name: "RecoverB")
        model.onlineRules = [ruleA, ruleB]
        let subject = try Self.makeSubject(id: 999_999_002, title: "RecoverShow")
        let episode = Self.makeEpisode(subjectID: subject.id, id: 2001, number: 1)
        model.sourceSeriesHints[subject.id] = SourceSeriesHints(ownNames: [subject.title], relatedNames: [])

        // Start while network is disallowed (simulating buffering/seek), then recover via sync.
        model.sourceAuditMayUseNetwork = false
        model.startSourceAudit(subject: subject, episode: episode)
        #expect(model.sourceAuditRunning)
        try await Task.sleep(for: .milliseconds(120))
        #expect(await gate.count == 0)

        // Buffering recovers: syncSourceAuditNetworkAccess flips permission back to true.
        model.syncSourceAuditNetworkAccess(allowed: true, subject: subject, episode: episode)
        #expect(model.sourceAuditMayUseNetwork)

        let deadline = Date().addingTimeInterval(4)
        while model.sourceAuditRunning && Date() < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!model.sourceAuditRunning)
        #expect(model.episodeSourceChecks[ruleA.id]?.status == .noSearchResults)
        #expect(model.episodeSourceChecks[ruleB.id]?.status == .noSearchResults)

        // Stopping clears checks so progress cannot leak across episodes.
        model.stopSourceAudit()
        #expect(model.episodeSourceChecks.isEmpty)
        #expect(model.sourceAuditProgress == "可用 0 · 已测 0/2")
    }

    @Test func releasePrioritySyncsNetworkFlagRetriesAgedTimedOutAndIgnoresDiscoverySearchFailure() async throws {
        let http = DirectHTTP { request, _ in
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/show'>RetryShow</a>"
            case "/show": text = "<a href='/play'>第1话</a>"
            case "/play": text = "<video src='https://cdn.example/retry.m3u8'></video>"
            case "/retry.m3u8": text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            default: text = String(repeating: "synthetic-media-", count: 20)
            }
            return .init(data: Data(text.utf8), status: 200, url: request.url!)
        }
        let ctx = Self.makeModel(http: http)
        defer { ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        let model = ctx.model

        let ruleActive = try Self.makeRule(host: "active.example", name: "ActiveSite")
        let ruleRetry = try Self.makeRule(host: "retry.example", name: "RetrySite")
        model.onlineRules = [ruleActive, ruleRetry]
        let subject = try Self.makeSubject(id: 999_999_003, title: "RetryShow")
        let episode = Self.makeEpisode(subjectID: subject.id, id: 3001, number: 1)
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [episode]
        model.sourceSeriesHints[subject.id] = SourceSeriesHints(ownNames: [subject.title], relatedNames: [])

        // Simulate confirmed playback before source audit starts.
        let activeWork = OnlineSourceSubject(id: "w-a", name: subject.title, url: URL(string: "https://active.example/show")!, sourceID: ruleActive.id)
        let activeEp = OnlineSourceEpisode(id: "ep-a", number: 1, title: "第1话", channel: "主线", url: URL(string: "https://active.example/play")!)
        let route = PlaybackRoute(subject: subject, episode: episode, sourceID: activeEp.id, startAtSeconds: 0)
        model.playerRoute = route
        model.activePlaybackRouteID = route.id
        model.directPlaybackOrigins[route.id] = .init(
            rule: ruleActive,
            episode: activeEp,
            candidate: OnlinePlaybackCandidate(rule: ruleActive, subject: activeWork, episode: activeEp)
        )
        var playedReport = SourcePlaybackReport(sessionID: route.id)
        playedReport.playedSeconds = 2
        model.recordSourcePlayback(playedReport, route: route)
        #expect(model.directPlaybackOrigins[route.id]?.playbackConfirmed == true)

        // Seed a transient searchFailed outcome from initial auto-playback race; background audit must NOT lock it in.
        model.sourceSearchOutcomes[AppModel.sourceOutcomeKey(episodeID: episode.id, ruleID: ruleRetry.id)] =
            SourceSearchOutcome(ruleID: ruleRetry.id, ruleName: ruleRetry.name, status: .searchFailed, detail: "超时")

        model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
        let deadline1 = Date().addingTimeInterval(4)
        while model.sourceAuditRunning && Date() < deadline1 {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(model.episodeSourceChecks[ruleActive.id]?.status == .played)
        #expect(model.episodeSourceChecks[ruleRetry.id]?.status == .sampled)

        // Releasing priority while buffer is insufficient clears both priority and passive network flag.
        model.sourceAuditPriorityRequested = true
        model.sourceAuditMayUseNetwork = true
        model.releaseSourceAuditPriority(networkAllowed: false, subject: subject, episode: episode)
        #expect(!model.sourceAuditPriorityRequested)
        #expect(!model.sourceAuditMayUseNetwork)

        // Simulate an aged `.timedOut` entry and verify user opening the menu retries it.
        model.episodeSourceChecks[ruleRetry.id] = .init(
            ruleID: ruleRetry.id,
            status: .timedOut,
            reason: "后台检测超时，可手动重试",
            checkedAt: Date().addingTimeInterval(-30)
        )
        model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
        let deadline2 = Date().addingTimeInterval(4)
        while model.sourceAuditRunning && Date() < deadline2 {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(model.episodeSourceChecks[ruleRetry.id]?.status == .sampled)
    }

    @Test func playerViewModelVideoFreezeHooksAndRefreshPipelineStaySafeWhenIdle() async {
        let vm = PlayerViewModel()
        #expect(vm.droppedVideoFrames == 0)
        #expect(vm.videoFreezeRecoveryCount == 0)

        // Reporting an external video stall or manually refreshing without an active item is a safe no-op.
        vm.reportExternalVideoFrameStall()
        let refreshed = await vm.refreshVideoPipeline()
        #expect(!refreshed)
        #expect(vm.videoFreezeRecoveryCount == 0)

        // Rate clamping works for both 1.0x native default and >1.0x spectral rates.
        vm.applyPlaybackRate(1.0, applyImmediately: false)
        #expect(abs(vm.player.defaultRate - 1.0) < 0.001)
        vm.applyPlaybackRate(1.75, applyImmediately: false)
        #expect(abs(vm.player.defaultRate - 1.75) < 0.001)
    }
}
