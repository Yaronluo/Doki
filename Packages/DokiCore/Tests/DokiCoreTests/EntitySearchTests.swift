import Foundation
import Testing
@testable import DokiCore

@Suite("EntitySearch")
struct EntitySearchTests {
    @Test func localCuratedMatchesFindStudioNicknamesAndCreators() {
        let kyoani = EntitySearchMatcher.localCuratedMatches(for: "京阿尼", scope: .all)
        #expect(kyoani.first?.curatedStudioID == "kyoani")
        #expect(kyoani.first?.kind == .studio)
        #expect(kyoani.first?.matchStrength == 3)

        let prefixStudio = EntitySearchMatcher.localCuratedMatches(for: "京都", scope: .studios)
        #expect(prefixStudio.first?.curatedStudioID == "kyoani")
        #expect(prefixStudio.first?.matchStrength == 2)

        let seiyu = EntitySearchMatcher.localCuratedMatches(for: "花泽", scope: .voiceActors)
        #expect(seiyu.first?.bangumiID == 4765)
        #expect(seiyu.first?.kind == .voiceActor)
        #expect(EntitySearchMatcher.localCuratedMatches(for: "花泽", scope: .staff).isEmpty)

        let director = EntitySearchMatcher.localCuratedMatches(for: "新海诚", scope: .staff)
        #expect(director.first?.bangumiID == 2064)
        #expect(director.first?.kind == .staff)
        #expect(EntitySearchMatcher.localCuratedMatches(for: "新海诚", scope: .voiceActors).isEmpty)
    }

    @Test func personClassificationSeparatesStudiosVoiceActorsAndDualCareerStaff() {
        let studioItem = CatalogPersonSearchItem(
            id: 2481,
            name: "京都アニメーション",
            name_cn: "京都动画",
            type: 2,
            career: ["producer"],
            short_summary: "日本动画制作公司",
            stat: .init(collects: 4500)
        )
        let studioResult = EntitySearchMatcher.makeResult(from: studioItem, query: "京都动画")
        #expect(studioResult.kind == .studio)
        #expect(studioResult.curatedStudioID == "kyoani")
        #expect(studioResult.displayName == "京都动画")
        #expect(studioResult.originalName == "京都アニメーション")
        #expect(studioResult.matches(scope: .studios))
        #expect(!studioResult.matches(scope: .voiceActors))
        #expect(!studioResult.matches(scope: .staff))

        let dualCareerItem = CatalogPersonSearchItem(
            id: 3977,
            name: "津田健次郎",
            type: 1,
            career: ["seiyu", "director", "actor"],
            stat: .init(collects: 2100)
        )
        let dualResult = EntitySearchMatcher.makeResult(from: dualCareerItem, query: "津田")
        #expect(dualResult.kind == .voiceActor)
        #expect(dualResult.matches(scope: .voiceActors))
        #expect(dualResult.matches(scope: .staff))
        #expect(!dualResult.matches(scope: .studios))
    }

    @Test func characterResultUsesChineseNameAndInfoboxFallback() {
        let fromArchive = CatalogCharacterSearchItem(
            id: 9001,
            name: "フリーレン",
            name_cn: "芙莉莲",
            type: 1,
            summary: "[b]精灵魔法使[/b]",
            stat: .init(collects: 5000)
        )
        let r1 = EntitySearchMatcher.makeResult(from: fromArchive, query: "芙莉莲")
        #expect(r1.kind == .character)
        #expect(r1.displayName == "芙莉莲")
        #expect(r1.originalName == "フリーレン")
        #expect(r1.summary == "精灵魔法使")
        #expect(r1.matchStrength == 3)

        let fromOfficial = CatalogCharacterSearchItem(
            id: 9002,
            name: "平沢唯",
            name_cn: nil,
            type: 1,
            infobox: [.init(key: "简体中文名", value: .string("平泽唯"))]
        )
        let r2 = EntitySearchMatcher.makeResult(from: fromOfficial, query: "平泽唯")
        #expect(r2.displayName == "平泽唯")
        #expect(r2.originalName == "平沢唯")
    }

    @Test func mergeDeduplicatesCuratedAndRemoteStudio() {
        let local = EntitySearchMatcher.localCuratedMatches(for: "京都动画", scope: .all)
        let remoteItem = CatalogPersonSearchItem(
            id: 2481,
            name: "京都アニメーション",
            name_cn: "京都动画",
            type: 2,
            career: ["producer"],
            short_summary: "日本京都府宇治市的动画制作公司。",
            stat: .init(collects: 12000)
        )
        let remote = [EntitySearchMatcher.makeResult(from: remoteItem, query: "京都动画")]
        let merged = EntitySearchMatcher.merge(local: local, remote: remote, scope: .all)
        #expect(merged.count == 1)
        #expect(merged[0].curatedStudioID == "kyoani")
        #expect(merged[0].collects == 12000)
        #expect(merged[0].originalName == "Kyoto Animation")
    }

    @Test func spotlightPromotionTriggersOnStrongEntityMatchAndRespectsExactAnimeTitle() {
        let studio = EntitySearchMatcher.localCuratedMatches(for: "京都动画", scope: .all)
        let demo = DemoLibrary()
        #expect(EntitySearchMatcher.shouldPromoteEntities(entities: studio, subjects: demo.subjects, query: "京都动画"))

        let weakEntity = [SearchEntityResult(
            id: "person-999",
            kind: .staff,
            bangumiID: 999,
            displayName: "某工作人员",
            subtitle: "制作人员",
            collects: 10,
            matchStrength: 1
        )]
        #expect(!EntitySearchMatcher.shouldPromoteEntities(entities: weakEntity, subjects: demo.subjects, query: demo.subjects[0].title))
    }

    @Test func demoLibrarySearchEntitiesCoversAllScopes() {
        let demo = DemoLibrary()
        #expect(demo.searchEntities("京都", scope: .studios).contains { $0.curatedStudioID == "kyoani" })
        #expect(demo.searchEntities("花泽香菜", scope: .voiceActors).contains { $0.bangumiID == 4765 })
        #expect(demo.searchEntities("新海诚", scope: .staff).contains { $0.bangumiID == 2064 })
        #expect(demo.searchEntities("芙莉莲", scope: .characters).contains { $0.bangumiID == 80452 })
        #expect(demo.searchEntities("芙莉莲", scope: .all).contains { $0.kind == .character })
    }

    @Test func characterAndPersonPagesTolerateEmptyArrayImagesAndMalformedSiblings() throws {
        let json = """
        {
          "total": 2,
          "data": [
            {
              "id": 86246,
              "name": "フリーレン",
              "type": 1,
              "images": [],
              "infobox": [{"key": "简体中文名", "value": "芙莉莲"}],
              "stat": {"collects": 1063, "comments": 175}
            },
            {
              "broken": true
            }
          ]
        }
        """
        let page = try JSONDecoder().decode(CatalogCharacterSearchPage.self, from: Data(json.utf8))
        #expect(page.total == 2)
        #expect(page.data.count == 1)
        #expect(page.data[0].id == 86246)
        #expect(page.data[0].resolvedChineseName == "芙莉莲")
        #expect(page.data[0].images == nil)
    }

    @Test func allCuratedStudiosProvideVerifiedLogosAndFeaturedEntitiesRotate() {
        for studio in DiscoveryCuration.studios {
            let url = CuratedStudioLogo.url(for: studio.id)
            #expect(url != nil, "Missing curated logo for \(studio.id)")
            #expect(url?.host == "image.tmdb.org")
        }

        let day1 = Date(timeIntervalSince1970: 1_760_000_000)
        let day2 = day1.addingTimeInterval(86_400)
        let batchA = EntitySearchMatcher.featuredIdleEntities(studioLimit: 6, creatorLimit: 6, at: day1, rotationSeed: 0)
        let batchB = EntitySearchMatcher.featuredIdleEntities(studioLimit: 6, creatorLimit: 6, at: day2, rotationSeed: 0)
        let batchShuffled = EntitySearchMatcher.featuredIdleEntities(studioLimit: 6, creatorLimit: 6, at: day1, rotationSeed: 1)

        #expect(batchA.count == 12)
        #expect(batchA.map(\.id) != batchB.map(\.id))
        #expect(batchA.map(\.id) != batchShuffled.map(\.id))
        #expect(batchA.filter(\.isStudio).allSatisfy { $0.imageURL != nil })
        #expect(batchA.allSatisfy { $0.imageURL != nil })
    }

    @Test func featuredIdleEntitiesSkipActiveEntriesWithoutArtwork() {
        let missingCreator = SearchEntityResult(
            id: "person-99901",
            kind: .staff,
            bangumiID: 99901,
            displayName: "无图监督",
            subtitle: "监督 · 热播参演",
            imageURL: nil
        )
        let validCreator = SearchEntityResult(
            id: "person-99902",
            kind: .staff,
            bangumiID: 99902,
            displayName: "有图监督",
            subtitle: "监督 · 热播参演",
            imageURL: URL(string: "https://lain.bgm.tv/pic/crt/l/valid.jpg")
        )
        let missingStudio = SearchEntityResult(
            id: "person-88801",
            kind: .studio,
            bangumiID: 88801,
            displayName: "无标出版社",
            subtitle: "本季热播厂牌",
            imageURL: nil
        )
        let featured = EntitySearchMatcher.featuredIdleEntities(
            studioLimit: 6,
            creatorLimit: 6,
            at: Date(timeIntervalSince1970: 1_760_000_000),
            rotationSeed: 0,
            activeStudios: [missingStudio],
            activeCreators: [missingCreator, validCreator]
        )
        #expect(!featured.contains { $0.id == missingCreator.id })
        #expect(!featured.contains { $0.id == missingStudio.id })
        #expect(featured.contains { $0.id == validCreator.id })
        #expect(featured.allSatisfy { $0.imageURL != nil })
    }

    @Test func entityMonogramFormatsCJKAndLatinNames() {
        let cjk = SearchEntityResult(id: "p-1", kind: .staff, bangumiID: 1, displayName: "反田誠二", subtitle: "监督")
        let kana = SearchEntityResult(id: "p-2", kind: .staff, bangumiID: 2, displayName: "ヨルシカ", subtitle: "音乐")
        let latinTwo = SearchEntityResult(id: "p-3", kind: .staff, bangumiID: 3, displayName: "Yoko Kanno", subtitle: "音乐")
        let latinOne = SearchEntityResult(id: "p-4", kind: .voiceActor, bangumiID: 4, displayName: "Aimer", subtitle: "歌手")
        let empty = SearchEntityResult(id: "p-5", kind: .staff, bangumiID: 5, displayName: "   ", subtitle: "")
        #expect(cjk.monogram == "反")
        #expect(kana.monogram == "ヨ")
        #expect(latinTwo.monogram == "YK")
        #expect(latinOne.monogram == "AI")
        #expect(empty.monogram == "?")
    }

    @Test func japaneseKanjiQueryVariantCoversCommonVoiceActors() {
        #expect(SubjectSearch.japaneseKanjiQueryVariant(for: "高桥李依") == "高橋李依")
        #expect(SubjectSearch.japaneseKanjiQueryVariant(for: "早见沙织") == "早見沙織")
        #expect(SubjectSearch.japaneseKanjiQueryVariant(for: "丰崎爱生") == "豊崎愛生")
        #expect(SubjectSearch.japaneseKanjiQueryVariant(for: "松冈祯丞") == "松岡禎丞")
        #expect(SubjectSearch.japaneseKanjiQueryVariant(for: "花泽香菜") == "花澤香菜")
        #expect(SubjectSearch.japaneseKanjiQueryVariant(for: "MAPPA") == nil)
    }

    @Test func searchPromptsStayConsistentAcrossPlatforms() {
        #expect(SearchScope.searchPrompt == "搜索番剧、声优、制作人员、厂牌或角色")
        #expect(SearchScope.aiSearchPrompt == "AI 聚合搜索已开启 · 外号、中文名、描述")
    }
}
