import Foundation

extension CatalogClient {
    /// Tag-based fallback for the detail page's "更多相似番剧" shelf. Bangumi's
    /// editorial recommendations can be empty for a new title, so the shelf
    /// asks the public search endpoint for same-genre, well-rated TV anime.
    public func similar(tags: [String], limit: Int = 24) async throws -> CatalogPage {
        let cleaned = SimilarSubjects.tags(from: tags)
        guard !cleaned.isEmpty, (1...80).contains(limit) else { throw CatalogError.unavailable }
        let filter = DiscoveryQuery.Filter(
            type: [2], nsfw: false,
            rating: [">=\(String(format: "%.1f", SimilarSubjects.minimumScore))"],
            rating_count: [">=\(SimilarSubjects.minimumCount)"],
            tag: cleaned)
        return try await discoverySearch(DiscoveryQuery(sort: "heat", filter: filter), offset: 0, limit: limit)
    }
    public func discoverySearch(_ query: DiscoveryQuery, offset: Int = 0, limit: Int = 80, force: Bool = false) async throws -> CatalogPage {
        guard (0...999).contains(offset), (1...80).contains(limit) else { throw CatalogError.unavailable }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try await request(
            CatalogPage.self,
            direct: "/v0/search/subjects?limit=\(limit)&offset=\(offset)",
            proxy: "v1/discover/search?limit=\(limit)&offset=\(offset)",
            body: encoder.encode(query),
            force: force,
            maxAge: ContentResource.responseLifetime(path: "v1/discover/search")
        )
    }
    public func relations(_ id: Int) async throws -> [CatalogRelation] {
        if !forceReads, let cached = discoveryRelationCache[id], Date.now.timeIntervalSince(cached.0) < 86400 { return cached.1 }
        let result = try await request([CatalogRelation].self, direct: "/v0/subjects/\(id)/subjects", proxy: "v1/subjects/\(id)/relations")
        if discoveryRelationCache.count >= 512 { discoveryRelationCache.removeValue(forKey: discoveryRelationCache.keys.min()!) }
        discoveryRelationCache[id] = (.now, result)
        return result
    }
    public func discoveryShelf(_ kind: DiscoveryKind, at date: Date = .now) async throws -> DiscoveryBatch {
        guard kind.isEditorialSearch else { throw CatalogError.unavailable }
        var cursor = DiscoveryBrowseCursor(kind: kind, at: date)
        var candidates: [DiscoveryCandidate] = []
        while let request = cursor.request {
            let page = try await discoveryPage(request, kind: kind, at: date)
            let accepted = try cursor.consume(page.source)
            let ids = Set(accepted.map(\.id))
            candidates += page.candidates.filter { ids.contains($0.subject.id) }
            let shelf = DiscoveryPolicy.shelf(kind, candidates: candidates, at: date)
            if !cursor.hasMore, candidates.isEmpty { throw CatalogError.unavailable }
            if shelf.picks.count >= 24 || !cursor.hasMore {
                return DiscoveryBatch(shelf: shelf, subjects: candidates.map(\.subject))
            }
        }
        throw CatalogError.unavailable
    }
}
