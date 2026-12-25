import Foundation
import Testing
@testable import DokiCore

@Suite("Personal discovery shelf")
struct PersonalDiscoveryTests {
    func subject(_ id: Int, score: Double = 8, votes: Int = 1000, nsfw: Bool = false, name: String = "Self-made") throws -> CatalogSubject {
        let json: [String: Any] = [
            "id": id, "type": 2, "nsfw": nsfw, "name": name, "name_cn": name,
            "date": "2024-01-01", "platform": "TV",
            "rating": ["score": score, "total": votes]
        ]
        return try JSONDecoder().decode(CatalogSubject.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test("Series key strips season and movie suffixes")
    func seriesKey() {
        #expect(PersonalDiscovery.seriesKey("冰菓 第二季") == PersonalDiscovery.seriesKey("冰菓"))
        #expect(PersonalDiscovery.seriesKey("某某 Season 2") == PersonalDiscovery.seriesKey("某某"))
        #expect(PersonalDiscovery.seriesKey("某某剧场版") == PersonalDiscovery.seriesKey("某某"))
    }

    @Test("Seed evidence follows explicit like, rec fill, then tag fill")
    func seedEvidence() {
        let liked = InterestProfile.Seed(subjectID: "bgm-1", title: "Alpha", explicitlyLiked: true, audience: 2000, affinity: 3)
        let implied = InterestProfile.Seed(subjectID: "bgm-2", title: "Beta", explicitlyLiked: false, audience: 2000, affinity: 1)
        #expect(PersonalDiscovery.seedEvidence(seed: liked, recCount: 2, usedTagFill: true) == .becauseLiked)
        #expect(PersonalDiscovery.seedEvidence(seed: implied, recCount: 8, usedTagFill: false) == .alsoWatched)
        #expect(PersonalDiscovery.seedEvidence(seed: implied, recCount: 2, usedTagFill: true) == .similarTo)
    }

    @Test("Cross-shelf take never relaxes seenIDs and keeps full qualified pool")
    func takeShelfNeverRelaxesSeenIDs() throws {
        let hits = try (10...30).map {
            PersonalDiscoveryHit(subject: try subject($0, name: "Show \($0)"), seedSubjectID: "t", seedTitle: "T")
        }
        var seenIDs = Set(["bgm-10", "bgm-11", "bgm-12", "bgm-13"])
        var seenSeries = Set<String>()
        let shelf = PersonalDiscovery.takeShelf(
            kind: .forYouHighRated,
            hits: hits,
            excluding: [],
            seenIDs: &seenIDs,
            seenSeries: &seenSeries
        )
        #expect(shelf?.picks.count == 17)
        let picked = Set(shelf!.picks.map(\.subjectID))
        #expect(picked.isDisjoint(with: ["bgm-10", "bgm-11", "bgm-12", "bgm-13"]))
        let home = DiscoveryPolicy.homepage([shelf!])
        #expect(home.first?.picks.count == PersonalDiscovery.homepageLimit)
    }

    @Test("Thin qualified pools stay honest without fake padding and drop below 4")
    func takeShelfMinimumAndNoFakePad() throws {
        let validFour = try (1...4).map {
            PersonalDiscoveryHit(subject: try subject($0, name: "A\($0)"), seedSubjectID: "p", seedTitle: "P")
        }
        var seenIDs = Set<String>()
        var seenSeries = Set<String>()
        let built = PersonalDiscovery.takeShelf(
            kind: .seedForYou,
            hits: validFour,
            padHits: [],
            excluding: [],
            seenIDs: &seenIDs,
            seenSeries: &seenSeries
        )
        #expect(built?.picks.count == 4)

        let tooThin = try (20...22).map {
            PersonalDiscoveryHit(subject: try subject($0, name: "B\($0)"), seedSubjectID: "p2", seedTitle: "P2")
        }
        let dropped = PersonalDiscovery.takeShelf(
            kind: .seedForYouB,
            hits: tooThin,
            padHits: [],
            excluding: [],
            seenIDs: &seenIDs,
            seenSeries: &seenSeries
        )
        #expect(dropped == nil)
    }

    @Test("Tag vector cosine similarity and dark-tone mismatch penalty")
    func tagVectorSimilarity() {
        let frierenTags = [
            CatalogSubject.Tag(name: "治愈", count: 8000),
            CatalogSubject.Tag(name: "公路片", count: 6500),
            CatalogSubject.Tag(name: "奇幻", count: 6400),
            CatalogSubject.Tag(name: "旅行", count: 4300),
            CatalogSubject.Tag(name: "2023年10月", count: 4900),
            CatalogSubject.Tag(name: "葬送的芙莉莲", count: 500),
            CatalogSubject.Tag(name: "恶搞", count: 50),
        ]
        let mushishiTags = [
            CatalogSubject.Tag(name: "治愈", count: 7000),
            CatalogSubject.Tag(name: "奇幻", count: 5000),
            CatalogSubject.Tag(name: "公路片", count: 2000),
        ]
        let abyssTags = [
            CatalogSubject.Tag(name: "奇幻", count: 5000),
            CatalogSubject.Tag(name: "致郁", count: 4500),
            CatalogSubject.Tag(name: "猎奇", count: 3000),
        ]
        let vSeed = PersonalDiscovery.tagVector(from: frierenTags, title: "葬送的芙莉莲")
        #expect(vSeed["2023年10月"] == nil)
        #expect(vSeed["葬送的芙莉莲"] == nil)
        #expect(vSeed["恶搞"] == nil)
        let vMushishi = PersonalDiscovery.tagVector(from: mushishiTags, title: "虫师")
        let vAbyss = PersonalDiscovery.tagVector(from: abyssTags, title: "来自深渊")
        #expect(PersonalDiscovery.cosineSimilarity(vSeed, vMushishi) > PersonalDiscovery.cosineSimilarity(vSeed, vAbyss))
        #expect(PersonalDiscovery.toneMismatchPenalty(seedTags: Set(frierenTags.map(\.name)), candidateTags: Set(abyssTags.map(\.name))) < 0.5)
    }

    @Test("Binge eligibility requires completed 1-26 episodes and non-sequel title")
    func bingeEligibility() throws {
        let now = ISO8601DateFormatter().date(from: "2026-11-24T08:00:00Z")!
        func makeShow(id: Int, name: String, date: String, eps: Int, platform: String = "TV") throws -> CatalogSubject {
            let json: [String: Any] = [
                "id": id, "type": 2, "nsfw": false, "name": name, "name_cn": name,
                "date": date, "platform": platform, "eps": eps, "total_episodes": eps,
                "rating": ["score": 8.0, "total": 1000]
            ]
            return try JSONDecoder().decode(CatalogSubject.self, from: JSONSerialization.data(withJSONObject: json))
        }
        #expect(PersonalDiscovery.isBingeEligible(try makeShow(id: 1, name: "孤独摇滚", date: "2022-10-08", eps: 12), at: now))
        #expect(PersonalDiscovery.isBingeEligible(try makeShow(id: 2, name: "命运石之门", date: "2011-04-06", eps: 24), at: now))
        #expect(!PersonalDiscovery.isBingeEligible(try makeShow(id: 3, name: "某新番", date: "2026-10-10", eps: 12), at: now))
        #expect(!PersonalDiscovery.isBingeEligible(try makeShow(id: 4, name: "超长篇", date: "2015-01-01", eps: 148), at: now))
        #expect(!PersonalDiscovery.isBingeEligible(try makeShow(id: 5, name: "某番 第二季", date: "2023-01-01", eps: 12), at: now))
        #expect(PersonalDiscovery.isBingeEligible(try makeShow(id: 6, name: "剧场版电影", date: "2024-01-01", eps: 1, platform: "剧场版"), at: now))
    }

    @Test("Same-series sequels collapse inside one shelf")
    func seriesCollapse() throws {
        let hits = [
            PersonalDiscoveryHit(subject: try subject(1, name: "冰菓"), seedSubjectID: "s", seedTitle: "S"),
            PersonalDiscoveryHit(subject: try subject(2, name: "冰菓 第二季"), seedSubjectID: "s", seedTitle: "S"),
            PersonalDiscoveryHit(subject: try subject(3, name: "日常"), seedSubjectID: "s", seedTitle: "S"),
            PersonalDiscoveryHit(subject: try subject(4, name: "轻音少女"), seedSubjectID: "s", seedTitle: "S"),
            PersonalDiscoveryHit(subject: try subject(5, name: "孤独摇滚"), seedSubjectID: "s", seedTitle: "S"),
        ] + (10...20).map {
            PersonalDiscoveryHit(subject: try! subject($0, name: "Extra \($0)"), seedSubjectID: "s", seedTitle: "S")
        }
        let shelf = PersonalDiscovery.shelf(kind: .seedForYou, hits: hits, excluding: [])
        #expect((shelf?.picks.count ?? 0) >= 4)
        #expect(shelf?.picks.map(\.subjectID).contains("bgm-2") != true)
    }

    @Test("Seed row picker rotates history and skips similar tags")
    func pickSeedRowsRotates() {
        func seed(_ id: Int, title: String) -> InterestProfile.Seed {
            InterestProfile.Seed(subjectID: "bgm-\(id)", title: title, explicitlyLiked: true, audience: 5000, affinity: 3)
        }
        let seeds = [
            seed(1, title: "你的名字。"),
            seed(2, title: "天气之子"),
            seed(3, title: "CLANNAD"),
            seed(4, title: "日常"),
            seed(5, title: "冰菓"),
        ]
        let tags: [String: [String]] = [
            "bgm-1": ["恋爱", "剧场版"],
            "bgm-2": ["恋爱", "剧场版"],
            "bgm-3": ["校园", "催泪"],
            "bgm-4": ["日常", "搞笑"],
            "bgm-5": ["悬疑", "校园"],
        ]
        var history = Set<String>()
        let first = PersonalDiscovery.pickSeedRows(from: seeds, history: &history, tagsFor: { tags[$0] ?? [] }, limit: 2)
        #expect(first.map(\.subjectID) == ["bgm-1", "bgm-3"] || first.map(\.subjectID) == ["bgm-1", "bgm-4"] || first.count == 2)
        #expect(!first.map(\.subjectID).contains("bgm-2")) // overlaps 你的名字
        let second = PersonalDiscovery.pickSeedRows(from: seeds, history: &history, tagsFor: { tags[$0] ?? [] }, limit: 2)
        #expect(Set(second.map(\.subjectID)).isDisjoint(with: Set(first.map(\.subjectID))))
    }

    @Test("Homepage places personal rows before editorial")
    func homepageOrder() {
        func shelf(_ kind: DiscoveryKind, _ ids: [Int], title: String? = nil) -> DiscoveryShelf {
            DiscoveryShelf(kind: kind, title: title ?? kind.title, day: "2026-11-02",
                           picks: ids.map { DiscoveryPick(subjectID: "bgm-\($0)", reason: "Self-made", family: $0) })
        }
        let home = DiscoveryPolicy.homepage([
            shelf(.season, Array(1...12)),
            shelf(.seedForYou, Array(100...111), title: "因为你喜欢《Alpha》"),
            shelf(.seedForYouB, Array(120...131), title: "看过《Beta》的人还看了"),
            shelf(.forYouHighRated, Array(200...211)),
            shelf(.seasonTaste, Array(300...311)),
            shelf(.changeTaste, Array(400...411)),
            shelf(.todayForYou, [100]),
            shelf(.today, [100, 200])
        ])
        #expect(home.map(\.kind).prefix(6) == [
            .seedForYou, .seedForYouB, .forYouHighRated, .seasonTaste, .changeTaste, .todayForYou
        ])
    }

    @Test("Today-for-you keeps followed airing titles only")
    func todayForYou() {
        let shelf = PersonalDiscovery.todayForYouShelf(
            todayIDs: ["bgm-1", "bgm-2", "bgm-3", "bgm-2"],
            followed: ["bgm-2", "bgm-9"]
        )
        #expect(shelf?.picks.map(\.subjectID) == ["bgm-2"])
    }

    @Test("Row weight prefers recent /recs over ancient tag fill")
    func rowWeightRecsBeatOldFill() throws {
        let recent = try subject(1, score: 8, votes: 2000, name: "New")
        let ancientJSON: [String: Any] = [
            "id": 2, "type": 2, "nsfw": false, "name": "Old", "name_cn": "Old",
            "date": "1998-01-01", "platform": "TV",
            "rating": ["score": 9.0, "total": 8000]
        ]
        let ancient = try JSONDecoder().decode(CatalogSubject.self, from: JSONSerialization.data(withJSONObject: ancientJSON))
        let recW = PersonalDiscovery.rowWeight(subject: recent, sourceIndex: 0, fromTagFill: false, salt: "t")
        let fillW = PersonalDiscovery.rowWeight(subject: ancient, sourceIndex: 0, fromTagFill: true, salt: "t")
        #expect(recW > fillW)
    }

    @Test("Drop weight demotes high abandon rate")
    func dropWeightDemotes() throws {
        let healthyJSON: [String: Any] = [
            "id": 1, "type": 2, "nsfw": false, "name": "A", "name_cn": "A",
            "date": "2024-01-01", "platform": "TV",
            "rating": ["score": 8, "total": 2000],
            "collection": ["collect": 900, "doing": 100, "dropped": 20]
        ]
        let abandonedJSON: [String: Any] = [
            "id": 2, "type": 2, "nsfw": false, "name": "B", "name_cn": "B",
            "date": "2024-01-01", "platform": "TV",
            "rating": ["score": 8, "total": 2000],
            "collection": ["collect": 200, "doing": 50, "dropped": 400]
        ]
        let healthy = try JSONDecoder().decode(CatalogSubject.self, from: JSONSerialization.data(withJSONObject: healthyJSON))
        let abandoned = try JSONDecoder().decode(CatalogSubject.self, from: JSONSerialization.data(withJSONObject: abandonedJSON))
        #expect(PersonalDiscovery.dropWeight(healthy) > PersonalDiscovery.dropWeight(abandoned))
        #expect(PersonalDiscovery.dropWeight(abandoned) < 0.5)
    }

    @Test("Missing dropped keeps drop weight neutral")
    func dropWeightMissing() throws {
        let subject = try subject(1)
        #expect(PersonalDiscovery.dropWeight(subject) == 1.0)
    }
}
