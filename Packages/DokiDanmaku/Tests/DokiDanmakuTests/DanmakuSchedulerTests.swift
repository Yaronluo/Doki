import CoreGraphics
import Foundation
import Testing
@testable import DokiDanmaku

@Suite("Danmaku scheduler")
struct DanmakuSchedulerTests {
    private let viewport = CGSize(width: 1920, height: 1080)

    private func item(
        id: String,
        time: Double,
        mode: DanmakuMode = .scroll,
        text: String = "测试弹幕",
        source: DanmakuSource = .dandanplay
    ) -> DanmakuItem {
        DanmakuItem(
            id: id, timeSeconds: time, mode: mode, colorRGB: 0xFFFFFF,
            text: text, source: source
        )!
    }

    private func preferences(
        density: DanmakuPreferences.Density = .normal,
        area: DanmakuPreferences.Area = .half,
        opacity: Double = 0.9,
        speed: Double = 1,
        reduceMotion: Bool = false
    ) -> DanmakuPreferences {
        DanmakuPreferences(
            enabled: true, density: density, opacity: opacity, speedScale: speed,
            area: area, showsScroll: true, showsTop: true, showsBottom: true
        )
    }

    private func scheduler(
        _ items: [DanmakuItem],
        preferences: DanmakuPreferences? = nil,
        reduceMotion: Bool = false,
        revision: String = "test",
        playbackRate: Double = 1
    ) -> DanmakuScheduler {
        let prefs = preferences ?? self.preferences()
        return DanmakuScheduler(
            timeline: DanmakuTimeline(items: items, contentRevision: revision),
            preferences: prefs,
            viewport: viewport,
            reduceMotion: reduceMotion,
            measure: { item, _ in
                DanmakuTextMetrics(
                    width: CGFloat(item.text.count) * 24,
                    height: 36,
                    lineHeight: 44,
                    fontSize: 28
                )
            },
            playbackRate: playbackRate
        )
    }

    @Test("The compositor velocity matches scheduled motion in media seconds")
    func placementVelocityMatchesMotion() throws {
        var engine = scheduler(
            [item(id: "101", time: 0), item(id: "102", time: 0, mode: .top)],
            preferences: preferences(density: .dense), playbackRate: 2
        )
        let start = try #require(engine.frame(at: 1).placements.first { $0.mode == .scroll })
        let next = engine.frame(at: 1.25)
        let moved = try #require(next.placements.first { $0.mode == .scroll })
        #expect(abs(moved.frame.minX - (start.frame.minX - start.scrollSpeed * 0.25)) < 0.01)
        #expect(next.placements.first { $0.mode == .top }?.scrollSpeed == 0)
    }

    @Test("An explicit short seek rebuilds active comments immediately")
    func shortSeekInvalidatesCurrentPlacement() throws {
        var engine = scheduler(
            [item(id: "101", time: 0.1, text: "短跳转")],
            preferences: preferences(density: .dense)
        )
        _ = engine.frame(at: 0)
        let before = try #require(engine.frame(at: 0.25).placements.first)
        engine.invalidatePosition()
        let after = engine.frame(at: 0.3)
        let moved = try #require(after.placements.first)
        #expect(after.didReset)
        #expect(abs(moved.frame.minX - (before.frame.minX - 0.2 * moved.scrollSpeed)) < 0.01)
    }

    @Test("Layout changes keep visible comments at their current position")
    func layoutChangePreservesPositions() {
        let items = [item(id: "1", time: 0, text: "一二三四五六")]
        let timeline = DanmakuTimeline(items: items, contentRevision: "layout-test")
        var prefs = preferences(density: .dense)
        var engine = DanmakuScheduler(
            timeline: timeline, preferences: prefs, viewport: viewport, reduceMotion: false,
            measure: { item, _ in
                DanmakuTextMetrics(width: CGFloat(item.text.count) * 24, height: 36, lineHeight: 44, fontSize: 28)
            }
        )
        let before = engine.frame(at: 1)
        let old = before.placements.first { $0.id == "1" }
        #expect(old != nil)
        prefs.fontScale = 1.2
        let after = engine.configure(timeline: timeline, preferences: prefs, viewport: viewport,
                                     reduceMotion: false, at: 1)
        let updated = after.placements.first { $0.id == "1" }
        #expect(updated != nil)
        #expect(abs((updated?.frame.minX ?? 0) - (old?.frame.minX ?? 0)) < 0.5)
    }

    @Test("Seek threshold scales with playback rate")
    func rateScaledSeekThreshold() {
        var doubled = scheduler([item(id: "1", time: 0)], playbackRate: 2)
        _ = doubled.frame(at: 10)
        // 2.5 media seconds is a 1.25 second hitch at 2x, not a seek.
        #expect(!doubled.frame(at: 12.5).didReset)

        var normal = scheduler([item(id: "1", time: 0)], playbackRate: 1)
        _ = normal.frame(at: 10)
        #expect(normal.frame(at: 12.5).didReset)
    }

    @Test("Long comments keep their full width instead of being clipped to the viewport")
    func longTextKeepsFullWidth() {
        let text = String(repeating: "长", count: 200)
        var engine = scheduler([item(id: "1", time: 0, text: text)],
                               preferences: preferences(density: .dense))
        let frame = engine.frame(at: 0.1)
        let placement = frame.placements.first
        #expect(placement != nil)
        #expect((placement?.frame.width ?? 0) > viewport.width)
    }

    @Test("First frame near a seek backfills only the bounded recent window")
    func seekBackfill() {
        var engine = scheduler([
            item(id: "1", time: 20, text: "旧弹幕"),
            item(id: "2", time: 40, text: "刚出现"),
        ])
        let frame = engine.frame(at: 45)
        #expect(frame.placements.map(\.id).contains("2"))
        #expect(!frame.placements.map(\.id).contains("1"))
    }

    @Test("Forward jump beyond the threshold clears old labels and does not replay them")
    func forwardSeekDoesNotReplay() {
        var engine = scheduler([
            item(id: "1", time: 10),
            item(id: "2", time: 20),
        ])
        _ = engine.frame(at: 10)
        let jumped = engine.frame(at: 100)
        #expect(jumped.didReset)
        #expect(jumped.placements.isEmpty)
    }

    @Test("Paused media time freezes positions instead of advancing wall-clock")
    func pauseFreezes() throws {
        var engine = scheduler([item(id: "1", time: 10, text: "暂停")], preferences: preferences(density: .dense))
        let first = engine.frame(at: 10.1)
        let x = try #require(first.placements.first?.frame.minX)
        let paused = engine.frame(at: 10.1)
        #expect(try #require(paused.placements.first?.frame.minX) == x)
    }

    @Test("Style-only change keeps active comments and updates opacity")
    func styleChangePreservesActive() throws {
        var engine = scheduler([item(id: "1", time: 10)], preferences: preferences(density: .dense))
        _ = engine.frame(at: 10.1)
        var changed = preferences(density: .dense)
        changed.opacity = 0.5
        let frame = engine.configure(
            timeline: DanmakuTimeline(items: [item(id: "1", time: 10)], contentRevision: "test"),
            preferences: changed,
            viewport: viewport,
            reduceMotion: false,
            at: 10.1
        )
        #expect(frame.placements.count == 1)
        #expect(frame.placements.first?.alpha == 0.5)
    }

    @Test("Source switches and per-source offsets are applied before placement")
    func sourcePreferences() {
        let timeline = [
            item(id: "1", time: 10, source: .bilibili),
            item(id: "2", time: 10, source: .dandanplay),
        ]
        var prefs = preferences(density: .dense)
        prefs.setSourceEnabled(.bilibili, false)
        var engine = scheduler(timeline, preferences: prefs)
        let frame = engine.frame(at: 10.1)
        #expect(frame.placements.map(\.id) == ["2"])

        prefs.setSourceEnabled(.bilibili, true)
        prefs.setSourceOffset(.bilibili, 2)
        var shifted = scheduler(timeline, preferences: prefs)
        #expect(shifted.frame(at: 10.1).placements.map(\.id) == ["2"])
        #expect(shifted.frame(at: 12.1).placements.map(\.id).contains("1"))
    }

    @Test("Changing a source offset repositions active comments instead of leaving them at the old time")
    func sourceOffsetReanchorsActive() {
        let timeline = DanmakuTimeline(items: [
            item(id: "1", time: 10, source: .bilibili),
        ], contentRevision: "source")
        var prefs = preferences(density: .dense)
        var engine = scheduler(timeline.items, preferences: prefs)
        #expect(engine.frame(at: 10.5).placements.map(\.id) == ["1"])

        prefs.setSourceOffset(.bilibili, 2)
        let shifted = engine.configure(
            timeline: timeline,
            preferences: prefs,
            viewport: viewport,
            reduceMotion: false,
            at: 10.5
        )
        #expect(shifted.placements.isEmpty)
    }

    @Test("Fixed comments are scheduled before scroll and are not sampled away")
    func fixedPriority() {
        let fixed = item(id: "1", time: 10, mode: .top, text: "顶部")
        let scroll = (0..<40).map { item(id: "3\($0)", time: 10, text: "滚动\($0)") }
        var prefs = preferences(density: .light)
        prefs.showsTop = true
        var engine = scheduler([fixed] + scroll, preferences: prefs)
        let frame = engine.frame(at: 10.2)
        #expect(frame.placements.contains { $0.id == "1" })
    }

    @Test("Fixed and scrolling comments share the same vertical band, like common danmaku players")
    func fixedAndScrollShareBand() throws {
        let items = [
            item(id: "1", time: 10, mode: .top, text: "顶部"),
            item(id: "2", time: 10, mode: .scroll, text: "滚动"),
        ]
        var engine = scheduler(items, preferences: preferences(density: .dense), reduceMotion: false)
        let frame = engine.frame(at: 10.1)
        let top = try #require(frame.placements.first { $0.mode == .top })
        let scroll = try #require(frame.placements.first { $0.mode == .scroll })
        #expect(top.frame.minY == scroll.frame.minY)
    }

    @Test("A full scroll lane never overlaps another label in the same lane")
    func laneCollision() {
        let items = (0..<12).map { item(id: "\($0)", time: 10 + Double($0) * 0.05, text: "很长很长的弹幕内容 \($0)") }
        var engine = scheduler(items, preferences: preferences(area: .quarter))
        let frame = engine.frame(at: 10.8)
        let rows = Dictionary(grouping: frame.placements) { Int($0.frame.minY.rounded()) }
        for row in rows.values {
            let frames = row.sorted { $0.frame.minX < $1.frame.minX }
            for index in 1..<frames.count {
                #expect(frames[index].frame.minX >= frames[index - 1].frame.maxX + 31 - 0.01)
            }
        }
    }

    @Test("Continuous content refresh adds missing comments without clearing the screen")
    func continuousContentDiff() {
        let first = [item(id: "1", time: 10, text: "一")]
        var engine = scheduler(first, preferences: preferences(density: .dense))
        _ = engine.frame(at: 10.5)
        let second = [item(id: "1", time: 10, text: "一"), item(id: "2", time: 10.2, text: "二")]
        let frame = engine.configure(
            timeline: DanmakuTimeline(items: second, contentRevision: "next"),
            preferences: preferences(density: .dense),
            viewport: viewport,
            reduceMotion: false,
            at: 10.5
        )
        #expect(!frame.didReset)
        #expect(frame.placements.map(\.id).contains("1"))
        #expect(frame.placements.map(\.id).contains("2"))
    }

    @Test("Blocked keywords and disabled modes are removed from the effective timeline")
    func keywordAndModeFilter() {
        var prefs = preferences()
        prefs.blockedKeywords = ["剧透"]
        prefs.showsTop = false
        let items = [
            item(id: "1", time: 10, text: "这里有剧透"),
            item(id: "2", time: 10, text: "正常"),
            item(id: "3", time: 10, mode: .top, text: "顶部"),
        ]
        var engine = scheduler(items, preferences: prefs)
        let frame = engine.frame(at: 10.1)
        #expect(frame.placements.map(\.id) == ["2"])
    }

    @Test("Reduce Motion keeps fixed comments and suppresses scrolling comments")
    func reduceMotion() {
        let items = [
            item(id: "1", time: 10),
            item(id: "2", time: 10, mode: .top),
        ]
        var engine = scheduler(items, preferences: preferences(density: .dense), reduceMotion: true)
        let frame = engine.frame(at: 10.1)
        #expect(frame.placements.map(\.id) == ["2"])
    }

    @Test("On-screen scroll count is bounded by the density preference")
    func boundedDensity() {
        let items = (0..<80).map { item(id: "\($0)", time: 10, text: "弹幕\($0)") }
        var prefs = preferences(density: .light, area: .full)
        prefs.blockedKeywords = []
        var engine = scheduler(items, preferences: prefs)
        let frame = engine.frame(at: 10.05)
        #expect(frame.placements.count <= prefs.density.maximumOnScreen)
    }

    @Test("Fixed pending comments are dropped after the pending queue budget")
    func fixedPendingDropsAfterQueueBudget() {
        let items = (1...7).map { index in
            item(id: "\(index)", time: 10 + Double(index - 1) * 0.02, mode: .top, text: "顶部\(index)")
        }
        var engine = scheduler(items)
        let first = engine.frame(at: 10.2)
        #expect(Set(first.placements.map(\.id)) == ["1", "2", "3", "4", "5", "6"])
        for time in stride(from: 10.7, through: 14.9, by: 0.5) {
            let frame = engine.frame(at: time)
            #expect(!frame.placements.map(\.id).contains("7"))
        }
    }

    @Test("Fixed pending comments still appear when a fixed lane is nearly over")
    func fixedPendingPromotesWithinBudget() {
        var items = (1...6).map { index in
            item(id: "\(index)", time: 10 + Double(index - 1) * 0.02, mode: .top, text: "顶部\(index)")
        }
        items.append(item(id: "7", time: 13.7, mode: .top, text: "第七"))
        var engine = scheduler(items)
        _ = engine.frame(at: 10.2)
        for time in stride(from: 10.7, through: 14.2, by: 0.5) { _ = engine.frame(at: time) }
        let later = engine.frame(at: 14.7)
        #expect(later.placements.map(\.id).contains("7"))
    }

    @Test("allowOverlap stacks fixed comments beyond lane capacity instead of dropping them")
    func allowOverlapStacksFixedComments() {
        let items = (1...8).map { index in
            item(id: "\(index)", time: 10 + Double(index - 1) * 0.02, mode: .top, text: "顶部\(index)")
        }
        var prefs = preferences(density: .dense)
        prefs.allowOverlap = true
        var engine = scheduler(items, preferences: prefs)
        let frame = engine.frame(at: 10.25)
        #expect(frame.placements.count == 8)
    }

    @Test("Content changes invalidate queued comments from a disabled source or blocked keyword")
    func pendingIsPrunedOnContentChange() {
        var items = (1...6).map { index in
            item(id: "\(index)", time: 10 + Double(index - 1) * 0.01, mode: .top, text: "顶部\(index)")
        }
        items.append(item(id: "7", time: 10.1, mode: .top, text: "剧透第七"))
        var prefs = preferences(density: .dense)
        var engine = scheduler(items, preferences: prefs)
        #expect(Set(engine.frame(at: 10.2).placements.map(\.id)) == ["1", "2", "3", "4", "5", "6"])

        prefs.blockedKeywords = ["剧透"]
        _ = engine.configure(
            timeline: DanmakuTimeline(items: items, contentRevision: "test"),
            preferences: prefs,
            viewport: viewport,
            reduceMotion: false,
            at: 10.3
        )
        for time in stride(from: 10.8, through: 15.0, by: 0.5) {
            let frame = engine.frame(at: time)
            #expect(!frame.placements.map(\.id).contains("7"))
        }
    }

    @Test("Changing density takes effect on the current screen")
    func densityChangeRebuildsCurrentScreen() {
        let items = (0..<80).map { item(id: "\($0)", time: 10, text: "弹幕\($0)") }
        var dense = preferences(density: .dense, area: .full)
        var engine = scheduler(items, preferences: dense)
        #expect(engine.frame(at: 10.05).placements.count > 18)

        dense.density = .light
        let frame = engine.configure(
            timeline: DanmakuTimeline(items: items, contentRevision: "test"),
            preferences: dense,
            viewport: viewport,
            reduceMotion: false,
            at: 10.1
        )
        #expect(frame.placements.count <= DanmakuPreferences.Density.light.maximumOnScreen)
    }

    @Test("Different-width comments cannot catch up in the same lane")
    func unequalWidthLaneCollision() {
        let items = [
            item(id: "1", time: 10, text: "短"),
            item(id: "2", time: 12, text: String(repeating: "长", count: 30)),
        ]
        var engine = scheduler(items, preferences: preferences(density: .dense, area: .full))
        for step in 0...120 {
            let frame = engine.frame(at: 10.2 + Double(step) * 0.1)
            let rows = Dictionary(grouping: frame.placements) { Int($0.frame.minY.rounded()) }
            for row in rows.values {
                let sorted = row.sorted { $0.frame.minX < $1.frame.minX }
                for index in 1..<sorted.count {
                    #expect(sorted[index].frame.minX >= sorted[index - 1].frame.maxX - 0.01)
                }
            }
        }
    }
}

extension DanmakuSchedulerTests {
    @Test("Resizing the video keeps the current left edge when scroll speed changes")
    func resizePreservesPositionWithNewSpeed() throws {
        let timeline = DanmakuTimeline(items: [item(id: "1", time: 0)], contentRevision: "resize")
        var engine = DanmakuScheduler(timeline: timeline, preferences: preferences(density: .dense),
            viewport: viewport, reduceMotion: false, measure: { _, _ in
                .init(width: 240, height: 36, lineHeight: 44, fontSize: 28)
            })
        let before = try #require(engine.frame(at: 1).placements.first)
        let after = engine.configure(timeline: timeline, preferences: preferences(density: .dense),
            viewport: CGSize(width: 2560, height: 1440), reduceMotion: false, at: 1)
        let moved = try #require(after.placements.first)
        #expect(abs(before.frame.minX - moved.frame.minX) < 0.01)
    }

    @Test("A refreshed pool replaces changed text even with the same mapping revision and count")
    func sameRevisionRefreshDoesNotKeepOldComment() {
        let first = DanmakuTimeline(items: [item(id: "1", time: 10, text: "旧文本")], contentRevision: "same")
        var engine = DanmakuScheduler(timeline: first, preferences: preferences(density: .dense),
            viewport: viewport, reduceMotion: false, measure: { _, _ in
                .init(width: 240, height: 36, lineHeight: 44, fontSize: 28)
            })
        _ = engine.frame(at: 10.5)
        let updated = DanmakuTimeline(items: [item(id: "1", time: 10, text: "新文本")], contentRevision: "same")
        let after = engine.configure(timeline: updated, preferences: preferences(density: .dense), viewport: viewport,
            reduceMotion: false, at: 10.5)
        #expect(after.placements.map(\.item.text) == ["新文本"])
    }

    @Test("Unchanged host updates do not remeasure the representative line on every frame")
    func stableFramesDoNotRemeasureLayout() {
        let timeline = DanmakuTimeline(items: [], contentRevision: "empty")
        var measurements = 0
        var engine = DanmakuScheduler(timeline: timeline, preferences: preferences(), viewport: viewport,
            reduceMotion: false, measure: { _, _ in
                measurements += 1
                return .init(width: 80, height: 36, lineHeight: 44, fontSize: 28)
            })
        let initial = measurements
        for frame in 0..<300 {
            _ = engine.configure(timeline: timeline, preferences: preferences(), viewport: viewport,
                reduceMotion: false, at: Double(frame) / 30)
        }
        #expect(measurements == initial)
    }

    @Test("Normal density keeps 100% sampling without dropping comments")
    func normalDensitySamplingRateIsFull() {
        #expect(DanmakuPreferences.Density.normal.samplingRate == 1.0)
        let items = (0..<24).map { item(id: String($0 + 1), time: 10 + Double($0) * 0.25, text: "弹幕\($0)") }
        var prefs = preferences(density: .normal, area: .half)
        prefs.enabled = true
        var engine = scheduler(items, preferences: prefs)
        var seen = Set<String>()
        for step in 0...60 {
            let frame = engine.frame(at: 10 + Double(step) * 0.1)
            for p in frame.placements { seen.insert(p.id) }
        }
        #expect(seen.count == items.count)
    }

    @Test("Top and bottom fixed comments stack up to 3 lanes without overlapping vertically")
    func fixedCommentsStackThreeLanes() throws {
        let items = [
            item(id: "101", time: 10, mode: .top, text: "顶1"),
            item(id: "102", time: 10.05, mode: .top, text: "顶2"),
            item(id: "103", time: 10.1, mode: .top, text: "顶3"),
            item(id: "201", time: 10, mode: .bottom, text: "底1"),
            item(id: "202", time: 10.05, mode: .bottom, text: "底2"),
            item(id: "203", time: 10.1, mode: .bottom, text: "底3"),
        ]
        var engine = scheduler(items, preferences: preferences(density: .normal))
        let frame = engine.frame(at: 10.2)
        let tops = frame.placements.filter { $0.mode == .top }.sorted { $0.frame.minY < $1.frame.minY }
        let bottoms = frame.placements.filter { $0.mode == .bottom }.sorted { $0.frame.minY < $1.frame.minY }
        #expect(tops.count == 3)
        #expect(bottoms.count == 3)
        for index in 1..<tops.count {
            #expect(tops[index].frame.minY >= tops[index - 1].frame.maxY - 0.01)
        }
        for index in 1..<bottoms.count {
            #expect(bottoms[index].frame.minY >= bottoms[index - 1].frame.maxY - 0.01)
        }
    }

    @Test("allowOverlap places comments onto the least congested lane when all lanes are full")
    func allowOverlapDistributesAcrossLeastCongestedLanes() {
        let items = (0..<12).map { item(id: String($0 + 1), time: 10 + Double($0) * 0.01, text: "很长的密集弹幕\($0)") }
        var prefs = preferences(density: .dense, area: .quarter)
        prefs.allowOverlap = false
        var strictEngine = scheduler(items, preferences: prefs)
        let strictCount = strictEngine.frame(at: 10.2).placements.count

        prefs.allowOverlap = true
        var overlapEngine = scheduler(items, preferences: prefs)
        let overlapPlacements = overlapEngine.frame(at: 10.2).placements
        #expect(overlapPlacements.count == items.count)
        #expect(overlapPlacements.count > strictCount)
        let distinctRows = Set(overlapPlacements.map { Int($0.frame.minY.rounded()) })
        #expect(distinctRows.count > 1)
    }

    @Test("iPhone landscape and portrait viewports accommodate denser streams under default half-area and scaled gap")
    func iphoneViewportCapacity() {
        let items = (0..<40).map { item(id: String($0 + 1), time: 10 + Double($0) * 0.12, text: "芙莉莲好看\($0)") }
        let defaults = DanmakuPreferences(enabled: true)
        #expect(defaults.area == .half)
        #expect(!defaults.deduplicateBurst)

        for size in [CGSize(width: 874, height: 402), CGSize(width: 402, height: 226)] {
            var engine = DanmakuScheduler(
                timeline: DanmakuTimeline(items: items, contentRevision: "iphone"),
                preferences: defaults,
                viewport: size,
                reduceMotion: false,
                measure: { item, _ in
                    DanmakuTextMetrics(width: CGFloat(item.text.count) * 16, height: 22, lineHeight: 26, fontSize: 16)
                }
            )
            let frame = engine.frame(at: 14.0)
            #expect(frame.laneCount >= 3)
            #expect(frame.placements.count >= 8)
        }
    }
}
