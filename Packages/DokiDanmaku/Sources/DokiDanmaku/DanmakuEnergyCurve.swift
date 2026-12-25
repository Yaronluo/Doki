import Foundation

/// Normalized danmaku density curve across an episode timeline for seek-bar high-energy heatmaps.
public struct DanmakuEnergyCurve: Equatable, Sendable {
    public let bins: [Double]
    public let counts: [Int]
    public let duration: Double
    public let peakBinIndex: Int?
    public let peakTimeSeconds: Double?
    public let totalComments: Int

    public init(
        bins: [Double],
        counts: [Int],
        duration: Double,
        peakBinIndex: Int?,
        peakTimeSeconds: Double?,
        totalComments: Int
    ) {
        self.bins = bins
        self.counts = counts
        self.duration = duration
        self.peakBinIndex = peakBinIndex
        self.peakTimeSeconds = peakTimeSeconds
        self.totalComments = totalComments
    }

    public static let empty = DanmakuEnergyCurve(
        bins: [],
        counts: [],
        duration: 0,
        peakBinIndex: nil,
        peakTimeSeconds: nil,
        totalComments: 0
    )

    public var isEmpty: Bool {
        bins.isEmpty || totalComments == 0
    }

    /// Computes a smoothed normalized energy curve from a sorted `DanmakuTimeline`.
    public static func compute(
        from timeline: DanmakuTimeline?,
        duration: Double,
        binCount: Int = 72
    ) -> DanmakuEnergyCurve {
        guard let timeline, !timeline.items.isEmpty else { return .empty }
        let safeBins = max(12, min(144, binCount))
        let effectiveDuration = max(duration, timeline.maxTimeSeconds, 1.0)
        var counts = [Int](repeating: 0, count: safeBins)
        var included = 0

        for item in timeline.items where item.displayable {
            guard item.timeSeconds.isFinite, item.timeSeconds >= 0 else { continue }
            let frac = min(max(item.timeSeconds / effectiveDuration, 0), 0.999999)
            let idx = min(safeBins - 1, max(0, Int(frac * Double(safeBins))))
            counts[idx] += 1
            included += 1
        }
        guard included > 0 else { return .empty }

        // Light 3-tap [0.2, 0.6, 0.2] smoothing produces a natural cinema waveform without blurring peaks.
        var smoothed = [Double](repeating: 0, count: safeBins)
        for i in 0..<safeBins {
            let left = i > 0 ? Double(counts[i - 1]) : Double(counts[i])
            let center = Double(counts[i])
            let right = i + 1 < safeBins ? Double(counts[i + 1]) : Double(counts[i])
            smoothed[i] = left * 0.2 + center * 0.6 + right * 0.2
        }

        let maxVal = smoothed.max() ?? 0
        guard maxVal > 0 else { return .empty }
        let normalized = smoothed.map { min(1.0, max(0.0, $0 / maxVal)) }

        let peakIdx = counts.indices.max(by: { counts[$0] < counts[$1] })
        let peakTime: Double? = peakIdx.map { idx in
            (Double(idx) + 0.5) / Double(safeBins) * effectiveDuration
        }

        return DanmakuEnergyCurve(
            bins: normalized,
            counts: counts,
            duration: effectiveDuration,
            peakBinIndex: peakIdx,
            peakTimeSeconds: peakTime,
            totalComments: included
        )
    }
}

public extension DanmakuTimeline {
    func energyCurve(duration: Double, binCount: Int = 72) -> DanmakuEnergyCurve {
        DanmakuEnergyCurve.compute(from: self, duration: duration, binCount: binCount)
    }
}
