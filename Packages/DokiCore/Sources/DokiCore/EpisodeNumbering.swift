import Foundation

/// Numbering distribution of a Bangumi subject's regular main episodes.
///
/// Used by source matching, danmaku matching, and UI labeling to distinguish
/// continuation-numbered seasons (e.g. Season 2 starting at `sort = 13..25`,
/// `mainEpisodeCount = 13`) from standard `1..N` seasons without relying solely
/// on Bangumi's editable `ep` field.
public struct SeasonNumberingSpan: Codable, Hashable, Sendable {
    public let minSort: Double
    public let maxSort: Double
    public let mainEpisodeCount: Int
    public let declaredTotalEpisodes: Int?

    public init(
        minSort: Double,
        maxSort: Double,
        mainEpisodeCount: Int,
        declaredTotalEpisodes: Int? = nil
    ) {
        self.minSort = minSort
        self.maxSort = maxSort
        self.mainEpisodeCount = max(0, mainEpisodeCount)
        self.declaredTotalEpisodes = declaredTotalEpisodes.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Best known episode count of this single Bangumi season/subject.
    public var expectedSeasonCount: Int? {
        let count = max(declaredTotalEpisodes ?? 0, mainEpisodeCount)
        return count > 0 ? count : nil
    }

    /// True when the subject's main episodes begin after episode 1 (e.g. EP 13..25).
    public var isContinuationSeason: Bool {
        minSort.isFinite && minSort > 1.001
    }

    /// Builds a numbering span from a subject's episode list.
    ///
    /// Regular integer main episodes (`sort > 0` or zero-based `0...`) determine
    /// the span; fractional specials (`12.5`, `13.5`) never distort `minSort`,
    /// `maxSort`, or `mainEpisodeCount`.
    public static func from(episodes: [Episode], declaredTotalEpisodes: Int? = nil) -> SeasonNumberingSpan? {
        let official = episodes.filter { !$0.isProvisional }
        let pool = official.isEmpty ? episodes : official
        let regular = regularMainEpisodes(in: pool)
        guard let first = regular.first, let last = regular.last else { return nil }
        return SeasonNumberingSpan(
            minSort: first.sort,
            maxSort: last.sort,
            mainEpisodeCount: regular.count,
            declaredTotalEpisodes: declaredTotalEpisodes
        )
    }

    /// Infers a minimal numbering span when only a single episode's `(sort, ep, total)`
    /// is available (for example, in unit tests or before the full episode list loads).
    public static func inferred(sort: Double, ep: Double?, totalEpisodes: Int?) -> SeasonNumberingSpan? {
        guard sort.isFinite, sort >= 0 else { return nil }
        let isIntegerSort = abs(sort.rounded() - sort) < 0.001
        guard isIntegerSort else { return nil }
        let declared = totalEpisodes.flatMap { $0 > 0 ? $0 : nil }
        if let ep, ep.isFinite, ep >= 1, abs(ep.rounded() - ep) < 0.001, sort > ep + 0.001 {
            let inferredMin = sort - ep + 1
            let inferredMax = declared.map { inferredMin + Double($0 - 1) } ?? max(sort, inferredMin)
            return SeasonNumberingSpan(
                minSort: inferredMin,
                maxSort: max(sort, inferredMax),
                mainEpisodeCount: declared ?? 0,
                declaredTotalEpisodes: declared
            )
        }
        if let declared {
            if sort > Double(declared) + 0.001 {
                // Sort exceeds total count of this season without an explicit `ep`.
                // We know this is a continuation season, though the exact minSort
                // is bounded only when the full episode list is available.
                return SeasonNumberingSpan(
                    minSort: max(2, sort - Double(declared) + 1),
                    maxSort: sort,
                    mainEpisodeCount: declared,
                    declaredTotalEpisodes: declared
                )
            }
            return SeasonNumberingSpan(
                minSort: 1,
                maxSort: Double(declared),
                mainEpisodeCount: declared,
                declaredTotalEpisodes: declared
            )
        }
        return nil
    }

    /// Regular integer-sorted main episodes in deterministic ascending order.
    public static func regularMainEpisodes(in episodes: [Episode]) -> [Episode] {
        let regular = episodes.filter { ep in
            ep.sort.isFinite
                && ep.sort >= 0
                && abs(ep.sort.rounded() - ep.sort) < 0.0001
        }.sorted { ($0.sort, $0.id) < ($1.sort, $1.id) }
        // Exclude a lone prologue `0` when episodes 1..N also exist, unless the whole
        // list is zero-based? Keep `sort >= 1` for regular ordinal indexing when `1` exists,
        // so Episode 0 (Prologue) does not shift EP 1 to ordinal 2.
        if regular.contains(where: { abs($0.sort - 1) < 0.001 }) {
            return regular.filter { $0.sort >= 1 }
        }
        return regular
    }
}

/// Complete, unambiguous numbering coordinates for one Bangumi episode.
///
/// Separates three distinct concepts that used to be conflated:
/// - `seriesSort`: Official/series-wide number (`sort`, e.g. `13` for S2E1)
/// - `bangumiEp`: Raw Bangumi `ep` field when present (may be missing or dirty)
/// - `withinSubjectOrdinal`: Deterministic 1-based position within this subject's
///   main episodes (`1` for S2E1 in a `13..25` season), immune to dirty Bangumi `ep`.
public struct EpisodeCoordinates: Codable, Hashable, Sendable {
    public let seriesSort: Double
    public let bangumiEp: Double?
    public let withinSubjectOrdinal: Int?
    public let seasonSpan: SeasonNumberingSpan?

    public init(
        seriesSort: Double,
        bangumiEp: Double? = nil,
        withinSubjectOrdinal: Int? = nil,
        seasonSpan: SeasonNumberingSpan? = nil
    ) {
        self.seriesSort = seriesSort
        self.bangumiEp = bangumiEp.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.withinSubjectOrdinal = withinSubjectOrdinal.flatMap { $0 > 0 ? $0 : nil }
        self.seasonSpan = seasonSpan
    }

    public var isFractional: Bool {
        seriesSort.isFinite && abs(seriesSort.rounded() - seriesSort) > 0.0001
    }

    /// True when this regular episode belongs to a continuation-numbered season
    /// whose official `seriesSort` differs from its within-season `1...N` ordinal.
    public var isContinuation: Bool {
        guard !isFractional, let ordinal = withinSubjectOrdinal else { return false }
        return abs(Double(ordinal) - seriesSort) > 0.001
    }

    /// Best within-season ordinal for matching season-restarted sites/danmaku.
    public var effectiveSeasonOrdinal: Double {
        if let withinSubjectOrdinal { return Double(withinSubjectOrdinal) }
        if let bangumiEp, bangumiEp.isFinite, bangumiEp > 0 { return bangumiEp }
        return seriesSort
    }

    /// Resolves deterministic coordinates for `episode` within its subject's episode list.
    public static func resolve(
        for episode: Episode,
        in episodes: [Episode],
        declaredTotalEpisodes: Int? = nil
    ) -> EpisodeCoordinates {
        let sort = episode.sort.isFinite && episode.sort >= 0 ? episode.sort : Double(max(0, episode.number))
        let isFractional = abs(sort.rounded() - sort) > 0.0001
        let rawBangumiEp: Double? = (!isFractional && episode.number > 0) ? Double(episode.number) : nil
        let span = SeasonNumberingSpan.from(episodes: episodes, declaredTotalEpisodes: declaredTotalEpisodes)
            ?? SeasonNumberingSpan.inferred(
                sort: sort,
                ep: rawBangumiEp.flatMap { abs($0 - sort) > 0.001 ? $0 : nil },
                totalEpisodes: declaredTotalEpisodes
            )

        guard !isFractional else {
            return EpisodeCoordinates(
                seriesSort: sort,
                bangumiEp: nil,
                withinSubjectOrdinal: nil,
                seasonSpan: span
            )
        }

        let official = episodes.filter { !$0.isProvisional }
        let pool = official.isEmpty ? episodes : official
        let regular = SeasonNumberingSpan.regularMainEpisodes(in: pool)
        if let idx = regular.firstIndex(where: { $0.id == episode.id }) {
            return EpisodeCoordinates(
                seriesSort: sort,
                bangumiEp: rawBangumiEp,
                withinSubjectOrdinal: idx + 1,
                seasonSpan: span
            )
        }
        if let idx = regular.firstIndex(where: { abs($0.sort - sort) < 0.001 }) {
            return EpisodeCoordinates(
                seriesSort: sort,
                bangumiEp: rawBangumiEp,
                withinSubjectOrdinal: idx + 1,
                seasonSpan: span
            )
        }

        // Fallback when full episode list is not yet loaded:
        // Only trust `episode.number` as within-season ordinal when it is a valid
        // positive integer strictly smaller than `sort` (or equals `sort` for standard seasons).
        let fallbackOrdinal: Int?
        if episode.number > 0 && Double(episode.number) <= sort + 0.001 {
            fallbackOrdinal = episode.number
        } else if sort >= 1 {
            fallbackOrdinal = Int(sort.rounded())
        } else {
            fallbackOrdinal = nil
        }

        return EpisodeCoordinates(
            seriesSort: sort,
            bangumiEp: rawBangumiEp,
            withinSubjectOrdinal: fallbackOrdinal,
            seasonSpan: span
        )
    }
}

/// Classification of how a source channel or danmaku anime entry numbers its episodes
/// relative to the current Bangumi subject.
public enum EpisodeChannelCoordinateSystem: String, Codable, Hashable, Sendable {
    /// Normal season starting at 1 where `seriesSort == withinSubjectOrdinal`.
    case standard
    /// Continuation season on a site that preserves series-wide numbering (e.g. 13..25).
    case seriesContinuation
    /// Continuation season on a dedicated season page that restarts at 1 (e.g. 1..13).
    case seasonRestarted
    /// Combined multi-season page covering earlier seasons plus this season (e.g. 1..25).
    case multiSeasonCombined
    /// Zero-based contiguous list whose count matches this season (e.g. 0..12 for 13 eps).
    case zeroBased
    /// Cannot safely distinguish restarted vs combined numbering; requires confirmation.
    case ambiguous

    public var displayTitle: String {
        switch self {
        case .standard: "标准编号"
        case .seriesContinuation: "系列续编号"
        case .seasonRestarted: "本季重编号"
        case .multiSeasonCombined: "多季合集编号"
        case .zeroBased: "零基连续编号"
        case .ambiguous: "编号待确认"
        }
    }
}

/// Single source of truth for episode numbering display across macOS, iOS, and tvOS.
///
/// Primary display always follows Bangumi's official `sort` (e.g. "第 13 话"),
/// keeping detail views, players, history, offline packs, and menus consistent.
/// Cross-system matching surfaces (source picker, danmaku matcher) automatically
/// append the within-season ordinal ("第 13 话（本季第 1 话）") for continuation seasons.
public enum EpisodeDisplayFormatter {
    /// Formats a numeric episode sort cleanly without locale grouping separators
    /// (e.g. `13.0` -> `"13"`, `13.5` -> `"13.5"`, `1000.0` -> `"1000"`).
    public static func formatNumber(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if abs(value.rounded() - value) < 0.0001 {
            return String(Int(value.rounded()))
        }
        let rounded = (value * 100).rounded() / 100
        var text = String(format: "%.2f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Compact badge label for artwork corners and pills: `EP 13`, `EP 13.5`, or `正片`.
    public static func badge(sort: Double, isMovie: Bool = false) -> String {
        if isMovie && abs(sort - 1) < 0.001 { return "正片" }
        return "EP \(formatNumber(sort))"
    }

    public static func badge(for episode: Episode, isMovie: Bool = false) -> String {
        badge(sort: effectiveSort(for: episode), isMovie: isMovie)
    }

    /// Standard episode label used across buttons, player chrome, history, offline packs,
    /// menu bar, and sheet headers: `第 13 话` (or `正片` for single-entry movies).
    public static func shortLabel(sort: Double, isMovie: Bool = false) -> String {
        if isMovie && abs(sort - 1) < 0.001 { return "正片" }
        return "第 \(formatNumber(sort)) 话"
    }

    public static func shortLabel(for episode: Episode, isMovie: Bool = false) -> String {
        shortLabel(sort: effectiveSort(for: episode), isMovie: isMovie)
    }

    /// Returns true if `title` is empty or merely repeats a generic episode number
    /// such as "第 13 话", "第13集", "Episode 13", "EP 13", or the bare number.
    public static func isGenericEpisodeTitle(_ title: String, sort: Double, ordinal: Int? = nil) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let normalized = (trimmed.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? trimmed)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        var numbers = [formatNumber(sort)]
        if let ordinal, ordinal > 0 {
            let ordText = String(ordinal)
            if !numbers.contains(ordText) { numbers.append(ordText) }
        }
        for num in numbers {
            let padded = (Int(num).map { String(format: "%02d", $0) }) ?? num
            for token in Set([num, padded]) {
                let candidates = [
                    token,
                    "第\(token)话", "第\(token)話", "第\(token)集", "第\(token)回",
                    "\(token)话", "\(token)話", "\(token)集",
                    "ep\(token)", "ep.\(token)", "e\(token)", "episode\(token)", "#\(token)"
                ]
                if candidates.contains(normalized) { return true }
            }
        }
        return false
    }

    /// Full episode line: `第 13 话 · 平安夜`, automatically deduplicating empty or generic titles.
    public static func fullLine(
        sort: Double,
        title: String?,
        ordinal: Int? = nil,
        isMovie: Bool = false
    ) -> String {
        let head = shortLabel(sort: sort, isMovie: isMovie)
        let cleaned = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !isGenericEpisodeTitle(cleaned, sort: sort, ordinal: ordinal) else {
            return head
        }
        return "\(head) · \(cleaned)"
    }

    public static func fullLine(
        for episode: Episode,
        displayTitle: String? = nil,
        ordinal: Int? = nil,
        isMovie: Bool = false
    ) -> String {
        let title = displayTitle ?? episode.title
        return fullLine(sort: effectiveSort(for: episode), title: title, ordinal: ordinal, isMovie: isMovie)
    }

    /// Subtitle text for two-line cards/rows where the short episode label is already shown above.
    public static func subtitleOrShortLabel(
        sort: Double,
        title: String?,
        ordinal: Int? = nil,
        isMovie: Bool = false
    ) -> String {
        let cleaned = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty, !isGenericEpisodeTitle(cleaned, sort: sort, ordinal: ordinal) {
            return cleaned
        }
        return shortLabel(sort: sort, isMovie: isMovie)
    }

    public static func subtitleOrShortLabel(
        for episode: Episode,
        displayTitle: String? = nil,
        ordinal: Int? = nil,
        isMovie: Bool = false
    ) -> String {
        subtitleOrShortLabel(
            sort: effectiveSort(for: episode),
            title: displayTitle ?? episode.title,
            ordinal: ordinal,
            isMovie: isMovie
        )
    }

    /// Dual-coordinate label for source selection and danmaku matching surfaces:
    /// `第 13 话（本季第 1 话）` for continuation seasons, or `第 1 话` for standard seasons.
    public static func matchingLabel(coordinates: EpisodeCoordinates, isMovie: Bool = false) -> String {
        let base = shortLabel(sort: coordinates.seriesSort, isMovie: isMovie)
        if coordinates.isContinuation, let ordinal = coordinates.withinSubjectOrdinal {
            return "\(base)（本季第 \(ordinal) 话）"
        }
        return base
    }

    public static func matchingLabel(
        for episode: Episode,
        in episodes: [Episode],
        declaredTotalEpisodes: Int? = nil,
        isMovie: Bool = false
    ) -> String {
        let coords = EpisodeCoordinates.resolve(
            for: episode,
            in: episodes,
            declaredTotalEpisodes: declaredTotalEpisodes
        )
        return matchingLabel(coordinates: coords, isMovie: isMovie)
    }

    /// Range label for an episode group, e.g. `第 13–25 话` or `第 13 话`.
    public static func rangeSummary(for episodes: [Episode]) -> String? {
        guard let first = episodes.first, let last = episodes.last else { return nil }
        let start = formatNumber(effectiveSort(for: first))
        let end = formatNumber(effectiveSort(for: last))
        return start == end ? "第 \(start) 话" : "第 \(start)–\(end) 话"
    }

    /// Resolves the canonical display sort from an `Episode`, falling back safely to `number`.
    public static func effectiveSort(for episode: Episode) -> Double {
        if episode.sort.isFinite, episode.sort >= 0 {
            return episode.sort
        }
        return Double(max(0, episode.number))
    }

    /// Convenience helper to detect whether a subject's medium text represents a single movie.
    public static func isMovieSubject(_ subject: Subject?) -> Bool {
        guard let subject else { return false }
        let medium = subject.season
        let isMovieMedium = medium.contains("剧场") || medium.contains("劇場")
            || medium.contains("电影") || medium.contains("電影")
        return isMovieMedium && subject.totalEpisodes <= 1
    }
}
