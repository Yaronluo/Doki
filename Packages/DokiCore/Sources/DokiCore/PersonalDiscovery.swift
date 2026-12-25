import Foundation

/// Candidate attributed to a seed or tag search.
public struct PersonalDiscoveryHit: Sendable {
    public let subject: CatalogSubject
    public let seedSubjectID: String
    public let seedTitle: String
    /// When true, this hit came from tag similarity rather than Bangumi /recs.
    public let fromTagFill: Bool
    /// Normalized seed-to-candidate tag vector similarity in 0...1 (0 when uncomputed).
    public let similarity: Double
    /// Bangumi `/p1/recs` similarity score when sourced from `/recs`.
    public let recSim: Double?
    public init(
        subject: CatalogSubject,
        seedSubjectID: String,
        seedTitle: String,
        fromTagFill: Bool = false,
        similarity: Double = 0,
        recSim: Double? = nil
    ) {
        self.subject = subject
        self.seedSubjectID = seedSubjectID
        self.seedTitle = seedTitle
        self.fromTagFill = fromTagFill
        self.similarity = similarity
        self.recSim = recSim
    }
}

/// Evidence-driven personal shelves. Editorial Bangumi search stays in DiscoveryPolicy.
public enum PersonalDiscovery {
    public static let fetchSeedLimit = 6
    public static let maxSeedShelves = 2
    public static let homepageLimit = 10
    public static let detailPoolLimit = 36
    /// Minimum qualified items required for a personal row (except `todayForYou`).
    public static let minimumPicks = 4
    /// Jaccard overlap above this → skip as too similar to an already-picked seed row.
    public static let seedTagOverlap = 0.55
    public static let minSeedSimilarity = 0.18
    public static let personalKinds: [DiscoveryKind] = [
        .seedForYou, .seedForYouB, .forYouHighRated, .seasonTaste, .changeTaste, .todayForYou
    ]
    public static let regionTags: Set<String> = [
        "日本", "中国", "美国", "欧美", "英国", "韩国", "法国", "德国", "加拿大"
    ]
    private static let darkToneTags: Set<String> = [
        "致郁", "黑深残", "猎奇", "血腥", "黑暗", "精神污染", "R18", "电波"
    ]

    /// Rotate through the seed pool (izuko「换一批」history without the button): skip used IDs,
    /// drop same-series / high tag-overlap pairs, wrap when the pool is exhausted.
    public static func pickSeedRows(
        from seeds: [InterestProfile.Seed],
        history: inout Set<String>,
        tagsFor: (String) -> [String],
        limit: Int = maxSeedShelves
    ) -> [InterestProfile.Seed] {
        let usable = seeds.filter { $0.audience == 0 || $0.audience >= InterestProfile.minSeedAudience }
        guard limit > 0, !usable.isEmpty else { return [] }
        var fresh = usable.filter { !history.contains($0.subjectID) }
        if fresh.count < limit {
            history.removeAll()
            fresh = usable
        }
        func accept(_ seed: InterestProfile.Seed, usedSeries: inout Set<String>, usedTags: inout [Set<String>], checkOverlap: Bool) -> Bool {
            let series = seriesKey(seed.title)
            if !series.isEmpty, usedSeries.contains(series) { return false }
            let tags = Set(InterestProfile.interestTags(from: tagsFor(seed.subjectID)))
            if checkOverlap, usedTags.contains(where: { jaccard($0, tags) >= seedTagOverlap }) { return false }
            if !series.isEmpty { usedSeries.insert(series) }
            if !tags.isEmpty { usedTags.append(tags) }
            return true
        }
        var picked: [InterestProfile.Seed] = []
        var usedSeries = Set<String>()
        var usedTags: [Set<String>] = []
        for seed in fresh {
            guard picked.count < limit else { break }
            guard accept(seed, usedSeries: &usedSeries, usedTags: &usedTags, checkOverlap: true) else { continue }
            picked.append(seed)
        }
        if picked.count < limit {
            for seed in fresh where !picked.contains(where: { $0.subjectID == seed.subjectID }) {
                guard picked.count < limit else { break }
                guard accept(seed, usedSeries: &usedSeries, usedTags: &usedTags, checkOverlap: false) else { continue }
                picked.append(seed)
            }
        }
        for seed in picked { history.insert(seed.subjectID) }
        return picked
    }

    private static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        if a.isEmpty, b.isEmpty { return 1 }
        if a.isEmpty || b.isEmpty { return 0 }
        return Double(a.intersection(b).count) / Double(a.union(b).count)
    }

    public enum SeedEvidence: String, Sendable {
        case becauseLiked
        case alsoWatched
        case similarTo

        public func title(seedTitle: String) -> String {
            switch self {
            case .becauseLiked: return "因为你喜欢《\(seedTitle)》"
            case .alsoWatched: return "看过《\(seedTitle)》的人还看了"
            case .similarTo: return "和《\(seedTitle)》相似的作品"
            }
        }
    }

    /// Strip season / movie suffixes so sequels share one series key.
    public static func seriesKey(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        let patterns = [
            #"第[一二三四五六七八九十百\d]+季"#,
            #"第[一二三四五六七八九十百\d]+期"#,
            #"第[一二三四五六七八九十百\d]+部分"#,
            #"Season\s*\d+"#,
            #"\sS\d+\b"#,
            #"最终季"#,
            #"最終季"#,
            #"剧场版"#,
            #"劇場版"#,
            #"电影"#,
            #"電影"#,
            #"完结篇"#,
            #"完結編"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(text.startIndex..., in: text)
                text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
            }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-~～·")))
        return text.lowercased()
    }

    public static func isSequelTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let patterns = [
            #"第[二三四五六七八九十\d]+季"#,
            #"第[二三四五六七八九十\d]+期"#,
            #"第[二三四五六七八九十\d]+部分"#,
            #"Season\s*[2-9]\d*"#,
            #"\b[2-9](nd|rd|th)\s+Season\b"#,
            #"\sS[2-9]\d*\b"#,
            #"Part\s*[2-9]\d*"#,
            #"最终季|最終季|完结篇|完結編|续章|続章|续篇|続編"#,
            #"^(续|続)·"#,
            #"[ 　]+(II|III|IV|Ⅱ|Ⅲ|Ⅳ)$"#
        ]
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: trimmed, options: [], range: range) {
                if pattern.hasPrefix("第[二"),
                   let swiftRange = Range(match.range, in: trimmed) {
                    let matched = String(trimmed[swiftRange])
                    if matched == "第1季" || matched == "第01季" || matched == "第1期" || matched == "第01期" {
                        continue
                    }
                }
                return true
            }
        }
        return false
    }

    /// Confidence-weighted tag vector from Bangumi subject tags, removing format/year/title noise.
    public static func tagVector(
        from tags: [CatalogSubject.Tag],
        title: String = "",
        originalTitle: String = "",
        allowCreators: Bool = true
    ) -> [String: Double] {
        guard !tags.isEmpty else { return [:] }
        let maxCount = tags.compactMap(\.count).max() ?? 0
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanOrig = originalTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out: [String: Double] = [:]
        for tag in tags {
            let trimmed = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !InterestProfile.interestTags(from: [trimmed], allowSource: false).isEmpty else { continue }
            let lower = trimmed.lowercased()
            if lower.count >= 2 {
                if !cleanTitle.isEmpty, (cleanTitle.contains(lower) || lower.contains(cleanTitle)) { continue }
                if !cleanOrig.isEmpty, (cleanOrig.contains(lower) || lower.contains(cleanOrig)) { continue }
            }
            if !allowCreators, isLikelyCreatorOrStudioTag(trimmed) { continue }
            let weight: Double
            if maxCount > 0 {
                guard let c = tag.count, c > 0 else { continue }
                weight = Double(c) / Double(maxCount)
                guard weight >= 0.08 else { continue }
            } else {
                weight = 1.0
            }
            out[trimmed] = max(out[trimmed] ?? 0, weight)
        }
        return out
    }

    private static func isLikelyCreatorOrStudioTag(_ tag: String) -> Bool {
        tag.unicodeScalars.contains { $0.isASCII && CharacterSet.letters.contains($0) }
    }

    public static func cosineSimilarity(_ a: [String: Double], _ b: [String: Double]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var dot = 0.0
        for (key, av) in a {
            if let bv = b[key] { dot += av * bv }
        }
        guard dot > 0 else { return 0 }
        let na = sqrt(a.values.reduce(0) { $0 + $1 * $1 })
        let nb = sqrt(b.values.reduce(0) { $0 + $1 * $1 })
        guard na > 0, nb > 0 else { return 0 }
        return min(1.0, dot / (na * nb))
    }

    public static func toneMismatchPenalty(seedTags: Set<String>, candidateTags: Set<String>) -> Double {
        let candidateDark = candidateTags.intersection(darkToneTags)
        guard !candidateDark.isEmpty else { return 1.0 }
        if !seedTags.intersection(darkToneTags).isEmpty { return 1.0 }
        return 0.35
    }

    /// Bingeable completed anime: completed (>=90d past air date or movie), 1–26 episodes, not a sequel title.
    public static func isBingeEligible(_ subject: CatalogSubject, at date: Date = .now) -> Bool {
        guard subject.id > 0, subject.type == nil || subject.type == 2, subject.nsfw != true else { return false }
        let tags = Set((subject.tags ?? []).map { $0.name.lowercased() })
        let rejected: Set<String> = ["广告", "广告片", "pv", "cm", "总集篇", "总集编", "音乐视频", "mv", "特别篇", "番外篇", "特典"]
        guard tags.isDisjoint(with: rejected), !["广告", "音乐"].contains(subject.platform ?? "") else { return false }
        let name = (subject.name_cn?.isEmpty == false ? subject.name_cn! : subject.name)
        guard !isSequelTitle(name), !isSequelTitle(subject.name) else { return false }
        let platform = subject.platform ?? ""
        let isMovie = ["剧场版", "映画", "Movie"].contains(platform)
        guard let air = subject.date ?? subject.air_date, DiscoveryPolicy.validDate(air) else { return false }
        if isMovie {
            guard air <= DiscoveryPolicy.day(date) else { return false }
        } else {
            let cutoff = DiscoveryPolicy.day(DiscoveryPolicy.calendar.date(byAdding: .day, value: -90, to: date) ?? date)
            guard air <= cutoff else { return false }
        }
        let eps = max(subject.total_episodes ?? 0, subject.eps ?? 0)
        guard (1...26).contains(eps) else { return false }
        return true
    }

    public static func bingeLengthWeight(_ subject: CatalogSubject) -> Double {
        let platform = subject.platform ?? ""
        if ["剧场版", "映画", "Movie"].contains(platform) { return 0.92 }
        let eps = max(subject.total_episodes ?? 0, subject.eps ?? 0)
        switch eps {
        case 12...13: return 1.12
        case 6...11, 14...16: return 1.05
        case 17...26: return 0.95
        default: return 0.88
        }
    }

    public static func seedEvidence(
        seed: InterestProfile.Seed,
        recCount: Int,
        usedTagFill: Bool,
        minimum: Int = minimumPicks
    ) -> SeedEvidence {
        if seed.explicitlyLiked { return .becauseLiked }
        if usedTagFill || recCount < minimum { return .similarTo }
        return .alsoWatched
    }

    public static func reason(kind: DiscoveryKind, seedTitle: String, tag: String? = nil) -> String {
        switch kind {
        case .seedForYou, .seedForYouB: return seedTitle.isEmpty ? "根据你的收藏" : "相关：《\(seedTitle)》"
        case .forYouHighRated: return tag.map { "根据你喜欢的「\($0)」" } ?? "符合你的口味"
        case .seasonTaste: return "本季 · 口味匹配"
        case .changeTaste: return tag.map { "试试「\($0)」" } ?? "换个方向"
        case .todayForYou: return "今日放送 · 你的追番"
        default: return seedTitle
        }
    }

    // MARK: - Row ranking (independent of izuko; same levers)

    /// Drop-rate demotion. Missing `dropped` → 1.0 (no penalty).
    public static func dropWeight(_ subject: CatalogSubject) -> Double {
        guard let dropped = subject.collection?.dropped, dropped > 0 else { return 1.0 }
        let collect = subject.collection?.collect ?? 0
        let doing = subject.collection?.doing ?? 0
        let total = Double(collect + doing + dropped)
        guard total >= 50 else { return 1.0 }
        let rate = Double(dropped) / total
        return max(0.15, 1.0 - rate * 6.0)
    }

    /// Soft region preference from the user's collection tags.
    public static func preferredRegions(from tagLists: [[String]]) -> Set<String> {
        var counts: [String: Int] = [:]
        var labeled = 0
        for tags in tagLists {
            let hit = Set(tags).intersection(regionTags)
            guard !hit.isEmpty else { continue }
            labeled += 1
            for name in hit { counts[name, default: 0] += 1 }
        }
        guard labeled > 0 else { return [] }
        let floor = max(1, Int(ceil(Double(labeled) * 0.2)))
        return Set(counts.compactMap { $0.value >= floor ? $0.key : nil })
    }

    public static func subjectRegions(_ subject: CatalogSubject) -> Set<String> {
        Set((subject.tags ?? []).map(\.name)).intersection(regionTags)
    }

    /// Deterministic row weight: similarity (when provided) or /recs positional advantage × age × popularity × format × region × salt.
    public static func rowWeight(
        subject: CatalogSubject,
        sourceIndex: Int,
        fromTagFill: Bool,
        similarity: Double = 0,
        preferredRegions: Set<String> = [],
        salt: String = "",
        at date: Date = .now,
        extra: Double = 1.0
    ) -> Double {
        let positional: Double
        if similarity > 0 {
            positional = 0.15 + similarity * 1.4
        } else if fromTagFill {
            positional = 0.32 + max(0, 0.2 - Double(sourceIndex) * 0.01)
        } else {
            positional = max(0.45, 1.0 - Double(sourceIndex) * 0.04)
        }
        let year = airYear(subject)
        let current = DiscoveryPolicy.calendar.component(.year, from: date)
        let age: Double
        if similarity > 0 {
            if let year {
                switch current - year {
                case ...5: age = 1.0
                case 6...12: age = 0.92
                case 13...20: age = 0.85
                default: age = 0.78
                }
            } else {
                age = 0.85
            }
        } else if let year {
            switch current - year {
            case ...3: age = 1.0
            case 4...8: age = 0.85
            case 9...15: age = 0.62
            default: age = 0.38
            }
        } else {
            age = 0.75
        }
        let votes = subject.effectiveAudience
        let collect = subject.collection?.collect ?? 0
        let popularity: Double
        switch max(votes, collect) {
        case ..<300: popularity = 0.55
        case 300..<1000: popularity = 0.72
        case 1000..<5000: popularity = 0.9
        default: popularity = 1.0
        }
        let platform = subject.platform ?? ""
        let eps = max(subject.eps ?? 0, subject.total_episodes ?? 0)
        var format = 1.0
        if ["剧场版", "映画", "Movie"].contains(platform) { format = 0.88 }
        else if ["OVA", "OAD"].contains(platform) { format = 0.78 }
        else if ["TV", "WEB"].contains(platform) { format = 1.0 }
        if eps > 100 { format *= 0.72 }
        else if eps > 52 { format *= 0.85 }
        let regions = subjectRegions(subject)
        let region: Double
        if preferredRegions.isEmpty {
            region = 1.0
        } else if regions.isEmpty {
            region = 0.88
        } else if !regions.isDisjoint(with: preferredRegions) {
            region = 1.0
        } else {
            region = 0.55
        }
        let jitter = 1.0 + Double(fnv("\(salt):\(subject.id)") % 1000) / 1000.0 * 0.12
        return max(0.01, positional * age * popularity * format * region * dropWeight(subject) * max(0.01, extra) * jitter)
    }

    private static func airYear(_ subject: CatalogSubject) -> Int? {
        let raw = subject.date ?? subject.air_date ?? ""
        guard raw.count >= 4, let year = Int(raw.prefix(4)), year > 1900 else { return nil }
        return year
    }

    private static func fnv(_ value: String) -> UInt64 {
        value.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
    }

    /// Rank hits with hard exclude + optional soft demote fill-back.
    public static func shelf(
        kind: DiscoveryKind,
        title: String? = nil,
        hits: [PersonalDiscoveryHit],
        excluding excluded: Set<String>,
        demoting demoted: Set<String> = [],
        blockedSeries: Set<String> = [],
        reasonTag: String? = nil,
        preferredRegions: Set<String> = [],
        salt: String = "",
        scoreExtra: ((CatalogSubject) -> Double)? = nil,
        at date: Date = .now,
        limit: Int = homepageLimit,
        minimum: Int = minimumPicks
    ) -> DiscoveryShelf? {
        struct Aggregate {
            var subject: CatalogSubject
            var seedSubjectID: String
            var seedTitle: String
            var hits: Int
            var firstIndex: Int
            var demoted: Bool
            var fromTagFill: Bool
            var series: String
            var weight: Double
        }
        var order: [Int] = []
        var byID: [Int: Aggregate] = [:]
        for (index, hit) in hits.enumerated() {
            let subject = hit.subject
            guard subject.id > 0, subject.type == nil || subject.type == 2, subject.nsfw != true else { continue }
            let subjectID = "bgm-\(subject.id)"
            guard !excluded.contains(subjectID) else { continue }
            let name = (subject.name_cn?.isEmpty == false ? subject.name_cn! : subject.name)
            let series = seriesKey(name)
            if !series.isEmpty, blockedSeries.contains(series) { continue }
            let weight = rowWeight(
                subject: subject,
                sourceIndex: index,
                fromTagFill: hit.fromTagFill,
                similarity: hit.similarity,
                preferredRegions: preferredRegions,
                salt: salt,
                at: date,
                extra: scoreExtra?(subject) ?? 1.0
            )
            if var existing = byID[subject.id] {
                existing.hits += 1
                existing.fromTagFill = existing.fromTagFill && hit.fromTagFill
                if !hit.fromTagFill { existing.fromTagFill = false }
                existing.weight = max(existing.weight, weight)
                if index < existing.firstIndex {
                    existing.firstIndex = index
                }
                byID[subject.id] = existing
            } else {
                byID[subject.id] = Aggregate(
                    subject: subject,
                    seedSubjectID: hit.seedSubjectID,
                    seedTitle: hit.seedTitle,
                    hits: 1,
                    firstIndex: index,
                    demoted: demoted.contains(subjectID),
                    fromTagFill: hit.fromTagFill,
                    series: series,
                    weight: weight
                )
                order.append(subject.id)
            }
        }
        let ranked = order.compactMap { byID[$0] }.sorted { lhs, rhs in
            if lhs.demoted != rhs.demoted { return !lhs.demoted && rhs.demoted }
            if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
            if lhs.hits != rhs.hits { return lhs.hits > rhs.hits }
            if lhs.firstIndex != rhs.firstIndex { return lhs.firstIndex < rhs.firstIndex }
            return lhs.subject.id < rhs.subject.id
        }
        let fresh = ranked.filter { !$0.demoted }
        let pool: [Aggregate]
        if fresh.count >= max(1, minimum) {
            pool = fresh
        } else {
            var combined = fresh
            for item in ranked where item.demoted {
                combined.append(item)
                if combined.count >= max(0, limit) { break }
            }
            pool = combined
        }
        var usedSeries = Set<String>()
        var picks: [DiscoveryPick] = []
        for item in pool {
            if !item.series.isEmpty, !usedSeries.insert(item.series).inserted { continue }
            picks.append(DiscoveryPick(
                subjectID: "bgm-\(item.subject.id)",
                reason: reason(kind: kind, seedTitle: item.seedTitle, tag: reasonTag),
                prerequisite: nil,
                family: item.subject.id
            ))
            if picks.count >= max(0, limit) { break }
        }
        let floor = kind == .todayForYou ? 1 : max(1, minimum)
        guard picks.count >= floor else { return nil }
        return DiscoveryShelf(
            kind: kind,
            title: title ?? kind.title,
            day: DiscoveryPolicy.day(date),
            picks: picks
        )
    }

    /// Strictly select unseen qualified picks (never relaxing `seenIDs` or `seenSeries`).
    public static func takeShelf(
        kind: DiscoveryKind,
        title: String? = nil,
        hits: [PersonalDiscoveryHit],
        padHits: [PersonalDiscoveryHit] = [],
        excluding hard: Set<String>,
        seenIDs: inout Set<String>,
        seenSeries: inout Set<String>,
        ownedSeries: Set<String> = [],
        reasonTag: String? = nil,
        preferredRegions: Set<String> = [],
        salt: String = "",
        scoreExtra: ((CatalogSubject) -> Double)? = nil,
        at date: Date = .now,
        limit: Int = detailPoolLimit,
        minimum: Int = minimumPicks
    ) -> DiscoveryShelf? {
        let target = max(0, limit)
        let floor = kind == .todayForYou ? 1 : max(1, minimum)
        let pool = padHits.isEmpty ? hits : (hits + padHits)
        guard let built = shelf(
            kind: kind,
            title: title,
            hits: pool,
            excluding: hard.union(seenIDs),
            blockedSeries: seenSeries.union(ownedSeries),
            reasonTag: reasonTag,
            preferredRegions: preferredRegions,
            salt: salt,
            scoreExtra: scoreExtra,
            at: date,
            limit: target,
            minimum: floor
        ) else {
            return nil
        }
        for pick in built.picks {
            seenIDs.insert(pick.subjectID)
            let name = pool.first(where: { "bgm-\($0.subject.id)" == pick.subjectID })
                .map { $0.subject.name_cn?.isEmpty == false ? $0.subject.name_cn! : $0.subject.name }
                ?? pick.subjectID
            let key = seriesKey(name)
            if !key.isEmpty { seenSeries.insert(key) }
        }
        return built
    }

    public static func todayForYouShelf(
        todayIDs: [String],
        followed: Set<String>,
        at date: Date = .now,
        limit: Int = homepageLimit
    ) -> DiscoveryShelf? {
        var seen = Set<String>()
        let picks = todayIDs.compactMap { id -> DiscoveryPick? in
            guard followed.contains(id), seen.insert(id).inserted else { return nil }
            return DiscoveryPick(
                subjectID: id,
                reason: reason(kind: .todayForYou, seedTitle: ""),
                prerequisite: nil,
                family: Int(id.dropFirst(4)) ?? id.hashValue
            )
        }
        let selected = Array(picks.prefix(max(0, limit)))
        guard !selected.isEmpty else { return nil }
        return DiscoveryShelf(kind: .todayForYou, title: DiscoveryKind.todayForYou.title, day: DiscoveryPolicy.day(date), picks: selected)
    }

    public static func seedShelf(
        seed: InterestProfile.Seed,
        kind: DiscoveryKind = .seedForYou,
        hits: [PersonalDiscoveryHit],
        excluding: Set<String>,
        demoting: Set<String> = [],
        blockedSeries: Set<String> = [],
        preferredRegions: Set<String> = [],
        salt: String = "",
        at date: Date = .now
    ) -> DiscoveryShelf? {
        let seedHits = hits.filter { $0.seedSubjectID == seed.subjectID }
        let recCount = seedHits.filter { !$0.fromTagFill }.count
        let usedTagFill = seedHits.contains(where: \.fromTagFill)
        let evidence = seedEvidence(seed: seed, recCount: recCount, usedTagFill: usedTagFill)
        return shelf(
            kind: kind,
            title: evidence.title(seedTitle: seed.title),
            hits: seedHits,
            excluding: excluding,
            demoting: demoting,
            blockedSeries: blockedSeries,
            preferredRegions: preferredRegions,
            salt: salt,
            at: date
        )
    }
}
