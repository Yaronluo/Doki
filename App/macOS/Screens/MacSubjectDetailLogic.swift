import Foundation
import CoreGraphics
import DokiCore
import DokiAppCore

enum MacSubjectDetailLogic {
    /// Cinema Hero stage height scaled to viewport so the artwork, giant logo,
    /// breath-line controls, synopsis, and the top of the horizontal episode
    /// rail balance like a theatrical poster view across 13"–27" Mac displays.
    static func heroHeight(for viewportSize: CGSize) -> CGFloat {
        if viewportSize.width >= 820 {
            return min(max((viewportSize.height * 0.56).rounded(), 430), 560)
        }
        return min(max((viewportSize.height * 0.48).rounded(), 340), 440)
    }

    /// Whether the right-aligned Liquid Glass action cluster sits inline beside
    /// the metadata/rating block or wraps cleanly below it on narrower panes.
    static func usesInlineHeroActions(for width: CGFloat) -> Bool {
        width >= 880
    }

    /// Whether the Archive + Bangumi Reputation Bento board renders side-by-side.
    static func usesSideBySideBento(for width: CGFloat) -> Bool {
        width >= 760
    }

    /// Width of each 16:9 episode still card in the horizontal episode rail.
    static func episodeRailCardWidth(for width: CGFloat) -> CGFloat {
        if width >= 1220 { return 280 }
        if width >= 960 { return 260 }
        return 236
    }

    static let detailPreviewCommentLimit = 10

    /// Grid columns used inside the "全部选集" (All Episodes) cinema sheet or
    /// expanded grid view.
    static func episodeGridColumns(for width: CGFloat) -> Int {
        if width >= 920 { return 4 }
        if width >= 660 { return 3 }
        if width >= 420 { return 2 }
        return 1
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
        return min(max(positionSeconds / effectiveDuration, 0.05), 0.98)
    }

    static func scoreSharePercentage(count: Int, total: Int) -> Double {
        guard total > 0, count > 0 else { return 0 }
        return (Double(count) / Double(total)) * 100.0
    }

    /// Removes empty paragraph gaps when showing the collapsed 3-line synopsis
    /// preview so `lineLimit(3)` never displays a blank third line before "展开全部".
    static func compactSynopsisPreview(_ raw: String) -> String {
        raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    static func metadataFacts(
        for subject: Subject,
        danmakuTitle: String?,
        effectiveAirDate: String? = nil
    ) -> [(label: String, value: String, interactiveDanmaku: Bool)] {
        var items: [(label: String, value: String, interactiveDanmaku: Bool)] = []
        if !subject.originalTitle.isEmpty && subject.originalTitle != subject.title {
            items.append(("原名", subject.originalTitle, false))
        }
        let resolvedAirDate = effectiveAirDate ?? subject.airDate
        if let airDate = resolvedAirDate, !airDate.isEmpty {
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
