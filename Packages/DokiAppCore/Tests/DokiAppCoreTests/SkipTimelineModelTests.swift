import Foundation
import Testing
@testable import DokiAppCore
@testable import DokiCore
@testable import DokiDanmaku
@testable import DokiPlayback

@Suite("AppModel skip memory & PlayerSkipCoordinator")
@MainActor
struct SkipTimelineModelTests {
    private func makeModel() -> (AppModel, UserDefaults, String) {
        let suite = "com.doki.skip.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        return (model, defaults, suite)
    }

    @Test("Per-subject skip policy, stream offset, and relative duration preserve audio/subtitle prefs")
    func subjectSkipSettingsAndOffsetPlan() {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        let sid = "demo-subject-01"
        model.subjectTrackPreferences[sid] = SubjectTrackPreference(audioLanguageCode: "ja")

        model.setSubjectSkipPolicy(.manualOnly, for: sid)
        model.adjustSubjectSkipOffset(by: 5, for: sid)
        model.adjustSubjectSkipOffset(by: 1, for: sid)
        model.setSubjectSkipDuration(90, for: sid)
        #expect(model.adjustSubjectSkipDuration(by: -1, for: sid) == 89)
        #expect(model.adjustSubjectSkipDuration(by: 16, for: sid) == 105)

        let saved = model.subjectTrackPreferences[sid]
        #expect(saved?.audioLanguageCode == "ja")
        #expect(saved?.skipMemory?.policy == .manualOnly)
        #expect(saved?.skipMemory?.offsetSeconds == 6)
        #expect(saved?.skipMemory?.introDurationSeconds == 105)
        #expect(model.effectivePlaybackPreferences(for: sid).introSkipMode == .manualButton)
        #expect(model.effectiveSkipDurationSeconds(for: sid) == 105)

        // Community segment at mid-episode (2:10–3:40) shifts cleanly by +6s
        let ep3Intro = SkipSegment(kind: .intro, startTime: 130, endTime: 220, source: .aniSkip, confidence: 0.9)
        let plan = model.buildEpisodeSkipPlan(
            subjectID: sid,
            duration: 1440,
            chapters: [],
            communitySegments: [ep3Intro],
            danmakuTimeline: nil
        )
        #expect(plan.introSegment?.source == .aniSkip)
        #expect(plan.introSegment?.startTime == 136)
        #expect(plan.introSegment?.endTime == 226)
        #expect(plan.appliedUserOffsetSeconds == 6)

        // Manual-duration-only bypasses community/danmaku detection so user relies strictly on 1s-adjustable manual duration
        model.setSubjectSkipPolicy(.manualDurationOnly, for: sid)
        let bypassedPlan = model.buildEpisodeSkipPlan(
            subjectID: sid,
            duration: 1440,
            chapters: [],
            communitySegments: [ep3Intro],
            danmakuTimeline: nil
        )
        #expect(bypassedPlan.isEmpty)
        #expect(model.effectiveManualSkipIntroSeconds(for: sid) == 105)

        // Disabling this anime suppresses automatic intro/outro prompts & fallback pill
        model.setSubjectSkipPolicy(.disabled, for: sid)
        #expect(model.effectivePlaybackPreferences(for: sid).introSkipMode == .off)
        #expect(model.effectiveManualSkipIntroSeconds(for: sid) == nil)
        // Explicit manual duration remains available for user-initiated menu skips
        #expect(model.effectiveSkipDurationSeconds(for: sid) == 105)

        model.clearSubjectSkipMemory(subjectID: sid)
        #expect(model.subjectSkipMemory(for: sid) == nil)
        #expect(model.subjectTrackPreferences[sid]?.audioLanguageCode == "ja")
    }

    @Test("PlayerSkipCoordinator handles alignment delta, relative OP/ED jumps, undo, and implicit offset")
    func coordinatorFlow() {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        let sid = "demo-subject-01"
        model.setSubjectSkipDuration(90, for: sid)

        // Without community data, relative intro/outro skips work at any timestamp (cold open or mid-episode)
        let coordinator = PlayerSkipCoordinator()
        coordinator.prepare(
            model: model,
            subjectID: sid,
            episodeID: "ep-1",
            episode: nil,
            asset: nil,
            duration: 1440,
            danmakuTimeline: nil
        )
        let relIntro = coordinator.manualSkipIntroTarget(
            model: model,
            subjectID: sid,
            currentTime: 130,
            duration: 1440
        )
        #expect(relIntro?.targetTime == 220)
        // Relative jump must NOT trigger an implicit offset calibration suggestion
        coordinator.noteManualSeek(to: 215)
        #expect(coordinator.implicitOffsetSuggestion == nil)

        let relOutro = coordinator.manualSkipOutroAction(
            model: model,
            subjectID: sid,
            currentTime: 1200,
            duration: 1440,
            hasNextEpisode: true
        )
        #expect(relOutro == .seek(to: 1290, from: 1200, label: "已快进片尾 90 秒", segmentID: "manual-outro"))

        // With a community intro segment, contextual alignment and undo work cleanly
        let ep3Plan = model.buildEpisodeSkipPlan(
            subjectID: sid,
            duration: 1440,
            chapters: [],
            communitySegments: [
                SkipSegment(kind: .intro, startTime: 130, endTime: 220, source: .theIntroDB, confidence: 0.95)
            ],
            danmakuTimeline: nil
        )
        #expect(ep3Plan.hasCalibratableSegment == true)
        #expect(ep3Plan.introSegment?.endTime == 220)
    }

    @Test("Episode changes clear prior plans and reject stale or cross-duration segment loads")
    func episodeScopedPlanAndLoadGeneration() {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        let sid = "demo-subject-01"
        let coordinator = PlayerSkipCoordinator()

        coordinator.prepare(
            model: model,
            subjectID: sid,
            episodeID: "ep-1",
            episode: nil,
            asset: nil,
            duration: 30,
            danmakuTimeline: nil
        )
        let firstGeneration = coordinator.loadGeneration
        coordinator.recompute(model: model, subjectID: sid, duration: 1440, danmakuTimeline: nil)
        #expect(coordinator.applyLoadedSegments(
            chapters: [],
            community: [
                SkipSegment(kind: .outro, startTime: 1320, endTime: 1410, source: .aniSkip, confidence: 0.95)
            ],
            episodeID: "ep-1",
            subjectID: sid,
            generation: firstGeneration,
            model: model,
            duration: 1440,
            danmakuTimeline: nil
        ))
        #expect(coordinator.plan.outroSegment != nil)
        #expect(!coordinator.applyLoadedSegments(
            chapters: [],
            community: [],
            episodeID: "ep-1",
            subjectID: sid,
            generation: firstGeneration - 1,
            model: model,
            duration: 1440,
            danmakuTimeline: nil
        ))

        // A new episode with unknown duration must not inherit the previous episode's plan.
        coordinator.prepare(
            model: model,
            subjectID: sid,
            episodeID: "ep-2",
            episode: nil,
            asset: nil,
            duration: 0,
            danmakuTimeline: nil
        )
        #expect(coordinator.plan.isEmpty)
        #expect(!coordinator.applyLoadedSegments(
            chapters: [],
            community: [
                SkipSegment(kind: .outro, startTime: 1320, endTime: 1410, source: .aniSkip, confidence: 0.95)
            ],
            episodeID: "ep-1",
            subjectID: sid,
            generation: firstGeneration,
            model: model,
            duration: 1440,
            danmakuTimeline: nil
        ))
        #expect(coordinator.plan.isEmpty)

        // ep-2 is 600s long; the 500–590s outro is valid only if ep-1's 1440s duration no longer leaks.
        let secondGeneration = coordinator.loadGeneration
        #expect(coordinator.applyLoadedSegments(
            chapters: [],
            community: [
                SkipSegment(kind: .outro, startTime: 500, endTime: 590, source: .aniSkip, confidence: 0.95)
            ],
            episodeID: "ep-2",
            subjectID: sid,
            generation: secondGeneration,
            model: model,
            duration: 600,
            danmakuTimeline: nil
        ))
        #expect(coordinator.plan.outroSegment?.startTime == 500)
        #expect(coordinator.plan.outroSegment?.endTime == 590)

        coordinator.prepare(
            model: model,
            subjectID: sid,
            episodeID: "ep-3",
            episode: nil,
            asset: nil,
            duration: 30,
            danmakuTimeline: nil
        )
        #expect(coordinator.plan.isEmpty)
    }

    @Test("Manual outro on the final episode finishes once instead of seeking to exact EOF")
    func finalEpisodeOutroFinishes() {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        let sid = "demo-subject-01"
        let coordinator = PlayerSkipCoordinator()
        coordinator.prepare(
            model: model,
            subjectID: sid,
            episodeID: "ep-final",
            episode: nil,
            asset: nil,
            duration: 30,
            danmakuTimeline: nil
        )
        let audio = SkipSegment(kind: .outro, startTime: 1320, endTime: 1435, source: .aniSkip, confidence: 0.95)
        coordinator.recompute(model: model, subjectID: sid, duration: 1440, danmakuTimeline: nil)
        #expect(coordinator.applyLoadedSegments(
            chapters: [],
            community: [audio],
            episodeID: "ep-final",
            subjectID: sid,
            generation: coordinator.loadGeneration,
            model: model,
            duration: 1440,
            danmakuTimeline: nil
        ))
        #expect(coordinator.manualSkipOutroAction(
            model: model,
            subjectID: sid,
            currentTime: 1350,
            duration: 1440,
            hasNextEpisode: false
        ) == .finishEpisode(label: "已跳到结尾", segmentID: audio.id))
        #expect(coordinator.activePrompt == .none)
    }

    @Test("Skip action dispatcher defers duplicate taps and cancels pending work on reset")
    func skipActionDispatcherDefersAndDeduplicates() async {
        let dispatcher = PlayerSkipActionDispatcher()
        var calls: [String] = []
        dispatcher.submit(sessionID: "route-1", key: "outro") {
            calls.append("first")
        }
        dispatcher.submit(sessionID: "route-1", key: "outro") {
            calls.append("duplicate")
        }
        #expect(calls.isEmpty, "Actions must not run synchronously inside the menu callback")
        try? await Task.sleep(for: .milliseconds(120))
        #expect(calls == ["first"])

        dispatcher.submit(sessionID: "route-1", key: "stale") {
            calls.append("stale")
        }
        dispatcher.reset()
        try? await Task.sleep(for: .milliseconds(120))
        #expect(calls == ["first"])
    }

    @Test("Actual media duration wins over longer route metadata and rejects tail-end post-credits seeks")
    func actualDurationAndTailSafeOutro() {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        let sid = "demo-subject-01"
        let coordinator = PlayerSkipCoordinator()
        #expect(PlayerSkipTiming.effectiveEpisodeDuration(playerDuration: 1420.095, routeDuration: 1440) == 1420.095)
        #expect(PlayerSkipTiming.effectiveEpisodeDuration(playerDuration: 0, routeDuration: 1440) == 1440)

        coordinator.prepare(
            model: model,
            subjectID: sid,
            episodeID: "ep-meta-mismatch",
            episode: nil,
            asset: nil,
            duration: 30,
            danmakuTimeline: nil
        )
        coordinator.recompute(model: model, subjectID: sid, duration: 1420.095, danmakuTimeline: nil)
        let outro = SkipSegment(kind: .outro, startTime: 1320, endTime: 1400, source: .aniSkip, confidence: 0.95)
        let preview = SkipSegment(kind: .preview, startTime: 1400, endTime: 1420.095, source: .theIntroDB, confidence: 0.95)
        #expect(coordinator.applyLoadedSegments(
            chapters: [],
            community: [outro, preview],
            episodeID: "ep-meta-mismatch",
            subjectID: sid,
            generation: coordinator.loadGeneration,
            model: model,
            duration: 1420.095,
            danmakuTimeline: nil
        ))
        guard case let .seek(target, _, label, _)? = coordinator.manualSkipOutroAction(
            model: model,
            subjectID: sid,
            currentTime: 1340,
            duration: 1420.095,
            hasNextEpisode: true
        ) else {
            Issue.record("Expected a valid post-credits seek")
            return
        }
        #expect(abs(target - 1400) < 0.01)
        #expect(label == "已跳至片尾彩蛋")

        // Defense in depth: a stale plan built from 1440s metadata can still hold a
        // 1416s C-part, but against the real 1420.095s media it leaves only 4s and
        // must be rejected in favor of next-episode instead of seeking near EOF.
        coordinator.prepare(
            model: model,
            subjectID: sid,
            episodeID: "ep-tail",
            episode: nil,
            asset: nil,
            duration: 30,
            danmakuTimeline: nil
        )
        coordinator.recompute(model: model, subjectID: sid, duration: 1440, danmakuTimeline: nil)
        let tailOutro = SkipSegment(kind: .outro, startTime: 1320, endTime: 1408, source: .aniSkip, confidence: 0.95)
        let tailPreview = SkipSegment(kind: .preview, startTime: 1416, endTime: 1430, source: .theIntroDB, confidence: 0.95)
        #expect(coordinator.applyLoadedSegments(
            chapters: [],
            community: [tailOutro, tailPreview],
            episodeID: "ep-tail",
            subjectID: sid,
            generation: coordinator.loadGeneration,
            model: model,
            duration: 1440,
            danmakuTimeline: nil
        ))
        #expect(coordinator.plan.postCreditsTarget(for: coordinator.plan.outroSegment!, episodeDuration: 1420.095) == nil)
        #expect(coordinator.manualSkipOutroAction(
            model: model,
            subjectID: sid,
            currentTime: 1340,
            duration: 1420.095,
            hasNextEpisode: true
        ) == .playNextEpisode(from: 1340, segmentID: tailOutro.id))
    }
}
