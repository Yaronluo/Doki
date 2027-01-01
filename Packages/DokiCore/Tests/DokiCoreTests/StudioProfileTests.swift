import Foundation
import Testing
@testable import DokiCore

struct StudioProfileTests {
    @Test func bbcodeCleanerRemovesMarkupAndPreservesReadableParagraphs() {
        let raw = """
        以动画的企划、制作为主，旗下拥有[url=https://bgm.tv/person/23265]Animation Do[/url]。\r
        \r
        [b][size=20]创社早期[/size][/b]\r
        创办人为[url=https://bgm.tv/person/32621]八田英明[/url]，[color=#ff0000]1981年[/color]成立。[img]https://example.com/a.png[/img]
        """
        let cleaned = BangumiBBCodeCleaner.clean(raw)
        #expect(!cleaned.contains("[url"))
        #expect(!cleaned.contains("[b]"))
        #expect(!cleaned.contains("[size"))
        #expect(!cleaned.contains("[img]"))
        #expect(cleaned.contains("Animation Do"))
        #expect(cleaned.contains("创社早期"))
        #expect(cleaned.contains("八田英明"))
        #expect(cleaned.contains("1981年"))

        let excerpt = BangumiBBCodeCleaner.excerpt(from: cleaned, maxLength: 80)
        #expect(!excerpt.isEmpty)
        #expect(excerpt.contains("Animation Do"))
    }

    @Test func studioExtractorSeparatesStudiosProducersAndPersonalStaff() {
        let credits: [CatalogCredit] = [
            CatalogCredit(id: 53509, name: "稲毛弘之", type: 1, relation: "製作"),
            CatalogCredit(id: 8008, name: "TRIGGER", type: 1, relation: "动画制作"),
            CatalogCredit(id: 603, name: "MADHOUSE", type: 2, relation: "动画制作 / 製作"),
            CatalogCredit(id: 985, name: "東宝", type: 2, relation: "製作"),
            CatalogCredit(id: 645, name: "Aniplex", type: 2, relation: "製作"),
            CatalogCredit(id: 412, name: "東宝ミュージック", type: 2, relation: "音乐制作"),
            CatalogCredit(id: 27114, name: "谷口顕也", type: 1, relation: "CG 制作人")
        ]

        let result = SubjectStudioExtractor.extract(from: credits)
        // TRIGGER (even with type=1 quirk) and MADHOUSE are primary animation studios.
        let primary = result.studios.filter(\.isPrimaryProduction)
        #expect(primary.count == 2)
        #expect(primary.map(\.personID) == [8008, 603])
        #expect(primary.first?.curatedStudioID == "trigger")
        #expect(primary.last?.roleLabel == "动画制作 · 出品")

        // Company producers (東宝, Aniplex) follow; individual producer stays in people.
        let producers = result.studios.filter { $0.role == .producer }
        #expect(producers.map(\.name) == ["東宝", "Aniplex"])

        // Personal staff excludes companies (like 東宝ミュージック) and extracted studios.
        #expect(result.people.map(\.id) == [53509, 27114])
    }

    @Test func studioExtractorRanksCoreStaffFirstAndOrdersMultiRoles() {
        let withAvatar = CatalogCredit.Images(
            large: "https://lain.bgm.tv/pic/crt/l/3b/52/669_prsn_s0rqw.jpg",
            medium: "https://lain.bgm.tv/r/400/pic/crt/l/3b/52/669_prsn_s0rqw.jpg"
        )
        let emptyAvatar = CatalogCredit.Images(large: "", medium: "", small: "")
        // Simulates Bangumi /persons raw order where support roles appear first and core roles appear last.
        let rawStaff: [CatalogCredit] = [
            CatalogCredit(id: 1, name: "补间A", type: 1, relation: "补间动画", images: emptyAvatar),
            CatalogCredit(id: 2, name: "制片人无图", type: 1, relation: "制片人", images: emptyAvatar),
            CatalogCredit(id: 3, name: "制片人有图", type: 1, relation: "制片人", images: withAvatar),
            CatalogCredit(id: 4, name: "人设", type: 1, relation: "人物设定", images: emptyAvatar),
            CatalogCredit(id: 5, name: "音乐", type: 1, relation: "音乐", images: withAvatar),
            CatalogCredit(id: 6, name: "脚本无图", type: 1, relation: "系列构成 / 脚本", images: emptyAvatar),
            CatalogCredit(id: 7, name: "脚本有图", type: 1, relation: "脚本", images: withAvatar),
            CatalogCredit(id: 8, name: "导演多职", type: 1, relation: "OP・ED 分镜 / 分镜 / 演出 / 脚本 / 导演", images: withAvatar),
            CatalogCredit(id: 9, name: "原作", type: 1, relation: "原作", images: withAvatar)
        ]

        let result = SubjectStudioExtractor.extract(from: rawStaff)
        // Expected order: 导演(8) -> 原作(9) -> 脚本有图(7) -> 系列构成无图(6) -> 人设(4) -> 音乐(5) -> 制片人有图(3) -> 制片人无图(2) -> 补间(1)
        #expect(result.people.map(\.id) == [8, 9, 7, 6, 4, 5, 3, 2, 1])
        // Multi-role director relation string should put highest-priority role first.
        #expect(result.people.first?.relation == "导演 / 脚本 / 分镜 / 演出 / OP・ED 分镜")
    }

    @Test func studioExtractorFallsBackToInfoboxStudiosWhenCreditsEmpty() {
        let result = SubjectStudioExtractor.extract(
            from: [],
            fallbackInfoboxStudios: ["京都アニメーション", "Studio KAI"]
        )
        #expect(result.studios.count == 2)
        #expect(result.studios[0].curatedStudioID == "kyoani")
        #expect(result.studios[0].personID == 2481)
        #expect(result.studios[0].displayName == "京都动画")
        #expect(result.studios[1].curatedStudioID == nil)
        #expect(result.studios[1].displayName == "Studio KAI")
    }

    @Test func profileFactsParseInfoboxLinksAndMetadata() throws {
        let json = """
        {
          "id": 2481,
          "name": "京都アニメーション",
          "type": 2,
          "career": ["producer"],
          "summary": "以[url=https://bgm.tv/person/1]动画[/url]制作闻名。",
          "images": { "large": "https://lain.bgm.tv/pic/crt/l/c3/e4/2481_prsn_7FM5M.jpg" },
          "stat": { "collects": 3325, "comments": 1790 },
          "infobox": [
            { "key": "简体中文名", "value": "京都动画" },
            { "key": "别名", "value": [{ "k": "英文名", "v": "Kyoto Animation" }, { "v": "KyoAni" }] },
            { "key": "生日", "value": "1985年7月12日" },
            { "key": "总部", "value": "京都府宇治市" },
            { "key": "代表取締役 社长", "value": "八田真一郎" },
            { "key": "员工数", "value": "172名" },
            { "key": "链接", "value": [{ "k": "官网", "v": "www.kyotoanimation.co.jp" }, { "k": "X", "v": "https://x.com/kyoani" }] }
          ]
        }
        """
        let detail = try JSONDecoder().decode(CatalogPersonDetail.self, from: Data(json.utf8))
        let curated = DiscoveryCuration.studio(personID: 2481)
        #expect(curated?.id == "kyoani")

        let facts = StudioProfileFacts.build(detail: detail, curated: curated, fallbackName: nil)
        #expect(facts.displayName == "京都动画")
        #expect(facts.subtitleName == "Kyoto Animation")
        #expect(facts.tagline == "细腻光影与青春物语")
        #expect(facts.founded == "1985年7月12日")
        #expect(facts.headquarters == "京都府宇治市")
        #expect(facts.leader == "八田真一郎")
        #expect(facts.employeeCount == "172名")
        #expect(facts.collectsCount == 3325)
        #expect(facts.cleanedSummary == "以动画制作闻名。")
        #expect(facts.links.map(\.title) == ["官网", "X", "Bangumi"])
        #expect(facts.links.first?.url.absoluteString == "https://www.kyotoanimation.co.jp")
    }

    @Test func studioAnalyticsComputesTagsMasterpiecesDecadesAndPilgrimage() {
        func makeSubject(_ id: Int, title: String, year: Int, rating: Double, genres: [String]) -> Subject {
            Subject(
                id: "bgm-\(id)",
                bgmSubjectId: id,
                title: title,
                originalTitle: title,
                tagline: "",
                synopsis: "",
                year: year,
                season: "TV",
                genres: genres,
                posterAsset: nil,
                backdropAsset: nil,
                accentHex: "3B82F6",
                rating: rating,
                totalEpisodes: 12,
                weekday: 0,
                broadcastTime: "",
                followState: .planned,
                updateState: .available,
                isSeasonPick: false
            )
        }

        let works: [Subject] = [
            makeSubject(1, title: "CLANNAD ~AFTER STORY~", year: 2008, rating: 9.2, genres: ["治愈", "恋爱", "校园"]),
            makeSubject(2, title: "凉宫春日的消失", year: 2010, rating: 8.7, genres: ["校园", "科幻"]),
            makeSubject(3, title: "莉兹与青鸟", year: 2018, rating: 8.6, genres: ["百合", "音乐", "校园"]),
            makeSubject(4, title: "日常", year: 2011, rating: 8.5, genres: ["搞笑", "校园", "日常"]),
            makeSubject(5, title: "吹响吧！上低音号", year: 2015, rating: 8.3, genres: ["音乐", "校园", "青春"]),
            makeSubject(6, title: "吹响吧！上低音号 第二季", year: 2016, rating: 8.5, genres: ["音乐", "校园", "青春"]),
            makeSubject(7, title: "轻音少女", year: 2009, rating: 8.2, genres: ["音乐", "校园", "日常"]),
            makeSubject(8, title: "紫罗兰永恒花园 剧场版", year: 2020, rating: 8.1, genres: ["治愈", "催泪"])
        ]

        let tags = StudioAnalytics.topGenreTags(from: works, limit: 4)
        #expect(tags.first?.tag == "校园")
        #expect(tags.first?.count == 7)

        let stats = StudioAnalytics.statsSummary(from: works)
        #expect(stats.masterpieceCount == 8)
        #expect(stats.yearSpan == "2008–2020")

        let featured = StudioAnalytics.featuredMasterpieces(from: works, limit: 4)
        #expect(featured.count == 4)
        #expect(featured[0].id == "bgm-1")

        let decades = StudioAnalytics.decadeGroups(from: works)
        #expect(decades.map(\.label) == ["2020s", "2010s", "2000s"])
        #expect(decades[0].subjects.count == 1)
        #expect(decades[1].subjects.count == 5)
        #expect(decades[2].subjects.count == 2)

        let pilgrimage = StudioAnalytics.pilgrimageProgress(
            subjects: works,
            completedIDs: ["bgm-1", "bgm-2", "bgm-3"],
            watchingIDs: ["bgm-4"],
            userRates: ["bgm-1": 10, "bgm-2": 9]
        )
        #expect(pilgrimage.completedCount == 3)
        #expect(pilgrimage.watchingCount == 1)
        #expect(pilgrimage.engagedCount == 4)
        #expect(pilgrimage.percentage == 50)
        #expect(pilgrimage.averageUserRating == 9.5)
    }

    @Test func all20CuratedStudiosHaveUniquePositiveBangumiPersonIDs() {
        #expect(DiscoveryCuration.studios.count == 20)
        let ids = DiscoveryCuration.studios.map(\.bangumiPersonID)
        #expect(ids.allSatisfy { $0 > 0 })
        #expect(Set(ids).count == 20)
        for studio in DiscoveryCuration.studios {
            #expect(DiscoveryCuration.studio(personID: studio.bangumiPersonID)?.id == studio.id)
        }
    }

    @Test func bbcodeParagraphsJoinJapaneseSoftWrapsAndStripReferenceLinks() {
        let raw = """
        日本的女性声优，东京都出身，所属大泽事务所。\r
        \r
        東京メディアアカデミー声優ボーカル科（現：東京声優アカデミー）を卒業。\r
        81プロデュース所属後、プロ・フィット養成所を経て\r
        2014年2月よりプロ・フィット所属となる。\r
        2025年6月30日发表与[url=https://bgm.tv/person/41419]柳晃平[/url]结婚
        """
        let paragraphs = BangumiBBCodeCleaner.paragraphs(raw)
        #expect(paragraphs.count == 2)
        #expect(!paragraphs.joined().contains("[url"))
        #expect(paragraphs[0] == "日本的女性声优，东京都出身，所属大泽事务所。")
        #expect(paragraphs[1].contains("柳晃平"))
        #expect(!paragraphs[1].contains("\n"))
        #expect(paragraphs[1].contains("2014年2月よりプロ・フィット所属となる。2025年6月30日"))
    }

    @Test func personDisplayFactsCleanInfoboxAndSkipReferenceLinks() throws {
        let json = """
        {
          "id": 41419,
          "name": "石上静香",
          "summary": "日本的女性声优，东京都出身，所属[url=https://bgm.tv/person/1]大泽事务所[/url]。",
          "infobox": [
            { "key": "生日", "value": "7月14日" },
            { "key": "出生地", "value": "东京都" },
            { "key": "所属", "value": "[url=https://example.com/osawa]大泽事务所[/url]" },
            { "key": "职业", "value": ["声优", "演员"] },
            { "key": "引用来源", "value": "https://bgm.tv/person/41419" },
            { "key": "官方网站", "value": "https://example.com" }
          ]
        }
        """
        let detail = try JSONDecoder().decode(CatalogPersonDetail.self, from: Data(json.utf8))
        let facts = detail.displayFacts
        #expect(facts.map(\.label) == ["生日", "出身", "所属", "职业"])
        #expect(facts[0].value == "7月14日")
        #expect(facts[2].value == "大泽事务所")
        #expect(facts[3].value == "声优 / 演员")
        #expect(!facts.contains { $0.label == "引用来源" || $0.label == "官方网站" })
    }

    @Test func studioFactsExtractFoundedYearAndDeduplicateEditorialIdentityLine() {
        let curated = DiscoveryCuration.studio(id: "kyoani")
        let detail = CatalogPersonDetail(
            id: 2481,
            name: "京都アニメーション",
            summary: "第一段简介。\n\n第二段社史。",
            infobox: [
                CatalogPersonInfoBox(key: "成立时间", value: .string("1985年7月12日"))
            ]
        )
        let facts = StudioProfileFacts.build(detail: detail, curated: curated, fallbackName: "京都动画")
        #expect(facts.foundedYear == "1985")
        #expect(facts.editorialIdentityLine(hasRemoteLogo: true) == "京都动画 · 创立于 1985")
        #expect(facts.editorialIdentityLine(hasRemoteLogo: false) == "Kyoto Animation · 创立于 1985")
        #expect(facts.editorialEyebrowLabel == "ANIMATION STUDIO")
        #expect(facts.cleanedParagraphs == ["第一段简介。", "第二段社史。"])

        // Pure-Latin brand names must not repeat directly underneath a remote wordmark logo.
        let movicDetail = CatalogPersonDetail(id: 310, name: "Movic", summary: "", infobox: [])
        let movicFacts = StudioProfileFacts.build(detail: movicDetail, curated: nil, fallbackName: "Movic")
        #expect(movicFacts.editorialIdentityLine(hasRemoteLogo: true) == nil)
        #expect(movicFacts.editorialEyebrowLabel == "STUDIO & PRODUCER")

        let mappaDetail = CatalogPersonDetail(
            id: 7357,
            name: "MAPPA",
            summary: "",
            infobox: [CatalogPersonInfoBox(key: "成立时间", value: .string("2011年6月14日"))]
        )
        let mappaFacts = StudioProfileFacts.build(detail: mappaDetail, curated: nil, fallbackName: "MAPPA")
        #expect(mappaFacts.editorialIdentityLine(hasRemoteLogo: true) == "创立于 2011")
    }

    @Test func studioWorksViewModeMarksTimelineAsFixedChronologicalOrder() {
        #expect(StudioWorksViewMode.posterGrid.supportsSorting)
        #expect(!StudioWorksViewMode.timeline.supportsSorting)
        #expect(StudioWorksViewMode.timelineOrderCaption == "按年份倒序 · 同年按评分")
    }

    @Test func studioEntryOverridePreservesFallbackImageCandidate() throws {
        let bangumi = try #require(URL(string: "https://lain.bgm.tv/r/600/pic/crt/l/645_prsn.jpg"))
        let tmdb = try #require(URL(string: "https://image.tmdb.org/t/p/w780/aniplex.png"))
        let entry = SubjectStudioEntry(
            id: "person-645",
            personID: 645,
            curatedStudioID: nil,
            name: "Aniplex",
            displayName: "安尼普",
            role: .producer,
            roleLabel: "出品 / 製作",
            imageURL: bangumi
        )
        #expect(entry.logoURLs == [bangumi])
        let overridden = entry.replacingImageURL(tmdb)
        #expect(overridden.imageURL == tmdb)
        #expect(overridden.fallbackImageURL == bangumi)
        #expect(overridden.logoURLs == [tmdb, bangumi])
        let repeated = overridden.replacingImageURL(tmdb)
        #expect(repeated.logoURLs == [tmdb, bangumi])
    }
}
