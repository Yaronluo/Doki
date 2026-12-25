import Foundation

/// Deterministic "more like this" policy. Bangumi's editorial recommendations
/// are preferred by the caller; this only ranks the tag-search fallback so a
/// new title with `total = 0` recommendations still gets a useful shelf.
public enum SimilarSubjects {
    public static let formatTags: Set<String> = ["漫画改", "小说改", "游戏改", "原创"]
    public static let minimumScore: Double = 6.8
    public static let minimumCount: Int = 300

    /// Genre/theme tags only; format and production tags are not similarity.
    public static func tags(from genres: [String]) -> [String] {
        var seen = Set<String>()
        return genres
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !formatTags.contains($0) && seen.insert($0).inserted }
    }

    public static func rank(candidates: [CatalogSubject], excluding ids: Set<Int>,
                            rootTags: [String], minimumScore: Double = SimilarSubjects.minimumScore,
                            minimumCount: Int = SimilarSubjects.minimumCount, limit: Int = 12) -> [CatalogSubject] {
        let tags = Set(tags(from: rootTags))
        return candidates
            .filter { item in
                guard item.id > 0, item.type == nil || item.type == 2, item.nsfw != true,
                      !ids.contains(item.id) else { return false }
                guard let score = item.rating?.score, score >= minimumScore else { return false }
                if let total = item.rating?.total, total < minimumCount { return false }
                return true
            }
            .sorted { lhs, rhs in
                let left = shared(lhs, tags), right = shared(rhs, tags)
                if left != right { return left > right }
                let leftScore = lhs.rating?.score ?? 0, rightScore = rhs.rating?.score ?? 0
                if leftScore != rightScore { return leftScore > rightScore }
                let leftTotal = lhs.rating?.total ?? 0, rightTotal = rhs.rating?.total ?? 0
                if leftTotal != rightTotal { return leftTotal > rightTotal }
                return lhs.id < rhs.id
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    private static func shared(_ item: CatalogSubject, _ tags: Set<String>) -> Int {
        (item.tags ?? []).reduce(0) { $0 + (tags.contains($1.name) ? 1 : 0) }
    }
}
