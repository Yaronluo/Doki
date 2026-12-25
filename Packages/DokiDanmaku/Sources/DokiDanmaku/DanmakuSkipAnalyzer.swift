import Foundation

/// Deterministic, AI-free OP/ED and post-credits cues inferred from an episode's danmaku pool.
public struct DanmakuSkipHints: Sendable, Hashable {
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

    public var isEmpty: Bool {
        introStart == nil && outroStart == nil && !hasPostCreditsEgg
    }
}

/// Fast (~2–5 ms) rule-based OP/ED/post-credits detector operating on an already-fetched
/// `DanmakuTimeline`. Uses crowd-sourced Chinese/anime danmaku keywords combined with the
/// standard 90-second anime OP/ED duration prior.
public enum DanmakuSkipAnalyzer {
    private static let bucketWidth: Double = 3.0
    private static let standardAnimeThemeSeconds: Double = 90.0

    private static let opStartKeywords: [String] = [
        "op", "片头", "空降", "进度条", "前奏", "开场曲", "op来", "op起", "好听", "跳过op", "op神"
    ]
    private static let opEndKeywords: [String] = [
        "正片", "空降成功", "指挥部", "欢迎回来", "回来了", "进正片", "op完", "op结束", "片头完", "安全着陆"
    ]
    private static let edStartKeywords: [String] = [
        "ed", "片尾", "下周见", "这就没了", "这就完了", "好快", "断章", "神回", "完结", "结束了", "卡点", "未完待续", "ed来"
    ]
    private static let eggPositiveKeywords: [String] = [
        "有彩蛋", "别走", "片尾有", "后面还有", "有预告", "下集预告", "c-part", "c part", "不要走", "有正片", "彩蛋警告"
    ]
    private static let eggNegativeKeywords: [String] = [
        "无彩蛋", "没彩蛋", "没有彩蛋", "真没了", "安心走", "放心走", "无预告"
    ]

    public static func analyze(timeline: DanmakuTimeline, duration: Double) -> DanmakuSkipHints {
        guard duration.isFinite, duration >= 300, timeline.items.count >= 40 else {
            return DanmakuSkipHints()
        }

        let introWindowEnd = min(420.0, duration * 0.38)
        let outroWindowStart = max(introWindowEnd, duration - 270.0)

        let introBucketCount = max(1, Int(ceil(introWindowEnd / bucketWidth)))
        var opStartScores = Array(repeating: 0.0, count: introBucketCount)
        var opEndScores = Array(repeating: 0.0, count: introBucketCount)
        var lyricCounts = Array(repeating: 0, count: introBucketCount)

        let outroSpan = max(1.0, duration - outroWindowStart)
        let outroBucketCount = max(1, Int(ceil(outroSpan / bucketWidth)))
        var edStartScores = Array(repeating: 0.0, count: outroBucketCount)

        var eggPosBuckets: [Int: Int] = [:]
        var eggNegCount = 0

        for item in timeline.items {
            let t = item.timeSeconds
            guard t.isFinite, t >= 0, t <= duration else { continue }
            let text = normalized(item.text)
            guard !text.isEmpty else { continue }

            if t < introWindowEnd {
                let idx = min(introBucketCount - 1, Int(t / bucketWidth))
                if matchesOPStart(text) {
                    opStartScores[idx] += 1.0
                }
                if matchesOPEnd(text) {
                    opEndScores[idx] += 1.0
                }
                if looksLikeLyric(item.text) {
                    lyricCounts[idx] += 1
                }
            } else if t >= outroWindowStart {
                let idx = min(outroBucketCount - 1, Int((t - outroWindowStart) / bucketWidth))
                if matchesEDStart(text) {
                    edStartScores[idx] += 1.0
                }
                if matchesEggNegative(text) {
                    eggNegCount += 1
                } else if matchesEggPositive(text) {
                    let absBucket = Int(t / bucketWidth)
                    eggPosBuckets[absBucket, default: 0] += 1
                }
            }
        }

        // Smooth each bucket with a 3-bucket (9s) triangular kernel to tolerate viewer reaction lag.
        let smoothOPStart = smooth(opStartScores)
        let smoothOPEnd = smooth(opEndScores)
        let smoothEDStart = smooth(edStartScores)

        // 1. Detect OP interval using paired OP-start / OP-end peaks around 90s (±15s),
        //    or strong single-ended anchor + lyric support.
        let (introStart, introEnd, introConfidence) = detectIntro(
            startScores: smoothOPStart,
            endScores: smoothOPEnd,
            lyricCounts: lyricCounts,
            maxTime: introWindowEnd
        )

        // 2. Detect ED start in the last 4.5 minutes.
        let (outroStart, outroEnd, outroConfidence) = detectOutro(
            edScores: smoothEDStart,
            windowStart: outroWindowStart,
            duration: duration
        )

        // 3. Detect post-credits C-part / preview egg signals.
        let totalEggPos = eggPosBuckets.values.reduce(0, +)
        let hasPostCreditsEgg = totalEggPos >= 3 && totalEggPos >= eggNegCount * 2
        var postCreditsStart: Double?
        if hasPostCreditsEgg {
            if let outroEnd, duration - outroEnd >= 10 {
                postCreditsStart = outroEnd
            } else if let outroStart {
                let candidate = outroStart + standardAnimeThemeSeconds
                if duration - candidate >= 10 {
                    postCreditsStart = candidate
                }
            } else if let maxEggBucket = eggPosBuckets.max(by: { $0.value < $1.value })?.key {
                let candidate = Double(maxEggBucket) * bucketWidth
                if duration - candidate >= 10 {
                    postCreditsStart = candidate
                }
            }
        }

        return DanmakuSkipHints(
            introStart: introStart,
            introEnd: introEnd,
            introConfidence: introConfidence,
            outroStart: outroStart,
            outroEnd: outroEnd,
            outroConfidence: outroConfidence,
            hasPostCreditsEgg: hasPostCreditsEgg,
            postCreditsStart: postCreditsStart
        )
    }

    // MARK: - Peak Pairing

    private static func detectIntro(
        startScores: [Double],
        endScores: [Double],
        lyricCounts: [Int],
        maxTime: Double
    ) -> (Double?, Double?, Double) {
        let count = startScores.count
        guard count > 0 else { return (nil, nil, 0) }

        let startAvg = max(0.25, startScores.reduce(0, +) / Double(count))
        let endAvg = max(0.25, endScores.reduce(0, +) / Double(count))

        // Search best (startIdx, endIdx) pair separated by 75s...105s (25...35 buckets).
        var bestPairScore = 0.0
        var bestStartIdx = -1
        var bestEndIdx = -1

        let minSpanBuckets = Int(75.0 / bucketWidth)
        let maxSpanBuckets = Int(105.0 / bucketWidth)

        for s in 0..<count where startScores[s] >= 2.5 {
            let eMin = s + minSpanBuckets
            let eMax = min(count - 1, s + maxSpanBuckets)
            guard eMin <= eMax else { continue }
            for e in eMin...eMax where endScores[e] >= 2.0 {
                // Count lyric support inside the [s, e] span as a gentle bonus.
                let lyricBonus = min(3.0, Double(lyricCounts[s...e].reduce(0, +)) * 0.15)
                let distFrom90 = abs(Double(e - s) * bucketWidth - standardAnimeThemeSeconds)
                let priorBonus = max(0, 1.5 - distFrom90 * 0.08)
                let score = startScores[s] + endScores[e] * 1.15 + lyricBonus + priorBonus
                if score > bestPairScore {
                    bestPairScore = score
                    bestStartIdx = s
                    bestEndIdx = e
                }
            }
        }

        if bestStartIdx >= 0, bestEndIdx > bestStartIdx {
            let startRatio = startScores[bestStartIdx] / startAvg
            let endRatio = endScores[bestEndIdx] / endAvg
            if startRatio >= 2.2 && endRatio >= 2.2 {
                // Viewer reaction typically lags ~1.5s behind the visual cut.
                let startSec = max(0, Double(bestStartIdx) * bucketWidth - 1.5)
                let endSec = min(maxTime, Double(bestEndIdx) * bucketWidth)
                let confidence = min(0.86, 0.68 + min(0.18, (bestPairScore - 6.0) * 0.02))
                return (startSec, endSec, confidence)
            }
        }

        // Fallback: single very strong OP-start peak + 90s prior (when OP-end comments are sparse).
        if let (idx, peak) = startScores.enumerated().max(by: { $0.element < $1.element }),
           peak >= 6.0, peak / startAvg >= 3.5 {
            let startSec = max(0, Double(idx) * bucketWidth - 1.5)
            let endSec = min(maxTime, startSec + standardAnimeThemeSeconds)
            if endSec - startSec >= 75 {
                let confidence = min(0.76, 0.62 + min(0.14, (peak - 6.0) * 0.02))
                return (startSec, endSec, confidence)
            }
        }

        // Fallback: single very strong OP-end peak ("空降成功 / 欢迎回来") - 90s prior.
        if let (idx, peak) = endScores.enumerated().max(by: { $0.element < $1.element }),
           peak >= 6.0, peak / endAvg >= 3.5 {
            let endSec = Double(idx) * bucketWidth
            if endSec >= 75 {
                let startSec = max(0, endSec - standardAnimeThemeSeconds)
                let confidence = min(0.76, 0.62 + min(0.14, (peak - 6.0) * 0.02))
                return (startSec, endSec, confidence)
            }
        }

        return (nil, nil, 0)
    }

    private static func detectOutro(
        edScores: [Double],
        windowStart: Double,
        duration: Double
    ) -> (Double?, Double?, Double) {
        let count = edScores.count
        guard count > 0 else { return (nil, nil, 0) }

        let avg = max(0.25, edScores.reduce(0, +) / Double(count))
        // ED normally starts between 210s and 45s before the end of an episode.
        var bestIdx = -1
        var bestScore = 0.0
        for i in 0..<count {
            let time = windowStart + Double(i) * bucketWidth
            let remaining = duration - time
            guard remaining >= 45 && remaining <= 215 else { continue }
            if edScores[i] > bestScore {
                bestScore = edScores[i]
                bestIdx = i
            }
        }

        guard bestIdx >= 0, bestScore >= 4.0, bestScore / avg >= 2.8 else {
            return (nil, nil, 0)
        }

        let startSec = max(windowStart, windowStart + Double(bestIdx) * bucketWidth - 1.5)
        let endSec = min(duration, startSec + standardAnimeThemeSeconds)
        let confidence = min(0.82, 0.66 + min(0.16, (bestScore - 4.0) * 0.025))
        return (startSec, endSec, confidence)
    }

    // MARK: - Helpers

    private static func smooth(_ values: [Double]) -> [Double] {
        guard values.count >= 3 else { return values }
        var out = Array(repeating: 0.0, count: values.count)
        for i in 0..<values.count {
            var sum = values[i]
            if i > 0 { sum += values[i - 1] * 0.6 }
            if i + 1 < values.count { sum += values[i + 1] * 0.6 }
            out[i] = sum
        }
        return out
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }

    private static func matchesOPStart(_ text: String) -> Bool {
        if text == "op" || text.hasPrefix("op ") || text.hasPrefix("op!") || text.hasPrefix("op！") {
            return true
        }
        for kw in opStartKeywords where kw != "op" {
            if text.contains(kw) { return true }
        }
        return false
    }

    private static func matchesOPEnd(_ text: String) -> Bool {
        opEndKeywords.contains { text.contains($0) }
    }

    private static func matchesEDStart(_ text: String) -> Bool {
        if text == "ed" || text.hasPrefix("ed ") || text.hasPrefix("ed!") || text.hasPrefix("ed！") {
            return true
        }
        for kw in edStartKeywords where kw != "ed" {
            if text.contains(kw) { return true }
        }
        return false
    }

    private static func matchesEggPositive(_ text: String) -> Bool {
        eggPositiveKeywords.contains { text.contains($0) }
    }

    private static func matchesEggNegative(_ text: String) -> Bool {
        eggNegativeKeywords.contains { text.contains($0) }
    }

    private static func looksLikeLyric(_ raw: String) -> Bool {
        raw.contains("♪") || raw.contains("♫") || raw.contains("♩") || raw.contains("♬")
    }
}
