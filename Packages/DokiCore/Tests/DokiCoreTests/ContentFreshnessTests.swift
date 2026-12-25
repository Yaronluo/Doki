import Foundation
import Testing
@testable import DokiCore

struct ContentFreshnessTests {
    @Test func unrelatedResourcesDoNotShareOneExpiry() {
        let now = Date(timeIntervalSince1970: 1_793_678_400)
        let twoHoursAgo = now.addingTimeInterval(-7200)
        #expect(!ContentResource.popular.isFresh(twoHoursAgo, at: now))
        #expect(ContentResource.recommendations.isFresh(twoHoursAgo, at: now))
        #expect(ContentResource.calendar.isFresh(now.addingTimeInterval(-60), at: now))
        #expect(!ContentResource.account.isFresh(now.addingTimeInterval(-301), at: now))
        #expect(!ContentResource.detail.isFresh(now.addingTimeInterval(10), at: now))
    }
    @Test func calendarCrossesDayEvenWithinItsLifetime() throws {
        let now = try #require(ISO8601DateFormatter().date(from: "2026-11-03T16:01:00Z"))
        #expect(!ContentResource.calendar.isFresh(now.addingTimeInterval(-120), at: now))
        #expect(ContentResource.recommendations.isFresh(now.addingTimeInterval(-120), at: now))
    }
    @Test func retriesBackOffAndResponsesUseMatchingLifetimes() {
        #expect((1...9).map { ContentResource.retryDelay(failures: $0) } == [5,10,20,40,80,160,300,300,300])
        #expect(ContentResource.responseLifetime(path: "v1/calendar") == ContentResource.calendar.lifetime)
        #expect(ContentResource.responseLifetime(path: "v1/subjects/42/episodes") == 3600)
        #expect(ContentResource.responseLifetime(path: "v1/discover/search") == 21600)
    }
}

private actor FreshnessTransport: BangumiTransport {
    var offline = false
    func disconnect() { offline = true }
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        if offline { throw URLError(.notConnectedToInternet) }
        let body = request.url!.path == "/calendar" ? "[]" : #"{"id":42,"type":2,"name":"self-made"}"#
        return .init(data: Data(body.utf8), statusCode: 200, headers: ["Content-Type":"application/json"])
    }
}

extension ContentFreshnessTests {
    @Test func concurrentStaleFallbackDoesNotInvalidateAnotherResource() async throws {
        let transport = FreshnessTransport()
        let client = CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        _ = try await client.subject(42)
        _ = try await client.calendar()
        await transport.disconnect()
        async let old = CatalogReadScope.$resource.withValue(.popular) {
            try await client.request(CatalogSubject.self, direct: "/v0/subjects/42", proxy: "v1/subjects/42", force: true)
        }
        async let fresh = CatalogReadScope.$resource.withValue(.calendar) { try await client.calendar() }
        _ = try await (old, fresh)
        #expect(await client.staleReadCount(for: .popular) == 1)
        #expect(await client.staleReadCount(for: .calendar) == 0)
    }

    @Test func popularForceRefreshIgnoresExpiredSubjectDetailCache() async throws {
        let identity = UUID().uuidString
        let cacheKey = "catalog-v1|https://api.bgm.tv|\(identity)|/v0/subjects/42|"
        let cacheFile = ResourceCache.directory("catalog").appendingPathComponent(ResourceCache.digest(cacheKey))
        try FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cacheFile) }

        struct DiskEntry: Codable { let version: Int; let saved: Date; let data: Data }
        let stalePayload = Data(#"{"id":42,"type":2,"name":"stale-title"}"#.utf8)
        let encoded = try JSONEncoder().encode(DiskEntry(version: 1, saved: Date().addingTimeInterval(-7200), data: stalePayload))
        try encoded.write(to: cacheFile, options: .atomic)

        let transport = PopularStaleCheckTransport()
        let client = CatalogClient(
            routePolicy: .init(configuration: .init(mode: .official), transport: transport),
            cacheIdentity: identity
        )
        let page = try await CatalogReadScope.$resource.withValue(.popular) {
            try await client.popular(force: true)
        }
        #expect(page.data.first?.name == "fresh-title")
        #expect(await client.staleReadCount(for: .popular) == 0)
        #expect(await transport.subjectRequests == 1)
    }

    @Test func subjectDetailStaysStrictWhileBrowseAllowsStaleWhileRevalidate() async throws {
        let identity = UUID().uuidString
        let detailKey = "catalog-v1|https://api.bgm.tv|\(identity)|/v0/subjects/42|"
        let browseKey = "catalog-v1|https://api.bgm.tv|\(identity)|/v0/subjects?type=2&sort=rank&offset=0&limit=24|"
        let catalogDir = ResourceCache.directory("catalog")
        try FileManager.default.createDirectory(at: catalogDir, withIntermediateDirectories: true)
        let detailFile = catalogDir.appendingPathComponent(ResourceCache.digest(detailKey))
        let browseFile = catalogDir.appendingPathComponent(ResourceCache.digest(browseKey))
        defer {
            try? FileManager.default.removeItem(at: detailFile)
            try? FileManager.default.removeItem(at: browseFile)
        }

        struct DiskEntry: Codable { let version: Int; let saved: Date; let data: Data }
        let expired = Date().addingTimeInterval(-7200)
        try JSONEncoder().encode(DiskEntry(version: 1, saved: expired, data: Data(#"{"id":42,"type":2,"name":"stale-title"}"#.utf8)))
            .write(to: detailFile, options: .atomic)
        try JSONEncoder().encode(DiskEntry(version: 1, saved: expired, data: Data(#"{"total":1,"data":[{"id":42,"type":2,"name":"stale-browse"}]}"#.utf8)))
            .write(to: browseFile, options: .atomic)

        let transport = PopularStaleCheckTransport()
        let client = CatalogClient(
            routePolicy: .init(configuration: .init(mode: .official), transport: transport),
            cacheIdentity: identity
        )
        let detail = try await CatalogReadScope.$resource.withValue(.detail) {
            try await client.subject(42)
        }
        #expect(detail.name == "fresh-title")
        #expect(await client.staleReadCount(for: .detail) == 0)

        let browse = try await client.browse(CatalogBrowseRequest(sort: "rank", offset: 0, limit: 24))
        #expect(browse.data.first?.name == "stale-browse")
        #expect(await client.usedStaleReads)
    }

    @Test func directDiscoverySearchUsesSixHourLifetimeWhileKeywordSearchUsesFiveMinutes() async throws {
        let identity = UUID().uuidString
        let query = DiscoveryQuery(sort: "rank", filter: .init())
        let catalogDir = ResourceCache.directory("catalog")
        try FileManager.default.createDirectory(at: catalogDir, withIntermediateDirectories: true)

        let transport = SearchLifetimeTransport()
        let client = CatalogClient(
            routePolicy: .init(configuration: .init(mode: .official), transport: transport),
            cacheIdentity: identity
        )

        let discoveryTag = "seed-discovery-\(identity)"
        let keywordTag = "seed-keyword-\(identity)"
        await transport.setNextTitle(discoveryTag)
        let firstDiscovery = try await client.discoverySearch(query, offset: 0, limit: 24)
        #expect(firstDiscovery.data.first?.name == discoveryTag)

        await transport.setNextTitle(keywordTag)
        let firstSearch = try await client.search("frieren-\(identity)", offset: 0)
        #expect(firstSearch.data.first?.name == keywordTag)
        #expect(await transport.requestCount == 2)

        let allFiles = try FileManager.default.contentsOfDirectory(at: catalogDir, includingPropertiesForKeys: nil)
        let discoveryFile = try #require(allFiles.first { url in
            (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self).contains(discoveryTag) } == true
        })
        let searchFile = try #require(allFiles.first { url in
            (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self).contains(keywordTag) } == true
        })
        defer {
            try? FileManager.default.removeItem(at: discoveryFile)
            try? FileManager.default.removeItem(at: searchFile)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let discoveryBody = try encoder.encode(query)
        let discoveryKey = "catalog-v1|https://api.bgm.tv|\(identity)|/v0/search/subjects?limit=24&offset=0|\(discoveryBody.base64EncodedString())"
        let searchPayload: [String: Any] = ["keyword": "frieren-\(identity)", "sort": "match", "filter": ["type": [2], "nsfw": false]]
        let searchBody = try JSONSerialization.data(withJSONObject: searchPayload, options: [.sortedKeys])
        let searchKey = "catalog-v1|https://api.bgm.tv|\(identity)|/v0/search/subjects?limit=24&offset=0|\(searchBody.base64EncodedString())"
        #expect(discoveryFile.lastPathComponent == ResourceCache.digest(discoveryKey))
        #expect(searchFile.lastPathComponent == ResourceCache.digest(searchKey))

        // Age both entries to 1 hour ago (> 300s keyword search TTL, < 21600s discoverySearch TTL).
        struct DiskEntry: Codable { let version: Int; let saved: Date; let data: Data }
        let oneHourAgo = Date().addingTimeInterval(-3600)
        try JSONEncoder().encode(DiskEntry(
            version: 1,
            saved: oneHourAgo,
            data: Data("{\"total\":1,\"data\":[{\"id\":42,\"type\":2,\"name\":\"\(discoveryTag)\"}]}".utf8)
        )).write(to: discoveryFile, options: .atomic)
        try JSONEncoder().encode(DiskEntry(
            version: 1,
            saved: oneHourAgo,
            data: Data("{\"total\":1,\"data\":[{\"id\":43,\"type\":2,\"name\":\"\(keywordTag)\"}]}".utf8)
        )).write(to: searchFile, options: .atomic)

        await transport.setNextTitle("fresh-after-expiry-\(identity)")
        let cachedDiscovery = try await client.discoverySearch(query, offset: 0, limit: 24)
        #expect(cachedDiscovery.data.first?.name == discoveryTag)
        #expect(await transport.requestCount == 2, "discoverySearch must remain fresh for 6h and not revalidate at 1h")

        let staleSearch = try await client.search("frieren-\(identity)", offset: 0)
        #expect(staleSearch.data.first?.name == keywordTag)

        for _ in 0..<20 where await transport.requestCount < 3 {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(await transport.requestCount == 3, "keyword search expires at 300s and revalidates in background")
    }
}

private actor SearchLifetimeTransport: BangumiTransport {
    private(set) var requestCount = 0
    private var nextTitle = "fresh"

    func setNextTitle(_ value: String) { nextTitle = value }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        requestCount += 1
        return .init(
            data: Data("{\"total\":1,\"data\":[{\"id\":99,\"type\":2,\"name\":\"\(nextTitle)\"}]}".utf8),
            statusCode: 200,
            headers: ["Content-Type": "application/json"]
        )
    }
}

private actor PopularStaleCheckTransport: BangumiTransport {
    private(set) var subjectRequests = 0
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path.contains("/p1/trending/subjects") {
            return .init(data: Data(#"{"data":[{"subject":{"id":42,"type":2}}]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path == "/v0/subjects/42" {
            subjectRequests += 1
            return .init(data: Data(#"{"id":42,"type":2,"name":"fresh-title"}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path == "/v0/subjects" {
            return .init(data: Data(#"{"total":1,"data":[{"id":42,"type":2,"name":"fresh-browse"}]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        throw URLError(.badURL)
    }
}
