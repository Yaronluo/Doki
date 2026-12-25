import Foundation
import AVFoundation
import DokiCore

public enum SkipSegmentKind: String, Codable, Hashable, Sendable {
    case recap
    case intro
    case outro
    case preview

    public var title: String {
        switch self {
        case .recap: "前情提要"
        case .intro: "片头"
        case .outro: "片尾"
        case .preview: "片尾彩蛋 / 预告"
        }
    }

    public var skipActionTitle: String {
        switch self {
        case .recap: "跳过前情"
        case .intro: "跳过片头"
        case .outro: "跳过片尾"
        case .preview: "跳过预告"
        }
    }

    public var isIntroLike: Bool {
        self == .intro || self == .recap
    }
}

public enum SkipSegmentSource: String, Codable, Hashable, Sendable {
    case chapters
    case userMemory
    case theIntroDB
    case aniSkip
    case danmaku

    public var title: String {
        switch self {
        case .chapters: "视频章节"
        case .userMemory: "本番记忆"
        case .theIntroDB: "TheIntroDB"
        case .aniSkip: "AniSkip"
        case .danmaku: "弹幕识别"
        }
    }

    /// Higher priority wins when merging overlapping segments of the same kind.
    public var priority: Int {
        switch self {
        case .chapters: 50
        case .userMemory: 40
        case .theIntroDB: 30
        case .aniSkip: 25
        case .danmaku: 15
        }
    }
}

public struct SkipSegment: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let kind: SkipSegmentKind
    public let startTime: Double
    public let endTime: Double
    public let source: SkipSegmentSource
    public let confidence: Double
    public let allowsAutoSkip: Bool
    /// Optional reference episode duration supplied by community databases (e.g. AniSkip).
    public let referenceDuration: Double?

    public init(
        id: String? = nil,
        kind: SkipSegmentKind,
        startTime: Double,
        endTime: Double,
        source: SkipSegmentSource,
        confidence: Double = 0.9,
        allowsAutoSkip: Bool = true,
        referenceDuration: Double? = nil
    ) {
        let clampedStart = max(0, startTime.isFinite ? startTime : 0)
        let clampedEnd = max(clampedStart, endTime.isFinite ? endTime : clampedStart)
        self.id = id ?? "\(kind.rawValue)-\(source.rawValue)-\(Int(clampedStart.rounded()))-\(Int(clampedEnd.rounded()))"
        self.kind = kind
        self.startTime = clampedStart
        self.endTime = clampedEnd
        self.source = source
        self.confidence = min(max(confidence, 0), 1)
        self.allowsAutoSkip = allowsAutoSkip
        self.referenceDuration = referenceDuration
    }

    public var duration: Double {
        max(0, endTime - startTime)
    }

    public func contains(_ mediaTime: Double, endMargin: Double = 1.5) -> Bool {
        guard mediaTime.isFinite, duration >= 5 else { return false }
        let effectiveEnd = max(startTime + 1, endTime - endMargin)
        return mediaTime >= startTime && mediaTime < effectiveEnd
    }

    public func shifted(by delta: Double, maxDuration: Double) -> SkipSegment {
        let newStart = max(0, startTime + delta)
        let rawEnd = endTime + delta
        let newEnd = maxDuration > 0 ? min(maxDuration, rawEnd) : max(newStart, rawEnd)
        return SkipSegment(
            id: id,
            kind: kind,
            startTime: newStart,
            endTime: max(newStart, newEnd),
            source: source,
            confidence: confidence,
            allowsAutoSkip: allowsAutoSkip,
            referenceDuration: referenceDuration
        )
    }

    public func withAutoSkip(_ allowed: Bool) -> SkipSegment {
        SkipSegment(
            id: id,
            kind: kind,
            startTime: startTime,
            endTime: endTime,
            source: source,
            confidence: confidence,
            allowsAutoSkip: allowed,
            referenceDuration: referenceDuration
        )
    }
}

/// Lightweight calibration hints (e.g. extracted from danmaku timeline in DokiDanmaku)
/// passed into `EpisodeSkipPlan.build(...)` without coupling `DokiPlayback` to `DokiDanmaku`.
public struct SkipCalibrationHints: Sendable, Hashable {
    public let introStart: Double?
    public let introEnd: Double?
    public let introConfidence: Double
    public let outroStart: Double?
    public let outroEnd: Double?
    public let outroConfidence: Double
    public let hasPostCreditsEgg: Bool
    public let postCreditsStart: Double?

    public init(
        introStart: Double? = nil,
        introEnd: Double? = nil,
        introConfidence: Double = 0,
        outroStart: Double? = nil,
        outroEnd: Double? = nil,
        outroConfidence: Double = 0,
        hasPostCreditsEgg: Bool = false,
        postCreditsStart: Double? = nil
    ) {
        self.introStart = introStart
        self.introEnd = introEnd
        self.introConfidence = introConfidence
        self.outroStart = outroStart
        self.outroEnd = outroEnd
        self.outroConfidence = outroConfidence
        self.hasPostCreditsEgg = hasPostCreditsEgg
        self.postCreditsStart = postCreditsStart
    }
}

/// Complete, merged, duration-validated skip plan for one episode playback session.
public struct EpisodeSkipPlan: Codable, Hashable, Sendable {
    public static let empty = EpisodeSkipPlan(
        segments: [],
        hasPostCreditsScene: false,
        postCreditsStartTime: nil,
        sourceSummary: "",
        calibratedWithDanmaku: false,
        appliedUserOffsetSeconds: 0
    )

    public let segments: [SkipSegment]
    public let hasPostCreditsScene: Bool
    public let postCreditsStartTime: Double?
    public let sourceSummary: String
    public let calibratedWithDanmaku: Bool
    public let appliedUserOffsetSeconds: Double

    public init(
        segments: [SkipSegment],
        hasPostCreditsScene: Bool = false,
        postCreditsStartTime: Double? = nil,
        sourceSummary: String = "",
        calibratedWithDanmaku: Bool = false,
        appliedUserOffsetSeconds: Double = 0
    ) {
        self.segments = segments.sorted { ($0.startTime, $0.endTime) < ($1.startTime, $1.endTime) }
        self.hasPostCreditsScene = hasPostCreditsScene
        self.postCreditsStartTime = postCreditsStartTime
        self.sourceSummary = sourceSummary
        self.calibratedWithDanmaku = calibratedWithDanmaku
        self.appliedUserOffsetSeconds = appliedUserOffsetSeconds
    }

    public var isEmpty: Bool { segments.isEmpty }
    public var introSegment: SkipSegment? { segments.first { $0.kind == .intro } }
    public var recapSegment: SkipSegment? { segments.first { $0.kind == .recap } }
    public var outroSegment: SkipSegment? { segments.first { $0.kind == .outro } }
    public var previewSegment: SkipSegment? { segments.first { $0.kind == .preview } }

    /// Whether this episode contains at least one community or danmaku segment
    /// whose timestamps can be calibrated with a per-subject stream offset.
    public var hasCalibratableSegment: Bool {
        segments.contains { $0.source != .chapters && $0.kind != .preview }
    }

    public static func formatSignedOffset(_ seconds: Double) -> String {
        let rounded = Int(seconds.rounded())
        if rounded > 0 { return "+\(rounded)s" }
        if rounded < 0 { return "\(rounded)s" }
        return "0s"
    }

    /// Segments worth highlighting on the seek bar (OP / Recap / ED).
    public var seekBarSegments: [SkipSegment] {
        segments.filter { $0.kind != .preview && $0.duration >= 10 }
    }

    /// Returns the active skip segment at `mediaTime`, preferring intro/recap/outro over preview.
    public func activeSegment(at mediaTime: Double) -> SkipSegment? {
        for segment in segments where segment.kind != .preview {
            if segment.contains(mediaTime) {
                return segment
            }
        }
        return nil
    }

    /// Validated landing time for a real post-credits scene. Returns nil when the
    /// episode has no verified post-credits segment or when jumping there would
    /// land inside the tail-end race window (within `nearEndThresholdSeconds` of EOF).
    public func postCreditsTarget(for segment: SkipSegment, episodeDuration: Double) -> Double? {
        guard segment.kind == .outro,
              hasPostCreditsScene,
              let postStart = postCreditsStartTime,
              postStart.isFinite,
              episodeDuration.isFinite,
              episodeDuration > 0 else { return nil }
        let safeTarget = max(segment.endTime - 1, postStart)
        guard safeTarget.isFinite,
              safeTarget > segment.startTime,
              safeTarget < episodeDuration - PlaybackProgressPolicy.nearEndThresholdSeconds else {
            return nil
        }
        return PlaybackTiming.clampedSeek(safeTarget, duration: episodeDuration)
    }

    /// Target time when skipping the given segment. For `.outro` with a validated
    /// post-credits scene/preview, lands at the start of the post-credits scene.
    public func skipTarget(for segment: SkipSegment, episodeDuration: Double) -> Double {
        if segment.kind == .outro,
           let target = postCreditsTarget(for: segment, episodeDuration: episodeDuration) {
            return target
        }
        return PlaybackTiming.clampedSeek(segment.endTime, duration: episodeDuration)
    }

    /// Builds a validated, prioritized plan from L0 (chapters), L1 (per-subject memory),
    /// L2 (TheIntroDB + AniSkip), and L3 (danmaku rule hints + offset calibration + egg detection).
    public static func build(
        duration: Double,
        chapters: [SkipSegment] = [],
        userMemory: SubjectSkipPreference? = nil,
        communitySegments: [SkipSegment] = [],
        danmakuHints: SkipCalibrationHints? = nil
    ) -> EpisodeSkipPlan {
        guard duration.isFinite, duration >= 60 else { return .empty }

        var candidatesByKind: [SkipSegmentKind: [SkipSegment]] = [:]

        func appendValid(_ segment: SkipSegment) {
            let clampedStart = min(max(0, segment.startTime), duration)
            let clampedEnd = min(max(clampedStart, segment.endTime), duration)
            let span = clampedEnd - clampedStart
            guard span >= 12 else { return }
            if segment.kind == .intro || segment.kind == .recap {
                guard clampedStart <= min(600, duration * 0.45), span <= 210 else { return }
            } else if segment.kind == .outro {
                guard clampedStart >= duration * 0.55, span <= 240 else { return }
            }
            var validated = SkipSegment(
                id: segment.id,
                kind: segment.kind,
                startTime: clampedStart,
                endTime: clampedEnd,
                source: segment.source,
                confidence: segment.confidence,
                allowsAutoSkip: segment.allowsAutoSkip,
                referenceDuration: segment.referenceDuration
            )
            // If a community entry carries a reference duration that differs materially
            // (> 25s) from the actual stream duration, keep it as manual-only to prevent mis-skips.
            if let refDur = validated.referenceDuration, refDur > 60 {
                let diff = abs(refDur - duration)
                if diff > 90 {
                    return // Wrong cut / merged episode — discard.
                }
                if diff > 25 {
                    validated = validated.withAutoSkip(false)
                }
            }
            candidatesByKind[validated.kind, default: []].append(validated)
        }

        // L0: Container chapters (aligned to this exact media file)
        for seg in chapters { appendValid(seg) }

        // L1: Community per-episode segments (TheIntroDB & AniSkip)
        for seg in communitySegments { appendValid(seg) }

        // L2: Danmaku rule engine per-episode segments (fallback when chapters/community didn't supply that kind)
        if let hints = danmakuHints {
            if let start = hints.introStart, let end = hints.introEnd, end - start >= 20 {
                appendValid(SkipSegment(
                    kind: .intro,
                    startTime: start,
                    endTime: end,
                    source: .danmaku,
                    confidence: hints.introConfidence,
                    allowsAutoSkip: hints.introConfidence >= 0.72
                ))
            }
            if let start = hints.outroStart, let end = hints.outroEnd, end - start >= 20 {
                appendValid(SkipSegment(
                    kind: .outro,
                    startTime: start,
                    endTime: end,
                    source: .danmaku,
                    confidence: hints.outroConfidence,
                    allowsAutoSkip: hints.outroConfidence >= 0.72
                ))
            }
        }

        // Pick best winner per kind by (source priority, closeness to actual duration, confidence).
        var chosen: [SkipSegmentKind: SkipSegment] = [:]
        for (kind, list) in candidatesByKind {
            let winner = list.max { lhs, rhs in
                if lhs.source.priority != rhs.source.priority {
                    return lhs.source.priority < rhs.source.priority
                }
                let lhsDurGap = lhs.referenceDuration.map { abs($0 - duration) } ?? 0
                let rhsDurGap = rhs.referenceDuration.map { abs($0 - duration) } ?? 0
                if abs(lhsDurGap - rhsDurGap) > 3 {
                    return lhsDurGap > rhsDurGap
                }
                return lhs.confidence < rhs.confidence
            }
            if let winner {
                chosen[kind] = winner
            }
        }

        // Apply per-subject stream offset (user-calibrated) to non-chapter segments,
        // preserving each episode's distinct OP/ED position while fixing constant pre-roll/cut drift.
        let userOffset = userMemory?.normalized().effectiveOffsetSeconds ?? 0
        var appliedUserOffset: Double = 0
        var calibratedWithDanmaku = false
        if abs(userOffset) >= 1 {
            var shiftedAny = false
            for (kind, seg) in chosen where seg.source != .chapters {
                let shifted = seg.shifted(by: userOffset, maxDuration: duration)
                if shifted.duration >= 10 {
                    chosen[kind] = shifted
                    shiftedAny = true
                } else {
                    chosen.removeValue(forKey: kind)
                }
            }
            if shiftedAny {
                appliedUserOffset = userOffset
            }
        } else if let hints = danmakuHints,
                  let intro = chosen[.intro],
                  (intro.source == .theIntroDB || intro.source == .aniSkip),
                  hints.introConfidence >= 0.75,
                  let danmakuStart = hints.introStart {
            // Gentle automatic danmaku offset calibration when the user has not set an explicit offset.
            let delta = danmakuStart - intro.startTime
            if abs(delta) >= 2.0 && abs(delta) <= 12.0 {
                chosen[.intro] = intro.shifted(by: delta, maxDuration: duration)
                calibratedWithDanmaku = true
            }
        }

        // Determine post-credits scene / preview presence so skipping ED doesn't skip C-part.
        var hasPostCredits = false
        var postCreditsStart: Double?

        if let preview = chosen[.preview], let outro = chosen[.outro], preview.startTime >= outro.endTime - 3 {
            hasPostCredits = true
            postCreditsStart = preview.startTime
        } else if let outro = chosen[.outro], duration - outro.endTime >= 15 {
            // Explicit gap of >= 15s after ED end implies C-part / next-episode preview.
            hasPostCredits = true
            postCreditsStart = outro.endTime
        }

        if let hints = danmakuHints, hints.hasPostCreditsEgg {
            hasPostCredits = true
            if postCreditsStart == nil {
                postCreditsStart = hints.postCreditsStart ?? chosen[.outro]?.endTime
            }
        }

        let orderedSegments = chosen.values.sorted { ($0.startTime, $0.endTime) < ($1.startTime, $1.endTime) }
        let primarySources = Array(Set(orderedSegments.filter { $0.kind != .preview }.map(\.source)))
            .sorted { $0.priority > $1.priority }
        var summary = primarySources.map(\.title).joined(separator: " + ")
        if abs(appliedUserOffset) >= 1 && !summary.isEmpty {
            summary += " · 偏移 \(Self.formatSignedOffset(appliedUserOffset))"
        } else if calibratedWithDanmaku && !summary.contains("弹幕") {
            summary += " · 弹幕校准"
        }

        return EpisodeSkipPlan(
            segments: orderedSegments,
            hasPostCreditsScene: hasPostCredits,
            postCreditsStartTime: postCreditsStart,
            sourceSummary: summary,
            calibratedWithDanmaku: calibratedWithDanmaku,
            appliedUserOffsetSeconds: appliedUserOffset
        )
    }
}

/// Extracts L0 skip segments from native MP4/MKV/MOV chapter metadata groups when available.
public enum AVAssetChapterSkipExtractor {
    @MainActor
    public static func extract(from asset: AVAsset, duration: Double) async -> [SkipSegment] {
        guard duration.isFinite, duration >= 60 else { return [] }
        do {
            let locales = try await asset.load(.availableChapterLocales)
            guard !locales.isEmpty else { return [] }
            let preferred = Locale.preferredLanguages.isEmpty ? ["zh-Hans", "ja", "en"] : Locale.preferredLanguages
            let groups = try await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: preferred)
            var rawEntries: [(title: String, start: Double, end: Double)] = []
            for group in groups {
                let start = CMTimeGetSeconds(group.timeRange.start)
                let end = CMTimeGetSeconds(CMTimeRangeGetEnd(group.timeRange))
                guard start.isFinite, end.isFinite, end > start else { continue }
                var titleText = ""
                for item in group.items where item.commonKey == .commonKeyTitle {
                    if let value = try? await item.load(.stringValue), !value.isEmpty {
                        titleText = value
                        break
                    }
                }
                if !titleText.isEmpty {
                    rawEntries.append((titleText, start, end))
                }
            }
            return parseChapters(rawEntries, duration: duration)
        } catch {
            return []
        }
    }

    /// Pure parser separated for deterministic host unit testing.
    public static func parseChapters(
        _ chapters: [(title: String, start: Double, end: Double)],
        duration: Double
    ) -> [SkipSegment] {
        var result: [SkipSegment] = []
        for entry in chapters {
            guard entry.end > entry.start, entry.end - entry.start >= 12 else { continue }
            guard let kind = classifyChapterTitle(entry.title, start: entry.start, duration: duration) else { continue }
            result.append(SkipSegment(
                kind: kind,
                startTime: entry.start,
                endTime: min(entry.end, duration),
                source: .chapters,
                confidence: 1.0,
                allowsAutoSkip: true
            ))
        }
        return result
    }

    public static func classifyChapterTitle(_ title: String, start: Double, duration: Double) -> SkipSegmentKind? {
        let lower = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        let recapTokens = ["recap", "previously", "前情", "上集回顾", "あらすじ"]
        if recapTokens.contains(where: { lower.contains($0) }), start < duration * 0.4 {
            return .recap
        }
        let introExact: Set<String> = ["op", "op1", "op2", "opening", "intro", "片头", "片头曲", "オープニング"]
        if introExact.contains(lower)
            || lower.hasPrefix("op ") || lower.hasPrefix("op:") || lower.hasPrefix("opening")
            || lower.contains("片头") || lower.contains("オープニング") {
            return start < duration * 0.45 ? .intro : nil
        }
        let outroExact: Set<String> = ["ed", "ed1", "ed2", "ending", "outro", "credits", "片尾", "片尾曲", "エンディング"]
        if outroExact.contains(lower)
            || lower.hasPrefix("ed ") || lower.hasPrefix("ed:") || lower.hasPrefix("ending")
            || lower.contains("片尾") || lower.contains("credits") || lower.contains("エンディング") {
            return start > duration * 0.55 ? .outro : nil
        }
        let previewTokens = ["preview", "next episode", "予告", "次回", "预告", "下集", "彩蛋", "post-credit", "c-part", "c part"]
        if previewTokens.contains(where: { lower.contains($0) }), start > duration * 0.7 {
            return .preview
        }
        return nil
    }
}

/// Active skip prompt presented by any of the three platform players.
public enum ActiveSkipPrompt: Equatable, Sendable {
    case none
    case segment(
        segment: SkipSegment,
        targetTime: Double,
        actionTitle: String,
        subtitle: String?,
        countdownSeconds: Int?,
        isOutroNextEpisode: Bool
    )
    case undo(
        previousTime: Double,
        label: String
    )
}

/// Action requested by `SkipPromptController` when an automatic countdown completes or triggers immediately.
public enum SkipAutoAction: Equatable, Sendable {
    case seek(to: Double, from: Double, label: String, segmentID: String)
    case playNextEpisode(from: Double, segmentID: String)
    case finishEpisode(label: String, segmentID: String)
}

/// Shared, deterministic per-episode state machine for auto-skip countdowns, manual prompts,
/// dismissal memory, 5-second undo safety net, and implicit seek-back adjustment detection.
public struct SkipPromptController: Sendable {
    public private(set) var episodeID: String = ""
    public private(set) var dismissedSegmentIDs: Set<String> = []
    public private(set) var triggeredSegmentIDs: Set<String> = []
    private var countdownSegmentID: String?
    private var countdownStartedAt: Date?
    private var countdownTotalSeconds: Int = 0

    private var undoPreviousTime: Double?
    private var undoLabel: String?
    private var undoExpiresAt: Date?
    private var undoTargetTime: Double?
    private var undoCanCalibrateOffset: Bool = false

    public init() {}

    public mutating func reset(episodeID: String) {
        self.episodeID = episodeID
        dismissedSegmentIDs = []
        triggeredSegmentIDs = []
        countdownSegmentID = nil
        countdownStartedAt = nil
        countdownTotalSeconds = 0
        clearUndo()
    }

    public mutating func clearUndo() {
        undoPreviousTime = nil
        undoLabel = nil
        undoExpiresAt = nil
        undoTargetTime = nil
        undoCanCalibrateOffset = false
    }

    public mutating func dismiss(segmentID: String) {
        dismissedSegmentIDs.insert(segmentID)
        if countdownSegmentID == segmentID {
            countdownSegmentID = nil
            countdownStartedAt = nil
        }
    }

    /// Record a completed skip (manual or automatic) to arm the 5-second Undo banner.
    /// Set `canCalibrateOffset = true` when the skip came from a non-chapter detected segment
    /// so subtle post-skip scrubbing can suggest saving a per-subject stream time offset.
    public mutating func recordSkip(
        segmentID: String?,
        previousTime: Double,
        targetTime: Double,
        label: String,
        canCalibrateOffset: Bool,
        now: Date = .now
    ) {
        if let segmentID {
            triggeredSegmentIDs.insert(segmentID)
            if countdownSegmentID == segmentID {
                countdownSegmentID = nil
                countdownStartedAt = nil
            }
        }
        undoPreviousTime = previousTime
        undoLabel = label
        undoTargetTime = targetTime
        undoCanCalibrateOffset = canCalibrateOffset
        undoExpiresAt = now.addingTimeInterval(5.0)
    }

    /// Consume the active undo banner, returning the timestamp to seek back to.
    public mutating func performUndo() -> Double? {
        guard let previous = undoPreviousTime else { return nil }
        clearUndo()
        return previous
    }

    /// Detects if the user manually scrubbed right after a detected segment skip to fine-tune
    /// the landing spot. Returns the signed offset delta (`±3s...±25s` within 10s) so the app can
    /// calibrate the subject's stream time offset without overwriting per-episode OP/ED positions.
    public mutating func detectImplicitOffsetAdjustment(
        manualSeekTo newTime: Double,
        now: Date = .now
    ) -> Double? {
        guard undoCanCalibrateOffset,
              let target = undoTargetTime,
              let expiresAt = undoExpiresAt,
              now <= expiresAt.addingTimeInterval(5.0),
              newTime.isFinite else {
            return nil
        }
        let delta = (newTime - target).rounded()
        guard abs(delta) >= 3.0 && abs(delta) <= 25.0 else {
            return nil
        }
        undoCanCalibrateOffset = false
        return delta
    }

    /// Evaluates the current playback tick, returning both the UI prompt to show and
    /// an optional automatic action that should execute immediately.
    public mutating func evaluate(
        currentTime: Double,
        duration: Double,
        isPlaying: Bool,
        plan: EpisodeSkipPlan,
        preferences: PlaybackPreferences,
        hasNextEpisode: Bool,
        nextEpisodeTitle: String?,
        now: Date = .now
    ) -> (prompt: ActiveSkipPrompt, autoAction: SkipAutoAction?) {
        // 1. Active Undo banner takes precedence for 5 seconds right after a skip.
        if let expiresAt = undoExpiresAt, let prev = undoPreviousTime, let label = undoLabel {
            if now < expiresAt {
                return (.undo(previousTime: prev, label: label), nil)
            } else {
                clearUndo()
            }
        }

        // 2. Look up active segment in the resolved plan.
        guard let segment = plan.activeSegment(at: currentTime) else {
            countdownSegmentID = nil
            countdownStartedAt = nil
            return (.none, nil)
        }

        if dismissedSegmentIDs.contains(segment.id) || triggeredSegmentIDs.contains(segment.id) {
            return (.none, nil)
        }

        if segment.kind.isIntroLike {
            switch preferences.introSkipMode {
            case .off:
                return (.none, nil)
            case .manualButton:
                let target = plan.skipTarget(for: segment, episodeDuration: duration)
                return (
                    .segment(
                        segment: segment,
                        targetTime: target,
                        actionTitle: segment.kind.skipActionTitle,
                        subtitle: segment.source.title,
                        countdownSeconds: nil,
                        isOutroNextEpisode: false
                    ),
                    nil
                )
            case .autoImmediate:
                let target = plan.skipTarget(for: segment, episodeDuration: duration)
                if isPlaying && segment.allowsAutoSkip {
                    let label = "已跳过\(segment.kind.title)"
                    recordSkip(
                        segmentID: segment.id,
                        previousTime: currentTime,
                        targetTime: target,
                        label: label,
                        canCalibrateOffset: segment.source != .chapters,
                        now: now
                    )
                    return (
                        .undo(previousTime: currentTime, label: label),
                        .seek(to: target, from: currentTime, label: label, segmentID: segment.id)
                    )
                }
                return (
                    .segment(
                        segment: segment,
                        targetTime: target,
                        actionTitle: segment.kind.skipActionTitle,
                        subtitle: segment.source.title,
                        countdownSeconds: nil,
                        isOutroNextEpisode: false
                    ),
                    nil
                )
            case .autoCountdown:
                let target = plan.skipTarget(for: segment, episodeDuration: duration)
                guard isPlaying && segment.allowsAutoSkip else {
                    return (
                        .segment(
                            segment: segment,
                            targetTime: target,
                            actionTitle: segment.kind.skipActionTitle,
                            subtitle: segment.source.title,
                            countdownSeconds: nil,
                            isOutroNextEpisode: false
                        ),
                        nil
                    )
                }
                let remaining = tickCountdown(segmentID: segment.id, totalSeconds: 3, now: now)
                if remaining <= 0 {
                    let label = "已跳过\(segment.kind.title)"
                    recordSkip(
                        segmentID: segment.id,
                        previousTime: currentTime,
                        targetTime: target,
                        label: label,
                        canCalibrateOffset: segment.source != .chapters,
                        now: now
                    )
                    return (
                        .undo(previousTime: currentTime, label: label),
                        .seek(to: target, from: currentTime, label: label, segmentID: segment.id)
                    )
                }
                return (
                    .segment(
                        segment: segment,
                        targetTime: target,
                        actionTitle: segment.kind.skipActionTitle,
                        subtitle: segment.source.title,
                        countdownSeconds: remaining,
                        isOutroNextEpisode: false
                    ),
                    nil
                )
            }
        }

        if segment.kind == .outro {
            guard preferences.outroSkipMode != .off else { return (.none, nil) }
            let postCreditsTarget = plan.postCreditsTarget(for: segment, episodeDuration: duration)
            let jumpsToPostCredits = postCreditsTarget != nil
            let jumpsToNextEpisode = !jumpsToPostCredits && hasNextEpisode
            // If there is no valid post-credits scene and no next episode, nothing useful to jump to.
            guard jumpsToPostCredits || jumpsToNextEpisode else { return (.none, nil) }

            let target = postCreditsTarget ?? plan.skipTarget(for: segment, episodeDuration: duration)
            let actionTitle = jumpsToPostCredits ? "跳至片尾彩蛋" : "下一话"
            let subtitle: String? = jumpsToPostCredits
                ? "检测到片尾后内容"
                : (nextEpisodeTitle ?? segment.source.title)

            if preferences.outroSkipMode == .autoNextCountdown && isPlaying && segment.allowsAutoSkip {
                let remaining = tickCountdown(segmentID: segment.id, totalSeconds: 5, now: now)
                if remaining <= 0 {
                    if jumpsToPostCredits {
                        let label = "已跳至片尾彩蛋"
                        recordSkip(
                            segmentID: segment.id,
                            previousTime: currentTime,
                            targetTime: target,
                            label: label,
                            canCalibrateOffset: segment.source != .chapters,
                            now: now
                        )
                        return (
                            .undo(previousTime: currentTime, label: label),
                            .seek(to: target, from: currentTime, label: label, segmentID: segment.id)
                        )
                    } else {
                        triggeredSegmentIDs.insert(segment.id)
                        countdownSegmentID = nil
                        countdownStartedAt = nil
                        return (.none, .playNextEpisode(from: currentTime, segmentID: segment.id))
                    }
                }
                return (
                    .segment(
                        segment: segment,
                        targetTime: target,
                        actionTitle: actionTitle,
                        subtitle: subtitle,
                        countdownSeconds: remaining,
                        isOutroNextEpisode: jumpsToNextEpisode
                    ),
                    nil
                )
            }

            return (
                .segment(
                    segment: segment,
                    targetTime: target,
                    actionTitle: actionTitle,
                    subtitle: subtitle,
                    countdownSeconds: nil,
                    isOutroNextEpisode: jumpsToNextEpisode
                ),
                nil
            )
        }

        return (.none, nil)
    }

    private mutating func tickCountdown(segmentID: String, totalSeconds: Int, now: Date) -> Int {
        if countdownSegmentID != segmentID || countdownStartedAt == nil {
            countdownSegmentID = segmentID
            countdownStartedAt = now
            countdownTotalSeconds = totalSeconds
            return totalSeconds
        }
        let elapsed = now.timeIntervalSince(countdownStartedAt ?? now)
        let remaining = Int(ceil(Double(countdownTotalSeconds) - elapsed))
        return max(0, remaining)
    }
}
