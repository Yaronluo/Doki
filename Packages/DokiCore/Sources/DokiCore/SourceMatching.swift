import Foundation

/// How strongly a site page name identifies the requested Bangumi subject.
///
/// `probable` is deliberately not playable automatically: a short search word,
/// a missing season marker or a one-character translation difference must be
/// confirmed by the user, never silently turned into an autoplay decision.
public enum SourceMatchConfidence: String, Codable, Sendable, CaseIterable, Equatable {
    case definite
    case probable
    case conflict
}

public enum SourceEpisodeMatchKind: String, Codable, Sendable, Equatable {
    /// The site number equals Bangumi's series-wide `sort`.
    case exactSort
    /// The site number equals Bangumi's within-subject `ep`.
    case exactEp
    /// The site uses a contiguous zero-based numbering for the whole subject.
    case zeroBased
    /// A position was inferred from a contiguous list, but the anchor is unproven.
    case probablePosition
    case none
}

/// One site episode plus the evidence used to relate it to the Bangumi episode.
public struct SourceEpisodeSelection: Sendable, Equatable {
    public let episode: OnlineSourceEpisode
    public let kind: SourceEpisodeMatchKind
    public let reason: String
    public let coordinateSystem: EpisodeChannelCoordinateSystem?

    public init(
        episode: OnlineSourceEpisode,
        kind: SourceEpisodeMatchKind,
        reason: String,
        coordinateSystem: EpisodeChannelCoordinateSystem? = nil
    ) {
        self.episode = episode
        self.kind = kind
        self.reason = reason
        self.coordinateSystem = coordinateSystem
    }
}

public struct SourceEpisodeMappingResult: Sendable, Equatable {
    /// Site episodes that may be used automatically (only with a definite title).
    public let exact: [SourceEpisodeSelection]
    /// Plausible episodes shown to the user with a concrete doubt.
    public let probable: [SourceEpisodeSelection]
    public let numbering: String
    public let reasons: [String]
    public let coordinateSystem: EpisodeChannelCoordinateSystem?

    public init(exact: [SourceEpisodeSelection] = [], probable: [SourceEpisodeSelection] = [],
                numbering: String = "", reasons: [String] = [],
                coordinateSystem: EpisodeChannelCoordinateSystem? = nil) {
        self.exact = exact
        self.probable = probable
        self.numbering = numbering
        self.reasons = reasons
        self.coordinateSystem = coordinateSystem
    }

    public var isEmpty: Bool { exact.isEmpty && probable.isEmpty }
}

/// Input for matching. Search names are what the user may edit; aliases are
/// verified names from Bangumi, also used as bounded search fallbacks; a
/// derived keyword alone never establishes identity.
public struct SourceMatchContext: Sendable, Equatable {
    public let searchNames: [String]
    public let aliases: [String]
    /// Series-wide base names derived from explicit prequel/sequel relations
    /// ("出包王女" for "更多 出包王女"). Search only; never identity by itself.
    public let seriesNames: [String]
    /// Other works in the same series. Their pages must not be accepted as this
    /// subject even when the season-less base name matches.
    public let otherWorkNames: [String]
    public let year: Int?
    public let totalEpisodes: Int?
    /// Bangumi's series-wide episode number (`sort`).
    public let sort: Double
    /// Bangumi's within-subject episode number (`ep`), when it differs from sort.
    public let ep: Double?
    /// Bangumi platform text such as `TV`, `剧场版`, `OVA`; may be unknown.
    public let medium: String?
    public let splitSeason: Bool
    /// Full-season numbering distribution (`minSort..maxSort`, `mainEpisodeCount`),
    /// used to classify an entire source channel's coordinate system before picking an episode.
    public let seasonSpan: SeasonNumberingSpan?

    public init(searchNames: [String], aliases: [String] = [], seriesNames: [String] = [],
                otherWorkNames: [String] = [], year: Int? = nil,
                totalEpisodes: Int? = nil, sort: Double, ep: Double? = nil,
                medium: String? = nil, splitSeason: Bool? = nil,
                seasonSpan: SeasonNumberingSpan? = nil) {
        self.searchNames = searchNames
        self.aliases = aliases
        self.seriesNames = seriesNames
        self.otherWorkNames = otherWorkNames
        self.year = year
        self.totalEpisodes = totalEpisodes
        self.sort = sort
        self.ep = ep
        self.medium = medium
        let resolvedSpan = seasonSpan ?? SeasonNumberingSpan.inferred(sort: sort, ep: ep, totalEpisodes: totalEpisodes)
        self.seasonSpan = resolvedSpan
        self.splitSeason = splitSeason ?? {
            if let ep, abs(ep - sort) > 0.001 { return true }
            return resolvedSpan?.isContinuationSeason ?? false
        }()
    }

    public var ownNames: [String] {
        var seen = Set<String>()
        return (searchNames + aliases)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    public var effectiveOrdinal: Double {
        if let ep, ep.isFinite, ep > 0 { return ep }
        if let span = seasonSpan, span.isContinuationSeason,
           sort.isFinite, abs(sort.rounded() - sort) < 0.001,
           sort >= span.minSort - 0.001 {
            return max(1, (sort - span.minSort).rounded() + 1)
        }
        return sort
    }

    public var isContinuationSeason: Bool {
        let ordinal = effectiveOrdinal
        return (splitSeason || (seasonSpan?.isContinuationSeason ?? false))
            && sort.isFinite
            && ordinal.isFinite
            && abs(sort.rounded() - sort) < 0.001
            && abs(ordinal - sort) > 0.001
    }
}

/// Names derived from Bangumi's explicit series relations. Kept separate from
/// the user-editable search names: a related work's name can widen the search,
/// but never proves that a page is this subject.
public struct SourceSeriesHints: Sendable, Equatable {
    public let seriesNames: [String]
    public let otherWorkNames: [String]

    public init(ownNames: [String], relatedNames: [String]) {
        let ownKeys = ownNames.map(SourceTitleText.normalized).filter { !$0.isEmpty }
        var series: [String] = [], others: [String] = []
        var seenSeries = Set<String>(), seenOthers = Set<String>()
        for name in relatedNames {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = SourceTitleText.normalized(trimmed)
            guard key.count >= 2, !ownKeys.contains(key) else { continue }
            // A related work whose name is contained in one of our names is the
            // shared series base ("出包王女" in "更多 出包王女").
            if ownKeys.contains(where: { $0.count > key.count && $0.contains(key) }), seenSeries.insert(key).inserted {
                series.append(trimmed)
            }
            if seenOthers.insert(key).inserted { others.append(trimmed) }
        }
        seriesNames = series.sorted { $0.count > $1.count }
        otherWorkNames = others.sorted { $0.count < $1.count }
    }
}

public struct SourceTitleVerdict: Sendable, Equatable {
    public let confidence: SourceMatchConfidence
    public let reasons: [String]
    public let matchedName: String?
    public let pageSeasons: [Int]
    public let ownSeasons: [Int]
    public let pagePart: Int?
    public let ownPart: Int?

    public init(confidence: SourceMatchConfidence, reasons: [String], matchedName: String? = nil,
                pageSeasons: [Int] = [], ownSeasons: [Int] = [], pagePart: Int? = nil, ownPart: Int? = nil) {
        self.confidence = confidence
        self.reasons = reasons
        self.matchedName = matchedName
        self.pageSeasons = pageSeasons
        self.ownSeasons = ownSeasons
        self.pagePart = pagePart
        self.ownPart = ownPart
    }

    public var doubt: String { reasons.first ?? "" }
}

struct SourceTitleProfile: Sendable, Equatable {
    let raw: String
    /// Punctuation and marker-stripped, but spaces kept. Used for search fallbacks.
    let baseRaw: String
    /// Comparison form: no whitespace, simplified, width/case folded, markers removed.
    let base: String
    /// Comparison form of the whole name (markers kept, punctuation removed).
    let full: String
    let seasons: Set<Int>
    let parts: Set<Int>
    let years: Set<Int>
    let media: Set<String>
    let hasSeasonMarker: Bool
    let hasPartMarker: Bool

    var isWeak: Bool {
        let compact = base.filter { !$0.isWhitespace }
        return compact.count < 3
    }
}

/// Deterministic title identity rules adapted from Animeko/izuko's search-plan
/// and selector filters, implemented independently in Swift.
public struct SourceTitleMatcher: Sendable {
    public let context: SourceMatchContext
    private let ownProfiles: [SourceTitleProfile]
    private let explicitOwnSeasons: Set<Int>
    private let explicitOwnParts: Set<Int>
    private let ownMedia: Set<String>
    private let ownYear: Int?
    /// Comparison form -> original name for other works in the same series.
    private let otherWorkKeys: [String: String]
    private let ownFullKeys: Set<String>

    public init(context: SourceMatchContext) {
        self.context = context
        self.ownProfiles = context.ownNames.map {
            SourceTitleText.profile($0, allowTrailingSeason: true)
        }
        self.explicitOwnSeasons = Set(ownProfiles.flatMap(\.seasons))
        self.explicitOwnParts = Set(ownProfiles.flatMap(\.parts))
        self.ownMedia = Set(ownProfiles.flatMap(\.media))
            .union(SourceTitleText.mediumMarkers(context.medium ?? ""))
        self.ownYear = context.year.flatMap { $0 > 0 ? $0 : nil }
        var others: [String: String] = [:]
        for name in context.otherWorkNames {
            let key = SourceTitleText.normalized(name)
            if !key.isEmpty, others[key] == nil { others[key] = name }
        }
        self.otherWorkKeys = others
        self.ownFullKeys = Set(context.ownNames.map(SourceTitleText.normalized))
    }

    public func identify(_ siteName: String) -> SourceTitleVerdict {
        let parts = SourceTitleText.splitNames(siteName)
        guard !parts.isEmpty else {
            return SourceTitleVerdict(confidence: .conflict, reasons: ["站内作品名为空"],
                                      pageSeasons: [], ownSeasons: Array(explicitOwnSeasons).sorted(),
                                      pagePart: nil, ownPart: explicitOwnParts.sorted().first)
        }
        let verdicts = parts.map(identifySingle)
        if let definite = verdicts.first(where: { $0.confidence == .definite }) { return definite }
        if let probable = verdicts.first(where: { $0.confidence == .probable }) { return probable }
        return verdicts.first ?? SourceTitleVerdict(confidence: .conflict, reasons: ["标题不一致"])
    }

    /// Identity from the page name plus names the site itself provides
    /// (`vod_sub`). The alias only helps when it really equals one of our
    /// names; it cannot turn an unrelated page into a match.
    public func identify(_ siteName: String, aliases: [String]) -> SourceTitleVerdict {
        let primary = identify(siteName)
        guard primary.confidence != .definite else { return primary }
        var fallback = primary
        for alias in aliases {
            let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let verdict = identify(trimmed)
            if verdict.confidence == .definite {
                return SourceTitleVerdict(confidence: .definite,
                                          reasons: ["站内别名与条目名一致"] + verdict.reasons,
                                          matchedName: verdict.matchedName ?? trimmed,
                                          pageSeasons: verdict.pageSeasons, ownSeasons: verdict.ownSeasons,
                                          pagePart: verdict.pagePart, ownPart: verdict.ownPart)
            }
            if verdict.confidence == .probable, fallback.confidence == .conflict { fallback = verdict }
        }
        return fallback
    }

    private func identifySingle(_ siteName: String) -> SourceTitleVerdict {
        let page = SourceTitleText.profile(siteName, allowTrailingSeason: true)
        let pageSeasons = page.seasons.sorted()
        let ownSeasons = explicitOwnSeasons.sorted()
        let pagePart = page.parts.sorted().first
        let ownPart = explicitOwnParts.sorted().first

        var conflictReasons: [String] = []
        var probableReasons: [String] = []

        if !page.seasons.isEmpty, !explicitOwnSeasons.isEmpty, page.seasons.isDisjoint(with: explicitOwnSeasons) {
            conflictReasons.append("站内标题写的是第\(pageSeasons.map(String.init).joined(separator: "、"))季，当前条目是第\(ownSeasons.map(String.init).joined(separator: "、"))季")
        }
        if !page.parts.isEmpty, !explicitOwnParts.isEmpty, page.parts.isDisjoint(with: explicitOwnParts) {
            conflictReasons.append("站内标题是第\(pagePart ?? 0)部分，当前条目是第\(ownPart ?? 0)部分")
        }
        if !page.media.isEmpty, !ownMedia.isEmpty, page.media.isDisjoint(with: ownMedia) {
            conflictReasons.append("站内标题标为\(SourceTitleText.mediumLabel(page.media))，当前条目是\(SourceTitleText.mediumLabel(ownMedia))")
        }
        if let ownYear, !page.years.isEmpty, !page.years.contains(ownYear) {
            conflictReasons.append("站内标题年份 \(page.years.sorted().map(String.init).joined(separator: "/"))，当前条目是 \(ownYear)")
        }

        if !page.seasons.isEmpty, explicitOwnSeasons.isEmpty {
            probableReasons.append("站内标题写了第\(pageSeasons.map(String.init).joined(separator: "、"))季，当前条目没有季号")
        }
        if page.seasons.isEmpty, let latest = explicitOwnSeasons.max(), latest > 1 {
            probableReasons.append("站内标题没写季号，当前条目是第\(latest)季")
        }
        if !page.parts.isEmpty, explicitOwnParts.isEmpty {
            probableReasons.append("站内标题标为第\(pagePart ?? 0)部分，当前条目没有分段信息")
        }
        if page.parts.isEmpty, !explicitOwnParts.isEmpty {
            probableReasons.append("站内标题没写分段，当前条目是第\(ownPart ?? 0)部分")
        }
        if let ownYear, page.years.isEmpty {
            // A missing year is not a conflict; the exact-name check below still
            // decides whether this is the same work.
            _ = ownYear
        }

        let baselineReasons = conflictReasons.isEmpty ? probableReasons : conflictReasons
        if !conflictReasons.isEmpty {
            return SourceTitleVerdict(confidence: .conflict, reasons: conflictReasons,
                                      matchedName: nil, pageSeasons: pageSeasons, ownSeasons: ownSeasons,
                                      pagePart: pagePart, ownPart: ownPart)
        }

        // A page whose name is exactly one of this subject's names is this
        // subject. This outranks the "page has no season but an alias does"
        // downgrade: the site may simply use the official name verbatim.
        let pageKey = SourceTitleText.normalized(page.raw)
        if ownFullKeys.contains(pageKey) {
            return SourceTitleVerdict(confidence: .definite,
                                      reasons: ["站内标题与条目名完全一致"] + seasonEvidence(page: page, own: page),
                                      matchedName: page.raw, pageSeasons: pageSeasons, ownSeasons: ownSeasons,
                                      pagePart: pagePart, ownPart: ownPart)
        }

        // A page that is exactly another work in the series is that work, even
        // when the season-less base name coincides with ours ("更多 出包王女"
        // vs the first season's "出包王女"). Exact own names still win.
        if !ownFullKeys.contains(pageKey) {
            if let related = otherWorkKeys[pageKey] {
                return SourceTitleVerdict(confidence: .conflict,
                                          reasons: ["站内作品是同系列的《\(related)》，不是本条目"],
                                          matchedName: nil, pageSeasons: pageSeasons, ownSeasons: ownSeasons,
                                          pagePart: pagePart, ownPart: ownPart)
            }
            // "出包王女Darkness 第二季" contains the first season's name and
            // the same season number, but the longer related-work name adds a
            // distinguishing token. A related name that extends one of our
            // bases (X -> X Darkness) is a different work; a related name that
            // is itself a prefix of our name is just the series base.
            let ownBases = ownProfiles.map(\.base).filter { !$0.isEmpty }
            for (key, related) in otherWorkKeys where pageKey.contains(key) {
                guard ownBases.contains(where: { key.count > $0.count && key.hasPrefix($0) }) else { continue }
                return SourceTitleVerdict(confidence: .conflict,
                                          reasons: ["站内作品是同系列的《\(related)》，不是本条目"],
                                          matchedName: nil, pageSeasons: pageSeasons, ownSeasons: ownSeasons,
                                          pagePart: pagePart, ownPart: ownPart)
            }
        }

        // Two different known names written together ("中文名 / 原名",
        // "怪物 MONSTER") are one of the strongest site-title conventions.
        for first in ownProfiles {
            for second in ownProfiles where first.full != second.full {
                if page.full == first.full + second.full || page.full == second.full + first.full {
                    return SourceTitleVerdict(confidence: .definite,
                                              reasons: ["站内标题是条目的两个名字连写"] + baselineReasons,
                                              matchedName: first.raw, pageSeasons: pageSeasons,
                                              ownSeasons: ownSeasons, pagePart: pagePart, ownPart: ownPart)
                }
            }
        }

        var bestProbable: (profile: SourceTitleProfile, reason: String)?
        for own in ownProfiles {
            if !own.base.isEmpty, own.base == page.base {
                if !probableReasons.isEmpty {
                    return SourceTitleVerdict(confidence: .probable,
                                              reasons: ["标题主体一致"] + probableReasons,
                                              matchedName: own.raw, pageSeasons: pageSeasons,
                                              ownSeasons: ownSeasons, pagePart: pagePart, ownPart: ownPart)
                }
                return SourceTitleVerdict(confidence: .definite,
                                          reasons: ["标题一致"] + seasonEvidence(page: page, own: own),
                                          matchedName: own.raw, pageSeasons: pageSeasons,
                                          ownSeasons: ownSeasons, pagePart: pagePart, ownPart: ownPart)
            }
            if !own.base.isEmpty, !page.base.isEmpty,
               own.base.count >= 3, page.base.count >= 3,
               own.base.contains(page.base) || page.base.contains(own.base) {
                // The same explicit season plus a longer subtitle is a strong
                // identity signal ("无职转生 第二季" vs "无职转生：到了异世界
                // 就拿出真本事～第二季"). Without a shared season marker this
                // stays probable so a sequel cannot be auto-played by title.
                if !page.seasons.isEmpty, !own.seasons.isEmpty,
                   !page.seasons.isDisjoint(with: own.seasons) {
                    if !probableReasons.isEmpty {
                        return SourceTitleVerdict(confidence: .probable,
                                                  reasons: ["站内标题含系列名与相同季号"] + probableReasons,
                                                  matchedName: own.raw, pageSeasons: pageSeasons,
                                                  ownSeasons: ownSeasons, pagePart: pagePart, ownPart: ownPart)
                    }
                    return SourceTitleVerdict(confidence: .definite,
                                              reasons: ["站内标题含系列名与相同季号"] + baselineReasons,
                                              matchedName: own.raw, pageSeasons: pageSeasons,
                                              ownSeasons: ownSeasons, pagePart: pagePart, ownPart: ownPart)
                }
                let reason = "站内标题与条目名相近但多了或少了字"
                if bestProbable == nil { bestProbable = (own, reason) }
            }
            let similarity = SourceTitleText.similarity(own.base, page.base)
            if similarity >= 0.84, min(own.base.count, page.base.count) >= 4 {
                let reason = "站内标题与条目名相似（\(Int(similarity * 100))%），不完全一致"
                if bestProbable == nil { bestProbable = (own, reason) }
            }
        }

        if let bestProbable {
            return SourceTitleVerdict(confidence: .probable,
                                      reasons: [bestProbable.reason] + probableReasons,
                                      matchedName: bestProbable.profile.raw, pageSeasons: pageSeasons,
                                      ownSeasons: ownSeasons, pagePart: pagePart, ownPart: ownPart)
        }
        return SourceTitleVerdict(confidence: .conflict,
                                  reasons: ["站内标题与条目名称不一致"],
                                  matchedName: nil, pageSeasons: pageSeasons, ownSeasons: ownSeasons,
                                  pagePart: pagePart, ownPart: ownPart)
    }

    private func seasonEvidence(page: SourceTitleProfile, own: SourceTitleProfile) -> [String] {
        var result: [String] = []
        if !page.seasons.isEmpty || !own.seasons.isEmpty {
            result.append("季号一致（第\(max(page.seasons.max() ?? 0, own.seasons.max() ?? 0))季）")
        }
        if !page.parts.isEmpty || !own.parts.isEmpty {
            result.append("分段一致（第\(max(page.parts.max() ?? 0, own.parts.max() ?? 0))部分）")
        }
        return result
    }
}

/// A single search term with the name and derivation it came from. Terms are
/// ordered by expected yield on a literal-substring site: the marker-stripped
/// main title first, then each name's stripped form, then literal spellings.
public struct SourceSearchTerm: Sendable, Equatable {
    public enum Kind: Int, Sendable, Comparable {
        /// Term that previously produced a definite page for this subject and
        /// source; tried before the generated plan.
        case remembered = -1
        /// Shortest useful form of a Chinese name ("魔法少女小圆").
        case mainTitle = 0
        /// Medium markers and punctuation removed, e.g. "魔法少女小圆 新篇 叛逆的故事".
        case derived = 1
        /// The name as given, rewritten only by the source's keyword style.
        case literal = 2
        /// Series base name from explicit relations ("出包王女").
        case series = 3
        /// Another work in the same series; widens the search, never identity.
        case related = 4
        /// Same name without spaces between CJK characters.
        case writing = 5

        public static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public let text: String
    public let name: String
    public let kind: Kind
    public init(text: String, name: String, kind: Kind) {
        self.text = text
        self.name = name
        self.kind = kind
    }
}

/// Search keywords are intentionally separate from identity. A fallback short
/// keyword may find the series, but every returned page is still classified by
/// `SourceTitleMatcher`; another season can never become a playable candidate.
///
/// Ordering follows what a literal site search can actually match: search forms
/// are derived per name before any full literal spelling is spent on a request,
/// so a name whose official translation differs from the site still gets its
/// stripped form inside the bounded plan. This mirrors Animeko/izuko's
/// "remove special + first word" default while keeping the staged statuses the
/// UI already exposes.
public struct SourceSearchPlan: Sendable {
    public let context: SourceMatchContext

    public init(context: SourceMatchContext) { self.context = context }

    public func terms(for rule: OnlineSourceRule, preferred: String? = nil) -> [SourceSearchTerm] {
        var result = buildTerms(for: rule)
        if let preferred = preferred?.trimmingCharacters(in: .whitespacesAndNewlines),
           !preferred.isEmpty, result.first?.text != preferred {
            result.removeAll { $0.text.caseInsensitiveCompare(preferred) == .orderedSame }
            result.insert(SourceSearchTerm(text: preferred, name: preferred, kind: .remembered), at: 0)
        }
        return Array(result.prefix(12))
    }

    private func buildTerms(for rule: OnlineSourceRule) -> [SourceSearchTerm] {
        let config = rule.arguments.searchConfig
        let names = orderedNames
        var result: [SourceSearchTerm] = []
        var seenKeys = Set<String>()
        var seenTexts = Set<String>()

        func add(_ text: String, name: String, kind: SourceSearchTerm.Kind,
                 allowWeak: Bool = true, semanticDedupe: Bool = true, preserve: Bool = false) {
            let value = preserve ? text.trimmingCharacters(in: .whitespacesAndNewlines) : Self.searchForm(text)
            guard !value.isEmpty else { return }
            // A truncated main title that is too weak ("继", "AIR") is only kept
            // when it is the whole name; otherwise the full stripped form is
            // the shortest safe query.
            if !allowWeak, Self.isWeak(value), Self.searchForm(name) != value { return }
            guard seenTexts.insert(value.lowercased()).inserted else { return }
            if semanticDedupe {
                let key = SourceTitleText.normalized(value)
                guard !key.isEmpty, seenKeys.insert(key).inserted else { return }
            }
            result.append(.init(text: value, name: name, kind: kind))
        }

        // Chinese names first, and each name contributes its shortest safe form
        // and stripped form before any name contributes a literal spelling.
        // The first four names (primary, Chinese aliases, original) also keep
        // one exact spelling each: a few sites index punctuation literally.
        // Keep the original name inside the leading group even when several
        // Chinese aliases would otherwise fill it: Japanese-indexed sites
        // (Anime1) can only be reached with that spelling.
        let wantedOriginal = context.searchNames.dropFirst()
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        var leading = Array(names.prefix(4))
        if let wantedOriginal, !leading.contains(wantedOriginal), !leading.isEmpty {
            leading[leading.count - 1] = wantedOriginal
        }
        let trailing = names.filter { !leading.contains($0) }
        for name in leading {
            if Self.containsCJK(name) {
                add(Self.mainTitle(name), name: name, kind: .mainTitle, allowWeak: false)
            }
            add(SourceTitleText.profile(name, allowTrailingSeason: true).baseRaw, name: name, kind: .derived)
        }
        for name in leading {
            add(Self.keyword(name, config: config), name: name, kind: .literal,
                semanticDedupe: false, preserve: true)
        }
        for name in trailing {
            if Self.containsCJK(name) {
                add(Self.mainTitle(name), name: name, kind: .mainTitle, allowWeak: false)
            }
            add(SourceTitleText.profile(name, allowTrailingSeason: true).baseRaw, name: name, kind: .derived)
        }
        for name in context.seriesNames {
            add(Self.keyword(name, config: config), name: name, kind: .series)
        }
        // Synthesize the site's usual "series + season" naming when this
        // subject itself states a season ("无职转生 第二季" -> "无职转生 第2季").
        let statedSeasons = context.searchNames.first.map {
            SourceTitleText.profile($0, allowTrailingSeason: true).seasons
        } ?? []
        for base in context.seriesNames {
            for season in statedSeasons.sorted() where (2...12).contains(season) {
                add("\(base) 第\(Self.chineseNumber(season))季", name: base, kind: .series)
            }
        }
        for name in context.otherWorkNames {
            add(Self.keyword(name, config: config), name: name, kind: .related)
        }
        for name in names {
            add(Self.searchForm(name).replacingOccurrences(of: " ", with: ""), name: name, kind: .writing)
        }
        return result
    }

    public func keywords(for rule: OnlineSourceRule, preferred: String? = nil) -> [String] {
        terms(for: rule, preferred: preferred).map(\.text)
    }

    /// Query forms for a name the user typed or picked from the suggestions.
    /// A literal alias with brackets or a space can be invisible to a site that
    /// stores the stripped form, so the panel searches the derived forms first.
    public static func derivedForms(for name: String, config: OnlineSourceRule.Search) -> [String] {
        var values: [String] = []
        func push(_ text: String) {
            let value = searchForm(text)
            guard !value.isEmpty, !values.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) else { return }
            values.append(value)
        }
        if containsCJK(name) { push(mainTitle(name)) }
        push(SourceTitleText.profile(name, allowTrailingSeason: true).baseRaw)
        push(keyword(name, config: config))
        return values
    }

    /// Search names in the order a Chinese site is most likely to index:
    /// primary Chinese name, Chinese aliases, the original name, then the rest.
    private var orderedNames: [String] {
        let names = context.searchNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let chineseAliases = context.aliases.filter { name in
            name.range(of: #"\p{Han}"#, options: .regularExpression) != nil &&
            name.range(of: #"[\p{Hiragana}\p{Katakana}]"#, options: .regularExpression) == nil
        }
        let ordered = Array(names.prefix(1)) + chineseAliases + Array(names.dropFirst()) + context.aliases
        var seen = Set<String>()
        return ordered.filter { seen.insert($0.lowercased()).inserted }
    }

    /// CJK markers only: replacing ASCII "SP"/"TV" without word boundaries
    /// would corrupt names such as "SPY×FAMILY". ASCII markers are handled by
    /// `SourceTitleText.profile` with proper boundaries.
    private static let mediumMarkers = ["剧场版", "劇場版", "电影", "電影", "映画",
                                        "特别篇", "特別篇", "总集篇", "總集篇"]

    static func chineseNumber(_ value: Int) -> String {
        let digits = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        switch value {
        case 1...9: return digits[value]
        case 10: return "十"
        case 11...19: return "十" + digits[value - 10]
        default:
            guard value < 100 else { return String(value) }
            let tens = digits[value / 10], ones = value % 10
            return tens + "十" + (ones == 0 ? "" : digits[ones])
        }
    }

    /// The first meaningful segment of a CJK name after dropping medium
    /// markers: "剧场版 魔法少女小圆 [新篇] 叛逆的物语" -> "魔法少女小圆";
    /// "无职转生 第二季" -> "无职转生". Sites index this short form even when
    /// their spelling of the full title differs.
    static func mainTitle(_ raw: String) -> String {
        var value = searchForm(raw)
        for marker in mediumMarkers { value = value.replacingOccurrences(of: marker, with: " ") }
        value = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let separators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "：:～~—–|・,，。!！?？【[（("))
        guard let index = value.firstIndex(where: { character in
            character.unicodeScalars.allSatisfy { separators.contains($0) }
        }) else { return value }
        return String(value[..<index]).trimmingCharacters(in: .whitespaces)
    }

    static func containsCJK(_ value: String) -> Bool {
        value.range(of: #"[\p{Han}\p{Hiragana}\p{Katakana}]"#, options: .regularExpression) != nil
    }

    static func searchForm(_ name: String) -> String {
        let simplified = name.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? name
        return simplified.folding(options: [.widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols))
    }

    public static func keyword(_ name: String, config: OnlineSourceRule.Search) -> String {
        var value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.searchRemoveSpecial == true {
            value = value.replacingOccurrences(of: #"[^\p{L}\p{N}\s]"#, with: "", options: .regularExpression)
            for marker in ["剧场版", "劇場版", "电影", "電影", "OVA", "OAD", "总集篇", "總集篇"] {
                value = value.replacingOccurrences(of: marker, with: " ")
            }
        }
        value = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if config.searchUseOnlyFirstWord == true {
            let first = firstWord(value)
            if isWeak(first), let segment = mainSegment(value) { return segment }
            return first.isEmpty ? value : first
        }
        return value
    }

    static func firstWord(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? value
    }

    static func isWeak(_ value: String) -> Bool {
        let compact = value.filter { !$0.isWhitespace }
        if compact.count <= 1 { return true }
        let latin = compact.unicodeScalars.allSatisfy { $0.isASCII }
        return latin && compact.count <= 3
    }

    static func mainSegment(_ value: String) -> String? {
        let segments = value.split(whereSeparator: \.isWhitespace).map(String.init).dropFirst()
            .filter { !$0.isEmpty && !isWeak($0) }
        return segments.first(where: { $0.range(of: #"[\p{Han}\p{Hiragana}\p{Katakana}]"#, options: .regularExpression) != nil })
            ?? segments.first
    }
}

/// Maps Bangumi `sort`/`ep` to the site's actual chapter list by first inferring
/// each channel's coordinate system (`standard`, `seriesContinuation`,
/// `seasonRestarted`, `multiSeasonCombined`, `zeroBased`, or `ambiguous`) from
/// the whole channel distribution and the subject's `SeasonNumberingSpan`.
///
/// Only proven coordinate systems become automatic; ambiguous channels (for
/// example when restarted vs combined cannot be distinguished safely) stay
/// `probable` and require confirmation instead of risking a spoiler mismatch.
public struct SourceEpisodeMapper: Sendable {
    public init() {}

    /// Classifies an entire channel's regular episode numbers against the subject's
    /// numbering span before selecting a specific target episode.
    public static func classifyChannel(
        uniqueNumbers: [Double],
        count: Int,
        contiguous: Bool,
        context: SourceMatchContext,
        verdict: SourceTitleVerdict
    ) -> EpisodeChannelCoordinateSystem {
        guard let minNumber = uniqueNumbers.first, let maxNumber = uniqueNumbers.last else {
            return .ambiguous
        }
        let expectedTotal = context.seasonSpan?.expectedSeasonCount
            ?? context.totalEpisodes.flatMap { $0 > 0 ? $0 : nil }

        if contiguous && minNumber == 0 && expectedTotal != nil && count == expectedTotal {
            return .zeroBased
        }
        if minNumber == 0 {
            return .ambiguous
        }

        guard context.isContinuationSeason else {
            return .standard
        }

        let minSort = context.seasonSpan?.minSort ?? {
            let ord = context.effectiveOrdinal
            return max(2, context.sort - ord + 1)
        }()

        // Case 1: The site preserves series-wide continuation numbers (e.g. 13..25 or ongoing 13..18).
        if minNumber > 1.001 && minNumber >= minSort - 2.001 {
            return .seriesContinuation
        }

        // Case 2: The site starts at 1 (or near 1). Decide carefully between:
        //   - seasonRestarted (dedicated S2 page numbered 1..13 for a 13-ep S2)
        //   - multiSeasonCombined (combined S1+S2 page numbered 1..25)
        //   - ambiguous (cannot tell without risking playing the finale!)
        if minNumber <= 1.001 {
            // If the site extends past this season's episode count AND reaches minSort,
            // it covers previous season(s) plus this season (e.g. 1..25 for a 13-ep S2).
            if let expectedTotal, maxNumber > Double(expectedTotal) + 0.001 {
                if maxNumber >= minSort - 0.001 {
                    return .multiSeasonCombined
                }
                return .ambiguous
            }

            // If we know the season total (e.g. 13) and the site sits completely within 1..13,
            // it is a dedicated season-restarted channel — even when `sort` (e.g. 13) happens
            // to equal `maxNumber` (13, the season finale!).
            if let expectedTotal, maxNumber <= Double(expectedTotal) + 0.001 {
                // Guard against asymmetric part titles ("S2 Part 2" matched against a bare "S2" page
                // that might only contain Part 1's 1..12).
                if verdict.pagePart == nil && verdict.ownPart != nil {
                    return .ambiguous
                }
                return .seasonRestarted
            }

            // Total episode count is unknown:
            // - If maxNumber < minSort (e.g. ongoing 1..6 while minSort = 13), it cannot be combined;
            //   treat as seasonRestarted unless part markers are asymmetric.
            if maxNumber < minSort - 0.001 {
                if verdict.pagePart == nil && verdict.ownPart != nil {
                    return .ambiguous
                }
                return .seasonRestarted
            }

            // Total is unknown AND maxNumber >= minSort (e.g. 1..24 while sort = 13, ep = 1, total = nil):
            // Both S2-restarted (ep 1 of a 24-ep S2) and S1+S2 combined (ep 13) are plausible.
            // If the page lacks a season marker while our subject has one, it is likely combined
            // (and verdict.confidence is already .probable anyway); otherwise stay ambiguous to avoid spoilers.
            if verdict.pageSeasons.isEmpty && !verdict.ownSeasons.isEmpty {
                return .multiSeasonCombined
            }
            return .ambiguous
        }

        return .ambiguous
    }

    public func map(_ episodes: [OnlineSourceEpisode], context: SourceMatchContext,
                    verdict: SourceTitleVerdict) -> SourceEpisodeMappingResult {
        let channels = ManualEpisodeLayout.channels(episodes)
        guard !channels.isEmpty else {
            return .init(numbering: "页面未提取到资源，可能需要更新规则", reasons: ["章节列表为空"])
        }
        var exact: [SourceEpisodeSelection] = []
        var probable: [SourceEpisodeSelection] = []
        var exactChannelCount: [String: Int] = [:]
        var channelSystems: [EpisodeChannelCoordinateSystem] = []
        var numberingParts: [String] = []
        var reasons: [String] = []

        for channel in channels {
            let regular = channel.episodes.filter { Self.isRegular($0) }.sorted { ($0.number ?? .infinity) < ($1.number ?? .infinity) }
            let special = channel.episodes.filter { !Self.isRegular($0) }.sorted { ($0.number ?? .infinity) < ($1.number ?? .infinity) }
            let target = context.effectiveOrdinal
            if !target.isFinite || target <= 0 {
                continue
            }
            // A fractional Bangumi episode is usually an SP. Match only the
            // site's special chapter with the same number; never fall back to a
            // regular episode with the same integer part.
            if abs(target.rounded() - target) > 0.0001 {
                if let hit = special.first(where: { abs(($0.number ?? .infinity) - target) < 0.001 }) {
                    if verdict.confidence == .definite {
                        exact.append(.init(episode: hit, kind: .exactEp,
                                           reason: "特别篇编号与 Bangumi 一致",
                                           coordinateSystem: .standard))
                    } else {
                        probable.append(.init(episode: hit, kind: .probablePosition,
                                              reason: "特别篇编号一致，但作品名称仍需确认",
                                              coordinateSystem: .standard))
                    }
                }
                continue
            }

            let total = context.seasonSpan?.expectedSeasonCount
                ?? context.totalEpisodes.flatMap { $0 > 0 ? $0 : nil }
            let isMovieMedium = SourceTitleText.mediumMarkers(context.medium ?? "").contains("movie")

            func exactHit(
                _ episode: OnlineSourceEpisode,
                kind: SourceEpisodeMatchKind,
                reason: String,
                system: EpisodeChannelCoordinateSystem
            ) {
                if verdict.confidence == .definite {
                    exact.append(.init(episode: episode, kind: kind, reason: reason, coordinateSystem: system))
                    exactChannelCount[episode.id] = count
                } else {
                    probable.append(.init(episode: episode, kind: .probablePosition,
                                          reason: "章节对应方式为\(reason)，但作品名称仍需确认",
                                          coordinateSystem: system))
                }
            }
            func probableHit(
                _ episode: OnlineSourceEpisode,
                reason: String,
                system: EpisodeChannelCoordinateSystem = .ambiguous
            ) {
                probable.append(.init(episode: episode, kind: .probablePosition, reason: reason, coordinateSystem: system))
            }

            let numbers = regular.compactMap(\.number)
            let uniqueNumbers = Array(Set(numbers)).sorted()
            let contiguous = numbers.count == uniqueNumbers.count && zip(uniqueNumbers, uniqueNumbers.dropFirst()).allSatisfy { $1 == $0 + 1 }
            let count = regular.count
            let minNumber = uniqueNumbers.first
            let maxNumber = uniqueNumbers.last
            if let minNumber, let maxNumber {
                numberingParts.append("\(channel.name) \(Self.number(minNumber))–\(Self.number(maxNumber))（\(count) 集）")
            } else {
                let allowFeatureAlias = (total == 1 || (total == nil && isMovieMedium)) && abs(target - 1) < 0.001
                let nonBonus = channel.episodes.filter {
                    Self.isFeatureCandidate($0, allowCollectionAndMovieLabel: allowFeatureAlias)
                }
                if allowFeatureAlias, !nonBonus.isEmpty {
                    if nonBonus.count == 1, let only = nonBonus.first {
                        numberingParts.append("\(channel.name) 单集正片资源（\(only.title)）")
                        exactHit(only, kind: .exactEp, reason: "单集条目且该线路仅此一项正片资源", system: .standard)
                        continue
                    }
                    if nonBonus.allSatisfy({ $0.contentKind == "qualityVariant" || $0.contentKind == "unknown" }) {
                        numberingParts.append("\(channel.name) \(nonBonus.count) 项单集画质/版本资源")
                        for item in nonBonus.prefix(4) {
                            exactHit(item, kind: .exactEp, reason: "单集条目且该线路为清晰度/版本资源", system: .standard)
                        }
                        continue
                    }
                }
                if total == nil, abs(target - 1) < 0.001, channel.episodes.count == 1,
                   let only = nonBonus.first {
                    numberingParts.append("\(channel.name) 仅 1 项未编号资源（\(only.title)）")
                    probableHit(only, reason: "该线路仅 1 项未编号资源，可能为正片或第 1 集，需人工确认")
                    continue
                }
                if let total, total > 1, nonBonus.count == total {
                    let ordinal = Int(target.rounded(.down))
                    if (1...total).contains(ordinal) {
                        numberingParts.append("\(channel.name) \(total) 项未标集号资源")
                        probableHit(nonBonus[ordinal - 1], reason: "站点资源未标集号，共 \(total) 项，按本季第 \(ordinal) 集推测，需人工确认")
                        continue
                    }
                }
                numberingParts.append("\(channel.name) 集号未知或非正片（\(channel.episodes.count) 项真实资源，可手动选择）")
                continue
            }

            let rangeLabel = "\(Self.number(minNumber!))–\(Self.number(maxNumber!))"
            let coordinateSystem = Self.classifyChannel(
                uniqueNumbers: uniqueNumbers,
                count: count,
                contiguous: contiguous,
                context: context,
                verdict: verdict
            )
            channelSystems.append(coordinateSystem)

            let directSort = regular.filter { abs(($0.number ?? .infinity) - context.sort) < 0.001 }
            let directEp: [OnlineSourceEpisode] = {
                guard abs(target - context.sort) > 0.001 else { return [] }
                return regular.filter { abs(($0.number ?? .infinity) - target) < 0.001 }
            }()
            let partAsymmetry: (pageKnown: Bool, ownKnown: Bool) = (verdict.pagePart != nil, verdict.ownPart != nil)

            switch coordinateSystem {
            case .zeroBased:
                let ordinal = Int(target.rounded(.down))
                if ordinal >= 1, ordinal <= count, uniqueNumbers.contains(Double(ordinal - 1)) {
                    if let episode = regular.first(where: { abs(($0.number ?? .infinity) - Double(ordinal - 1)) < 0.001 }) {
                        exactHit(episode, kind: .zeroBased,
                                 reason: "站点从 0 连续编号 \(count) 集，按本季第 \(ordinal) 集对应",
                                 system: .zeroBased)
                        continue
                    }
                }

            case .standard:
                if partAsymmetry.pageKnown && !partAsymmetry.ownKnown {
                    for episode in directSort.prefix(2) {
                        probableHit(episode, reason: "站内标题标为第\(verdict.pagePart ?? 0)部分，当前条目没有分段信息", system: .ambiguous)
                    }
                    continue
                }
                if !directSort.isEmpty {
                    for episode in directSort.prefix(6) {
                        exactHit(episode, kind: .exactSort, reason: "站点编号与 Bangumi 第 \(Self.number(context.sort)) 话一致", system: .standard)
                    }
                    continue
                }

            case .seriesContinuation:
                if partAsymmetry.pageKnown && !partAsymmetry.ownKnown {
                    for episode in directSort.prefix(2) {
                        probableHit(episode, reason: "站内标题标为第\(verdict.pagePart ?? 0)部分，当前条目没有分段信息", system: .ambiguous)
                    }
                    continue
                }
                if !directSort.isEmpty {
                    for episode in directSort.prefix(6) {
                        exactHit(
                            episode,
                            kind: .exactSort,
                            reason: "按系列第 \(Self.number(context.sort)) 集匹配（站点 \(rangeLabel) 集）",
                            system: .seriesContinuation
                        )
                    }
                    continue
                }

            case .seasonRestarted:
                if partAsymmetry.pageKnown && !partAsymmetry.ownKnown {
                    for episode in (directEp + directSort).prefix(2) {
                        probableHit(episode, reason: "站内标题标为第\(verdict.pagePart ?? 0)部分，当前条目没有分段信息", system: .ambiguous)
                    }
                    continue
                }
                if !directEp.isEmpty {
                    for episode in directEp.prefix(6) {
                        exactHit(
                            episode,
                            kind: .exactEp,
                            reason: "按本季第 \(Self.number(target)) 集匹配（站点 \(rangeLabel) 集）",
                            system: .seasonRestarted
                        )
                    }
                    continue
                }

            case .multiSeasonCombined:
                if partAsymmetry.pageKnown && !partAsymmetry.ownKnown {
                    for episode in (directSort + directEp).prefix(2) {
                        probableHit(episode, reason: "站内标题标为第\(verdict.pagePart ?? 0)部分，当前条目没有分段信息", system: .ambiguous)
                    }
                    continue
                }
                if !directSort.isEmpty {
                    for episode in directSort.prefix(6) {
                        exactHit(
                            episode,
                            kind: .exactSort,
                            reason: "按系列第 \(Self.number(context.sort)) 集匹配（站点 \(rangeLabel) 合集）",
                            system: .multiSeasonCombined
                        )
                    }
                    continue
                }

            case .ambiguous:
                // Zero-based with mismatched/unknown total: keep both readings for user choice.
                if contiguous, minNumber == 0 {
                    if let zero = regular.first(where: { abs(($0.number ?? .infinity) - (target - 1)) < 0.001 }) {
                        probableHit(zero, reason: "站点从 0 编号但集数与条目不一致或未知，第0话可能是第1集", system: .ambiguous)
                    }
                    for episode in (directSort + directEp).prefix(2) {
                        probableHit(episode, reason: "站点从 0 编号但集数与条目不一致或未知，按站点编号也可能对应到第\(Int(episode.number ?? 0))话", system: .ambiguous)
                    }
                    continue
                }

                // Asymmetric part markers ("S2 Part 2" vs bare "S2" page):
                if !partAsymmetry.pageKnown && partAsymmetry.ownKnown {
                    if let episode = directSort.first, maxNumber! > Double(total ?? 0) {
                        exactHit(episode, kind: .exactSort, reason: "站点连续编号与 Bangumi 第 \(Self.number(context.sort)) 话一致", system: .multiSeasonCombined)
                        continue
                    }
                    for episode in directEp.prefix(2) {
                        probableHit(episode, reason: "站点编号只与本季第 \(Self.number(target)) 集相同，当前条目有分段信息，需确认", system: .ambiguous)
                    }
                    for episode in directSort.prefix(2) {
                        probableHit(episode, reason: "站点编号与系列第 \(Self.number(context.sort)) 集相同，当前条目有分段信息，需确认", system: .ambiguous)
                    }
                    continue
                }

                // Both restarted and continuation readings exist and cannot be proven safely:
                // present both candidates with clear labels instead of risking a spoiler autoplay.
                if !directEp.isEmpty && !directSort.isEmpty {
                    if let epChoice = directEp.first {
                        probableHit(epChoice, reason: "站点 \(rangeLabel) 集无法自动区分合集或重编，第\(Self.number(target))集可能对应本季第\(Self.number(target))话，请确认", system: .ambiguous)
                    }
                    if let sortChoice = directSort.first {
                        probableHit(sortChoice, reason: "站点 \(rangeLabel) 集无法自动区分合集或重编，第\(Self.number(context.sort))集可能对应系列第\(Self.number(context.sort))话，请确认", system: .ambiguous)
                    }
                    continue
                }
                if !directSort.isEmpty {
                    for episode in directSort.prefix(2) {
                        probableHit(episode, reason: "站点编号与系列第 \(Self.number(context.sort)) 话相同，但站点范围（\(rangeLabel)）需人工确认", system: .ambiguous)
                    }
                    continue
                }
                if !directEp.isEmpty {
                    for episode in directEp.prefix(2) {
                        probableHit(episode, reason: "站点编号与本季第 \(Self.number(target)) 话相同，但站点范围（\(rangeLabel)）需人工确认", system: .ambiguous)
                    }
                    continue
                }
            }

            if contiguous, let total, count == total {
                let ordinal = Int(target.rounded(.down))
                if ordinal >= 1, ordinal <= count {
                    let episode = regular[ordinal - 1]
                    probableHit(episode, reason: "站点连续 \(count) 集（\(rangeLabel)），按本季第 \(ordinal) 集推测，需人工确认", system: .ambiguous)
                    continue
                }
            }
        }

        var uniqueExact = Self.unique(exact)
        // Different lines can restart at ep 1 while another line is numbered by
        // the series-wide sort. If those anchors point at different chapters,
        // the line whose episode count matches this season wins; otherwise confirm.
        let exactKinds = Set(uniqueExact.map(\.kind))
        if uniqueExact.count > 1, exactKinds.contains(.exactSort), exactKinds.contains(.exactEp) {
            let total = context.seasonSpan?.expectedSeasonCount
                ?? context.totalEpisodes.flatMap { $0 > 0 ? $0 : nil }
            let sortAligned = uniqueExact.contains {
                $0.kind == .exactSort && total != nil && exactChannelCount[$0.episode.id] == total
            }
            let epAligned = uniqueExact.contains {
                $0.kind == .exactEp && total != nil && exactChannelCount[$0.episode.id] == total
            }
            if sortAligned != epAligned {
                let keep: SourceEpisodeMatchKind = sortAligned ? .exactSort : .exactEp
                for selection in uniqueExact where selection.kind != keep {
                    probable.append(SourceEpisodeSelection(episode: selection.episode, kind: .probablePosition,
                                                           reason: "该线路集数与条目集数不一致，需人工确认",
                                                           coordinateSystem: selection.coordinateSystem))
                }
                uniqueExact = uniqueExact.filter { $0.kind == keep }
            } else {
                // When both lines agree on the exact same episode count (e.g. one line is 13..25
                // and another line is 1..13 for a 13-ep continuation season), BOTH lines are actually
                // proven under their own coordinate systems — keep both instead of throwing them away!
                let bothProven = uniqueExact.allSatisfy {
                    $0.coordinateSystem == .seriesContinuation || $0.coordinateSystem == .seasonRestarted
                }
                if !bothProven {
                    probable.append(contentsOf: uniqueExact.map {
                        SourceEpisodeSelection(episode: $0.episode, kind: .probablePosition,
                                               reason: "不同线路分别按系列话数与本季序号对应到不同章节，需人工确认",
                                               coordinateSystem: .ambiguous)
                    })
                    uniqueExact = []
                }
            }
        }
        let exactIDs = Set(uniqueExact.map(\.episode.id))
        let uniqueProbable = Self.unique(probable).filter { !exactIDs.contains($0.episode.id) }
        if !uniqueExact.isEmpty {
            reasons.append(contentsOf: uniqueExact.map(\.reason))
        } else if !uniqueProbable.isEmpty {
            reasons.append(contentsOf: uniqueProbable.map(\.reason))
        } else {
            reasons.append("站点章节编号与 Bangumi 话数没有可靠对应")
        }
        let summarySystem = uniqueExact.first?.coordinateSystem ?? uniqueProbable.first?.coordinateSystem ?? channelSystems.first
        return .init(exact: uniqueExact, probable: uniqueProbable,
                     numbering: numberingParts.joined(separator: "；"), reasons: reasons,
                     coordinateSystem: summarySystem)
    }

    public static func isRegular(_ episode: OnlineSourceEpisode) -> Bool {
        guard let number = episode.number, number.isFinite, number >= 0 else { return false }
        let title = episode.title
        return title.range(of: #"(?i)(?:^|[\s\[（(【])(?:SP\d*|OVA\d*|OAD\d*|OP\d*|ED\d*|PV\d*|NCOP|NCED)(?:$|[\s\]）)】])|特别篇|特別篇|番外|小剧场|小劇場|迷你动画|迷你動畫|剧场版|劇場版|总集篇|總集篇"#, options: .regularExpression) == nil
    }

    static func isFeatureCandidate(_ episode: OnlineSourceEpisode, allowCollectionAndMovieLabel: Bool) -> Bool {
        let kind = episode.contentKind
        if kind == "bonus" || kind == "special" || kind == "part" { return false }
        if !allowCollectionAndMovieLabel && kind == "collection" { return false }
        let title = episode.title
        let extraPattern = allowCollectionAndMovieLabel
            ? #"(?i)(?:^|[\s\[（(【])(?:SP\d*|OVA\d*|OAD\d*|OP\d*|ED\d*|PV\d*|NCOP|NCED|CM)(?:$|[\s\]）)】])|特别篇|特別篇|番外|小剧场|小劇場|迷你动画|迷你動畫|总集篇|總集篇|预告|預告|花絮|特典"#
            : #"(?i)(?:^|[\s\[（(【])(?:SP\d*|OVA\d*|OAD\d*|OP\d*|ED\d*|PV\d*|NCOP|NCED|CM)(?:$|[\s\]）)】])|特别篇|特別篇|番外|小剧场|小劇場|迷你动画|迷你動畫|剧场版|劇場版|总集篇|總集篇|预告|預告|花絮|特典"#
        return title.range(of: extraPattern, options: .regularExpression) == nil
    }

    private static func unique(_ values: [SourceEpisodeSelection]) -> [SourceEpisodeSelection] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.episode.id).inserted }
    }

    private static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : value.formatted()
    }
}

// MARK: - Text helpers

enum SourceTitleText {
    static func splitNames(_ value: String) -> [String] {
        // A bare "Fate/stay night" is one title. Only the common
        // "Chinese / Original" separator is split.
        value.replacingOccurrences(of: "／", with: " / ")
            .components(separatedBy: " / ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func profile(_ raw: String, allowTrailingSeason: Bool) -> SourceTitleProfile {
        var text = prepared(raw)
        var seasons = Set<Int>()
        var parts = Set<Int>()
        var years = Set<Int>()
        let media = mediumMarkers(raw)

        // Years are identity evidence only when explicitly written.
        for year in captureInts(#"(?<![0-9])((?:19|20)[0-9]{2})(?![0-9])"#, in: text) {
            years.insert(year)
        }
        text = replacing(#"(?<![0-9])(?:19|20)[0-9]{2}(?![0-9])"#, in: text)

        // Parts before seasons: "第2部分" contains "第2部".
        for pattern in [
            #"(?i)(?:part|パート)\s*\.?\s*([0-9]+|[一二三四五六七八九十]+|[ⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩ]+)"#,
            #"第\s*([0-9]+|[一二三四五六七八九十]+)\s*部分"#,
            #"(?i)(?:cour)\s*([0-9]+)"#,
        ] {
            for value in captureStrings(pattern, in: text) {
                if let number = intValue(value) { parts.insert(number) }
            }
            text = replacing(pattern, in: text)
        }
        if text.range(of: "前篇|前編", options: .regularExpression) != nil { parts.insert(1) }
        if text.range(of: "后篇|後篇|后編|後編|下部", options: .regularExpression) != nil { parts.insert(2) }
        text = replacing("前篇|前編|后篇|後篇|后編|後編|上部|下部", in: text)

        // Unicode Roman numerals are common in Japanese season titles.
        let romanMap: [Character: Int] = ["Ⅰ": 1, "Ⅱ": 2, "Ⅲ": 3, "Ⅳ": 4, "Ⅴ": 5, "Ⅵ": 6, "Ⅶ": 7, "Ⅷ": 8, "Ⅸ": 9, "Ⅹ": 10, "Ⅺ": 11, "Ⅻ": 12,
                                          "ⅰ": 1, "ⅱ": 2, "ⅲ": 3, "ⅳ": 4, "ⅴ": 5, "ⅵ": 6, "ⅶ": 7, "ⅷ": 8, "ⅸ": 9, "ⅹ": 10, "ⅺ": 11, "ⅻ": 12]
        for (character, value) in romanMap where text.contains(character) {
            seasons.insert(value)
            text = text.replacingOccurrences(of: String(character), with: " ")
        }
        // ASCII Roman numerals II–XII as a standalone word. Do not treat a
        // lone "I" or "V" as a season; they occur in ordinary English words.
        for value in captureStrings(#"(?i)(?<![A-Za-z])(XII|XI|IX|VIII|VII|VI|IV|III|II|X)(?![A-Za-z])"#, in: text) {
            if let number = romanValue(value) { seasons.insert(number) }
        }
        text = replacing(#"(?i)(?<![A-Za-z])(XII|XI|IX|VIII|VII|VI|IV|III|II|X)(?![A-Za-z])"#, in: text)

        for pattern in [
            #"第\s*([0-9]+|[一二三四五六七八九十百]+)\s*[季期部]"#,
            #"(?i)(?:season|シーズン)\s*([0-9]+)"#,
            #"(?i)([0-9]+)\s*(?:st|nd|rd|th)\s*season"#,
            #"(?i)(?<![A-Za-z])S\s*([0-9]+)(?![0-9])"#,
        ] {
            for value in captureStrings(pattern, in: text) {
                if let number = intValue(value) { seasons.insert(number) }
            }
            text = replacing(pattern, in: text)
        }

        if allowTrailingSeason, let match = firstMatch(#"\s([2-9])\s*$"#, in: text),
           let value = intValue(match) {
            seasons.insert(value)
            text = replacing(#"\s([2-9])\s*$"#, in: text)
        }

        // Medium markers are conflicts, not decoration.
        for pattern in [
            #"剧场版|劇場版|电影|電影|映画"#,
            #"真人版|真人剧|真人劇|电视剧|電視劇|日剧|日劇"#,
            #"特别篇|特別篇|番外篇|总集篇|總集篇|小剧场|小劇場"#,
            #"(?i)(?<![A-Za-z])(NCOP|NCED|OVA|OAD|SP|OP|ED|PV|TV)(?![A-Za-z])"#,
        ] {
            text = replacing(pattern, in: text)
        }

        let baseRaw = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return SourceTitleProfile(
            raw: raw,
            baseRaw: baseRaw,
            base: normalized(baseRaw),
            full: normalized(prepared(raw)),
            seasons: seasons,
            parts: parts,
            years: years,
            media: media,
            hasSeasonMarker: !seasons.isEmpty,
            hasPartMarker: !parts.isEmpty
        )
    }

    static func mediumMarkers(_ raw: String) -> Set<String> {
        var result = Set<String>()
        let text = prepared(raw)
        if text.range(of: "剧场版|劇場版|电影|電影|映画", options: .regularExpression) != nil { result.insert("movie") }
        if text.range(of: "真人版|真人剧|真人劇|电视剧|電視劇|日剧|日劇", options: .regularExpression) != nil { result.insert("live") }
        if text.range(of: "特别篇|特別篇|番外篇|总集篇|總集篇|小剧场|小劇場", options: .regularExpression) != nil { result.insert("sp") }
        for marker in ["NCOP", "NCED", "OVA", "OAD", "SP", "OP", "ED", "PV", "TV"] {
            if text.range(of: "(?i)(?<![A-Za-z])\(marker)(?![A-Za-z])", options: .regularExpression) != nil {
                switch marker {
                case "TV": result.insert("tv")
                case "OVA", "OAD": result.insert("ova")
                case "SP": result.insert("sp")
                case "OP", "ED", "NCOP", "NCED", "PV": result.insert("extra")
                default: break
                }
            }
        }
        return result
    }

    static func mediumLabel(_ media: Set<String>) -> String {
        if media.contains("movie") { return "剧场版" }
        if media.contains("live") { return "真人作品" }
        if media.contains("ova") { return "OVA/OAD" }
        if media.contains("sp") { return "特别篇" }
        if media.contains("extra") { return "OP/ED/PV" }
        if media.contains("tv") { return "TV" }
        return "其他类型"
    }

    static func prepared(_ raw: String) -> String {
        let simplified = raw.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? raw
        let folded = simplified.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var result = ""
        for scalar in folded.unicodeScalars {
            let character = Character(scalar)
            if character.isLetter || character.isNumber {
                result.append(character)
            } else {
                result.append(" ")
            }
        }
        return result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func normalized(_ raw: String) -> String {
        prepared(raw).filter { !$0.isWhitespace }
    }

    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(lhs.prefix(400)), b = Array(rhs.prefix(400))
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        let distance = previous[b.count]
        return 1 - Double(distance) / Double(max(a.count, b.count))
    }

    static func intValue(_ value: String) -> Int? {
        if let number = Int(value) { return number }
        if let roman = romanValue(value) { return roman }
        let map: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
                                     "五": 5, "六": 6, "七": 7, "八": 8, "九": 9, "十": 10, "百": 100]
        guard !value.isEmpty else { return nil }
        if value.count == 1 { return map[value.first!] }
        if value == "十" { return 10 }
        if value.hasPrefix("十") { return 10 + (map[value.dropFirst().first!] ?? 0) }
        if value.hasSuffix("十") { return (map[value.first!] ?? 1) * 10 }
        if let index = value.firstIndex(of: "十") {
            let tens = map[value[value.startIndex..<index].last ?? "一"] ?? 1
            let ones = map[value[value.index(after: index)...].first ?? "零"] ?? 0
            return tens * 10 + ones
        }
        return nil
    }

    static func romanValue(_ value: String) -> Int? {
        let upper = value.uppercased()
        let map: [String: Int] = ["I": 1, "II": 2, "III": 3, "IV": 4, "V": 5, "VI": 6, "VII": 7,
                                  "VIII": 8, "IX": 9, "X": 10, "XI": 11, "XII": 12]
        return map[upper]
    }

    private static func captureStrings(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }
    }

    private static func captureInts(_ pattern: String, in text: String) -> [Int] {
        captureStrings(pattern, in: text).compactMap { Int($0) }
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[valueRange])
    }

    private static func replacing(_ pattern: String, in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
    }
}
