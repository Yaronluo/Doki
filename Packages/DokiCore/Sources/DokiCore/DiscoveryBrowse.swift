import Foundation

public struct DiscoveryBrowseRequest: Sendable {
    public let query: DiscoveryQuery
    public let offset: Int
    public let limit: Int
}

/// A finite, scoped Bangumi search. The upstream search window is at most
/// 1,000 raw hits; reaching it ends this destination without date-window crawls.
public struct DiscoveryBrowseCursor: Sendable {
    public let kind: DiscoveryKind
    public let date: Date
    private var offset = 0
    private var seen = Set<Int>()
    public private(set) var hasMore = true
    public init(kind: DiscoveryKind, at date: Date) { self.kind = kind; self.date = date }
    public var request: DiscoveryBrowseRequest? {
        guard hasMore else { return nil }
        return DiscoveryBrowseRequest(query: DiscoveryPolicy.query(kind, at: date), offset: offset, limit: min(24, 1000 - offset))
    }
    public mutating func consume(_ page: CatalogPage) throws -> [CatalogSubject] {
        guard hasMore else { return [] }
        let rawIDs = page.sourceIDs ?? page.data.map(\.id)
        let end = min(1000, max(0, page.total))
        guard !rawIDs.isEmpty || offset >= end else { throw CatalogError.unavailable }
        offset += rawIDs.count
        hasMore = offset < end
        var newIDs = Set<Int>()
        for id in rawIDs where seen.insert(id).inserted { newIDs.insert(id) }
        var emitted = Set<Int>()
        return page.data.filter { newIDs.contains($0.id) && emitted.insert($0.id).inserted && DiscoveryPolicy.eligible($0, for: kind, at: date) }
    }
}

public struct DiscoveryBrowsePage: Sendable {
    public let source: CatalogPage
    public let candidates: [DiscoveryCandidate]
    public init(source: CatalogPage, candidates: [DiscoveryCandidate]) { self.source = source; self.candidates = candidates }
}

extension CatalogClient {
    public func discoveryPage(_ request: DiscoveryBrowseRequest, kind: DiscoveryKind, at date: Date) async throws -> DiscoveryBrowsePage {
        let source = try await discoverySearch(request.query, offset: request.offset, limit: request.limit)
        let entries = source.data.filter { subject in
            guard DiscoveryPolicy.eligible(subject, for: kind, at: date) else { return false }
            let count = subject.total_episodes.flatMap { $0 > 0 ? $0 : nil } ?? subject.eps ?? 0
            return kind != .completed || (1...100).contains(count)
        }
        return try await DiscoveryBrowsePage(source: source, candidates: discoveryCandidates(entries, kind: kind, at: date))
    }
    func discoveryCandidates(_ subjects: [CatalogSubject], kind: DiscoveryKind, at date: Date) async throws -> [DiscoveryCandidate] {
        var result: [DiscoveryCandidate] = []
        for start in stride(from: 0, to: subjects.count, by: 3) {
            try Task.checkCancellation()
            let chunk = try await withThrowingTaskGroup(of: DiscoveryCandidate.self) { group in
                for subject in subjects.dropFirst(start).prefix(3) {
                    group.addTask {
                        let relations = try await self.relations(subject.id)
                        let completed = kind == .completed
                            ? DiscoveryPolicy.isCompleted(subject, episodes: try await self.episodes(subject.id), at: date) : false
                        return DiscoveryCandidate(subject: subject, relations: relations, completed: completed)
                    }
                }
                var entries: [DiscoveryCandidate] = []
                for try await entry in group { entries.append(entry) }
                return entries
            }
            result += chunk
        }
        return result
    }
}
