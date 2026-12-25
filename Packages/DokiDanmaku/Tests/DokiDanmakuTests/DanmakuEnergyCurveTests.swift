import Foundation
import Testing
@testable import DokiDanmaku

@Suite("Danmaku Energy Curve")
struct DanmakuEnergyCurveTests {
    private func comment(id: String, time: Double, mode: DanmakuMode? = .scroll) -> DanmakuItem {
        DanmakuItem(id: id, timeSeconds: time, mode: mode, colorRGB: 0xFF_FF_FF, text: "高能")!
    }

    @Test("Empty or invalid timeline returns .empty")
    func emptyTimeline() {
        #expect(DanmakuEnergyCurve.compute(from: nil, duration: 120).isEmpty)
        let tl = DanmakuTimeline(items: [])
        #expect(DanmakuEnergyCurve.compute(from: tl, duration: 120).isEmpty)
    }

    @Test("Burst density produces normalized bins aligned to the burst timestamp")
    func burstDensityAndPeak() {
        var items: [DanmakuItem] = []
        // Ambient comments across episode
        for i in 0..<10 {
            items.append(comment(id: "\(i + 1)", time: Double(i) * 120.0 + 10.0))
        }
        // High-energy burst around t = 900s (in a 1440s episode => ~0.625 fraction)
        for j in 0..<40 {
            items.append(comment(id: "\(100 + j)", time: 900.0 + Double(j) * 0.25))
        }
        let timeline = DanmakuTimeline(items: items)
        let curve = timeline.energyCurve(duration: 1440, binCount: 72)

        #expect(!curve.isEmpty)
        #expect(curve.bins.count == 72)
        #expect(curve.counts.count == 72)
        #expect(curve.totalComments == 50)
        #expect(curve.bins.allSatisfy { $0 >= 0 && $0 <= 1.0 })
        #expect(abs((curve.bins.max() ?? 0) - 1.0) < 0.0001)

        let peakTime = curve.peakTimeSeconds ?? 0
        #expect(abs(peakTime - 905.0) < 35.0)
    }
}
