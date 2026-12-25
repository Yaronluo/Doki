import Foundation
import Testing
@testable import DokiDanmaku

@Suite("Danmaku OP/ED & post-credits rule analyzer")
struct DanmakuSkipAnalyzerTests {
    @Test("Detects OP interval, ED start, and post-credits egg from realistic danmaku bursts")
    func detectsIntroOutroAndEgg() {
        var items: [DanmakuItem] = []
        var nextID = 1
        func add(_ t: Double, _ text: String) {
            if let item = DanmakuItem(id: "\(nextID)", timeSeconds: t, mode: .scroll, colorRGB: 0xFFFFFF, text: text) {
                items.append(item)
                nextID += 1
            }
        }

        // Background chatter across the 24-minute episode
        for i in 0..<60 {
            add(Double(i) * 23.0 + 10.0, "普通剧情弹幕 \(i)")
        }
        // Cold open ends at ~60s -> OP starts
        for offset in [60.5, 61.0, 61.5, 62.0, 62.3, 63.1] {
            add(offset, "OP来了 空降坐标")
        }
        for offset in stride(from: 70.0, through: 140.0, by: 10.0) {
            add(offset, "♪ 歌词弹幕 ♪")
        }
        // OP ends at ~150s -> main episode resumes
        for offset in [150.2, 150.8, 151.1, 151.9, 152.4] {
            add(offset, "空降成功 欢迎回来 正片开始")
        }
        // ED starts at ~1330s (duration = 1440s, 110s before end, leaving 20s for C-part egg)
        for offset in [1330.5, 1331.0, 1331.4, 1332.0, 1332.6, 1333.2] {
            add(offset, "ED响起 这就没了 下周见")
        }
        // Post-credits egg warnings around 1418s
        for offset in [1416.0, 1418.0, 1419.5, 1421.0] {
            add(offset, "别走 片尾有彩蛋！")
        }

        let timeline = DanmakuTimeline(items: items)
        let hints = DanmakuSkipAnalyzer.analyze(timeline: timeline, duration: 1440)

        #expect(hints.introStart != nil)
        #expect(hints.introEnd != nil)
        #expect(abs((hints.introStart ?? 0) - 60) <= 6)
        #expect(abs((hints.introEnd ?? 0) - 150) <= 6)
        #expect(hints.introConfidence >= 0.72)

        #expect(hints.outroStart != nil)
        #expect(abs((hints.outroStart ?? 0) - 1330) <= 6)
        #expect(hints.hasPostCreditsEgg == true)
        #expect((hints.postCreditsStart ?? 0) >= 1410)
    }

    @Test("Sparse or short episodes return empty hints without false positives")
    func sparseEpisodeReturnsEmpty() {
        let items = (0..<15).compactMap {
            DanmakuItem(id: "\($0)", timeSeconds: Double($0) * 5, mode: .scroll, colorRGB: 0xFFFFFF, text: "OP")
        }
        let hints = DanmakuSkipAnalyzer.analyze(timeline: DanmakuTimeline(items: items), duration: 1440)
        #expect(hints.isEmpty)

        let shortHints = DanmakuSkipAnalyzer.analyze(timeline: DanmakuTimeline(items: items), duration: 180)
        #expect(shortHints.isEmpty)
    }
}
