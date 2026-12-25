import Foundation

/// Catalog-search name matching shared by macOS, iPhone and Apple TV.
///
/// Bangumi's keyword search is useful but punctuation-sensitive: `K-ON!` is
/// found for `K-ON`/`k on`, not for `KON`. The app therefore combines a bundled
/// title-translation seed and the locally cached infobox aliases, then ranks the
/// remote result page by literal relevance instead of trusting upstream order.
public enum SubjectSearch {
    /// Literal strength. `.none` means the upstream fuzzy hit was kept only
    /// because Bangumi returned it; it must stay after every literal match.
    public enum Tier: Int, Comparable, Sendable {
        case none = 0
        case contains = 1
        case prefix = 2
        case exact = 3

        public static func < (lhs: Tier, rhs: Tier) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    public struct Match: Sendable, Hashable {
        public let subject: Subject
        public let tier: Tier
        public let matchedName: String?

        public init(subject: Subject, tier: Tier, matchedName: String? = nil) {
            self.subject = subject
            self.tier = tier
            self.matchedName = matchedName
        }
    }

    /// One input to the final result ordering. `sequence` preserves upstream
    /// order for ties and for `.none` fuzzy results.
    public struct Candidate: Sendable {
        public let subject: Subject
        public let tier: Tier
        public let sequence: Int

        public init(subject: Subject, tier: Tier, sequence: Int) {
            self.subject = subject
            self.tier = tier
            self.sequence = sequence
        }
    }

    /// Compact comparison form: simplified Chinese, width/case/diacritic
    /// folded, with punctuation and spacing removed.
    public static func key(_ raw: String) -> String {
        foldedName(raw).compact
    }

    public static func tier(query: String, name: String) -> Tier {
        let queryName = foldedName(query)
        guard !queryName.compact.isEmpty else { return .none }
        return tier(queryKey: queryName.compact, strictQueryKey: queryName.strictCompact, name: name)
    }

    /// Best tier across the subject's title, original title and cached aliases.
    public static func tier(query: String, subject: Subject) -> Tier {
        let queryName = foldedName(query)
        guard !queryName.compact.isEmpty else { return .none }
        var best = Tier.none
        for name in subject.allNames {
            let candidate = tier(
                queryKey: queryName.compact,
                strictQueryKey: queryName.strictCompact,
                name: name
            )
            if candidate > best { best = candidate }
            if best == .exact { break }
        }
        return best
    }

    /// Local matches used by the search page's cached-alias backfill and by the
    /// "my followed anime" quick strip. Exact and word-boundary prefix matches
    /// are the safe defaults; contains matching is opt-in for the narrow strip.
    public static func matches(
        query: String,
        subjects: [Subject],
        limit: Int = 16,
        includeContains: Bool = false
    ) -> [Match] {
        let queryName = foldedName(query)
        guard !queryName.compact.isEmpty, limit > 0 else { return [] }
        let queryKey = queryName.compact
        let minimum: Tier = queryKey.count >= 2 ? (includeContains ? .contains : .prefix) : .exact
        var best: [String: Match] = [:]
        for subject in subjects {
            var bestTier = Tier.none
            var matchedName: String?
            for name in subject.allNames {
                let candidate = tier(
                    queryKey: queryKey,
                    strictQueryKey: queryName.strictCompact,
                    name: name
                )
                if candidate > bestTier {
                    bestTier = candidate
                    matchedName = name
                }
                if bestTier == .exact { break }
            }
            guard bestTier >= minimum else { continue }
            let match = Match(subject: subject, tier: bestTier, matchedName: matchedName)
            if let previous = best[subject.id] {
                if match.tier > previous.tier {
                    best[subject.id] = match
                }
            } else {
                best[subject.id] = match
            }
        }
        return Array(best.values.sorted(by: matchSortsBefore).prefix(limit))
    }

    /// Merge local/seed/remote candidates once per first page. Duplicate IDs
    /// keep the strongest literal tier (and the richer snapshot on a tie).
    public static func ranked(_ candidates: [Candidate]) -> [Subject] {
        var best: [String: Candidate] = [:]
        for candidate in candidates where !candidate.subject.id.isEmpty {
            guard let previous = best[candidate.subject.id] else {
                best[candidate.subject.id] = candidate
                continue
            }
            if candidate.tier > previous.tier {
                best[candidate.subject.id] = candidate
            } else if candidate.tier == previous.tier {
                if candidate.sequence < previous.sequence {
                    best[candidate.subject.id] = candidate
                } else if candidate.sequence == previous.sequence,
                          rich(candidate.subject) > rich(previous.subject) {
                    best[candidate.subject.id] = candidate
                }
            }
        }
        return best.values.sorted(by: candidateSortsBefore).map(\.subject)
    }

    // MARK: - Folded names

    private struct FoldedName {
        let folded: String
        let compact: String
        /// Diacritics are kept here so `Kón` is not treated as an exact spelling
        /// of `KON`; it remains a literal contains match instead.
        let strictCompact: String
        let compactToFolded: [String.Index]
    }

    private static func foldedName(_ raw: String) -> FoldedName {
        let simplified = raw.applyingTransform(
            StringTransform("Traditional-Simplified"),
            reverse: false
        ) ?? raw
        let locale = Locale(identifier: "en_US_POSIX")
        let folded = simplified.folding(
            options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive],
            locale: locale
        )
        let strict = simplified.folding(
            options: [.caseInsensitive, .widthInsensitive],
            locale: locale
        )
        var compact = ""
        var compactToFolded: [String.Index] = []
        var index = folded.startIndex
        while index < folded.endIndex {
            let character = folded[index]
            if character.isLetter || character.isNumber {
                compact.append(character)
                compactToFolded.append(index)
            }
            index = folded.index(after: index)
        }
        let strictCompact = strict.filter { $0.isLetter || $0.isNumber }
        return FoldedName(
            folded: folded,
            compact: compact,
            strictCompact: strictCompact,
            compactToFolded: compactToFolded
        )
    }

    private static func tier(queryKey: String, strictQueryKey: String, name: String) -> Tier {
        let folded = foldedName(name)
        guard !folded.compact.isEmpty else { return .none }
        if folded.strictCompact == strictQueryKey { return .exact }
        // A diacritic-only variant (Kón vs KON) is a literal but not exact hit.
        if folded.compact == queryKey { return .contains }
        guard folded.compact.hasPrefix(queryKey) else {
            return folded.compact.contains(queryKey) ? .contains : .none
        }
        // CJK titles conventionally use substring prefixes ("轻音" -> "轻音少女");
        // Latin titles require a word boundary so "kong"/"konec" do not rank as
        // strongly as the punctuation-stripped alias "K-ON!".
        if containsCJK(queryKey) { return .prefix }
        guard queryKey.count <= folded.compactToFolded.count else { return .contains }
        let matchedEnd = folded.compactToFolded[queryKey.count - 1]
        var cursor = folded.folded.index(after: matchedEnd)
        if cursor == folded.folded.endIndex { return .prefix }
        var sawWhitespace = false
        while cursor < folded.folded.endIndex {
            let character = folded.folded[cursor]
            if character.isWhitespace {
                sawWhitespace = true
            } else if character.isLetter || character.isNumber {
                // "K-ON! 剧场版" is a token boundary, but "Kon`yakuhaki"
                // and "Kong" continue the same word.
                return sawWhitespace ? .prefix : .contains
            }
            cursor = folded.folded.index(after: cursor)
        }
        return .prefix
    }

    private static func containsCJK(_ value: String) -> Bool {
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
                 0xF900...0xFAFF, 0xAC00...0xD7AF:
                return true
            default:
                continue
            }
        }
        return false
    }

    // MARK: - Stable ordering

    private static func matchSortsBefore(_ lhs: Match, _ rhs: Match) -> Bool {
        if lhs.tier != rhs.tier { return lhs.tier > rhs.tier }
        return subjectSortsBefore(lhs.subject, rhs.subject)
    }

    private static func candidateSortsBefore(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.tier != rhs.tier { return lhs.tier > rhs.tier }
        if lhs.tier != .none {
            let left = subjectSortsBefore(lhs.subject, rhs.subject)
            let right = subjectSortsBefore(rhs.subject, lhs.subject)
            if left != right { return left }
        }
        return lhs.sequence < rhs.sequence
    }

    /// Exact/prefix results put the main TV entry first, then other TV seasons,
    /// then films/OVAs. Upstream fuzzy results never enter this comparison.
    private static func subjectSortsBefore(_ lhs: Subject, _ rhs: Subject) -> Bool {
        let leftTV = isTV(lhs)
        let rightTV = isTV(rhs)
        if leftTV != rightTV { return leftTV }

        let leftMain = lhs.seasonBadge == nil
        let rightMain = rhs.seasonBadge == nil
        if leftMain != rightMain { return leftMain }

        let leftRating = lhs.rating ?? -1
        let rightRating = rhs.rating ?? -1
        if leftRating != rightRating { return leftRating > rightRating }

        let leftYear = lhs.year > 0 ? lhs.year : Int.max
        let rightYear = rhs.year > 0 ? rhs.year : Int.max
        if leftYear != rightYear { return leftYear < rightYear }

        let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
        return lhs.id < rhs.id
    }

    private static func isTV(_ subject: Subject) -> Bool {
        subject.season.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("TV") == .orderedSame
    }

    private static func rich(_ subject: Subject) -> Int {
        (subject.aliases?.count ?? 0) * 2 + (subject.rating == nil ? 0 : 1)
    }
}
