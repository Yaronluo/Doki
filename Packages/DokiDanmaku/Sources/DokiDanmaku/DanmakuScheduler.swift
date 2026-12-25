import CoreGraphics
import Foundation

/// Text geometry measured by the platform layer. The scheduler never imports
/// UIKit; tests provide a deterministic measure closure.
public struct DanmakuTextMetrics: Equatable, Sendable {
    public let width: CGFloat
    public let height: CGFloat
    public let lineHeight: CGFloat
    public let fontSize: CGFloat

    public init(width: CGFloat, height: CGFloat, lineHeight: CGFloat, fontSize: CGFloat) {
        self.width = width
        self.height = height
        self.lineHeight = lineHeight
        self.fontSize = fontSize
    }
}

public typealias DanmakuMeasure = (DanmakuItem, DanmakuPreferences) -> DanmakuTextMetrics

/// One comment to draw this frame.
public struct DanmakuPlacement: Identifiable, Equatable, Sendable {
    public let item: DanmakuItem
    public let frame: CGRect
    public let alpha: CGFloat
    public let fontSize: CGFloat
    public let mode: DanmakuMode
    /// Points per media second. Fixed comments have zero velocity.
    public let scrollSpeed: CGFloat

    public var id: String { item.id }

    public init(item: DanmakuItem, frame: CGRect, alpha: CGFloat, fontSize: CGFloat, mode: DanmakuMode, scrollSpeed: CGFloat = 0) {
        self.item = item
        self.frame = frame
        self.alpha = alpha
        self.fontSize = fontSize
        self.mode = mode
        self.scrollSpeed = scrollSpeed
    }
}

public struct DanmakuFrame: Equatable, Sendable {
    public let placements: [DanmakuPlacement]
    public let laneCount: Int
    public let didReset: Bool

    public init(placements: [DanmakuPlacement], laneCount: Int, didReset: Bool) {
        self.placements = placements
        self.laneCount = laneCount
        self.didReset = didReset
    }
}

/// Media-clock driven placement engine.
///
/// The player supplies the AVPlayer media time; this type owns only the
/// derived state (lanes, active comments, pending fixed comments). It never
/// reads a wall clock, so pausing and seeking cannot replay a backlog.
///
/// Behaviour borrowed (reimplemented, not copied) from Animeko/izuko:
/// - reset plus a bounded visual backfill after a seek;
/// - preserve active positions on continuous content changes;
/// - style changes do not reset lanes;
/// - fixed top/bottom comments are never sampled and are scheduled before
///   scrolling comments;
/// - a full lane may delay a comment for at most one second.
public struct DanmakuScheduler {
    public private(set) var preferences: DanmakuPreferences
    public private(set) var viewport: CGSize
    public private(set) var reduceMotion: Bool

    private var timeline: DanmakuTimeline
    private var effectiveTimeline: DanmakuTimeline
    private let measure: DanmakuMeasure

    private var active: [Active] = []
    private var activeOrderDirty = false
    /// Monotonically incremented whenever active items are added, removed,
    /// replaced, re-laid out, or speed-rescaled.
    public private(set) var activeGeneration: UInt64 = 0
    private var compiledRegexes: [NSRegularExpression] = []
    private var pendingScroll: [Pending] = []
    private var pendingTop: Pending?
    private var pendingBottom: Pending?
    private var lastTime: Double = .nan

    private var contentKey = ""
    private var layoutKey = ""
    private var speedScale: Double = 1
    private var measuredLineHeight: CGFloat = 44
    /// Current playback rate. Seek detection thresholds scale with it: at 2x
    /// a 0.75 second main-thread hitch is 1.5 media seconds and must not be
    /// mistaken for a seek that clears and refills the whole screen.
    private var playbackRate: Double = 1

    private static let fixedDuration: Double = 4.4
    private static let seedLookback: Double = 10
    private static let seedLimit = 36
    private static let pendingTTL: Double = 1.8
    private static let maxPendingScroll = 48
    private static let seekBackwardThreshold: Double = 0.35
    private static let seekForwardThreshold: Double = 1.5
    private static let continuousThreshold: Double = 10

    private struct Active {
        var item: DanmakuItem
        let mode: DanmakuMode
        var width: CGFloat
        var height: CGFloat
        var lineHeight: CGFloat
        var fontSize: CGFloat
        var startTime: Double
        var startX: CGFloat
        var speed: CGFloat
        var lane: Int
        var y: CGFloat
        var isFixed: Bool { mode != .scroll }
    }

    private struct Pending {
        let item: DanmakuItem
        let mode: DanmakuMode
        let createdAt: Double
    }

    public init(
        timeline: DanmakuTimeline,
        preferences: DanmakuPreferences,
        viewport: CGSize,
        reduceMotion: Bool,
        measure: @escaping DanmakuMeasure,
        playbackRate: Double = 1,
        preparedTimeline: DanmakuTimeline? = nil
    ) {
        let normalized = preferences.normalized()
        self.playbackRate = Self.validRate(playbackRate)
        self.timeline = timeline
        self.effectiveTimeline = preparedTimeline ?? timeline.prepared(for: normalized)
        self.preferences = normalized
        self.compiledRegexes = normalized.compiledRegexFilters()
        self.viewport = viewport
        self.reduceMotion = reduceMotion
        self.measure = measure
        measuredLineHeight = Self.lineHeightSample.map { max(1, measure($0, normalized).lineHeight) } ?? 44
        rebuildKeys()
    }

    public static func contentKey(for timeline: DanmakuTimeline, preferences: DanmakuPreferences) -> String {
        let normalized = preferences.normalized()
        let sourcePart = normalized.sourcePreferences
            .sorted { $0.key < $1.key }
            .map { "\($0.key):\($0.value.enabled ? 1 : 0):\(String(format: "%.3f", $0.value.offsetSeconds))" }
            .joined(separator: ",")
        let regexPart = normalized.regexRules
            .map { "\($0.id):\($0.enabled ? 1 : 0):\($0.pattern)" }
            .joined(separator: "\u{1E}")
        return [
            timeline.contentRevision,
            timeline.instanceID.uuidString,
            String(timeline.items.count),
            String(normalized.offsetSeconds),
            normalized.textConversion.rawValue,
            sourcePart,
            normalized.blockedKeywords.joined(separator: "\u{1F}"),
            regexPart,
            String(normalized.deduplicateBurst)
        ].joined(separator: "|")
    }

    /// Applies a SwiftUI-level configuration change. Returns the frame at the
    /// current media time so a paused player still redraws immediately.
    public mutating func configure(
        timeline: DanmakuTimeline,
        preferences: DanmakuPreferences,
        viewport: CGSize,
        reduceMotion: Bool,
        at mediaTime: Double,
        playbackRate: Double = 1,
        preparedTimeline: DanmakuTimeline? = nil
    ) -> DanmakuFrame {
        let normalized = preferences.normalized()
        if self.timeline.instanceID == timeline.instanceID,
           self.preferences == normalized, self.viewport == viewport, self.reduceMotion == reduceMotion {
            self.playbackRate = Self.validRate(playbackRate)
            return frame(at: mediaTime)
        }
        let oldContent = contentKey
        let oldLayout = layoutKey
        let oldSpeed = speedScale

        self.timeline = timeline
        self.preferences = normalized
        self.compiledRegexes = normalized.compiledRegexFilters()
        self.viewport = viewport
        self.reduceMotion = reduceMotion
        self.playbackRate = Self.validRate(playbackRate)
        rebuildKeys()

        let contentChanged = oldContent != contentKey
        let layoutChanged = oldLayout != layoutKey
        if layoutChanged {
            measuredLineHeight = Self.lineHeightSample.map { max(1, measure($0, normalized).lineHeight) } ?? 44
        }
        var reset = false

        if contentChanged {
            effectiveTimeline = preparedTimeline ?? timeline.prepared(for: normalized)
            if isContinuous(at: mediaTime), !layoutChanged {
                diffContent(at: mediaTime)
            } else {
                resetAndSeed(at: mediaTime)
                reset = true
            }
        }

        if layoutChanged {
            if contentChanged {
                resetAndSeed(at: mediaTime)
            } else {
                // Font size / area / mode toggles should not flash the screen:
                // keep comments that are already visible at their current
                // position, re-measured for the new layout.
                rebuildLayoutPreservingActive(at: mediaTime)
            }
            reset = true
        } else if oldSpeed != speedScale, !reset {
            rescaleActiveSpeeds(at: mediaTime)
        }

        let frame = frame(at: mediaTime)
        return DanmakuFrame(placements: frame.placements, laneCount: frame.laneCount, didReset: reset || frame.didReset)
    }

    public mutating func frame(at mediaTime: Double) -> DanmakuFrame {
        let now = mediaTime.isFinite ? max(0, mediaTime) : 0
        guard viewport.width > 0, viewport.height > 0 else {
            if !active.isEmpty {
                active.removeAll()
                activeGeneration &+= 1
            }
            activeOrderDirty = false
            return DanmakuFrame(placements: [], laneCount: 1, didReset: false)
        }

        var reset = false
        if lastTime.isNaN {
            resetAndSeed(at: now)
            reset = true
        } else {
            let delta = now - lastTime
            let rate = Self.validRate(playbackRate)
            if delta < -Self.seekBackwardThreshold * rate || delta > Self.seekForwardThreshold * rate {
                resetAndSeed(at: now)
                reset = true
            } else if delta > 0 {
                emitWindow(from: lastTime, to: now)
            }
        }

        updateActive(at: now)
        promotePending(at: now)
        lastTime = now

        let layout = laneLayout()
        return DanmakuFrame(
            placements: placements(at: now),
            laneCount: layout.laneCount,
            didReset: reset
        )
    }

    /// Explicit seeks also invalidate placements when the jump is too small
    /// for the elapsed-time heuristic to detect.
    public mutating func invalidatePosition() {
        lastTime = .nan
        if !active.isEmpty {
            active.removeAll(keepingCapacity: true)
            activeGeneration &+= 1
        }
        activeOrderDirty = false
    }

    public var activeCount: Int { active.count }

    // MARK: - Timeline changes

    private mutating func rebuildKeys() {
        contentKey = Self.contentKey(for: timeline, preferences: preferences)

        layoutKey = [
            String(format: "%.1f", viewport.width),
            String(format: "%.1f", viewport.height),
            String(format: "%.3f", preferences.fontScale),
            String(format: "%.3f", preferences.strokeWidth),
            preferences.fontWeight.rawValue,
            preferences.density.rawValue,
            preferences.area.rawValue,
            preferences.lineSpacing.rawValue,
            String(preferences.avoidsSubtitleArea),
            String(preferences.showsScroll),
            String(preferences.showsTop),
            String(preferences.showsBottom),
            String(preferences.allowOverlap),
            String(reduceMotion)
        ].joined(separator: "|")
        speedScale = preferences.speedScale
    }

    private func isContinuous(at now: Double) -> Bool {
        guard let newest = active.map(\.startTime).max() else { return false }
        return abs(now - newest) <= Self.continuousThreshold
    }

    private mutating func diffContent(at now: Double) {
        // Source toggles, keyword changes and timeline offsets can invalidate
        // a queued comment even though it is not active yet. Rebuild pending
        // state from the new effective timeline instead of letting a stale
        // item surface a few seconds later.
        pendingScroll.removeAll()
        pendingTop = nil
        pendingBottom = nil
        let oldCount = active.count
        active.removeAll { active in
            guard let item = effectiveTimeline.item(id: active.item.id) else { return true }
            return item.text != active.item.text
                || abs(item.timeSeconds - active.item.timeSeconds) > 0.001
                || item.mode != active.item.mode
        }
        if active.count != oldCount { activeGeneration &+= 1 }
        for index in active.indices {
            if let item = effectiveTimeline.item(id: active[index].item.id) { active[index].item = item }
        }

        let present = Set(active.map(\.item.id))
        let window = effectiveTimeline.window(around: now, lookback: Self.continuousThreshold, lookAhead: 0)
        for item in window where !present.contains(item.id) {
            guard item.displayable, preferences.includes(item.mode ?? .scroll) else { continue }
            if reduceMotion, item.mode == .scroll { continue }
            guard !preferences.isBlocked(item.text, compiledRegexes: compiledRegexes) else { continue }
            place(item, at: now, seed: true, enforceSampling: false)
        }
    }

    // MARK: - Emitting

    private mutating func emitWindow(from start: Double, to end: Double) {
        guard end >= start else { return }
        let window = effectiveTimeline.window(from: start, to: end, offsetSeconds: 0)
        for item in window {
            guard item.displayable, let mode = item.mode else { continue }
            guard preferences.includes(mode) else { continue }
            if reduceMotion, mode == .scroll { continue }
            guard !preferences.isBlocked(item.text, compiledRegexes: compiledRegexes) else { continue }
            if active.contains(where: { $0.item.id == item.id }) || pendingScroll.contains(where: { $0.item.id == item.id }) { continue }
            place(item, at: end, seed: false, enforceSampling: true)
        }
    }

    /// Places one comment. `seed` means the comment is already mid-flight and
    /// must enter at its historical x; normal emission enters at the right edge.
    @discardableResult
    private mutating func place(
        _ item: DanmakuItem,
        at now: Double,
        seed: Bool,
        enforceSampling: Bool
    ) -> Bool {
        guard viewport.width > 0, viewport.height > 0, let mode = item.mode else { return false }

        if mode == .scroll, enforceSampling,
           !DanmakuSampling.keeps(item, rate: preferences.density.samplingRate) {
            return false
        }
        if mode == .scroll {
            let scrollCount = active.reduce(0) { $0 + ($1.mode == .scroll ? 1 : 0) }
            guard scrollCount < preferences.density.maximumOnScreen else { return false }
        }

        let metrics = measure(item, preferences)
        // Measure the full text. Clamping to 86% of the viewport silently cut
        // long comments in half; the label scrolls, so a wider frame is fine.
        let width = max(1, metrics.width)
        let lineHeight = max(metrics.lineHeight, metrics.height)
        let layout = laneLayout()

        if mode == .scroll {
            let startX = viewport.width + 12
            let speed = scrollSpeed(width: width, fontSize: metrics.fontSize)
            let gap = scrollGap(for: metrics.fontSize)
            let displayTime = item.timeSeconds
            let x = seed ? startX - speed * CGFloat(max(0, now - displayTime)) : startX
            guard x + width > 0, x < viewport.width + 20 else { return false }

            let chosenLane: Int?
            if let freeLane = availableScrollLane(at: now, x: x, speed: speed, gap: gap, layout: layout) {
                chosenLane = freeLane
            } else if preferences.allowOverlap {
                chosenLane = leastCongestedScrollLane(at: now, layout: layout)
            } else {
                chosenLane = nil
            }
            guard let lane = chosenLane else {
                if !seed, now - displayTime <= Self.pendingTTL, pendingScroll.count < Self.maxPendingScroll {
                    pendingScroll.append(Pending(item: item, mode: mode, createdAt: now))
                }
                return false
            }
            let y = layout.y(forScrollLane: lane, lineHeight: lineHeight)
            let startTime = seed ? now - Double((startX - x) / speed) : now
            appendActive(Active(
                item: item, mode: mode, width: width, height: metrics.height,
                lineHeight: lineHeight, fontSize: metrics.fontSize,
                startTime: startTime, startX: startX, speed: speed,
                lane: lane, y: y
            ))
            return true
        }

        guard preferences.includes(mode) else { return false }
        let maxFixedLanes = mode == .top ? layout.topFixedLaneCount : layout.bottomFixedLaneCount
        let chosenFixedLane: Int?
        if let free = (0..<maxFixedLanes).first(where: { candidateLane in
            !active.contains { $0.mode == mode && $0.lane == candidateLane }
        }) {
            chosenFixedLane = free
        } else if preferences.allowOverlap, maxFixedLanes > 0 {
            chosenFixedLane = leastCongestedFixedLane(mode: mode, maxLanes: maxFixedLanes)
        } else {
            chosenFixedLane = nil
        }
        guard let lane = chosenFixedLane else {
            // One comment may wait behind the occupied fixed lanes; promotePending
            // drops it if it becomes too stale before a lane frees up.
            if !seed {
                let pending = Pending(item: item, mode: mode, createdAt: now)
                if mode == .top {
                    if pendingTop == nil { pendingTop = pending }
                } else if pendingBottom == nil {
                    pendingBottom = pending
                }
            }
            return false
        }

        let y: CGFloat
        switch mode {
        case .top:
            y = layout.y(forTopLane: lane, lineHeight: lineHeight)
        case .bottom:
            y = layout.y(forBottomLane: lane, lineHeight: lineHeight, height: viewport.height)
        case .scroll:
            return false
        }
        let startX = max(0, (viewport.width - width) / 2)
        let startTime = seed ? max(0, item.timeSeconds) : now
        appendActive(Active(
            item: item, mode: mode, width: width, height: metrics.height,
            lineHeight: lineHeight, fontSize: metrics.fontSize,
            startTime: startTime, startX: startX, speed: 0,
            lane: lane, y: y
        ))
        return true
    }

    private mutating func resetAndSeed(at now: Double) {
        if !active.isEmpty {
            active.removeAll()
            activeGeneration &+= 1
        }
        activeOrderDirty = false
        pendingScroll.removeAll()
        pendingTop = nil
        pendingBottom = nil

        let window = effectiveTimeline.window(around: now, lookback: Self.seedLookback, lookAhead: 0)
        guard !window.isEmpty else { return }

        // Fixed comments first: fill up to `fixedLanesPerSide` visible entries;
        // the next one becomes the pending slot when a lane expires.
        let layout = laneLayout()
        for mode in [DanmakuMode.top, .bottom] {
            guard preferences.includes(mode) else { continue }
            let maxFixedLanes = mode == .top ? layout.topFixedLaneCount : layout.bottomFixedLaneCount
            let candidates = window
                .filter { $0.mode == mode && now - $0.timeSeconds <= Self.fixedDuration }
                .sorted { $0.timeSeconds < $1.timeSeconds }
            guard !candidates.isEmpty else { continue }
            let seedFixedCap = preferences.allowOverlap ? maxFixedLanes * 3 : maxFixedLanes
            for candidate in candidates.prefix(seedFixedCap) {
                place(candidate, at: now, seed: true, enforceSampling: false)
            }
            if !preferences.allowOverlap, candidates.count > maxFixedLanes {
                let pending = Pending(item: candidates[maxFixedLanes], mode: mode, createdAt: now)
                if mode == .top { pendingTop = pending } else { pendingBottom = pending }
            }
        }

        var seeded = active.count
        for item in window where seeded < Self.seedLimit {
            guard item.displayable, item.mode == .scroll, preferences.includes(.scroll) else { continue }
            if reduceMotion { continue }
            if active.contains(where: { $0.item.id == item.id }) { continue }
            if place(item, at: now, seed: true, enforceSampling: true) { seeded += 1 }
        }
    }

    // MARK: - Active state

    private mutating func updateActive(at now: Double) {
        let before = active.count
        active.removeAll { comment in
            if comment.mode == .scroll {
                let x = comment.startX - comment.speed * CGFloat(max(0, now - comment.startTime))
                return x + comment.width < -8
            }
            return now - comment.startTime > Self.fixedDuration
        }
        if active.count != before {
            activeGeneration &+= 1
        }
    }

    private mutating func promotePending(at now: Double) {
        let layout = laneLayout()
        if let pending = pendingTop {
            let activeTopCount = active.reduce(0) { $0 + ($1.mode == .top ? 1 : 0) }
            if now - pending.createdAt > Self.pendingTTL {
                pendingTop = nil
            } else if activeTopCount < layout.topFixedLaneCount {
                pendingTop = nil
                _ = place(pending.item, at: now, seed: false, enforceSampling: false)
            }
        }
        if let pending = pendingBottom {
            let activeBottomCount = active.reduce(0) { $0 + ($1.mode == .bottom ? 1 : 0) }
            if now - pending.createdAt > Self.pendingTTL {
                pendingBottom = nil
            } else if activeBottomCount < layout.bottomFixedLaneCount {
                pendingBottom = nil
                _ = place(pending.item, at: now, seed: false, enforceSampling: false)
            }
        }
        guard !pendingScroll.isEmpty else { return }
        var remaining: [Pending] = []
        for pending in pendingScroll {
            if now - pending.createdAt > Self.pendingTTL {
                continue
            }
            if place(pending.item, at: now, seed: false, enforceSampling: false) {
                continue
            }
            remaining.append(pending)
        }
        pendingScroll = remaining
    }

    /// Re-measure and re-lane the comments that are currently visible without
    /// clearing them. Their left edge stays where it was, so a font/area change
    /// does not make the whole screen jump.
    private mutating func rebuildLayoutPreservingActive(at now: Double) {
        let previous = active
        if !active.isEmpty {
            active.removeAll()
            activeGeneration &+= 1
        }
        activeOrderDirty = false
        pendingScroll.removeAll()
        pendingTop = nil
        pendingBottom = nil
        guard !previous.isEmpty else { return }
        let layout = laneLayout()

        // Fixed comments: keep up to `fixedLanesPerSide` per side, ordered earliest first.
        for mode in [DanmakuMode.top, .bottom] {
            guard preferences.includes(mode) else { continue }
            let maxFixedLanes = mode == .top ? layout.topFixedLaneCount : layout.bottomFixedLaneCount
            let preserveCap = preferences.allowOverlap ? maxFixedLanes * 3 : maxFixedLanes
            let preserved = previous
                .filter { $0.mode == mode }
                .sorted { $0.startTime < $1.startTime }
                .prefix(preserveCap)
            for (index, old) in preserved.enumerated() {
                let lane = maxFixedLanes > 0 ? (index % maxFixedLanes) : 0
                let metrics = measure(old.item, preferences)
                let width = max(1, metrics.width)
                let lineHeight = max(metrics.lineHeight, metrics.height)
                let y = mode == .top
                    ? layout.y(forTopLane: lane, lineHeight: lineHeight)
                    : layout.y(forBottomLane: lane, lineHeight: lineHeight, height: viewport.height)
                appendActive(Active(
                    item: old.item, mode: mode, width: width, height: metrics.height,
                    lineHeight: lineHeight, fontSize: metrics.fontSize,
                    startTime: old.startTime, startX: max(0, (viewport.width - width) / 2),
                    speed: 0, lane: lane, y: y
                ))
            }
        }

        guard preferences.includes(.scroll), !reduceMotion else { return }
        let scrolls = previous.filter { $0.mode == .scroll }.sorted {
            currentX($0, at: now) > currentX($1, at: now)
        }
        // Respect the current density bound instead of re-showing a screen
        // that was built with the previous (denser) preference.
        for old in scrolls.prefix(preferences.density.maximumOnScreen) {
            let x = currentX(old, at: now)
            let metrics = measure(old.item, preferences)
            let width = max(1, metrics.width)
            guard x + width > 0, x < viewport.width + 20 else { continue }
            let speed = scrollSpeed(width: width, fontSize: metrics.fontSize)
            let gap = scrollGap(for: metrics.fontSize)
            let chosenLane = preservedLane(forX: x, width: width, gap: gap, layout: layout, at: now)
                ?? (preferences.allowOverlap ? leastCongestedScrollLane(at: now, layout: layout) : nil)
            guard let lane = chosenLane else { continue }
            let lineHeight = max(metrics.lineHeight, metrics.height)
            appendActive(Active(
                item: old.item, mode: .scroll, width: width, height: metrics.height,
                lineHeight: lineHeight, fontSize: metrics.fontSize,
                startTime: now, startX: x,
                speed: speed, lane: lane, y: layout.y(forScrollLane: lane, lineHeight: lineHeight)
            ))
        }
    }

    private func currentX(_ comment: Active, at now: Double) -> CGFloat {
        comment.startX - comment.speed * CGFloat(max(0, now - comment.startTime))
    }

    /// A lane is usable when no preserved comment in it overlaps this one now.
    /// Unlike insertion at the right edge, a comment being left of another is
    /// normal here; only actual rectangle overlap is rejected.
    private func preservedLane(forX x: CGFloat, width: CGFloat, gap: CGFloat, layout: DanmakuLaneLayout, at now: Double) -> Int? {
        for lane in 0..<layout.laneCount {
            let occupied = active.contains { other in
                guard other.mode == .scroll, other.lane == lane else { return false }
                let otherX = currentX(other, at: now)
                return x < otherX + other.width + gap && otherX < x + width + gap
            }
            if !occupied { return lane }
        }
        return nil
    }

    private mutating func rescaleActiveSpeeds(at now: Double) {
        var changed = false
        for index in active.indices where active[index].mode == .scroll {
            let comment = active[index]
            let currentX = comment.startX - comment.speed * CGFloat(max(0, now - comment.startTime))
            let newSpeed = scrollSpeed(width: comment.width, fontSize: comment.fontSize)
            guard newSpeed > 0 else { continue }
            active[index].speed = newSpeed
            active[index].startTime = now - Double((comment.startX - currentX) / newSpeed)
            changed = true
        }
        if changed {
            activeOrderDirty = true
            activeGeneration &+= 1
        }
    }

    // MARK: - Placement

    private func laneLayout() -> DanmakuLaneLayout {
        return DanmakuLaneLayout(
            height: viewport.height,
            lineHeight: measuredLineHeight,
            area: preferences.area,
            showsTop: preferences.showsTop,
            showsBottom: preferences.showsBottom,
            avoidsSubtitleArea: preferences.avoidsSubtitleArea
        )
    }

    private static let lineHeightSample = DanmakuItem(
            id: "0", timeSeconds: 0, mode: .scroll, colorRGB: 0xFFFFFF,
            text: "哈哈哈哈"
        )

    private func scrollSpeed(width: CGFloat, fontSize: CGFloat) -> CGFloat {
        // Aim for ~8.5–9.5 seconds across the viewport at 1.0x speed, matching
        // mainstream danmaku players and keeping on-screen density rich.
        let base = max(72, (viewport.width + 260) / 10.5 * CGFloat(preferences.speedScale))
        let baseWidth = max(1, fontSize * 4)
        let ratio = Double(max(1, width / baseWidth))
        let multiplier = min(1.25, max(0.90, pow(1.08, log2(ratio))))
        return base * CGFloat(multiplier)
    }

    private func leastCongestedFixedLane(mode: DanmakuMode, maxLanes: Int) -> Int? {
        guard maxLanes > 0 else { return nil }
        var counts = Array(repeating: 0, count: maxLanes)
        var earliest = Array(repeating: Double.greatestFiniteMagnitude, count: maxLanes)
        for comment in active where comment.mode == mode && comment.lane >= 0 && comment.lane < maxLanes {
            counts[comment.lane] += 1
            if comment.startTime < earliest[comment.lane] {
                earliest[comment.lane] = comment.startTime
            }
        }
        return (0..<maxLanes).min { lhs, rhs in
            if counts[lhs] != counts[rhs] { return counts[lhs] < counts[rhs] }
            return earliest[lhs] < earliest[rhs]
        }
    }

    private func scrollGap(for fontSize: CGFloat) -> CGFloat {
        max(16, (fontSize * 1.1).rounded())
    }

    private mutating func appendActive(_ entry: Active) {
        if let last = active.last {
            if last.isFixed != entry.isFixed {
                if last.isFixed { activeOrderDirty = true }
            } else if last.startTime > entry.startTime {
                activeOrderDirty = true
            }
        }
        active.append(entry)
        activeGeneration &+= 1
    }

    private mutating func ensureActiveOrder() {
        guard activeOrderDirty else { return }
        active.sort { lhs, rhs in
            if lhs.isFixed != rhs.isFixed { return !lhs.isFixed }
            return lhs.startTime < rhs.startTime
        }
        activeOrderDirty = false
    }

    private func availableScrollLane(
        at now: Double,
        x: CGFloat,
        speed: CGFloat,
        gap: CGFloat,
        layout: DanmakuLaneLayout
    ) -> Int? {
        for lane in 0..<layout.laneCount {
            if canInsert(inLane: lane, x: x, speed: speed, gap: gap, at: now) {
                return lane
            }
        }
        return nil
    }

    private func leastCongestedScrollLane(at now: Double, layout: DanmakuLaneLayout) -> Int? {
        guard layout.laneCount > 0 else { return nil }
        var rightmostByLane = Array(repeating: -CGFloat.greatestFiniteMagnitude, count: layout.laneCount)
        for comment in active where comment.mode == .scroll {
            let lane = comment.lane
            guard lane >= 0, lane < layout.laneCount else { continue }
            let right = currentX(comment, at: now) + comment.width
            if right > rightmostByLane[lane] {
                rightmostByLane[lane] = right
            }
        }
        var bestLane = 0
        var bestRightmost = rightmostByLane[0]
        for lane in 1..<layout.laneCount {
            if rightmostByLane[lane] < bestRightmost {
                bestRightmost = rightmostByLane[lane]
                bestLane = lane
            }
        }
        return bestLane
    }

    private func canInsert(
        inLane lane: Int,
        x: CGFloat,
        speed: CGFloat,
        gap: CGFloat,
        at now: Double
    ) -> Bool {
        guard speed > 0 else { return false }
        for comment in active where comment.mode == .scroll && comment.lane == lane {
            let aheadLeft = comment.startX - comment.speed * CGFloat(max(0, now - comment.startTime))
            let aheadRight = aheadLeft + comment.width + gap
            guard aheadRight > 0 else { continue }
            // A new comment enters from the right edge. If its left edge is
            // still inside the previous comment's gap, they overlap now.
            if x < aheadRight { return false }
            // Only a faster comment can catch a slower one. Compare every
            // comment in the lane, not just the adjacent neighbour: a short
            // comment may leave the screen before a longer one is caught.
            guard speed > comment.speed else { continue }
            let collisionTime = (x - aheadRight) / (speed - comment.speed)
            let exitTime = aheadRight / comment.speed
            if collisionTime < exitTime { return false }
        }
        return true
    }

    private static func validRate(_ value: Double) -> Double {
        (value.isFinite && value > 0) ? min(max(value, 0.25), 4) : 1
    }

    private mutating func placements(at now: Double) -> [DanmakuPlacement] {
        // Fixed comments are drawn after scrolling comments. They share the
        // same vertical band (standard danmaku behaviour), so this ordering is
        // what keeps the fixed comment readable when they overlap.
        ensureActiveOrder()
        var out: [DanmakuPlacement] = []
        out.reserveCapacity(active.count)
        let alpha = CGFloat(preferences.opacity)
        for comment in active {
            let x: CGFloat
            if comment.mode == .scroll {
                x = comment.startX - comment.speed * CGFloat(max(0, now - comment.startTime))
                guard x + comment.width > -8 else { continue }
            } else {
                x = comment.startX
            }
            out.append(DanmakuPlacement(
                item: comment.item,
                frame: CGRect(x: x, y: comment.y, width: comment.width, height: comment.lineHeight),
                alpha: alpha,
                fontSize: comment.fontSize,
                mode: comment.mode,
                scrollSpeed: comment.speed
            ))
        }
        return out
    }
}
