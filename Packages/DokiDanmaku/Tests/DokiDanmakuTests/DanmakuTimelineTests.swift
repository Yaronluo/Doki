import Foundation
import Testing
@testable import DokiDanmaku

@Suite("Danmaku timeline")
struct DanmakuTimelineTests {
    private func item(
        id: String = "1",
        time: Double = 10,
        mode: DanmakuMode? = .scroll,
        text: String = "测试"
    ) -> DanmakuItem {
        DanmakuItem(
            id: id,
            timeSeconds: time,
            mode: mode,
            colorRGB: 0xFF_FF_FF,
            text: text
        )!
    }

    @Test("int64 IDs remain decimal strings, including values beyond exact Double range")
    func largeIdentifier() {
        let value = "9223372036854775806"
        let comment = item(id: value)
        #expect(comment.id == value)
        #expect(comment.id.count == 19)

        let encoded = try! JSONEncoder().encode(comment)
        let text = String(data: encoded, encoding: .utf8)!
        #expect(text.contains(value))

        #expect(DanmakuItem(
            id: "12.5",
            timeSeconds: 1,
            mode: .scroll,
            colorRGB: 0,
            text: "x"
        ) == nil)
        #expect(DanmakuItem(
            id: "+12",
            timeSeconds: 1,
            mode: .scroll,
            colorRGB: 0,
            text: "x"
        ) == nil)
    }

    @Test("Unknown upstream modes are skipped but not misclassified")
    func unknownMode() {
        #expect(DanmakuMode(upstreamRawValue: 1) == .scroll)
        #expect(DanmakuMode(upstreamRawValue: 4) == .bottom)
        #expect(DanmakuMode(upstreamRawValue: 5) == .top)
        #expect(DanmakuMode(upstreamRawValue: 7) == nil)

        let unknown = item(id: "2", mode: nil)
        #expect(!unknown.displayable)
        let timeline = DanmakuTimeline(items: [item(id: "1"), unknown])
        #expect(timeline.displayableItems.map(\.id) == ["1"])
    }

    @Test("Durations, NaN, empty text and unsupported lengths are rejected")
    func validation() {
        #expect(DanmakuItem(id: "1", timeSeconds: -.infinity, mode: .scroll, colorRGB: 0, text: "x") == nil)
        #expect(DanmakuItem(id: "1", timeSeconds: .nan, mode: .scroll, colorRGB: 0, text: "x") == nil)
        #expect(DanmakuItem(id: "", timeSeconds: 1, mode: .scroll, colorRGB: 0, text: "x") == nil)
        #expect(DanmakuItem(id: "1", timeSeconds: 1, mode: .scroll, colorRGB: 0, text: "   ") == nil)
        let long = String(repeating: "长", count: 220)
        #expect(DanmakuItem(id: "1", timeSeconds: 1, mode: .scroll, colorRGB: 0, text: long)?.text.count == 180)
    }

    @Test("Duplicate cids keep the first item and sorting is deterministic")
    func deduplication() {
        let timeline = DanmakuTimeline(items: [
            item(id: "3", time: 30),
            item(id: "1", time: 10),
            item(id: "1", time: 99, text: "重复"),
            item(id: "2", time: 20)
        ])
        #expect(timeline.items.map(\.id) == ["1", "2", "3"])
        #expect(timeline.items[0].timeSeconds == 10)
    }

    @Test("Positive offset delays comments, including window lookup")
    func offsetSemantics() {
        let timeline = DanmakuTimeline(items: [
            item(id: "1", time: 10),
            item(id: "2", time: 20)
        ])
        let atTen = timeline.window(from: 10, to: 10.1, offsetSeconds: 0)
        #expect(atTen.map(\.id) == ["1"])

        let delayed = timeline.window(from: 10, to: 10.1, offsetSeconds: 5)
        #expect(delayed.isEmpty)
        let atFifteen = timeline.window(from: 15, to: 15.1, offsetSeconds: 5)
        #expect(atFifteen.map(\.id) == ["1"])
    }

    @Test("Seek window does not replay comments from before the new time")
    func seekWindow() {
        let timeline = DanmakuTimeline(items: [
            item(id: "1", time: 10),
            item(id: "2", time: 11),
            item(id: "3", time: 30)
        ])
        let seeked = timeline.rewindWindow(at: 29.9, lookAhead: 0.2, offsetSeconds: 0)
        #expect(seeked.map(\.id) == ["3"])
    }

    @Test("Preferences clamp invalid values and mode switches")
    func preferences() {
        var preferences = DanmakuPreferences(enabled: true, fontScale: 9, opacity: -1, offsetSeconds: .nan)
        preferences = preferences.normalized()
        #expect(preferences.fontScale == 1.6)
        #expect(preferences.opacity == 0.25)
        #expect(preferences.offsetSeconds == 0)
        preferences.opacity = 0.25
        #expect(preferences.normalized().opacity == 0.25)
        preferences.speedScale = 9
        preferences.strokeWidth = -2
        #expect(preferences.normalized().speedScale == 2.0)
        #expect(preferences.normalized().strokeWidth == 0)
        preferences.showsTop = false
        #expect(!preferences.includes(.top))
        #expect(preferences.includes(.scroll))
    }

    @Test("Legacy preferences keep values and receive new presentation defaults")
    func legacyPreferences() throws {
        let json = #"{"enabled":true,"density":"normal","fontScale":1.2,"opacity":0.8,"area":"topThird","offsetSeconds":1.5,"showsScroll":true,"showsTop":true,"showsBottom":false}"#
        let preferences = try JSONDecoder().decode(DanmakuPreferences.self, from: Data(json.utf8))
        #expect(preferences.enabled)
        #expect(preferences.fontScale == 1.2)
        #expect(preferences.area == .topThird)
        #expect(!preferences.showsBottom)
        #expect(preferences.speedScale == 1)
        #expect(preferences.strokeWidth == 0)
        #expect(preferences.fontWeight == .semibold)
        #expect(preferences.showsColor)
    }

    @Test("Display areas expose the top band percentages and full height")
    func displayAreas() {
        #expect(DanmakuPreferences.Area.quarter.normalizedHeight == 0.25)
        #expect(DanmakuPreferences.Area.topThird.normalizedHeight == 0.34)
        #expect(DanmakuPreferences.Area.half.normalizedHeight == 0.50)
        #expect(DanmakuPreferences.Area.twoThirds.normalizedHeight == 0.66)
        #expect(DanmakuPreferences.Area.full.normalizedHeight == 1.0)
    }

    @Test("Display band starts near the top and keeps usable lanes")
    func laneLayout() {
        let third = DanmakuLaneLayout(height: 1080, lineHeight: 44, area: .topThird,
                                      showsTop: true, showsBottom: true)
        #expect(third.scrollTop == 12)
        #expect(third.scrollBottom > 320)
        #expect(third.laneCount >= 7)
        #expect(DanmakuLaneLayout.bottomSafeInset(for: 1080) > 100)

        let quarter = DanmakuLaneLayout(height: 1080, lineHeight: 44, area: .quarter,
                                        showsTop: true, showsBottom: true)
        #expect(quarter.scrollTop == 12)
        #expect(quarter.laneCount >= 5)
        #expect(quarter.laneCount < third.laneCount)
        #expect(quarter.y(forTopLane: 0, lineHeight: 44) == quarter.scrollTop)
        let bottomY = quarter.y(forBottomLane: 0, lineHeight: 44, height: 1080)
        #expect(bottomY > quarter.scrollTop)
        #expect(bottomY < quarter.contentBottom)

        let full = DanmakuLaneLayout(height: 1080, lineHeight: 44, area: .full,
                                     showsTop: true, showsBottom: true)
        let fullNoSubtitleGuard = DanmakuLaneLayout(height: 1080, lineHeight: 44, area: .full,
                                                    showsTop: true, showsBottom: true,
                                                    avoidsSubtitleArea: false)
        #expect(fullNoSubtitleGuard.contentBottom > full.contentBottom)
        #expect(fullNoSubtitleGuard.laneCount > full.laneCount)

        var presetPrefs = DanmakuPreferences()
        #expect(presetPrefs.matchingPreset == .balanced)
        presetPrefs.apply(preset: .dense)
        #expect(presetPrefs.matchingPreset == .dense)
        #expect(presetPrefs.allowOverlap)
        #expect(presetPrefs.lineSpacing == .compact)
        presetPrefs.apply(preset: .clean)
        #expect(presetPrefs.matchingPreset == .clean)
        #expect(presetPrefs.deduplicateBurst)
        presetPrefs.offsetSeconds = 240
        #expect(presetPrefs.normalized().offsetSeconds == 240)
        presetPrefs.offsetSeconds = 999
        #expect(presetPrefs.normalized().offsetSeconds == 300)
        presetPrefs.sourcePreferences["animeko"] = DanmakuSourcePreference(enabled: true, offsetSeconds: 5)
        #expect(presetPrefs.normalized().sourcePreferences["animeko"] == nil)
        #expect(full.scrollBottom > 900)
        #expect(full.laneCount > 20)
    }

    @Test("Density sampling is deterministic and bounded")
    func sampling() {
        let comments = (0..<500).map { item(id: String($0), time: Double($0)) }
        let first = comments.filter { DanmakuSampling.keeps($0, rate: 0.45) }
        let second = comments.filter { DanmakuSampling.keeps($0, rate: 0.45) }
        #expect(first.map(\.id) == second.map(\.id))
        #expect(first.count > 100 && first.count < 300)
        #expect(comments.allSatisfy { DanmakuSampling.keeps($0, rate: 1.0) })
        #expect(comments.allSatisfy { !DanmakuSampling.keeps($0, rate: 0) })
    }

    @Test("Control characters are removed before a comment becomes renderable")
    func controlCharactersAreSanitized() {
        let comment = DanmakuItem(
            id: "1", timeSeconds: 1, mode: .scroll, colorRGB: 0xFFFFFF,
            text: "a\u{0007}b\u{0000}c"
        )
        #expect(comment?.text == "abc")
        let whitespaceOnly = DanmakuItem(
            id: "2", timeSeconds: 1, mode: .scroll, colorRGB: 0xFFFFFF,
            text: "\u{0007}\u{0000}"
        )
        #expect(whitespaceOnly == nil)
    }

    @Test("Fixture covers large ID, unknown mode and dense burst")
    func fixtureCoverage() {
        let timeline = DanmakuFixture.demoTimeline
        #expect(timeline.items.contains { $0.id == "9223372036854775811" })
        #expect(timeline.items.contains { !$0.displayable })
        #expect(timeline.count(in: 60...65) >= 20)
        #expect(timeline.displayableItems.count > 50)
        #expect(timeline.contentRevision == "fixture-danmaku-v1")
    }
}

extension DanmakuTimelineTests {
    @Test("Timeline identity, source counts and ID lookup remain coherent across preparation")
    func preparedIndicesAndIdentity() throws {
        let a = DanmakuItem(id: "1", timeSeconds: 1, mode: .scroll, colorRGB: 0xffffff, text: "甲", source: .bilibili)!
        let b = DanmakuItem(id: "2", timeSeconds: 2, mode: .top, colorRGB: 0xffffff, text: "乙", source: .dandanplay)!
        let timeline = DanmakuTimeline(items: [b, a, a])
        #expect(timeline.sourceCounts == [.bilibili: 1, .dandanplay: 1])
        #expect(timeline.item(id: "1") == a)
        #expect(timeline.item(id: "missing") == nil)
        #expect(timeline.prepared(for: DanmakuPreferences()).instanceID == timeline.instanceID)
        var prefs = DanmakuPreferences()
        prefs.offsetSeconds = -1.5
        let shifted = timeline.prepared(for: prefs)
        #expect(shifted.items.map(\.id) == ["2"])
        #expect(shifted.sourceCounts == [.dandanplay: 1])
        #expect(shifted.item(id: "2")?.timeSeconds == 0.5)
        prefs.offsetSeconds = 0
        prefs.setSourceOffset(.bilibili, 5)
        let reordered = timeline.prepared(for: prefs)
        #expect(reordered.items.map(\.id) == ["2", "1"])
        #expect(reordered.item(id: "1")?.timeSeconds == 6)
    }

    @Test("Burst deduplication defaults to off and retains up to 5 items within 2.5s when enabled")
    func burstDeduplicationThresholds() {
        let items = (0..<8).map { index in
            item(id: String(index + 1), time: 10.0 + Double(index) * 0.25, text: "草")
        } + [item(id: "9", time: 14.0, text: "草")]
        let timeline = DanmakuTimeline(items: items, contentRevision: "burst")

        var offPrefs = DanmakuPreferences()
        #expect(!offPrefs.deduplicateBurst)
        #expect(timeline.prepared(for: offPrefs).items.count == 9)

        offPrefs.deduplicateBurst = true
        let deduped = timeline.prepared(for: offPrefs)
        // Within 2.5s (10.0...11.75), first 5 are kept (up to 11.0); item 9 at 14.0s is > 2.5s after 11.0s so kept as well.
        #expect(deduped.items.count == 6)
        #expect(deduped.items.map(\.id) == ["1", "2", "3", "4", "5", "9"])
    }
}
