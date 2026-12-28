import Foundation
import CoreGraphics
import DokiCore
import DokiAppCore

enum MacSubjectDetailLogic {
    static func usesGallerySidebar(for width: CGFloat) -> Bool {
        width >= 820
    }

    static func usesSideBySideCompactArchive(for width: CGFloat) -> Bool {
        width >= 620
    }

    static func topBannerHeight(for width: CGFloat) -> CGFloat {
        width >= 820 ? 360 : 260
    }

    static let detailPreviewCommentLimit = 10

    static func episodeGridColumns(for width: CGFloat) -> Int {
        if width >= 1020 { return 3 }
        if width >= 660 { return 2 }
        return 1
    }

    static func episodeGridColumns(forRightStageWidth width: CGFloat) -> Int {
        if width >= 660 { return 3 }
        if width >= 420 { return 2 }
        return 1
    }

    static func usesTwoColumnOverview(for width: CGFloat) -> Bool {
        width >= 940
    }

    static func commentColumns(for width: CGFloat) -> Int {
        width >= 900 ? 2 : 1
    }

    static func episodeSegments(totalCount: Int, chunkSize: Int = 24) -> [Range<Int>] {
        guard totalCount > chunkSize, chunkSize > 0 else { return [] }
        return stride(from: 0, to: totalCount, by: chunkSize).map { start in
            start..<min(start + chunkSize, totalCount)
        }
    }

    static func sortedEpisodes(_ episodes: [Episode], reversed: Bool) -> [Episode] {
        let sorted = episodes.sorted { $0.sort < $1.sort }
        return reversed ? sorted.reversed() : sorted
    }

    static func episodeProgressFraction(
        positionSeconds: Double,
        durationSeconds: Double?,
        watched: Bool
    ) -> Double? {
        guard !watched, positionSeconds > 1 else { return nil }
        let effectiveDuration = (durationSeconds ?? 0) > 10 ? durationSeconds! : 1440.0
        return min(max(positionSeconds / effectiveDuration, 0.04), 0.98)
    }

    static func metadataFacts(
        for subject: Subject,
        danmakuTitle: String?
    ) -> [(label: String, value: String, interactiveDanmaku: Bool)] {
        var items: [(label: String, value: String, interactiveDanmaku: Bool)] = []
        if !subject.originalTitle.isEmpty && subject.originalTitle != subject.title {
            items.append(("原名", subject.originalTitle, false))
        }
        if let airDate = subject.airDate, !airDate.isEmpty {
            items.append(("首播", airDate, false))
        } else if subject.year > 0 {
            items.append(("年份", String(subject.year), false))
        }
        items.append(("话数", subject.totalEpisodes > 0 ? "全 \(subject.totalEpisodes) 话" : "连载中", false))
        if let rank = subject.statistics?.rank, rank > 0 {
            items.append(("Bangumi 排名", "#\(rank.formatted())", false))
        }
        if let watching = subject.statistics?.watching, watching > 0 {
            items.append(("在看人数", "\(watching.formatted()) 人", false))
        }
        items.append(("弹幕库", danmakuTitle ?? "未匹配（点击匹配）", true))
        return items
    }

    static func segmentTitle(for range: Range<Int>, in episodes: [Episode]) -> String {
        guard episodes.indices.contains(range.lowerBound),
              episodes.indices.contains(range.upperBound - 1) else {
            return "\(range.lowerBound + 1)–\(range.upperBound)"
        }
        let first = episodes[range.lowerBound]
        let last = episodes[range.upperBound - 1]
        return EpisodeDisplayFormatter.rangeSummary(for: [first, last])
            ?? "\(range.lowerBound + 1)–\(range.upperBound)"
    }
}
