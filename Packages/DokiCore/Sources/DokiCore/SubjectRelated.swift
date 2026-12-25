import Foundation

public struct CatalogRecommendationPage: Decodable, Sendable {
    public struct Entry: Decodable, Sendable {
        public struct PlatformInfo: Decodable, Sendable {
            public let typeCN: String?

            public init(from decoder: any Decoder) throws {
                let single = try decoder.singleValueContainer()
                if let text = try? single.decode(String.self) {
                    self.typeCN = text
                    return
                }
                struct Object: Decodable { let typeCN: String?; let type: String? }
                let object = try Object(from: decoder)
                self.typeCN = object.typeCN ?? object.type
            }
        }
        public struct Item: Decodable, Sendable {
            public let id: Int
            public let name: String
            public let nameCN: String?
            public let type: Int
            public let nsfw: Bool?
            public let metaTags: [String]?
            public let platform: PlatformInfo?
            public let images: CatalogSubject.Images?
            public let rating: Rating?
            public struct Rating: Decodable, Sendable { public let score: Double?; public let rank: Int?; public let total: Int? }
            public var catalogSubject: CatalogSubject {
                CatalogSubject(id: id, type: type, name: name, name_cn: nameCN, summary: nil, date: nil, air_date: nil, platform: platform?.typeCN,
                    eps: nil, total_episodes: nil, images: images,
                    rating: rating.map { .init(score: $0.score, rank: $0.rank, total: $0.total, count: nil) },
                    collection: nil,
                    tags: metaTags?.map { CatalogSubject.Tag(name: $0, count: nil) },
                    nsfw: nsfw,
                    meta_tags: metaTags)
            }
        }
        public let subject: Item
        public let sim: Double?
    }
    public let total: Int
    public let data: [Entry]
}

public struct CatalogRecommendationFeed: Sendable {
    public private(set) var items: [CatalogSubject] = []
    public private(set) var offset = 0
    public private(set) var total: Int?
    public var hasMore: Bool { offset <= 10000 && (total.map { offset < $0 } ?? true) }
    public init() {}
    public mutating func accept(_ page: CatalogRecommendationPage, at requestedOffset: Int, excluding subjectID: Int) {
        guard requestedOffset == offset, page.total >= 0 else { return }
        var seen = Set(items.map(\.id))
        for entry in page.data {
            let item = entry.subject
            if item.id > 0, item.id != subjectID, item.type == 2, item.nsfw != true, seen.insert(item.id).inserted { items.append(item.catalogSubject) }
        }
        // Recs use a fixed ten-result upstream window, including hidden entries.
        offset += 10; total = page.total
    }
}

/// Follow explicit Bangumi relation edges. Titles and shared words never
/// establish that two anime belong to the same series.
///
/// Two layers are tracked in one traversal:
/// - `seasonIDs`: the mainline prequel/sequel chain (plus theatrical "番外篇"
///   films and a film's "主线故事") used by the episodes season menu.
/// - `ids`: the full series shelf ("系列关联"), additionally including
///   spin-offs ("衍生"), non-film side stories ("番外篇"), recaps ("总集篇"),
///   alternate retellings ("不同演绎"), and alternate versions ("不同版本"),
///   while excluding crossovers ("角色出演") and shared-universe cameos.
public struct CatalogSeriesCursor: Sendable {
    public enum Candidate: Equatable, Sendable {
        case main(Int)
        case extraFilm(Int)
        case related(Int)
    }

    public private(set) var ids: [Int] = []
    public private(set) var seasonIDs: [Int] = []
    public private(set) var sequels: [Int: Set<Int>] = [:]
    public private(set) var pending: [Int]
    public private(set) var extraPending: [Int] = []
    public private(set) var relatedSpinePending: [Int] = []
    public private(set) var relatedSidePending: [Int] = []
    public private(set) var visited: Set<Int> = []
    public var nextID: Int? { pending.first }
    public var nextCandidate: Candidate? {
        if let id = pending.first { return .main(id) }
        if let id = extraPending.first { return .extraFilm(id) }
        if let id = relatedSpinePending.first { return .related(id) }
        if let id = relatedSidePending.first { return .related(id) }
        return nil
    }
    public var hasMore: Bool {
        !pending.isEmpty || !extraPending.isEmpty || !relatedSpinePending.isEmpty || !relatedSidePending.isEmpty
    }
    /// Returns up to `limit` queued candidate IDs in strict traversal priority
    /// order so callers can prefetch `(subject, relations)` in concurrent waves
    /// while still applying results in exact cursor order.
    public func peekCandidateIDs(limit: Int) -> [Int] {
        guard limit > 0 else { return [] }
        var result: [Int] = []
        var seen = Set<Int>()
        for queue in [pending, extraPending, relatedSpinePending, relatedSidePending] {
            for id in queue where seen.insert(id).inserted {
                result.append(id)
                if result.count >= limit { return result }
            }
        }
        return result
    }
    public init(rootID: Int) { pending = [rootID] }
    public mutating func accept(_ id: Int, safe: Bool, isFilm: Bool = false, relations: [CatalogRelation]) {
        guard pending.first == id else { return }
        pending.removeFirst(); visited.insert(id)
        guard safe else { return }
        ids.append(id)
        seasonIDs.append(id)
        enqueueRelations(for: id, isFilm: isFilm, onSeasonChain: true, relations: relations)
    }
    public mutating func acceptExtra(_ id: Int, safe: Bool, isFilm: Bool, relations: [CatalogRelation]) {
        guard extraPending.first == id else { return }
        extraPending.removeFirst(); visited.insert(id)
        guard safe else { return }
        ids.append(id)
        if isFilm {
            seasonIDs.append(id)
        }
        enqueueRelations(for: id, isFilm: isFilm, onSeasonChain: isFilm, relations: relations)
    }
    public mutating func acceptRelated(_ id: Int, safe: Bool, relations: [CatalogRelation]) {
        if relatedSpinePending.first == id {
            relatedSpinePending.removeFirst()
        } else if relatedSidePending.first == id {
            relatedSidePending.removeFirst()
        } else {
            return
        }
        visited.insert(id)
        guard safe else { return }
        ids.append(id)
        enqueueRelations(for: id, isFilm: false, onSeasonChain: false, relations: relations)
    }

    private mutating func enqueueRelations(for id: Int, isFilm: Bool, onSeasonChain: Bool, relations: [CatalogRelation]) {
        let sequelLabels: Set<String> = ["续集", "续篇", "后篇"]
        let directSeasonLinks: Set<String> = ["前传", "续集", "续篇", "前篇", "后篇"]
        let spineLinks: Set<String> = ["前传", "续集", "续篇", "前篇", "后篇", "主线故事"]
        let sideLinks: Set<String> = ["衍生", "总集篇", "不同演绎", "不同版本"]
        let relatedLinks: Set<String> = ["衍生", "番外篇", "总集篇", "不同演绎", "不同版本"]

        if onSeasonChain {
            sequels[id] = Set(relations.filter { $0.type == 2 && sequelLabels.contains($0.relation) && $0.id > 0 }.map(\.id))
        }

        var known = visited.union(pending).union(extraPending).union(relatedSpinePending).union(relatedSidePending)
        let animeRelations = relations.filter { $0.type == 2 && $0.id > 0 }

        if onSeasonChain {
            for relation in animeRelations where directSeasonLinks.contains(relation.relation) || (isFilm && relation.relation == "主线故事") {
                if known.insert(relation.id).inserted { pending.append(relation.id) }
            }
            for relation in animeRelations where relation.relation == "番外篇" {
                if known.insert(relation.id).inserted { extraPending.append(relation.id) }
            }
            for relation in animeRelations where !isFilm && relation.relation == "主线故事" {
                if known.insert(relation.id).inserted { relatedSpinePending.append(relation.id) }
            }
            for relation in animeRelations where sideLinks.contains(relation.relation) {
                if known.insert(relation.id).inserted { relatedSidePending.append(relation.id) }
            }
        } else {
            for relation in animeRelations where spineLinks.contains(relation.relation) {
                if known.insert(relation.id).inserted { relatedSpinePending.append(relation.id) }
            }
            for relation in animeRelations where relatedLinks.contains(relation.relation) {
                if known.insert(relation.id).inserted { relatedSidePending.append(relation.id) }
            }
        }
    }
}

extension CatalogClient {
    public func recommendations(_ id: Int, offset: Int = 0) async throws -> CatalogRecommendationPage {
        guard id > 0, (0...10000).contains(offset) else { throw CatalogError.unavailable }
        return try await request(CatalogRecommendationPage.self, direct: "/p1/subjects/\(id)/recs?limit=10&offset=\(offset)",
            proxy: "v1/subjects/\(id)/recommendations?offset=\(offset)", origin: "https://next.bgm.tv")
    }
}
