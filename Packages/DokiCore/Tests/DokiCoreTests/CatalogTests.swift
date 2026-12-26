import Foundation
import Testing
@testable import DokiCore

@Suite("Public catalog parsing")
struct CatalogTests {
    @Test("Homepage trending preserves upstream order, deduplicates and excludes unsafe/non-anime")
    func homepageTrending() throws {
        let json = #"{"data":[{"subject":{"id":9,"type":2}},{"subject":{"id":2,"type":2}},{"subject":{"id":9,"type":2}},{"subject":{"id":7,"type":2,"nsfw":true}},{"subject":{"id":8,"type":1}},{"subject":{"id":3,"type":2}}]}"#
        let page = try JSONDecoder().decode(CatalogClient.TrendingPage.self, from: Data(json.utf8))
        #expect(CatalogClient.trendingIDs(page) == [9, 2, 3])
    }
    @Test("Trending takes sixteen real unique entries for the 6-item Hero plus 10-item popular shelf")
    func sixteenTrending() throws {
        let data = try JSONSerialization.data(withJSONObject: ["data": (1...20).map { ["subject": ["id": $0, "type": 2]] }])
        let page = try JSONDecoder().decode(CatalogClient.TrendingPage.self, from: data)
        #expect(CatalogClient.trendingIDs(page) == Array(1...16))
    }
    @Test("Subject facts use actual reported values and omit unknowns and generic praise")
    func factualSummary() throws {
        let actual = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"name":"Self-made","rating":{"score":8.7,"total":4376,"rank":123},"collection":{"doing":52}}"#.utf8)).subject()
        #expect(actual.catalogFacts == "\(4376.formatted()) 人评分 · Bangumi 第 123 名")
        let sparse = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"name":"Self-made","collection":{"doing":52}}"#.utf8)).subject()
        #expect(sparse.catalogFacts == "52 人在看")
        let unknown = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"name":"Self-made"}"#.utf8)).subject()
        #expect(unknown.catalogFacts == nil)
        #expect(!actual.catalogFacts!.contains("4999"))
        #expect(!actual.catalogFacts!.contains("口碑"))
    }
    @Test("Sparse calendar/account entries retain loaded metadata and update supplied fields")
    func sparseRefresh() throws {
        let full = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"name":"Original","name_cn":"中文名","date":"2026-10-01","platform":"TV","eps":24,"summary":"已加载简介","rating":{"score":8.5,"total":100,"rank":20,"count":{"10":7}},"collection":{"doing":10,"wish":20,"collect":30},"images":{"large":"https://lain.bgm.tv/test.jpg"}}"#.utf8)).subject()
        let partial = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"name":"Original","eps":0,"collection":{"doing":99}}"#.utf8)).subject(fallback: full)
        #expect(partial.title == "中文名")
        #expect(partial.airDate == "2026-10-01")
        #expect(partial.year == 2026)
        #expect(partial.season == "TV")
        #expect(partial.totalEpisodes == 24)
        #expect(partial.rating == 8.5)
        #expect(partial.synopsis == full.synopsis)
        #expect(partial.posterURL == full.posterURL)
        #expect(partial.statistics?.watching == 99)
        #expect(partial.statistics?.ratingCount == 100)
        #expect(partial.statistics?.distribution == ["10": 7])
    }
    @Test("Bangumi infobox aliases survive conversion for identity and fallback searches")
    func infoboxAliases() throws {
        let data = Data(#"{"id":42,"name":"Original","name_cn":"中文名","infobox":[{"key":"别名","value":["别名一","别名二"]},{"key":"英文名","value":"Alias"}]}"#.utf8)
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: data).subject()
        #expect(subject.aliases == ["别名一", "别名二", "Alias"])
        #expect(subject.allNames == ["中文名", "Original", "别名一", "别名二", "Alias"])
    }

    @Test("Portrait images accept only the Bangumi image origin and upgrade HTTPS")
    func imageOrigin() {
        #expect(CatalogSubject.approvedImage("http://lain.bgm.tv/pic/cover/l/test.jpg")?.scheme == "https")
        #expect(CatalogSubject.approvedImage("https://lain.bgm.tv.evil.example/test.jpg") == nil)
        #expect(CatalogSubject.approvedImage("https://user:password@lain.bgm.tv/test.jpg") == nil)
        #expect(CatalogSubject.approvedImage("http://127.0.0.1/test.jpg") == nil)
        #expect(CatalogSubject.approvedImage("https://lain.bgm.tv:8888/test.jpg") == nil)
        #expect(CatalogSubject.approvedImage("https://lain.bgm.tv/img/no_icon_subject.png") == nil)
        #expect(CatalogSubject.approvedImage("https://lain.bgm.tv/img/info_only.png") == nil)
    }
    @Test("Bangumi episode IDs, fractional ordering and unknown duration stay distinct")
    func episode() throws {
        let data = Data(#"{"id":123,"sort":1.5,"name":"特别章节","airdate":"2026-10-01","duration":"00:24:30"}"#.utf8)
        let episode = try JSONDecoder().decode(CatalogEpisode.self, from: data).episode(subjectID: "bgm-42")
        #expect(episode.id == "bgm-ep-123")
        #expect(episode.subjectID == "bgm-42")
        #expect(episode.sort == 1.5)
        #expect(episode.durationSeconds == 1470)
        #expect(episode.availability == .unavailable) // broadcast does not prove a playable asset
        #expect(episode.airDate != nil)
    }
    @Test("Missing metadata never manufactures episode count, rating, clock time or backdrop")
    func missing() throws {
        let data = Data(#"{"id":42,"name":"原名","name_cn":"","images":{"large":"https://lain.bgm.tv/pic/cover/l/test.jpg"}}"#.utf8)
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: data).subject()
        #expect(subject.title == "原名")
        #expect(subject.totalEpisodes == 0)
        #expect(subject.rating == nil)
        #expect(subject.backdropURL == nil)
        #expect(subject.backdropAsset == nil)
        #expect(subject.isRealCatalog)
        #expect(subject.broadcastTime == "时间未公布")
    }
    @Test("Repeated staff identities preserve every role and unique voice actor")
    func creditRoles() throws {
        let records = try JSONDecoder().decode([CatalogCredit].self, from: Data(#"[{"id":1,"name":"测试人员","relation":"导演","actors":[{"id":8,"name":"测试声优"}]},{"id":1,"name":"测试人员","relation":"脚本","actors":[{"id":8,"name":"测试声优"}]}]"#.utf8))
        let merged = records[0].merging(records[1])
        #expect(merged.relation == "导演 / 脚本")
        #expect(merged.actors?.count == 1)
    }
    @Test("Subject populates display-tiered cardPosterURL and avoids legacy 150px calendar common covers")
    func cardPosterURLUpgradesTo600() throws {
        // Legacy /calendar payload returns 150px /pic/cover/c/ for `common` and 100px /m/ for `medium`.
        let calendarPayload = Data(#"{"id":42,"name":"Calendar","images":{"large":"http://lain.bgm.tv/pic/cover/l/05/25/42.jpg","common":"http://lain.bgm.tv/pic/cover/c/05/25/42.jpg","medium":"http://lain.bgm.tv/pic/cover/m/05/25/42.jpg"}}"#.utf8)
        let calendarSubject = try JSONDecoder().decode(CatalogSubject.self, from: calendarPayload).subject()
        #expect(calendarSubject.posterURL?.absoluteString == "https://lain.bgm.tv/pic/cover/l/05/25/42.jpg")
        #expect(calendarSubject.cardPosterURL?.absoluteString == "https://lain.bgm.tv/r/600/pic/cover/l/05/25/42.jpg")
        #expect(calendarSubject.preferredCardPosterURL == calendarSubject.cardPosterURL)

        // /v0 payload returns /r/800/ for `medium` and /r/400/ for `common`; cards normalize to /r/600/.
        let v0Payload = Data(#"{"id":44,"name":"V0","images":{"large":"https://lain.bgm.tv/pic/cover/l/44.jpg","medium":"https://lain.bgm.tv/r/800/pic/cover/l/44.jpg","common":"https://lain.bgm.tv/r/400/pic/cover/l/44.jpg"}}"#.utf8)
        let v0Subject = try JSONDecoder().decode(CatalogSubject.self, from: v0Payload).subject()
        #expect(v0Subject.cardPosterURL?.absoluteString == "https://lain.bgm.tv/r/600/pic/cover/l/44.jpg")

        // /p1 payload returns /r/400/ for `common` and /r/200/ for `medium`.
        let p1Payload = Data(#"{"id":45,"name":"P1","images":{"large":"https://lain.bgm.tv/pic/cover/l/45.jpg","common":"https://lain.bgm.tv/r/400/pic/cover/l/45.jpg","medium":"https://lain.bgm.tv/r/200/pic/cover/l/45.jpg"}}"#.utf8)
        let p1Subject = try JSONDecoder().decode(CatalogSubject.self, from: p1Payload).subject()
        #expect(p1Subject.cardPosterURL?.absoluteString == "https://lain.bgm.tv/r/600/pic/cover/l/45.jpg")

        // Persisted legacy /pic/cover/c/ or /r/400/ URLs upgrade cleanly via preferredCardPosterURL.
        let legacyPersisted = Subject(
            id: "bgm-46", bgmSubjectId: 46, title: "Legacy", originalTitle: "Legacy",
            tagline: "", synopsis: "", year: 2026, season: "TV", genres: [],
            posterAsset: nil, backdropAsset: nil, accentHex: "8BB8C8",
            rating: nil, totalEpisodes: 12, weekday: 1, broadcastTime: "",
            followState: .planned, updateState: .available, isSeasonPick: true,
            posterURL: URL(string: "https://lain.bgm.tv/pic/cover/l/46.jpg"),
            cardPosterURL: URL(string: "https://lain.bgm.tv/pic/cover/c/46.jpg")
        )
        #expect(legacyPersisted.preferredCardPosterURL?.absoluteString == "https://lain.bgm.tv/r/600/pic/cover/l/46.jpg")

        // Large-only payload still derives /r/600/ while keeping posterURL original.
        let largeOnly = Data(#"{"id":43,"name":"Test","images":{"large":"https://lain.bgm.tv/pic/cover/l/43.jpg"}}"#.utf8)
        let fallbackSubject = try JSONDecoder().decode(CatalogSubject.self, from: largeOnly).subject()
        #expect(fallbackSubject.posterURL?.absoluteString == "https://lain.bgm.tv/pic/cover/l/43.jpg")
        #expect(fallbackSubject.cardPosterURL?.absoluteString == "https://lain.bgm.tv/r/600/pic/cover/l/43.jpg")
        #expect(fallbackSubject.preferredCardPosterURL == fallbackSubject.cardPosterURL)
        #expect(CatalogSubject.originalCoverURL(fallbackSubject.cardPosterURL)?.absoluteString == "https://lain.bgm.tv/pic/cover/l/43.jpg")
    }

    @Test("Hero posters prefer the original Bangumi cover over the 600px card rendition")
    func heroPosterURLUsesOriginalCover() throws {
        let payload = Data(#"{"id":47,"name":"Hero","images":{"large":"https://lain.bgm.tv/pic/cover/l/47.jpg","common":"https://lain.bgm.tv/r/400/pic/cover/l/47.jpg"}}"#.utf8)
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: payload).subject()
        #expect(subject.cardPosterURL?.absoluteString == "https://lain.bgm.tv/r/600/pic/cover/l/47.jpg")
        #expect(subject.preferredHeroPosterURL?.absoluteString == "https://lain.bgm.tv/pic/cover/l/47.jpg")

        // Persisted legacy card URLs still resolve back to the original cover.
        let persisted = Subject(
            id: "bgm-48", bgmSubjectId: 48, title: "Persisted", originalTitle: "Persisted",
            tagline: "", synopsis: "", year: 2026, season: "TV", genres: [],
            posterAsset: nil, backdropAsset: nil, accentHex: "8BB8C8",
            rating: nil, totalEpisodes: 12, weekday: 1, broadcastTime: "",
            followState: .planned, updateState: .available, isSeasonPick: true,
            cardPosterURL: URL(string: "https://lain.bgm.tv/r/600/pic/cover/l/48.jpg")
        )
        #expect(persisted.preferredHeroPosterURL?.absoluteString == "https://lain.bgm.tv/pic/cover/l/48.jpg")

        // Non-Bangumi hosts keep their supplied URL untouched.
        let remote = Subject(
            id: "fixture-1", bgmSubjectId: 0, title: "Remote", originalTitle: "Remote",
            tagline: "", synopsis: "", year: 2026, season: "TV", genres: [],
            posterAsset: nil, backdropAsset: nil, accentHex: "8BB8C8",
            rating: nil, totalEpisodes: 12, weekday: 1, broadcastTime: "",
            followState: .planned, updateState: .available, isSeasonPick: true,
            posterURL: URL(string: "https://cdn.example.com/hero.jpg")
        )
        #expect(remote.preferredHeroPosterURL?.absoluteString == "https://cdn.example.com/hero.jpg")
    }

    @Test("Real public Bangumi round-trip", .enabled(if: ProcessInfo.processInfo.environment["DOKI_LIVE_METADATA"] == "1"))
    func live() async throws {
        let client = CatalogClient()
        await client.setForceReads(true)
        let calendar = try await client.calendar(force: true)
        #expect(!calendar.isEmpty)
        let home = try await client.home()
        let popular = try await client.popular()
        #expect(!popular.data.isEmpty)
        #expect(popular.data.allSatisfy { $0.type == 2 && $0.nsfw != true })
        #expect(popular.data.count == CatalogClient.popularLimit)
        print("LIVE_POPULAR homepage ids=\(popular.data.map(\.id))")
        #expect(!home.calendar.isEmpty)
        let item = try #require(home.picks.data.first)
        let detail = try await client.subject(item.id)
        #expect(detail.id == item.id)
        let episodes = try await client.episodes(item.id)
        let characters = try await client.credits(item.id, characters: true)
        let staff = try await client.credits(item.id, characters: false)
        let search = try await client.search("葬送的芙莉莲")
        #expect(!search.data.isEmpty)
        #expect(await client.usedStaleReads == false)
        print("LIVE_CATALOG picks=\(home.picks.data.count) days=\(home.calendar.count) detail=\(detail.id) episodes=\(episodes.count) characters=\(characters.count) staff=\(staff.count) search=\(search.data.count)")
    }
}
