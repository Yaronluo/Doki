import Foundation

/// One Bangumi collection row used only to compute a local interest profile.
public struct InterestCollectionInput: Hashable, Sendable {
    public let subjectID: String
    public let title: String
    public let collectionType: Int
    /// Bangumi self rating 0...10; 0 means unset.
    public let rate: Int
    public let tags: [String]
    /// Optional Bangumi tag vote counts (name → count). Empty → skip confidence gate.
    public let tagCounts: [String: Int]
    /// Public rating count; cold seeds (<1000) are dropped when fetching /recs.
    public let audience: Int
    public let updatedAt: Date?

    public init(
        subjectID: String,
        title: String,
        collectionType: Int,
        rate: Int = 0,
        tags: [String] = [],
        tagCounts: [String: Int] = [:],
        audience: Int = 0,
        updatedAt: Date? = nil
    ) {
        self.subjectID = subjectID
        self.title = title
        self.collectionType = collectionType
        self.rate = max(0, min(10, rate))
        self.tags = tags
        self.tagCounts = tagCounts
        self.audience = max(0, audience)
        self.updatedAt = updatedAt
    }

    public var bgmID: Int? {
        guard subjectID.hasPrefix("bgm-"), let value = Int(subjectID.dropFirst(4)), value > 0 else { return nil }
        return value
    }
}

/// Local taste profile from collections. Pure function; no network.
public struct InterestProfile: Sendable, Equatable {
    public struct WeightedTag: Sendable, Equatable, Hashable {
        public let name: String
        public let weight: Double
        public init(name: String, weight: Double) {
            self.name = name
            self.weight = weight
        }
    }

    public struct Seed: Sendable, Equatable, Hashable {
        public let subjectID: String
        public let title: String
        public let explicitlyLiked: Bool
        public let audience: Int
        public let affinity: Double
        public var bgmID: Int? {
            guard subjectID.hasPrefix("bgm-"), let value = Int(subjectID.dropFirst(4)), value > 0 else { return nil }
            return value
        }
        public init(subjectID: String, title: String, explicitlyLiked: Bool, audience: Int, affinity: Double) {
            self.subjectID = subjectID
            self.title = title
            self.explicitlyLiked = explicitlyLiked
            self.audience = audience
            self.affinity = affinity
        }
    }

    public let tags: [WeightedTag]
    public let likedTags: [WeightedTag]
    /// Soft boost from currently-watching titles (not seeds / not「因为你喜欢」).
    public let watchingTags: [WeightedTag]
    /// Tags concentrated in low-rated (1...5) or dropped (type == 5) works, minus top liked tags.
    public let dislikedTags: [WeightedTag]
    public let seeds: [Seed]
    public let collectionCount: Int

    public static let empty = InterestProfile(
        tags: [], likedTags: [], watchingTags: [], dislikedTags: [], seeds: [], collectionCount: 0
    )
    public static let maxTags = 6
    public static let maxLikedTags = 12
    public static let maxWatchingTags = 8
    public static let maxDislikedTags = 8
    /// Pool for seed-row rotation (izuko keeps ≥8 / half of collections).
    public static let maxSeeds = 16
    public static let minSeedAudience = 1000
    public static let minTagConfidence = 0.12
    public static let sourceTags: Set<String> = SimilarSubjects.formatTags
    private static let keySeeds = 5
    private static let halfLifeDays = 180.0
    private static let explicitLikeAffinity = 2.0

    public var isEmpty: Bool { tags.isEmpty && seeds.isEmpty }

    /// Cache identity: tag/seed names only (no drifting weights).
    public var key: String {
        let tagPart = tags.map(\.name).joined(separator: ",")
        let likedPart = likedTags.map(\.name).joined(separator: ",")
        let dislikedPart = dislikedTags.map(\.name).joined(separator: ",")
        let seedPart = seeds.prefix(Self.keySeeds).map {
            "\($0.subjectID)\($0.explicitlyLiked ? "!" : "")"
        }.joined(separator: ",")
        return "\(tagPart)|\(likedPart)|\(dislikedPart)|\(seedPart)"
    }

    public init(
        tags: [WeightedTag],
        likedTags: [WeightedTag],
        watchingTags: [WeightedTag] = [],
        dislikedTags: [WeightedTag] = [],
        seeds: [Seed],
        collectionCount: Int
    ) {
        self.tags = tags
        self.likedTags = likedTags
        self.watchingTags = watchingTags
        self.dislikedTags = dislikedTags
        self.seeds = seeds
        self.collectionCount = collectionCount
    }

    private static let baseBlockedTags: Set<String> = [
        "TV", "WEB", "OVA", "OAD", "剧场版", "映画", "Movie", "动画", "动画电影",
        "日本", "中国", "美国", "欧美", "英国", "韩国", "法国", "德国", "加拿大",
        "续作", "总集篇", "特别篇", "番外篇", "短片", "PV", "CM", "广告", "音乐视频", "MV",
        "漫改", "轻小说改", "轻改", "改", "经典", "童年", "童年的经典", "神作", "补番", "完结"
    ]
    private static let blockedTagsWithoutSource: Set<String> = baseBlockedTags.union(sourceTags)

    private static func startsWithFourDigits(_ tag: String) -> Bool {
        var count = 0
        for scalar in tag.unicodeScalars {
            guard scalar.properties.generalCategory == .decimalNumber else { return false }
            count += 1
            if count == 4 { return true }
        }
        return false
    }

    private static func containsDigit(_ tag: String) -> Bool {
        tag.unicodeScalars.contains { $0.properties.generalCategory == .decimalNumber }
    }

    /// Genre/theme tags. Source tags (漫画改…) excluded unless `allowSource`.
    public static func interestTags(from raw: [String], allowSource: Bool = false) -> [String] {
        let blocked = allowSource ? baseBlockedTags : blockedTagsWithoutSource
        var seen = Set<String>()
        seen.reserveCapacity(raw.count)
        var result: [String] = []
        result.reserveCapacity(raw.count)
        for rawTag in raw {
            let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, tag.count <= 12, !blocked.contains(tag), seen.insert(tag).inserted else { continue }
            if startsWithFourDigits(tag) { continue }
            if tag.contains("年") && containsDigit(tag) { continue }
            result.append(tag)
        }
        return result
    }

    public static func compute(_ collections: [InterestCollectionInput], at date: Date = .now) -> InterestProfile {
        var tagWeights: [String: Double] = [:]
        var tagDF: [String: Int] = [:]
        var likedWeights: [String: Double] = [:]
        var watchingWeights: [String: Double] = [:]
        var dislikedWeights: [String: Double] = [:]
        var seedCandidates: [Seed] = []
        var docsWithTags = 0

        for item in collections {
            let searchTags = interestTags(from: item.tags, allowSource: true)
            let themeTags = searchTags.filter { !sourceTags.contains($0) }
            let weight = weightOf(item, at: date)
            let maxCount = item.tagCounts.values.max() ?? 0

            if weight != 0, !searchTags.isEmpty {
                docsWithTags += 1
                var seenInDoc = Set<String>()
                for tag in searchTags {
                    let confidence = tagConfidence(tag, counts: item.tagCounts, maxCount: maxCount)
                    guard confidence >= minTagConfidence else { continue }
                    tagWeights[tag, default: 0] += weight * confidence
                    if seenInDoc.insert(tag).inserted {
                        tagDF[tag, default: 0] += 1
                    }
                }
            }
            if let affinity = affinityOf(item) {
                let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                seedCandidates.append(Seed(
                    subjectID: item.subjectID,
                    title: title.isEmpty ? item.subjectID : title,
                    explicitlyLiked: affinity >= explicitLikeAffinity,
                    audience: item.audience,
                    affinity: affinity
                ))
                let recency = recencyFactor(for: item.updatedAt, at: date)
                for tag in themeTags {
                    let confidence = tagConfidence(tag, counts: item.tagCounts, maxCount: maxCount)
                    guard confidence >= minTagConfidence else { continue }
                    likedWeights[tag, default: 0] += affinity * recency * confidence
                }
            } else if item.collectionType == 5 || (1...5).contains(item.rate) {
                let recency = recencyFactor(for: item.updatedAt, at: date)
                let penaltyBase: Double = (1...3).contains(item.rate) ? 2.5 : 1.5
                for tag in themeTags {
                    let confidence = tagConfidence(tag, counts: item.tagCounts, maxCount: maxCount)
                    guard confidence >= minTagConfidence else { continue }
                    dislikedWeights[tag, default: 0] += penaltyBase * recency * confidence
                }
            }
            // Watching soft boost (not a seed by itself).
            if item.collectionType == 3 && !(1...5).contains(item.rate) {
                for tag in themeTags {
                    let confidence = tagConfidence(tag, counts: item.tagCounts, maxCount: maxCount)
                    guard confidence >= minTagConfidence else { continue }
                    watchingWeights[tag, default: 0] += max(0.35, weight) * confidence
                }
            }
        }

        // Light IDF on search tags so ubiquitous genres don't dominate queries.
        if docsWithTags > 0 {
            for (tag, score) in tagWeights {
                let df = Double(tagDF[tag] ?? 1)
                tagWeights[tag] = score * log(Double(docsWithTags) / df + 1.0)
            }
        }

        let rankedTags = normalize(tagWeights, limit: maxTags)
        let rankedLiked = normalize(likedWeights, limit: maxLikedTags)
        let rankedWatching = normalize(watchingWeights, limit: maxWatchingTags)
        let protectedLiked = Set(rankedLiked.prefix(6).map(\.name))
        let filteredDisliked = dislikedWeights.filter { !protectedLiked.contains($0.key) }
        let rankedDisliked = normalize(filteredDisliked, limit: maxDislikedTags)

        var seenSeedSeries = Set<String>()
        let sortedSeeds = seedCandidates
            .sorted {
                if $0.affinity != $1.affinity { return $0.affinity > $1.affinity }
                if $0.audience != $1.audience { return $0.audience > $1.audience }
                return $0.subjectID < $1.subjectID
            }
            .filter { $0.audience == 0 || $0.audience >= minSeedAudience }
        var dedupedSeeds: [Seed] = []
        for seed in sortedSeeds {
            let key = PersonalDiscovery.seriesKey(seed.title)
            if !key.isEmpty, !seenSeedSeries.insert(key).inserted { continue }
            dedupedSeeds.append(seed)
            if dedupedSeeds.count >= maxSeeds { break }
        }

        return InterestProfile(
            tags: rankedTags,
            likedTags: rankedLiked,
            watchingTags: rankedWatching,
            dislikedTags: rankedDisliked,
            seeds: dedupedSeeds,
            collectionCount: collections.count
        )
    }

    private static func recencyFactor(for updatedAt: Date?, at date: Date) -> Double {
        guard let updatedAt else { return 1.0 }
        let days = max(0, date.timeIntervalSince(updatedAt) / 86_400)
        return pow(0.5, days / halfLifeDays)
    }

    private static func tagConfidence(_ tag: String, counts: [String: Int], maxCount: Int) -> Double {
        guard maxCount > 0 else { return 1.0 }
        guard let count = counts[tag], count > 0 else { return 0 }
        return Double(count) / Double(maxCount)
    }

    private static let neighborGroups: [[String]] = [
        ["日常", "治愈", "校园", "青春", "恋爱"],
        ["奇幻", "冒险", "战斗", "魔法", "异世界"],
        ["科幻", "机战", "机器人", "太空"],
        ["悬疑", "推理", "恐怖", "惊悚"],
        ["音乐", "偶像", "歌舞"],
        ["搞笑", "泡面番", "吐槽"],
        ["百合", "萌", "可爱"]
    ]

    /// 「换换口味」：画像里非顶喜欢的方向，不足时用邻居表映射，且避开负向避雷词。
    public var changeTasteTags: [String] {
        let topLiked = Set(likedTags.prefix(3).map(\.name))
        let avoided = Set(dislikedTags.map(\.name))
        var picked = tags.map(\.name).filter {
            !topLiked.contains($0) && !avoided.contains($0) && !Self.sourceTags.contains($0)
        }
        if picked.count < 2 {
            for liked in likedTags.prefix(3).map(\.name) {
                for group in Self.neighborGroups where group.contains(liked) {
                    for neighbor in group where !topLiked.contains(neighbor) && !avoided.contains(neighbor) && !picked.contains(neighbor) {
                        picked.append(neighbor)
                        if picked.count >= 2 { break }
                    }
                    if picked.count >= 2 { break }
                }
                if picked.count >= 2 { break }
            }
        }
        return Array(picked.prefix(2))
    }

    /// Overlap score for「本季你可能会喜欢」(likedTags only).
    public func tasteScore(tags candidateTags: [String]) -> Double {
        let weights = Dictionary(uniqueKeysWithValues: likedTags.map { ($0.name, $0.weight) })
        guard !weights.isEmpty else { return 0 }
        return Self.interestTags(from: candidateTags).reduce(0) { $0 + (weights[$1] ?? 0) }
    }

    /// Liked + mild watching boost minus disliked penalty (never below 0).
    public func softTasteScore(tags candidateTags: [String]) -> Double {
        let cleaned = Self.interestTags(from: candidateTags)
        let base = tasteScore(tags: cleaned)
        let watching = Dictionary(uniqueKeysWithValues: watchingTags.map { ($0.name, $0.weight) })
        let boost = watching.isEmpty ? 0 : cleaned.reduce(0.0) { $0 + (watching[$1] ?? 0) } * 0.35
        let disliked = Dictionary(uniqueKeysWithValues: dislikedTags.map { ($0.name, $0.weight) })
        let penalty = disliked.isEmpty ? 0 : cleaned.reduce(0.0) { $0 + (disliked[$1] ?? 0) } * 0.75
        return max(0, base + boost - penalty)
    }

    /// Confidence-weighted match score using Bangumi tag vote counts when available.
    /// Returns `<= 0` when no meaningful positive taste tag matches.
    public func tasteMatchScore(tags candidateTags: [CatalogSubject.Tag], fallbackTags: [String] = []) -> Double {
        if candidateTags.isEmpty {
            return softTasteScore(tags: fallbackTags)
        }
        let maxCount = candidateTags.compactMap(\.count).max() ?? 0
        let liked = Dictionary(uniqueKeysWithValues: likedTags.map { ($0.name, $0.weight) })
        let watching = Dictionary(uniqueKeysWithValues: watchingTags.map { ($0.name, $0.weight) })
        let disliked = Dictionary(uniqueKeysWithValues: dislikedTags.map { ($0.name, $0.weight) })
        var positive = 0.0
        var penalty = 0.0
        var seen = Set<String>()
        for tag in candidateTags {
            let cleaned = Self.interestTags(from: [tag.name])
            guard let name = cleaned.first, seen.insert(name).inserted else { continue }
            let conf: Double
            if maxCount > 0 {
                guard let count = tag.count, count > 0 else { continue }
                conf = Double(count) / Double(maxCount)
                guard conf >= Self.minTagConfidence else { continue }
            } else {
                conf = 1.0
            }
            if let lw = liked[name] { positive += lw * conf }
            if let ww = watching[name] { positive += ww * 0.35 * conf }
            if let dw = disliked[name] { penalty += dw * 0.8 * conf }
        }
        guard positive > 0 else { return 0 }
        return max(0, positive - penalty)
    }

    // Bangumi: 1 wish, 2 done, 3 doing, 4 on_hold, 5 dropped.
    private static func weightOf(_ item: InterestCollectionInput, at date: Date) -> Double {
        let base: Double
        switch item.collectionType {
        case 2: // DONE
            switch item.rate {
            case 0: base = 1.5
            case 8...10: base = 3.0
            case 6...7: base = 1.0
            default: base = -2.0
            }
        case 3: base = 2.0
        case 1: base = 0.6
        case 4: base = -0.5
        case 5: base = -2.0
        default: return 0
        }
        guard let updated = item.updatedAt else { return base }
        let days = max(0, date.timeIntervalSince(updated) / 86_400)
        return base * pow(0.5, days / halfLifeDays)
    }

    private static func affinityOf(_ item: InterestCollectionInput) -> Double? {
        switch item.rate {
        case 8...10: return 3.0
        case 6...7: return 2.0
        case 1...5: return nil
        default:
            // Unrated: only DONE counts as implied approval; watching alone does not.
            return item.collectionType == 2 ? 1.0 : nil
        }
    }

    private static func normalize(_ weights: [String: Double], limit: Int) -> [WeightedTag] {
        let positive = weights.filter { $0.value > 0 }
        let total = positive.values.reduce(0, +)
        guard total > 0 else { return [] }
        return positive
            .map { WeightedTag(name: $0.key, weight: $0.value / total) }
            .sorted {
                if $0.weight != $1.weight { return $0.weight > $1.weight }
                return $0.name < $1.name
            }
            .prefix(max(0, limit))
            .map { $0 }
    }
}
