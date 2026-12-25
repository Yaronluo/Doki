import Foundation
import AVFoundation
import Observation
import DokiCore
import DokiDanmaku
import DokiPlayback

/// Cross-platform `@Observable` coordinator managing the 5-layer OP/ED skip plan,
/// auto-skip countdowns, manual prompts, 5-second undo safety net, and implicit seek learning
/// for macOS, iOS, and tvOS players.
@MainActor
@Observable
public final class PlayerSkipCoordinator {
    public private(set) var episodeID: String = ""
    public private(set) var subjectID: String = ""
    public private(set) var plan: EpisodeSkipPlan = .empty
    public private(set) var activePrompt: ActiveSkipPrompt = .none
    /// Optional subtle notice when the user manually corrects right after a detected segment skip.
    /// Holds the signed offset delta in seconds (e.g. `+5` or `-4`) to apply to this subject.
    public private(set) var implicitOffsetSuggestion: Double?

    private var controller = SkipPromptController()
    private var loadedChapters: [SkipSegment] = []
    private var loadedCommunity: [SkipSegment] = []
    private var loadTask: Task<Void, Never>?
    private var lastLoadedEpisodeID: String = ""
    private var lastLoadedDuration: Double = 0
    private var currentEpisodeDuration: Double = 0
    private(set) var loadGeneration: Int = 0
#if DEBUG
    private var debugSkipSegments: [SkipSegment] = []
    private var debugHasPostCreditsScene = false
    private var debugPostCreditsStartTime: Double?
#endif

#if DEBUG
    /// UI-test-only deterministic plan used by `--demo-skip-segments`.
    public func applyDebugSkipSegments(
        _ segments: [SkipSegment],
        duration: Double,
        hasPostCreditsScene: Bool = false,
        postCreditsStartTime: Double? = nil
    ) {
        guard duration.isFinite, duration >= 60 else { return }
        debugSkipSegments = segments
        debugHasPostCreditsScene = hasPostCreditsScene
        debugPostCreditsStartTime = postCreditsStartTime
        plan = EpisodeSkipPlan(
            segments: segments,
            hasPostCreditsScene: hasPostCreditsScene,
            postCreditsStartTime: postCreditsStartTime
        )
    }
#endif

    public init() {}

    public func reset() {
        loadTask?.cancel()
        loadTask = nil
        loadGeneration &+= 1
        episodeID = ""
        subjectID = ""
        lastLoadedEpisodeID = ""
        lastLoadedDuration = 0
        currentEpisodeDuration = 0
        loadedChapters = []
        loadedCommunity = []
        plan = .empty
        activePrompt = .none
        implicitOffsetSuggestion = nil
        controller.reset(episodeID: "")
#if DEBUG
        debugSkipSegments = []
        debugHasPostCreditsScene = false
        debugPostCreditsStartTime = nil
#endif
    }

    /// Starts asynchronous L0 (AVAsset chapters) and L2 (TheIntroDB + AniSkip) resolution for an episode
    /// and immediately computes L1 (subject memory) + L3 (danmaku) so prompts are ready with zero delay.
    public func prepare(
        model: AppModel,
        subjectID: String,
        episodeID: String,
        episode: Episode?,
        asset: AVAsset?,
        duration: Double,
        danmakuTimeline: DanmakuTimeline?
    ) {
        let safeDuration = duration.isFinite && duration > 0 ? duration : (episode?.durationSeconds ?? 0)
        if self.episodeID != episodeID {
            loadTask?.cancel()
            loadTask = nil
            loadGeneration &+= 1
            self.episodeID = episodeID
            self.subjectID = subjectID
            lastLoadedEpisodeID = ""
            lastLoadedDuration = 0
            currentEpisodeDuration = 0
            loadedChapters = []
            loadedCommunity = []
            plan = .empty
            activePrompt = .none
            implicitOffsetSuggestion = nil
            controller.reset(episodeID: episodeID)
#if DEBUG
            debugSkipSegments = []
            debugHasPostCreditsScene = false
            debugPostCreditsStartTime = nil
#endif
        }

        // Immediately compute from L1 (per-subject memory) + L3 (danmaku if already present).
        recompute(
            model: model,
            subjectID: subjectID,
            duration: safeDuration,
            danmakuTimeline: danmakuTimeline
        )

        // Avoid refetching community segments for the same episode unless duration just became known.
        let needsNetworkOrChapters = lastLoadedEpisodeID != episodeID
            || (lastLoadedDuration < 60 && safeDuration >= 60)
        guard needsNetworkOrChapters, safeDuration >= 60 else { return }

        lastLoadedEpisodeID = episodeID
        lastLoadedDuration = safeDuration
        loadTask?.cancel()
        loadGeneration &+= 1
        let capturedGeneration = loadGeneration
        let capturedEpisodeID = episodeID
        let capturedSubjectID = subjectID

        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            async let communityTask: [SkipSegment] = model.fetchCommunitySkipSegments(
                subjectID: capturedSubjectID,
                episode: episode,
                duration: safeDuration
            )
            let chapters: [SkipSegment] = if let asset {
                await AVAssetChapterSkipExtractor.extract(from: asset, duration: safeDuration)
            } else {
                []
            }
            let community = await communityTask
            let timeline = episode.flatMap { model.realTimelines[$0.id] ?? model.offlinePackTimelines[$0.id] } ?? danmakuTimeline
            self.applyLoadedSegments(
                chapters: chapters,
                community: community,
                episodeID: capturedEpisodeID,
                subjectID: capturedSubjectID,
                generation: capturedGeneration,
                model: model,
                duration: max(safeDuration, self.currentEpisodeDuration),
                danmakuTimeline: timeline
            )
        }
    }

    /// Commits asynchronously resolved chapter/community segments only when they still belong
    /// to the current episode and load generation. Internal for deterministic cache-race tests.
    @discardableResult
    func applyLoadedSegments(
        chapters: [SkipSegment],
        community: [SkipSegment],
        episodeID: String,
        subjectID: String,
        generation: Int,
        model: AppModel,
        duration: Double,
        danmakuTimeline: DanmakuTimeline?
    ) -> Bool {
        guard !Task.isCancelled,
              self.episodeID == episodeID,
              self.subjectID == subjectID,
              loadGeneration == generation else { return false }
        loadedChapters = chapters
        loadedCommunity = community
        recompute(
            model: model,
            subjectID: subjectID,
            duration: currentEpisodeDuration > 0 ? currentEpisodeDuration : duration,
            danmakuTimeline: danmakuTimeline
        )
        return true
    }

    /// Synchronously rebuilds the merged skip plan (e.g. when danmaku finishes loading,
    /// duration updates, or the user marks/clears per-subject OP/ED memory).
    public func recompute(
        model: AppModel,
        subjectID: String,
        duration: Double,
        danmakuTimeline: DanmakuTimeline?
    ) {
        guard duration.isFinite else {
            plan = .empty
            return
        }
        if duration > 0 {
            currentEpisodeDuration = duration
        }
        guard duration >= 60 else {
            plan = .empty
            return
        }
        self.plan = model.buildEpisodeSkipPlan(
            subjectID: subjectID,
            duration: duration,
            chapters: loadedChapters,
            communitySegments: loadedCommunity,
            danmakuTimeline: danmakuTimeline
        )
#if DEBUG
        if !debugSkipSegments.isEmpty {
            self.plan = EpisodeSkipPlan(
                segments: debugSkipSegments,
                hasPostCreditsScene: debugHasPostCreditsScene,
                postCreditsStartTime: debugPostCreditsStartTime
            )
        }
#endif
    }

    /// Evaluates the current playback position and returns an automatic skip/next-episode action if due.
    @discardableResult
    public func tick(
        currentTime: Double,
        duration: Double,
        isPlaying: Bool,
        preferences: PlaybackPreferences,
        hasNextEpisode: Bool,
        nextEpisodeTitle: String?,
        now: Date = .now
    ) -> SkipAutoAction? {
        let outcome = controller.evaluate(
            currentTime: currentTime,
            duration: duration,
            isPlaying: isPlaying,
            plan: plan,
            preferences: preferences,
            hasNextEpisode: hasNextEpisode,
            nextEpisodeTitle: nextEpisodeTitle,
            now: now
        )
        if activePrompt != outcome.prompt {
            activePrompt = outcome.prompt
        }
        return outcome.autoAction
    }

    /// Executes the currently shown segment prompt immediately when the user clicks/taps it.
    public func triggerActiveSegment(currentTime: Double, now: Date = .now) -> SkipAutoAction? {
        guard case let .segment(segment, targetTime, _, _, _, isOutroNext) = activePrompt else {
            return nil
        }
        if isOutroNext {
            controller.dismiss(segmentID: segment.id)
            activePrompt = .none
            return .playNextEpisode(from: currentTime, segmentID: segment.id)
        }
        let label = segment.kind == .outro && !isOutroNext
            ? "已跳至片尾彩蛋"
            : "已跳过\(segment.kind.title)"
        controller.recordSkip(
            segmentID: segment.id,
            previousTime: currentTime,
            targetTime: targetTime,
            label: label,
            canCalibrateOffset: segment.source != .chapters,
            now: now
        )
        activePrompt = .undo(previousTime: currentTime, label: label)
        return .seek(to: targetTime, from: currentTime, label: label, segmentID: segment.id)
    }

    /// Performs a smart intro skip: jumps to the detected intro end if inside it,
    /// or jumps forward by this subject's relative OP duration (`+Ns`), arming Undo either way.
    public func manualSkipIntroTarget(
        model: AppModel,
        subjectID: String,
        currentTime: Double,
        duration: Double,
        now: Date = .now
    ) -> (targetTime: Double, label: String)? {
        if let intro = plan.introSegment, currentTime < intro.endTime - 2, currentTime >= max(0, intro.startTime - 10) {
            let target = plan.skipTarget(for: intro, episodeDuration: duration)
            let label = "已跳过片头"
            controller.recordSkip(
                segmentID: intro.id,
                previousTime: currentTime,
                targetTime: target,
                label: label,
                canCalibrateOffset: intro.source != .chapters,
                now: now
            )
            activePrompt = .undo(previousTime: currentTime, label: label)
            return (target, label)
        }
        let seconds = model.effectiveSkipDurationSeconds(for: subjectID)
        guard seconds > 0 else { return nil }
        let target = PlaybackTiming.clampedSeek(currentTime + Double(seconds), duration: duration)
        let label = "已快进片头 \(seconds) 秒"
        controller.recordSkip(
            segmentID: nil,
            previousTime: currentTime,
            targetTime: target,
            label: label,
            canCalibrateOffset: false,
            now: now
        )
        activePrompt = .undo(previousTime: currentTime, label: label)
        return (target, label)
    }

    /// Performs a smart outro skip: jumps to post-credits or next episode when inside a detected ED,
    /// or jumps forward by this subject's relative ED duration (`+Ns`) so mid-episode EDs work too.
    public func manualSkipOutroAction(
        model: AppModel,
        subjectID: String,
        currentTime: Double,
        duration: Double,
        hasNextEpisode: Bool,
        now: Date = .now
    ) -> SkipAutoAction? {
        if let outro = plan.outroSegment, currentTime >= max(0, outro.startTime - 15), currentTime < outro.endTime - 2 {
            if let target = plan.postCreditsTarget(for: outro, episodeDuration: duration) {
                let label = "已跳至片尾彩蛋"
                controller.recordSkip(
                    segmentID: outro.id,
                    previousTime: currentTime,
                    targetTime: target,
                    label: label,
                    canCalibrateOffset: outro.source != .chapters,
                    now: now
                )
                activePrompt = .undo(previousTime: currentTime, label: label)
                return .seek(to: target, from: currentTime, label: label, segmentID: outro.id)
            }
            if hasNextEpisode {
                controller.dismiss(segmentID: outro.id)
                activePrompt = .none
                return .playNextEpisode(from: currentTime, segmentID: outro.id)
            }
            controller.recordSkip(
                segmentID: outro.id,
                previousTime: currentTime,
                targetTime: duration,
                label: "已跳到结尾",
                canCalibrateOffset: false,
                now: now
            )
            controller.clearUndo()
            activePrompt = .none
            return .finishEpisode(label: "已跳到结尾", segmentID: outro.id)
        }
        let seconds = model.effectiveSkipDurationSeconds(for: subjectID)
        guard seconds > 0 else { return nil }
        let target = PlaybackTiming.clampedSeek(currentTime + Double(seconds), duration: duration)
        if duration.isFinite, duration > 0,
           duration - target <= PlaybackProgressPolicy.nearEndThresholdSeconds {
            if hasNextEpisode {
                controller.dismiss(segmentID: "manual-outro")
                activePrompt = .none
                return .playNextEpisode(from: currentTime, segmentID: "manual-outro")
            }
            let label = "已跳到结尾"
            controller.recordSkip(
                segmentID: nil,
                previousTime: currentTime,
                targetTime: duration,
                label: label,
                canCalibrateOffset: false,
                now: now
            )
            controller.clearUndo()
            activePrompt = .none
            return .finishEpisode(label: label, segmentID: "manual-outro")
        }
        let label = "已快进片尾 \(seconds) 秒"
        controller.recordSkip(
            segmentID: nil,
            previousTime: currentTime,
            targetTime: target,
            label: label,
            canCalibrateOffset: false,
            now: now
        )
        activePrompt = .undo(previousTime: currentTime, label: label)
        return .seek(to: target, from: currentTime, label: label, segmentID: "manual-outro")
    }

    /// Whether this episode has a community or danmaku segment that benefits from offset calibration.
    public var canCalibrateOffset: Bool {
        plan.hasCalibratableSegment
    }

    /// When the current playback position is within ±30s of a detected non-chapter OP end
    /// or ED start, returns a contextual alignment action label and signed delta in seconds.
    public func suggestedAlignmentDelta(at currentTime: Double) -> (label: String, delta: Double)? {
        guard currentTime.isFinite else { return nil }
        if let intro = plan.introSegment, intro.source != .chapters {
            let delta = (currentTime - intro.endTime).rounded()
            if abs(delta) >= 1 && abs(delta) <= 30 {
                return ("以此位置对齐片头终点", delta)
            }
        }
        if let outro = plan.outroSegment, outro.source != .chapters {
            let delta = (currentTime - outro.startTime).rounded()
            if abs(delta) >= 1 && abs(delta) <= 30 {
                return ("以此位置对齐片尾起点", delta)
            }
        }
        return nil
    }

    /// Dismisses the active prompt (or cancels an active auto-skip countdown) for this episode.
    public func dismissActivePrompt() {
        switch activePrompt {
        case .segment(let segment, _, _, _, _, _):
            controller.dismiss(segmentID: segment.id)
            activePrompt = .none
        case .undo:
            controller.clearUndo()
            activePrompt = .none
        case .none:
            break
        }
    }

    /// Undoes the most recent skip and returns the previous playback position.
    public func undoLastSkip() -> Double? {
        guard let previous = controller.performUndo() else { return nil }
        activePrompt = .none
        return previous
    }

    /// Observes a manual user seek to detect subtle post-skip corrections and offer saving a per-subject offset.
    public func noteManualSeek(to newTime: Double, now: Date = .now) {
        if let delta = controller.detectImplicitOffsetAdjustment(manualSeekTo: newTime, now: now) {
            implicitOffsetSuggestion = delta
        }
    }

    public func consumeImplicitOffsetSuggestion() -> Double? {
        defer { implicitOffsetSuggestion = nil }
        return implicitOffsetSuggestion
    }
}

/// Single source of truth for the media duration used by skip plans, menus, and actions.
public enum PlayerSkipTiming {
    public static func effectiveEpisodeDuration(playerDuration: Double, routeDuration: Double) -> Double {
        if playerDuration.isFinite, playerDuration > 0 { return playerDuration }
        if routeDuration.isFinite, routeDuration > 0 { return routeDuration }
        return 0
    }
}

/// Serializes skip/next/finish side effects outside native menu and SwiftUI update callbacks.
/// The first main-actor hop lets the native menu, AVKit contextual action, or view transaction
/// return before player state, routes, or overlays are mutated.
@MainActor
public final class PlayerSkipActionDispatcher {
    private var activeKey: String?
    private var activeTask: Task<Void, Never>?

    public init() {}

    public func submit(
        sessionID: String,
        key: String,
        operation: @escaping @MainActor () async -> Void
    ) {
        let scopedKey = "\(sessionID)|\(key)"
        if activeKey == scopedKey, activeTask != nil { return }
        activeTask?.cancel()
        activeKey = scopedKey
        activeTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled, self.activeKey == scopedKey else { return }
            await operation()
            guard !Task.isCancelled, self.activeKey == scopedKey else { return }
            self.activeKey = nil
            self.activeTask = nil
        }
    }

    public func submit(
        sessionID: String,
        action: SkipAutoAction,
        operation: @escaping @MainActor () async -> Void
    ) {
        submit(sessionID: sessionID, key: action.dispatchKey, operation: operation)
    }

    public func reset() {
        activeTask?.cancel()
        activeTask = nil
        activeKey = nil
    }
}

private extension SkipAutoAction {
    var dispatchKey: String {
        switch self {
        case let .seek(target, _, _, segmentID):
            return "seek|\(segmentID)|\(Int((target * 1000).rounded()))"
        case let .playNextEpisode(_, segmentID):
            return "next|\(segmentID)"
        case let .finishEpisode(_, segmentID):
            return "finish|\(segmentID)"
        }
    }
}

@MainActor
public extension AppModel {
    /// Returns the remembered per-subject OP/ED skip settings (synced via `subject_track`).
    func subjectSkipMemory(for subjectID: String) -> SubjectSkipPreference? {
        guard let mem = subjectTrackPreferences[subjectID]?.skipMemory?.normalized(),
              !mem.isEmpty else {
            return nil
        }
        return mem
    }

    /// Effective per-subject skip policy override (defaults to `.inheritGlobal`).
    func effectiveSkipPolicy(for subjectID: String) -> SubjectSkipPolicy {
        subjectSkipMemory(for: subjectID)?.effectivePolicy ?? .inheritGlobal
    }

    /// Global `PlaybackPreferences` combined with any per-subject policy override.
    func effectivePlaybackPreferences(for subjectID: String) -> PlaybackPreferences {
        playbackPreferences.applyingSubjectSkipPolicy(effectiveSkipPolicy(for: subjectID))
    }

    /// Relative OP/ED jump duration in seconds for this subject (used by explicit manual skip actions).
    func effectiveSkipDurationSeconds(for subjectID: String) -> Int {
        if let custom = subjectSkipMemory(for: subjectID)?.introDurationSeconds, custom > 0 {
            return custom
        }
        return playbackPreferences.opEdSkipSeconds > 0 ? playbackPreferences.opEdSkipSeconds : 90
    }

    /// Fallback manual intro pill seconds honoring both global `introSkipMode` and per-subject policy.
    func effectiveManualSkipIntroSeconds(for subjectID: String) -> Int? {
        let effective = effectivePlaybackPreferences(for: subjectID)
        guard effective.introSkipMode != .off else { return nil }
        if let customDuration = subjectSkipMemory(for: subjectID)?.introDurationSeconds, customDuration > 0 {
            return customDuration
        }
        return effective.skipIntroSeconds
    }

    /// Saves a per-subject skip policy override (`inheritGlobal` clears the override) and syncs it.
    func setSubjectSkipPolicy(_ policy: SubjectSkipPolicy, for subjectID: String) {
        guard !subjectID.isEmpty else { return }
        mutateSubjectSkipMemory(for: subjectID) { mem in
            mem.policy = policy == .inheritGlobal ? nil : policy
        }
    }

    /// Sets an explicit per-subject stream time offset (`-30...30s`, `0` clears it) and syncs it.
    func setSubjectSkipOffset(_ offsetSeconds: Double, for subjectID: String) {
        guard !subjectID.isEmpty, offsetSeconds.isFinite else { return }
        let clamped = min(max(offsetSeconds, -30), 30).rounded()
        mutateSubjectSkipMemory(for: subjectID) { mem in
            mem.offsetSeconds = abs(clamped) >= 1 ? clamped : nil
        }
    }

    /// Nudges this subject's stream time offset by `deltaSeconds` (clamped `-30...30s`) and syncs it.
    @discardableResult
    func adjustSubjectSkipOffset(by deltaSeconds: Double, for subjectID: String) -> Double {
        let current = subjectSkipMemory(for: subjectID)?.effectiveOffsetSeconds ?? 0
        let updated = min(max(current + deltaSeconds, -30), 30).rounded()
        setSubjectSkipOffset(updated, for: subjectID)
        return abs(updated) >= 1 ? updated : 0
    }

    /// Sets a per-subject relative OP/ED skip duration (`nil` reverts to global setting) and syncs it.
    func setSubjectSkipDuration(_ seconds: Int?, for subjectID: String) {
        guard !subjectID.isEmpty else { return }
        mutateSubjectSkipMemory(for: subjectID) { mem in
            if let seconds, seconds > 0 {
                mem.introDurationSeconds = min(max(seconds, 15), 180)
            } else {
                mem.introDurationSeconds = nil
            }
        }
    }

    /// Nudges this subject's relative OP/ED skip duration by `deltaSeconds` (1s precision, clamped `15...180s`) and syncs it.
    @discardableResult
    func adjustSubjectSkipDuration(by deltaSeconds: Int, for subjectID: String) -> Int {
        let current = effectiveSkipDurationSeconds(for: subjectID)
        let updated = min(max(current + deltaSeconds, 15), 180)
        setSubjectSkipDuration(updated, for: subjectID)
        return updated
    }

    private func mutateSubjectSkipMemory(
        for subjectID: String,
        _ mutate: (inout SubjectSkipPreference) -> Void
    ) {
        var pref = subjectTrackPreferences[subjectID] ?? SubjectTrackPreference()
        var mem = pref.skipMemory ?? SubjectSkipPreference()
        mutate(&mem)
        mem.updatedAt = .now
        let normalized = mem.normalized()
        pref.skipMemory = normalized.isEmpty ? nil : normalized
        pref.updatedAt = .now
        if pref.isEmpty {
            subjectTrackPreferences.removeValue(forKey: subjectID)
        } else {
            subjectTrackPreferences[subjectID] = pref
        }
        persistSubjectTrackPreferences()
    }

    /// Clears only the per-subject OP/ED memory while preserving audio/subtitle track memory.
    func clearSubjectSkipMemory(subjectID: String) {
        guard var pref = subjectTrackPreferences[subjectID] else { return }
        pref.skipMemory = nil
        pref.updatedAt = .now
        if pref.isEmpty {
            subjectTrackPreferences.removeValue(forKey: subjectID)
        } else {
            subjectTrackPreferences[subjectID] = pref
        }
        persistSubjectTrackPreferences()
    }

    /// Fetches L2 community skip entries (TheIntroDB v4 + AniSkip v2) for the given episode.
    /// Safe to call asynchronously after video startup; always returns `[]` on error or in fixture mode.
    func fetchCommunitySkipSegments(
        subjectID: String,
        episode: Episode?,
        duration: Double
    ) async -> [SkipSegment] {
        guard playbackPreferences.smartSkipCommunityEnabled,
              !usesFixtures,
              let episode,
              let subject = subject(id: subjectID),
              subject.bgmSubjectId > 0 else {
            return []
        }

        let mapping = await PublicArtworkMap.shared.lookup(subject.bgmSubjectId)
        let subjectEpisodes = episodes(for: subject)
            .filter { !$0.isProvisional && $0.sort.isFinite }
            .sorted { ($0.sort, $0.id) < ($1.sort, $1.id) }
        let orderedIndex = subjectEpisodes.firstIndex(where: { $0.id == episode.id })

        guard let identity = DirectTMDBClient.resolveEpisodeIdentity(
            mapping: mapping,
            episodeSort: episode.sort,
            orderedMainIndex: orderedIndex
        ) else {
            return []
        }

        let raw = await CommunitySkipClient.shared.fetchSegments(
            identity: identity,
            episodeDuration: duration
        )
        return Self.convertCommunityEntries(raw, episodeDuration: duration)
    }

    /// Builds a merged `EpisodeSkipPlan` synchronously from already-available inputs
    /// (L0 chapters, L1 community segments, L2 danmaku hints + per-subject offset/policy).
    func buildEpisodeSkipPlan(
        subjectID: String,
        duration: Double,
        chapters: [SkipSegment],
        communitySegments: [SkipSegment],
        danmakuTimeline: DanmakuTimeline?
    ) -> EpisodeSkipPlan {
        let userMemory = subjectSkipMemory(for: subjectID)
        if userMemory?.effectivePolicy == .manualDurationOnly {
            return .empty
        }
        let hints: SkipCalibrationHints? = {
            guard playbackPreferences.smartSkipDanmakuEnabled,
                  let timeline = danmakuTimeline else { return nil }
            let analyzed = DanmakuSkipAnalyzer.analyze(timeline: timeline, duration: duration)
            guard !analyzed.isEmpty else { return nil }
            return SkipCalibrationHints(
                introStart: analyzed.introStart,
                introEnd: analyzed.introEnd,
                introConfidence: analyzed.introConfidence,
                outroStart: analyzed.outroStart,
                outroEnd: analyzed.outroEnd,
                outroConfidence: analyzed.outroConfidence,
                hasPostCreditsEgg: analyzed.hasPostCreditsEgg,
                postCreditsStart: analyzed.postCreditsStart
            )
        }()

        return EpisodeSkipPlan.build(
            duration: duration,
            chapters: chapters,
            userMemory: userMemory,
            communitySegments: communitySegments,
            danmakuHints: hints
        )
    }

    nonisolated static func convertCommunityEntries(
        _ entries: [CommunitySkipEntry],
        episodeDuration: Double
    ) -> [SkipSegment] {
        entries.compactMap { entry in
            let end = entry.endTime ?? (episodeDuration > entry.startTime ? episodeDuration : 0)
            guard end > entry.startTime + 5 else { return nil }
            let kind: SkipSegmentKind = switch entry.kind {
            case .recap: .recap
            case .intro: .intro
            case .outro: .outro
            case .preview: .preview
            }
            let source: SkipSegmentSource = switch entry.provider {
            case .theIntroDB: .theIntroDB
            case .aniSkip: .aniSkip
            }
            return SkipSegment(
                kind: kind,
                startTime: entry.startTime,
                endTime: end,
                source: source,
                confidence: entry.confidence,
                allowsAutoSkip: true,
                referenceDuration: entry.referenceDuration
            )
        }
    }
}
