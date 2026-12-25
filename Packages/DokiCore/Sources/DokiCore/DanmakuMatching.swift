import Foundation

/// Parses dandanplay's episode numbering without turning specials into a
/// regular episode. The API exposes both a numeric `episodeNumber` and a free
/// `episodeTitle`; either field can be the only one carrying the number.
public enum DanmakuEpisodeNumber {
    public static func parse(number: String?, title: String) -> Double? {
        let rawNumber = normalize(number)
        if !rawNumber.isEmpty {
            if isSpecial(rawNumber) { return nil }
            if let value = Double(rawNumber) { return valid(value) }
        }
        let normalizedTitle = normalize(title)
        guard !normalizedTitle.isEmpty, !isSpecial(normalizedTitle) else { return nil }
        let patterns = [
            #"^(?:第\s*)?([0-9]+(?:\.[0-9]+)?)\s*(?:话|話|集|回)"#,
            #"(?i)^(?:episode|ep)\s*([0-9]+(?:\.[0-9]+)?)"#,
            #"^([0-9]+(?:\.[0-9]+)?)\s*$"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: normalizedTitle, range: NSRange(normalizedTitle.startIndex..., in: normalizedTitle)),
                  let range = Range(match.range(at: 1), in: normalizedTitle),
                  let value = Double(normalizedTitle[range]) else { continue }
            return valid(value)
        }
        return nil
    }

    public static func isSpecial(_ text: String?) -> Bool {
        let value = normalize(text)
        guard !value.isEmpty else { return false }
        let patterns = [
            #"(?i)^\s*(?:S|C)\s*[0-9]+\b"#,
            #"(?i)^\s*(?:OP|ED|PV|CM|SP|OVA|OAD|NCED|NCOP)\b"#,
            #"(特別篇|特别篇|總集篇|总集篇|番外篇|番外|预告|預告|花絮|特典|映像)"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            if regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil { return true }
        }
        return false
    }

    private static func normalize(_ value: String?) -> String {
        (value ?? "")
            .applyingTransform(.fullwidthToHalfwidth, reverse: false)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func valid(_ value: Double) -> Double? {
        value.isFinite && value > 0 && value <= 10_000 ? value : nil
    }
}

/// Bangumi subject/episode identity used to judge one dandanplay anime page.
/// It deliberately reuses `SourceTitleMatcher` so danmaku candidates follow the
/// same alias, season, part, year and medium rules as source identity.
public struct DanmakuMatchContext: Sendable, Equatable {
    public let source: SourceMatchContext
    public let preferredBinding: SubjectDanmakuBinding?

    public init(source: SourceMatchContext, preferredBinding: SubjectDanmakuBinding? = nil) {
        self.source = source
        self.preferredBinding = preferredBinding
    }

    /// Bangumi's within-subject episode number is the primary target; the
    /// series-wide sort is accepted as a second numbering convention because
    /// some dandanplay mappings use absolute episode numbers.
    public var episodeNumbers: [Double] {
        var result: [Double] = []
        if let preferred = preferredBinding?.targetEpisodeNumber(for: source.sort) {
            let rounded = (preferred * 1_000).rounded() / 1_000
            result.append(rounded)
        }
        for value in [source.effectiveOrdinal, source.sort, source.ep].compactMap({ $0 }) {
            guard value.isFinite, value > 0 else { continue }
            let rounded = (value * 1_000).rounded() / 1_000
            if !result.contains(where: { abs($0 - rounded) < 0.001 }) { result.append(rounded) }
        }
        return result
    }

    public var targetNumber: Double { source.effectiveOrdinal }

    public var isMovie: Bool {
        let medium = source.medium ?? ""
        return medium.contains("剧场") || medium.contains("劇場") || medium.contains("电影") || medium.contains("電影")
    }
}

public struct DanmakuMatchVerdict: Identifiable, Sendable, Equatable {
    public let candidate: DirectDanmakuCandidate
    public let confidence: SourceMatchConfidence
    public let reasons: [String]
    public let isRecommended: Bool

    public var id: String { candidate.id }
    public var reason: String { reasons.joined(separator: " · ") }

    public init(candidate: DirectDanmakuCandidate, confidence: SourceMatchConfidence,
                reasons: [String], isRecommended: Bool) {
        self.candidate = candidate
        self.confidence = confidence
        self.reasons = reasons
        self.isRecommended = isRecommended
    }
}

/// Ranks dandanplay candidates with the same identity vocabulary as source
/// selection. A Bangumi mapping is authoritative; a title-search fallback must
/// match title identity and the regular episode number before it can be
/// recommended. Ambiguous results stay visible but are never auto-applied.
public struct DanmakuMatcher: Sendable {
    public let context: DanmakuMatchContext
    private let titleMatcher: SourceTitleMatcher

    public init(context: DanmakuMatchContext) {
        self.context = context
        self.titleMatcher = SourceTitleMatcher(context: context.source)
    }

    public func rank(_ candidates: [DirectDanmakuCandidate]) -> [DanmakuMatchVerdict] {
        var rows: [DanmakuMatchVerdict] = []
        var seen = Set<String>()
        for candidate in candidates {
            guard seen.insert(candidate.id).inserted else { continue }
            var confidence: SourceMatchConfidence
            var reasons: [String]
            let matchesRememberedBinding: Bool = {
                guard let binding = context.preferredBinding,
                      let expected = binding.targetEpisodeNumber(for: context.source.sort),
                      let parsed = DanmakuEpisodeNumber.parse(number: candidate.episodeNumber, title: candidate.episodeTitle),
                      abs(parsed - expected) < 0.001 else { return false }
                if let bindingID = binding.animeID, let candID = candidate.animeID, bindingID == candID {
                    return true
                }
                return !binding.animeTitle.isEmpty
                    && DanmakuEpisodeTitle.normalize(candidate.animeTitle) == DanmakuEpisodeTitle.normalize(binding.animeTitle)
            }()

            if matchesRememberedBinding {
                confidence = .definite
                reasons = ["已记住本番弹幕偏移"]
            } else if candidate.source == .bangumiMapping {
                confidence = .definite
                reasons = ["Bangumi 条目映射"]
            } else {
                let verdict = titleMatcher.identify(candidate.animeTitle)
                confidence = verdict.confidence
                reasons = verdict.reasons
            }

            let episode = DanmakuEpisodeNumber.parse(number: candidate.episodeNumber, title: candidate.episodeTitle)
            if DanmakuEpisodeNumber.isSpecial(candidate.episodeNumber) || DanmakuEpisodeNumber.isSpecial(candidate.episodeTitle) {
                confidence = .conflict
                reasons.append("特别篇/OP/ED 不作为正片")
            } else if matchesRememberedBinding, let episode {
                reasons.append("集号 \(number(episode)) 匹配已记住偏移")
            } else if let episode {
                if abs(episode - context.targetNumber) < 0.001 {
                    if candidate.coordinateSystem == .seasonRestarted {
                        reasons.append("按本季第 \(number(episode)) 集对应")
                    } else {
                        reasons.append("集号 \(number(episode)) 对应本集")
                    }
                } else if abs(episode - context.source.sort) < 0.001 {
                    if candidate.coordinateSystem == .multiSeasonCombined {
                        reasons.append("集号 \(number(episode)) 对应系列顺位（合集弹幕库）")
                    } else {
                        reasons.append("集号 \(number(episode)) 对应系列顺位")
                    }
                } else {
                    confidence = .conflict
                    reasons.append("集号 \(number(episode)) 与本集 \(number(context.targetNumber)) 不一致")
                }
            } else if context.isMovie, context.episodeNumbers.contains(where: { abs($0 - 1) < 0.001 }) {
                reasons.append("剧场版单集")
            } else {
                confidence = .conflict
                reasons.append("未识别正片集号")
            }
            if candidate.titleMatched {
                reasons.append("集标题一致")
            }

            rows.append(DanmakuMatchVerdict(candidate: candidate, confidence: confidence,
                                            reasons: reasons, isRecommended: false))
        }

        let sorted = rows.sorted { lhs, rhs in
            let leftRank = rank(lhs.confidence), rightRank = rank(rhs.confidence)
            if leftRank != rightRank { return leftRank < rightRank }
            let leftRemembered = lhs.reasons.contains("已记住本番弹幕偏移") ? 0 : 1
            let rightRemembered = rhs.reasons.contains("已记住本番弹幕偏移") ? 0 : 1
            if leftRemembered != rightRemembered { return leftRemembered < rightRemembered }
            let leftSource = lhs.candidate.source == .bangumiMapping ? 0 : 1
            let rightSource = rhs.candidate.source == .bangumiMapping ? 0 : 1
            if leftSource != rightSource { return leftSource < rightSource }
            if lhs.candidate.titleMatched != rhs.candidate.titleMatched {
                return lhs.candidate.titleMatched && !rhs.candidate.titleMatched
            }
            let leftSim = DanmakuTitleSimilarity.bestSimilarity(
                lhs.candidate.animeTitle,
                targets: context.source.searchNames
            )
            let rightSim = DanmakuTitleSimilarity.bestSimilarity(
                rhs.candidate.animeTitle,
                targets: context.source.searchNames
            )
            if abs(leftSim - rightSim) > 0.001 { return leftSim > rightSim }
            if lhs.candidate.animeTitle != rhs.candidate.animeTitle {
                return lhs.candidate.animeTitle.localizedStandardCompare(rhs.candidate.animeTitle) == .orderedAscending
            }
            return lhs.candidate.episodeTitle.localizedStandardCompare(rhs.candidate.episodeTitle) == .orderedAscending
        }

        // A recommendation is only safe when exactly one candidate survives as
        // a definite title+episode identity. A remembered per-subject binding or
        // an exact episode-title match may break a tie; otherwise the user must choose.
        let definite = sorted.filter { $0.confidence == .definite }
        let rememberedMatches = definite.filter { $0.reasons.contains("已记住本番弹幕偏移") }
        let titleMatched = definite.filter(\.candidate.titleMatched)
        let recommendedID: String? = {
            if rememberedMatches.count == 1 { return rememberedMatches.first?.candidate.id }
            if definite.count == 1 { return definite.first?.candidate.id }
            if titleMatched.count == 1 { return titleMatched.first?.candidate.id }
            if definite.count > 1 {
                let scored = definite.map { verdict in
                    (verdict.candidate.id, DanmakuTitleSimilarity.bestSimilarity(verdict.candidate.animeTitle, targets: context.source.searchNames))
                }.sorted { $0.1 > $1.1 }
                if scored[0].1 >= 0.92, scored[0].1 - scored[1].1 >= 0.12 {
                    return scored[0].0
                }
            }
            return nil
        }()
        return sorted.map { verdict in
            DanmakuMatchVerdict(
                candidate: verdict.candidate,
                confidence: verdict.confidence,
                reasons: verdict.reasons,
                isRecommended: verdict.candidate.id == recommendedID
            )
        }
    }

    public func autoMatch(_ verdicts: [DanmakuMatchVerdict]) -> DanmakuMatchVerdict? {
        let recommended = verdicts.filter(\.isRecommended)
        return recommended.count == 1 ? recommended[0] : nil
    }

    private func rank(_ confidence: SourceMatchConfidence) -> Int {
        switch confidence {
        case .definite: 0
        case .probable: 1
        case .conflict: 2
        }
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// Normalized character edit similarity used as a bounded tie-breaker when
/// multiple dandanplay works claim the same anime identity (#17).
public enum DanmakuTitleSimilarity {
    public static func bestSimilarity(_ candidateTitle: String, targets: [String]) -> Double {
        let lhs = DanmakuEpisodeTitle.normalize(candidateTitle)
        guard !lhs.isEmpty else { return 0 }
        var best = 0.0
        for raw in targets {
            let rhs = DanmakuEpisodeTitle.normalize(raw)
            guard !rhs.isEmpty else { continue }
            if lhs == rhs { return 1.0 }
            let score = similarity(lhs, rhs)
            if score > best { best = score }
        }
        return best
    }

    public static func similarity(_ a: String, _ b: String) -> Double {
        let s = Array(a), t = Array(b)
        let m = s.count, n = t.count
        guard m > 0, n > 0 else { return 0 }
        if s == t { return 1 }
        var dp = Array(0...n)
        for i in 1...m {
            var prev = dp[0]
            dp[0] = i
            for j in 1...n {
                let old = dp[j]
                if s[i - 1] == t[j - 1] {
                    dp[j] = prev
                } else {
                    dp[j] = min(prev, dp[j], dp[j - 1]) + 1
                }
                prev = old
            }
        }
        let maxLen = max(m, n)
        return max(0, 1 - Double(dp[n]) / Double(maxLen))
    }
}
