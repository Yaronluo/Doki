import Foundation
import Testing
@testable import DokiCore

@Suite("Detail related subjects")
struct SubjectRelatedTests {
    private func decode<T: Decodable>(_ type: T.Type, _ value: String) throws -> T { try JSONDecoder().decode(type, from: Data(value.utf8)) }

    private func makeSubject(
        id: Int,
        title: String,
        airDate: String?,
        platform: String = "TV"
    ) -> Subject {
        Subject(
            id: "bgm-\(id)",
            bgmSubjectId: id,
            title: title,
            originalTitle: title,
            tagline: "",
            synopsis: "",
            year: 0,
            season: platform,
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "8BB8C8",
            rating: nil,
            totalEpisodes: 0,
            weekday: 0,
            broadcastTime: "",
            followState: .planned,
            updateState: .available,
            isSeasonPick: false,
            airDate: airDate
        )
    }
    @Test("Recommendation cursor follows upstream windows despite unsafe, duplicate and missing results")
    func recommendations() throws {
        var feed = CatalogRecommendationFeed()
        let page = try decode(CatalogRecommendationPage.self, #"{"total":21,"data":[{"subject":{"id":1,"type":2,"name":"self"}},{"subject":{"id":2,"type":2,"name":"safe","nameCN":"中文"}},{"subject":{"id":2,"type":2,"name":"duplicate"}},{"subject":{"id":3,"type":2,"name":"hidden","nsfw":true}},{"subject":{"id":4,"type":1,"name":"book"}}]}"#)
        feed.accept(page, at: 0, excluding: 1)
        #expect(feed.items.map(\.id) == [2]); #expect(feed.items.first?.name_cn == "中文")
        #expect(feed.offset == 10 && feed.hasMore)
        feed.accept(page, at: 0, excluding: 1)
        #expect(feed.offset == 10)
        let empty = try decode(CatalogRecommendationPage.self, #"{"total":21,"data":[]}"#)
        feed.accept(empty, at: 10, excluding: 1)
        #expect(feed.offset == 20 && feed.hasMore)
        feed.accept(empty, at: 20, excluding: 1)
        #expect(!feed.hasMore)
    }
    @Test("Series graph excludes adaptations, cycles, unsafe nodes and preserves the failed queue head")
    func series() throws {
        var cursor = CatalogSeriesCursor(rootID: 1)
        let relations = try decode([CatalogRelation].self, #"[{"id":2,"type":2,"name":"sequel","relation":"续集"},{"id":2,"type":2,"name":"duplicate","relation":"续集"},{"id":3,"type":2,"name":"spin-off","relation":"番外篇"},{"id":4,"type":1,"name":"book","relation":"前传"},{"id":5,"type":2,"name":"prequel","relation":"前传"}]"#)
        cursor.accept(1, safe: true, relations: relations)
        #expect(cursor.pending == [2,5]); #expect(cursor.extraPending == [3]); #expect(cursor.ids == [1])
        // A failed request does not call accept: retry retains the same node.
        #expect(cursor.nextID == 2)
        cursor.accept(5, safe: true, relations: [])
        #expect(cursor.nextID == 2)
        cursor.accept(2, safe: true, relations: try decode([CatalogRelation].self, #"[{"id":1,"type":2,"name":"cycle","relation":"前传"}]"#))
        cursor.accept(5, safe: false, relations: relations)
        #expect(cursor.ids == [1,2]); #expect(cursor.seasonIDs == [1,2]); #expect(cursor.hasMore)
        cursor.acceptExtra(3, safe: true, isFilm: false, relations: [])
        #expect(cursor.seasonIDs == [1,2])
        #expect(cursor.ids == [1,2,3])
        #expect(!cursor.hasMore)
    }

    @Test("Theatrical side stories join season chain while OVAs and spin-offs only join full series shelf")
    func theatricalSideStory() throws {
        var cursor = CatalogSeriesCursor(rootID: 1424)
        cursor.accept(1424, safe: true, relations: try decode([CatalogRelation].self, #"[{"id":3774,"type":2,"name":"sequel","relation":"续集"},{"id":31525,"type":2,"name":"spin-off","relation":"衍生"}]"#))
        #expect(cursor.pending == [3774]); #expect(cursor.extraPending.isEmpty); #expect(cursor.relatedSidePending == [31525])
        cursor.accept(3774, safe: true, relations: try decode([CatalogRelation].self, #"[{"id":12426,"type":2,"name":"movie","relation":"番外篇"},{"id":1424,"type":2,"name":"prequel","relation":"前传"}]"#))
        #expect(cursor.extraPending == [12426])
        cursor.acceptExtra(12426, safe: true, isFilm: true, relations: try decode([CatalogRelation].self, #"[{"id":3774,"type":2,"name":"main","relation":"主线故事"}]"#))
        #expect(cursor.seasonIDs == [1424, 3774, 12426])
        #expect(cursor.nextCandidate == .related(31525))
        cursor.acceptRelated(31525, safe: true, relations: [])
        #expect(cursor.seasonIDs == [1424, 3774, 12426])
        #expect(cursor.ids == [1424, 3774, 12426, 31525]); #expect(!cursor.hasMore)

        var special = CatalogSeriesCursor(rootID: 51)
        special.accept(51, safe: true, relations: try decode([CatalogRelation].self, #"[{"id":37873,"type":2,"name":"ova","relation":"番外篇"}]"#))
        #expect(special.extraPending == [37873])
        special.acceptExtra(37873, safe: true, isFilm: false, relations: [])
        #expect(special.seasonIDs == [51])
        #expect(special.ids == [51, 37873]); #expect(!special.hasMore)
    }

    @Test("Spin-offs, OADs, recaps and alternate versions resolve symmetrically from both mainline and side entries")
    func symmetricSpinOffsAndVariants() throws {
        // Simulates KonoSuba's asymmetric Bangumi graph:
        // mainline -> spin-off/OAD uses "衍生"; spin-off/OAD -> mainline uses "主线故事".
        let graph: [Int: (isFilm: Bool, relations: String)] = [
            135275: (false, #"[{"id":174043,"type":2,"name":"S2","relation":"续集"},{"id":385209,"type":2,"name":"Bakuen","relation":"衍生"},{"id":162771,"type":2,"name":"OAD","relation":"衍生"},{"id":262865,"type":2,"name":"Isekai Quartet","relation":"角色出演"},{"id":9001,"type":2,"name":"SameUniverse","relation":"相同世界观"}]"#),
            174043: (false, #"[{"id":135275,"type":2,"name":"S1","relation":"前传"},{"id":220631,"type":2,"name":"Movie","relation":"续集"},{"id":162771,"type":2,"name":"OAD","relation":"衍生"}]"#),
            220631: (true, #"[{"id":174043,"type":2,"name":"S2","relation":"前传"},{"id":342667,"type":2,"name":"S3","relation":"续集"}]"#),
            342667: (false, #"[{"id":220631,"type":2,"name":"Movie","relation":"前传"},{"id":544024,"type":2,"name":"S4","relation":"续集"},{"id":513089,"type":2,"name":"BonusStage","relation":"衍生"},{"id":9002,"type":2,"name":"Recap","relation":"总集篇"},{"id":9003,"type":2,"name":"Alt","relation":"不同演绎"},{"id":9004,"type":2,"name":"AltVer","relation":"不同版本"}]"#),
            544024: (false, #"[{"id":342667,"type":2,"name":"S3","relation":"前传"}]"#),
            385209: (false, #"[{"id":135275,"type":2,"name":"S1","relation":"主线故事"}]"#),
            162771: (false, #"[{"id":135275,"type":2,"name":"S1","relation":"主线故事"},{"id":174043,"type":2,"name":"S2","relation":"主线故事"}]"#),
            513089: (false, #"[{"id":342667,"type":2,"name":"S3","relation":"主线故事"}]"#),
            9002: (false, #"[]"#),
            9003: (false, #"[]"#),
            9004: (false, #"[]"#),
        ]

        func runCursor(rootID: Int) throws -> CatalogSeriesCursor {
            var cursor = CatalogSeriesCursor(rootID: rootID)
            while let candidate = cursor.nextCandidate {
                switch candidate {
                case let .main(id):
                    let entry = try #require(graph[id])
                    cursor.accept(id, safe: true, isFilm: entry.isFilm, relations: try decode([CatalogRelation].self, entry.relations))
                case let .extraFilm(id):
                    let entry = try #require(graph[id])
                    cursor.acceptExtra(id, safe: true, isFilm: entry.isFilm, relations: try decode([CatalogRelation].self, entry.relations))
                case let .related(id):
                    let entry = try #require(graph[id])
                    cursor.acceptRelated(id, safe: true, relations: try decode([CatalogRelation].self, entry.relations))
                }
            }
            return cursor
        }

        let expectedFull: Set<Int> = [135275, 174043, 220631, 342667, 544024, 385209, 162771, 513089, 9002, 9003, 9004]
        let fromMain = try runCursor(rootID: 135275)
        #expect(fromMain.seasonIDs == [135275, 174043, 220631, 342667, 544024])
        #expect(Set(fromMain.ids) == expectedFull)
        #expect(!fromMain.ids.contains(262865))
        #expect(!fromMain.ids.contains(9001))

        let fromBakuen = try runCursor(rootID: 385209)
        #expect(fromBakuen.seasonIDs == [385209])
        #expect(Set(fromBakuen.ids) == expectedFull)

        let fromOAD = try runCursor(rootID: 162771)
        #expect(fromOAD.seasonIDs == [162771])
        #expect(Set(fromOAD.ids) == expectedFull)

        let fromMovie = try runCursor(rootID: 220631)
        #expect(Set(fromMovie.seasonIDs) == [135275, 174043, 220631, 342667, 544024])
        #expect(Set(fromMovie.ids) == expectedFull)
    }

    @Test("Film platform detection stays separate from episodic works")
    func filmPlatform() throws {
        let movie = try decode(CatalogSubject.self, #"{"id":12426,"type":2,"name":"映画けいおん！","name_cn":"轻音少女 剧场版","platform":"剧场版"}"#)
        let tv = try decode(CatalogSubject.self, #"{"id":1424,"type":2,"name":"けいおん！","name_cn":"轻音少女","platform":"TV"}"#)
        #expect(movie.isFilm); #expect(!tv.isFilm)
    }
    @Test("Credits recover valid smaller art and retain images across merged roles")
    func creditImages() throws {
        let a = try decode(CatalogCredit.self, #"{"id":1,"name":"self-made","relation":"导演","images":{"large":"","medium":"http://lain.bgm.tv/m.jpg"}}"#)
        let b = try decode(CatalogCredit.self, #"{"id":1,"name":"self-made","relation":"分镜","images":{"large":"https://unapproved.example/a.jpg","small":"https://lain.bgm.tv/s.jpg"}}"#)
        #expect(a.imageURL?.absoluteString == "https://lain.bgm.tv/m.jpg")
        let merged = b.merging(a)
        #expect(merged.imageURL?.absoluteString == "https://lain.bgm.tv/m.jpg")
        #expect(merged.relation == "分镜 / 导演")
    }
    @Test("Season badge states only markers already present in the reported titles")
    func seasonBadge() {
        #expect(Subject.seasonBadge(in: "葬送的芙莉莲 第二季") == "第 2 季")
        #expect(Subject.seasonBadge(in: "葬送のフリーレン 第2期") == "第 2 季")
        #expect(Subject.seasonBadge(in: "SPY×FAMILY Season 2") == "第 2 季")
        #expect(Subject.seasonBadge(in: "Show 2nd Season") == "第 2 季")
        #expect(Subject.seasonBadge(in: "进击的巨人 最终季") == "最终季")
        #expect(Subject.seasonBadge(in: "夏日回声") == nil)
    }

    @Test("Series menu appears only for sibling entries and derives a consistent label")
    func seriesMenuPresentation() {
        let clan = makeSubject(id: 51, title: "CLANNAD", airDate: "2007-10-04")
        let after = makeSubject(id: 876, title: "CLANNAD 〜AFTER STORY〜", airDate: "2008-10-02")
        let afterPresentation = SubjectSeriesPresentation(subject: after, series: [clan, after])
        #expect(afterPresentation.menuTitle == "第 2 季")
        #expect(afterPresentation.sectionTitle == "剧集")
        #expect(SubjectSeriesPresentation(subject: clan, series: [clan, after]).menuTitle == "第 1 季")

        let single = SubjectSeriesPresentation(subject: clan, series: [clan])
        #expect(single.menuTitle == nil)
        #expect(!single.showsMenu)
        #expect(single.sectionTitle == "剧集")

        let movie = makeSubject(id: 160209, title: "你的名字。", airDate: "2016-08-26", platform: "剧场版")
        #expect(movie.isFilm)
        #expect(!clan.isFilm)
        let singleMovie = SubjectSeriesPresentation(subject: movie, series: [movie])
        #expect(singleMovie.menuTitle == nil)
        #expect(singleMovie.sectionTitle == "正片")

        let s1 = makeSubject(id: 525565, title: "正相反的你与我", airDate: "2026-01-11")
        let s2 = makeSubject(id: 638497, title: "正相反的你与我 第二季", airDate: "2026-07-05")
        #expect(SubjectSeriesPresentation(subject: s2, series: [s1, s2]).menuTitle == "第 2 季")
        #expect(SubjectSeriesPresentation(subject: s2, series: [s2, s1]).menuTitle == "第 2 季")

        let eva1 = makeSubject(id: 772, title: "福音战士新剧场版：序", airDate: "2007-09-01", platform: "剧场版")
        let eva2 = makeSubject(id: 3302, title: "福音战士新剧场版：破", airDate: "2009-06-27", platform: "剧场版")
        #expect(SubjectSeriesPresentation(subject: eva2, series: [eva1, eva2]).menuTitle == "第 2 部")

        #expect(SubjectSeriesPresentation(subject: movie, series: [clan, movie]).menuTitle == "剧场版")
        #expect(SubjectSeriesPresentation(subject: clan, series: [clan, movie]).menuTitle == "TV")

        let undated1 = makeSubject(id: 1, title: "无日期 A", airDate: nil)
        let undated2 = makeSubject(id: 2, title: "无日期 B", airDate: "")
        #expect(SubjectSeriesPresentation(subject: undated2, series: [undated1, undated2]).menuTitle == "TV")

        let datedEarly = makeSubject(id: 135275, title: "第一季", airDate: "2016-01-13")
        let datedMid = makeSubject(id: 385209, title: "爆焰", airDate: "2023-04-05")
        let undatedSequel = makeSubject(id: 544024, title: "第四季", airDate: "")
        #expect(SubjectSeriesPresentation.ordered([undatedSequel, datedMid, datedEarly]).map(\.bgmSubjectId) == [135275, 385209, 544024])

        // Mainline + film + spin-off/OAD separates into two menu sections without polluting menuTitle.
        let oad = makeSubject(id: 162771, title: "OAD", airDate: "2016-06-24", platform: "OVA")
        let konoS2 = makeSubject(id: 174043, title: "第二季", airDate: "2017-01-11")
        let redMovie = makeSubject(id: 220631, title: "红传说", airDate: "2019-08-30", platform: "剧场版")
        let grouped = SubjectSeriesPresentation(
            subject: datedEarly,
            seasonSeries: [datedEarly, konoS2, redMovie],
            allSeries: [datedEarly, oad, konoS2, redMovie, datedMid]
        )
        #expect(grouped.menuTitle == "第 1 季")
        #expect(grouped.menuSections.count == 2)
        #expect(grouped.menuSections[0].title == "正传与剧场版")
        #expect(grouped.menuSections[0].items.map(\.bgmSubjectId) == [135275, 174043, 220631])
        #expect(grouped.menuSections[1].title == "衍生 · OVA · 其他")
        #expect(grouped.menuSections[1].items.map(\.bgmSubjectId) == [162771, 385209])
        #expect(grouped.menuSections[1].isExtraGroup)

        // Opening a spin-off (single entry in seasonSeries) exposes full franchise under "系列关联" while keeping pill at "剧集".
        let spinOffRoot = SubjectSeriesPresentation(
            subject: datedMid,
            seasonSeries: [datedMid],
            allSeries: [datedEarly, oad, konoS2, redMovie, datedMid]
        )
        #expect(spinOffRoot.menuTitle == "剧集")
        #expect(spinOffRoot.menuSections.count == 2)
        #expect(spinOffRoot.menuSections[0].title == "当前作品")
        #expect(spinOffRoot.menuSections[0].items.map(\.bgmSubjectId) == [385209])
        #expect(spinOffRoot.menuSections[1].title == "系列关联")
        #expect(spinOffRoot.menuSections[1].items.map(\.bgmSubjectId) == [135275, 162771, 174043, 220631])
    }

    @Test("Recommendations decode sim, metaTags, and object platform; SlimSubject decodes score/collection_total")
    func recsAndSlimSubject() throws {
        let recJSON = #"{"total":1,"data":[{"subject":{"id":230,"name":"Test","nameCN":"测试剧场版","type":2,"nsfw":false,"metaTags":["剧场版","奇幻"],"platform":{"id":3,"type":"movie","typeCN":"剧场版"},"rating":{"score":7.9,"total":1000}},"sim":7}]}"#
        let page = try decode(CatalogRecommendationPage.self, recJSON)
        #expect(page.data.first?.sim == 7)
        let mapped = page.data.first?.subject.catalogSubject
        #expect(mapped?.platform == "剧场版")
        #expect(mapped?.meta_tags == ["剧场版", "奇幻"])

        let slimJSON = #"{"id":400602,"type":2,"name":"Sousou no Frieren","name_cn":"葬送的芙莉莲","score":8.5,"rank":42,"collection_total":30000,"tags":[{"name":"治愈","count":8000}]}"#
        let slim = try decode(CatalogSubject.self, slimJSON)
        #expect(slim.effectiveScore == 8.5)
        #expect(slim.effectiveRank == 42)
        #expect(slim.effectiveAudience == 30000)
        let sub = slim.subject()
        #expect(sub.rating == 8.5)
        #expect(sub.statistics?.ratingCount == 30000)
    }

    @Test("peekCandidateIDs preserves queue priority and deduplicates across queues")
    func peekCandidateIDsPriority() throws {
        var cursor = CatalogSeriesCursor(rootID: 1)
        let relations = try decode([CatalogRelation].self, #"[{"id":2,"type":2,"name":"Sequel","relation":"续集"},{"id":3,"type":2,"name":"ExtraFilm","relation":"番外篇"},{"id":4,"type":2,"name":"SpinOff","relation":"衍生"}]"#)
        cursor.accept(1, safe: true, isFilm: false, relations: relations)
        #expect(cursor.peekCandidateIDs(limit: 2) == [2, 3])
        #expect(cursor.peekCandidateIDs(limit: 10) == [2, 3, 4])
        #expect(cursor.peekCandidateIDs(limit: 0) == [])
    }
}
