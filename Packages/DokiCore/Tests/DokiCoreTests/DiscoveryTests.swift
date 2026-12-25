import Foundation
import Testing
@testable import DokiCore

@Suite("Discovery editorial policy")
struct DiscoveryTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-02T08:00:00Z")!
    func subject(_ id: Int = 1, date: String = "2026-10-10", score: Double = 8, votes: Int = 1000, platform: String = "TV", tags: [String] = []) throws -> CatalogSubject {
        let json: [String: Any] = ["id": id, "type": 2, "nsfw": false, "name": "Self-made \(id)", "date": date, "platform": platform, "eps": 2, "total_episodes": 2, "rating": ["score": score, "total": votes], "tags": tags.map { ["name": $0] }]
        return try JSONDecoder().decode(CatalogSubject.self, from: JSONSerialization.data(withJSONObject: json))
    }
    @Test("Daily homepage keeps the complete schedule beyond twelve and without artwork")
    func completeDailyHomepage() {
        let picks = (1...20).map { DiscoveryPick(subjectID: "bgm-\($0)", reason: "Self-made schedule", family: $0) }
        let shelf = DiscoveryShelf(kind: .today, title: "今日放送", day: "2026-11-02", picks: picks)
        let home = DiscoveryPolicy.homepage([shelf])
        #expect(home.first?.picks.map(\.id) == picks.map(\.id))
    }

    @Test("Quarter covers three months, including year rollover in Shanghai")
    func quarter() throws {
        let boundary = ISO8601DateFormatter().date(from: "2026-12-31T16:00:00Z")!
        #expect(DiscoveryPolicy.quarter(now).start == "2026-10-01")
        #expect(DiscoveryPolicy.quarter(now).end == "2027-01-01")
        #expect(DiscoveryPolicy.quarter(boundary).start == "2027-01-01")
        #expect(DiscoveryPolicy.eligible(try subject(date: "2026-11-01"), for: .season, at: now))
        #expect(!DiscoveryPolicy.eligible(try subject(date: "2026-12-01"), for: .season, at: now))
        #expect(!DiscoveryPolicy.eligible(try subject(date: "2026-09-30"), for: .season, at: now))
    }
    @Test("Low-vote new shows can be explored; mature catalogs require evidence")
    func reliability() throws {
        let small = try subject(score: 10, votes: 2)
        let established = try subject(2, score: 8, votes: 5000)
        #expect(DiscoveryPolicy.eligible(small, for: .season, at: now))
        #expect(!DiscoveryPolicy.eligible(small, for: .overlooked, at: now))
        #expect(DiscoveryPolicy.quality(small) < DiscoveryPolicy.quality(established))
        #expect(!DiscoveryPolicy.eligible(established, for: .overlooked, at: now))
        #expect(DiscoveryPolicy.eligible(try subject(votes: 4999), for: .overlooked, at: now))
    }
    @Test("Exclude specials, advertisements, unreleased and invalid date entries")
    func eligibility() throws {
        for tags in [["PV"], ["总集篇"], ["广告"], ["特典"]] {
            #expect(!DiscoveryPolicy.eligible(try subject(tags: tags), for: .season, at: now))
        }
        #expect(!DiscoveryPolicy.eligible(try subject(date: "2026-02-31"), for: .overlooked, at: now))
        #expect(!DiscoveryPolicy.eligible(try subject(platform: "剧场版"), for: .season, at: now))
        #expect(DiscoveryPolicy.eligible(try subject(platform: "剧场版"), for: .movies, at: now))
    }
    @Test("Completion requires all main episodes with past dates, not count alone")
    func completion() throws {
        func episodes(_ dates: [String]) throws -> [CatalogEpisode] {
            try JSONDecoder().decode([CatalogEpisode].self, from: JSONSerialization.data(withJSONObject: dates.enumerated().map { ["id": $0.offset + 1, "sort": $0.offset + 1, "name": "Self-made", "airdate": $0.element] }))
        }
        let item = try subject()
        #expect(DiscoveryPolicy.isCompleted(item, episodes: try episodes(["2026-10-10", "2026-10-17"]), at: now))
        for dates in [["2026-10-10"], ["2026-10-10", ""], ["2026-10-10", "2026-11-02"], ["2026-10-10", "2026-12-01"]] {
            #expect(!DiscoveryPolicy.isCompleted(item, episodes: try episodes(dates), at: now))
        }
    }
    @Test("Series chains collapse; classics introduce first season and sequels explain prerequisites")
    func series() throws {
        let relation = try JSONDecoder().decode([CatalogRelation].self, from: Data(#"[{"id":1,"type":2,"relation":"前传","name":"First"}]"#.utf8))
        let first = try subject(1, date: "2010-01-01", votes: 4000)
        let sequel = try subject(2, date: "2011-01-01", score: 9, votes: 4000)
        let candidates = [DiscoveryCandidate(subject: first, relations: []), DiscoveryCandidate(subject: sequel, relations: relation)]
        let classic = DiscoveryPolicy.shelf(.classics, candidates: candidates, at: now)
        #expect(classic.picks.map(\.subjectID) == ["bgm-1"])
        let overlooked = DiscoveryPolicy.shelf(.overlooked, candidates: candidates, at: now)
        #expect(overlooked.picks.count == 1)
        #expect(overlooked.picks.first?.prerequisite == "建议先看：First")
    }
    @Test("Stable daily ordering and weekly topics, distinct theme slots")
    func stability() throws {
        let items = try (1...12).map { try subject($0) }
        #expect(DiscoveryPolicy.ordered(items, kind: .season, at: now).map(\.id) == DiscoveryPolicy.ordered(items.reversed(), kind: .season, at: now).map(\.id))
        let later = now.addingTimeInterval(3600)
        #expect(DiscoveryPolicy.theme(.themeA, at: now).tag == DiscoveryPolicy.theme(.themeA, at: later).tag)
        #expect(DiscoveryPolicy.theme(.themeA, at: now).tag != DiscoveryPolicy.theme(.themeB, at: now).tag)
        #expect(DiscoveryPolicy.theme(.themeA, at: now).tag != DiscoveryPolicy.theme(.themeA, at: now.addingTimeInterval(7 * 86400)).tag)
    }
    @Test("Homepage caps row size, deduplicates and hides thin shelves; calendar may repeat once")
    func diversity() {
        func shelf(_ kind: DiscoveryKind, _ ids: [Int]) -> DiscoveryShelf {
            DiscoveryShelf(kind: kind, title: kind.title, day: "2026-11-02", picks: ids.map { DiscoveryPick(subjectID: "bgm-\($0)", reason: "Self-made", family: $0) })
        }
        let home = DiscoveryPolicy.homepage([shelf(.season, Array(1...20)), shelf(.today, [1, 30]), shelf(.classics, Array(1...20)), shelf(.movies, [1, 2, 3])], followed: ["bgm-1"])
        #expect(home.first?.picks.count == 12)
        #expect(home.first(where: { $0.kind == .movies }) == nil)
        let counts = Dictionary(home.flatMap { $0.picks }.map { ($0.id, 1) }, uniquingKeysWith: +)
        #expect(counts.values.allSatisfy { $0 <= 3 })
        #expect(home.first(where: { $0.kind == .classics })?.picks.count == 12)
        #expect(home.first(where: { $0.kind == .classics })?.picks.prefix(8).allSatisfy { !Set(1...12).contains(Int($0.subjectID.dropFirst(4))!) } == true)
    }
    @Test("Empty upstream response cannot replace a previously displayed shelf")
    func emptyResponse() async {
        let policy = BangumiRoutePolicy(configuration: .init(mode: .official), transport: EmptyDiscoveryTransport())
        let client = CatalogClient(routePolicy: policy)
        await #expect(throws: CatalogError.self) { try await client.discoveryShelf(.classics) }
    }
    @Test("Live anonymous candidate and enrichment roundtrip", .enabled(if: ProcessInfo.processInfo.environment["DOKI_LIVE_DISCOVERY"] == "1"))
    func live() async throws {
        let client = CatalogClient()
        var shelves: [DiscoveryShelf] = []
        for kind in DiscoveryKind.allCases where kind.isEditorialSearch {
            let batch = try await client.discoveryShelf(kind)
            print("LIVE_DISCOVERY kind=\(kind.rawValue) title=\(batch.shelf.title) enriched=\(batch.subjects.count) qualified=\(batch.shelf.picks.count) ids=\(batch.shelf.picks.map(\.subjectID))")
            #expect(!batch.shelf.picks.isEmpty)
            shelves.append(batch.shelf)
        }
        let home = DiscoveryPolicy.homepage(shelves)
        print("LIVE_DISCOVERY_HOME \(home.map { "\($0.kind.rawValue):\($0.picks.count)" })")
        #expect(home.count == 7)
    }
}

private actor EmptyDiscoveryTransport: BangumiTransport {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        BangumiHTTPResult(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
    }
}
