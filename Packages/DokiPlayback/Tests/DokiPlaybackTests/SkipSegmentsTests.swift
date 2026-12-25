import Foundation
import Testing
@testable import DokiPlayback
@testable import DokiCore

@Suite("Skip segments, 5-layer merge, and prompt controller")
struct SkipSegmentsTests {
    @Test("PlaybackPreferences defaults to auto countdown and decodes legacy JSON cleanly")
    func preferenceDefaultsAndLegacyDecode() throws {
        let defaults = PlaybackPreferences()
        #expect(defaults.introSkipMode == .autoCountdown)
        #expect(defaults.outroSkipMode == .autoNextCountdown)
        #expect(defaults.smartSkipCommunityEnabled == true)
        #expect(defaults.smartSkipDanmakuEnabled == true)

        let legacyJSON = """
        {"opEdSkipSeconds":90,"rememberPlaybackSpeed":true,"defaultPlaybackSpeed":1.25,"holdFastForwardSpeed":2.0,"matchContentFrameRate":true,"autoPlayNext":true,"hlsAdFilteringMode":"smart","parallelRangeMP4":true}
        """
        let decoded = try JSONDecoder().decode(PlaybackPreferences.self, from: Data(legacyJSON.utf8))
        #expect(decoded.opEdSkipSeconds == 90)
        #expect(decoded.introSkipMode == .autoCountdown)
        #expect(decoded.outroSkipMode == .autoNextCountdown)
        #expect(decoded.effectiveManualSkipIntroSeconds == 90)

        var disabled = decoded
        disabled.introSkipMode = .off
        #expect(disabled.skipIntroSeconds == 90)
        #expect(disabled.effectiveManualSkipIntroSeconds == nil)

        // Per-subject policy overrides
        let manualOverride = defaults.applyingSubjectSkipPolicy(.manualOnly)
        #expect(manualOverride.introSkipMode == .manualButton)
        #expect(manualOverride.outroSkipMode == .manualButton)

        let disabledOverride = defaults.applyingSubjectSkipPolicy(.disabled)
        #expect(disabledOverride.introSkipMode == .off)
        #expect(disabledOverride.outroSkipMode == .off)
    }

    @Test("Chapter classifier recognizes multilingual OP/ED/Recap/Preview markers")
    func chapterClassification() {
        let chapters: [(String, Double, Double)] = [
            ("Previously On", 0, 25),
            ("Opening", 25, 115),
            ("Part A", 115, 700),
            ("片尾曲", 1320, 1410),
            ("次回予告", 1410, 1440),
        ]
        let segments = AVAssetChapterSkipExtractor.parseChapters(chapters, duration: 1440)
        #expect(segments.count == 4)
        #expect(segments[0].kind == .recap)
        #expect(segments[1].kind == .intro)
        #expect(segments[2].kind == .outro)
        #expect(segments[3].kind == .preview)
    }

    @Test("5-layer plan respects priority, danmaku offset calibration, duration guard, and egg protection")
    func planBuildAndCalibration() {
        let communityIntro = SkipSegment(
            kind: .intro, startTime: 6.0, endTime: 96.0, source: .aniSkip, confidence: 0.88, referenceDuration: 1445
        )
        let communityOutro = SkipSegment(
            kind: .outro, startTime: 1320.0, endTime: 1410.0, source: .theIntroDB, confidence: 0.92
        )
        let danmakuHints = SkipCalibrationHints(
            introStart: 12.0,
            introEnd: 102.0,
            introConfidence: 0.82,
            hasPostCreditsEgg: true,
            postCreditsStart: 1412.0
        )

        let plan = EpisodeSkipPlan.build(
            duration: 1440,
            communitySegments: [communityIntro, communityOutro],
            danmakuHints: danmakuHints
        )
        #expect(plan.calibratedWithDanmaku == true)
        #expect(abs((plan.introSegment?.startTime ?? 0) - 12.0) < 0.01)
        #expect(abs((plan.introSegment?.endTime ?? 0) - 102.0) < 0.01)
        #expect(plan.hasPostCreditsScene == true)
        #expect(plan.skipTarget(for: plan.outroSegment!, episodeDuration: 1440) >= 1410.0)

        // Duration mismatch > 25s degrades community segment to manual-only
        let mismatched = SkipSegment(
            kind: .intro, startTime: 0, endTime: 90, source: .aniSkip, confidence: 0.9, referenceDuration: 1490
        )
        let degradedPlan = EpisodeSkipPlan.build(duration: 1440, communitySegments: [mismatched])
        #expect(degradedPlan.introSegment?.allowsAutoSkip == false)

        // User stream offset shifts each episode's distinct community position without overwriting it
        let offsetMemory = SubjectSkipPreference(offsetSeconds: 5)
        let ep2Intro = SkipSegment(kind: .intro, startTime: 0, endTime: 90, source: .aniSkip, confidence: 0.9)
        let ep3Intro = SkipSegment(kind: .intro, startTime: 130, endTime: 220, source: .aniSkip, confidence: 0.9)
        let ep2Plan = EpisodeSkipPlan.build(duration: 1440, userMemory: offsetMemory, communitySegments: [ep2Intro])
        let ep3Plan = EpisodeSkipPlan.build(duration: 1440, userMemory: offsetMemory, communitySegments: [ep3Intro])
        #expect(ep2Plan.appliedUserOffsetSeconds == 5)
        #expect(ep2Plan.introSegment?.startTime == 5)
        #expect(ep2Plan.introSegment?.endTime == 95)
        #expect(ep3Plan.introSegment?.startTime == 135)
        #expect(ep3Plan.introSegment?.endTime == 225)
        #expect(ep3Plan.sourceSummary.contains("偏移 +5s"))

        // Embedded chapters belong to the exact file and are NOT shifted by user offset
        let chapterIntro = SkipSegment(kind: .intro, startTime: 0, endTime: 90, source: .chapters, confidence: 1.0)
        let chapterPlan = EpisodeSkipPlan.build(duration: 1440, chapters: [chapterIntro], userMemory: offsetMemory)
        #expect(chapterPlan.appliedUserOffsetSeconds == 0)
        #expect(chapterPlan.introSegment?.startTime == 0)
        #expect(chapterPlan.introSegment?.endTime == 90)
        #expect(chapterPlan.hasCalibratableSegment == false)
    }

    @Test("Prompt controller executes auto-countdown, manual-only, undo, dismiss, and implicit adjustment")
    func promptControllerLifecycle() {
        let intro = SkipSegment(kind: .intro, startTime: 10, endTime: 100, source: .theIntroDB)
        let outro = SkipSegment(kind: .outro, startTime: 1340, endTime: 1430, source: .theIntroDB)
        let plan = EpisodeSkipPlan(segments: [intro, outro], hasPostCreditsScene: false)

        var controller = SkipPromptController()
        controller.reset(episodeID: "ep-1")
        let prefs = PlaybackPreferences(introSkipMode: .autoCountdown, outroSkipMode: .autoNextCountdown)
        let t0 = Date(timeIntervalSince1970: 1_000)

        // Entering intro starts 3s countdown
        let tick0 = controller.evaluate(currentTime: 12, duration: 1440, isPlaying: true, plan: plan, preferences: prefs, hasNextEpisode: true, nextEpisodeTitle: "第 2 话", now: t0)
        if case let .segment(_, _, _, _, countdown, _) = tick0.prompt {
            #expect(countdown == 3)
        } else {
            Issue.record("Expected countdown prompt")
        }
        #expect(tick0.autoAction == nil)

        // After 3 seconds, auto-skips to 100s and arms 5-second undo banner
        let tick3 = controller.evaluate(currentTime: 15, duration: 1440, isPlaying: true, plan: plan, preferences: prefs, hasNextEpisode: true, nextEpisodeTitle: "第 2 话", now: t0.addingTimeInterval(3.1))
        #expect(tick3.autoAction == .seek(to: 100, from: 15, label: "已跳过片头", segmentID: intro.id))
        if case let .undo(prev, _) = tick3.prompt {
            #expect(prev == 15)
        } else {
            Issue.record("Expected undo prompt")
        }

        // Implicit offset delta detected when user scrubs back 6s right after a community skip
        let delta = controller.detectImplicitOffsetAdjustment(manualSeekTo: 94, now: t0.addingTimeInterval(4.5))
        #expect(delta == -6)

        // Undo returns previous time and clears banner; intro never re-triggers
        #expect(controller.performUndo() == 15)
        let afterUndo = controller.evaluate(currentTime: 16, duration: 1440, isPlaying: true, plan: plan, preferences: prefs, hasNextEpisode: true, nextEpisodeTitle: "第 2 话", now: t0.addingTimeInterval(5.0))
        #expect(afterUndo.prompt == .none)
        #expect(afterUndo.autoAction == nil)

        // Manual button mode shows button without countdown or auto-action
        var manualController = SkipPromptController()
        manualController.reset(episodeID: "ep-2")
        let manualPrefs = PlaybackPreferences(introSkipMode: .manualButton, outroSkipMode: .manualButton)
        let manualTick = manualController.evaluate(currentTime: 20, duration: 1440, isPlaying: true, plan: plan, preferences: manualPrefs, hasNextEpisode: true, nextEpisodeTitle: "第 2 话", now: t0)
        if case let .segment(_, _, _, _, countdown, _) = manualTick.prompt {
            #expect(countdown == nil)
        } else {
            Issue.record("Expected manual segment prompt")
        }
        #expect(manualTick.autoAction == nil)

        // Outro countdown fires playNextEpisode when there is no post-credits scene
        let outroTick0 = controller.evaluate(currentTime: 1345, duration: 1440, isPlaying: true, plan: plan, preferences: prefs, hasNextEpisode: true, nextEpisodeTitle: "第 2 话", now: t0.addingTimeInterval(10))
        if case let .segment(_, _, _, _, countdown, isOutroNext) = outroTick0.prompt {
            #expect(countdown == 5)
            #expect(isOutroNext == true)
        } else {
            Issue.record("Expected outro countdown")
        }
        let outroTick5 = controller.evaluate(currentTime: 1350, duration: 1440, isPlaying: true, plan: plan, preferences: prefs, hasNextEpisode: true, nextEpisodeTitle: "第 2 话", now: t0.addingTimeInterval(15.2))
        #expect(outroTick5.autoAction == .playNextEpisode(from: 1350, segmentID: outro.id))
    }

    @Test("Post-credits targets require a real scene away from the EOF tail window")
    func postCreditsTailValidation() {
        let outro = SkipSegment(kind: .outro, startTime: 1320, endTime: 1410, source: .theIntroDB)
        let validPlan = EpisodeSkipPlan(
            segments: [outro],
            hasPostCreditsScene: true,
            postCreditsStartTime: 1412
        )
        #expect(validPlan.postCreditsTarget(for: outro, episodeDuration: 1440) == 1412)
        #expect(validPlan.postCreditsTarget(for: outro, episodeDuration: 1416) == nil,
                "A 4s tail remainder must not seek near EOF")

        let invalidFallbackPlan = EpisodeSkipPlan(
            segments: [outro],
            hasPostCreditsScene: true,
            postCreditsStartTime: nil
        )
        #expect(invalidFallbackPlan.postCreditsTarget(for: outro, episodeDuration: 1440) == nil)

        // When no valid C-part exists, the outro prompt must switch to next episode semantics.
        var controller = SkipPromptController()
        controller.reset(episodeID: "ep-tail")
        let prefs = PlaybackPreferences(introSkipMode: .manualButton, outroSkipMode: .manualButton)
        let preview = EpisodeSkipPlan(
            segments: [outro],
            hasPostCreditsScene: true,
            postCreditsStartTime: 1418
        )
        let tick = controller.evaluate(
            currentTime: 1340,
            duration: 1420,
            isPlaying: true,
            plan: preview,
            preferences: prefs,
            hasNextEpisode: true,
            nextEpisodeTitle: "第 2 话",
            now: Date(timeIntervalSince1970: 100)
        )
        guard case let .segment(_, target, actionTitle, _, _, isOutroNext) = tick.prompt else {
            Issue.record("Expected an outro prompt")
            return
        }
        #expect(isOutroNext == true)
        #expect(actionTitle == "下一话")
        #expect(target < 1420)
    }
}
