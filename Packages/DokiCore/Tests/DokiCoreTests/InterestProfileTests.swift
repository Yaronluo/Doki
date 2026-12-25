import Foundation
import Testing
@testable import DokiCore

@Suite("Interest profile")
struct InterestProfileTests {
    private func item(
        id: Int,
        type: Int,
        rate: Int = 0,
        tags: [String] = ["日常", "治愈"],
        audience: Int = 5000,
        title: String? = nil
    ) -> InterestCollectionInput {
        InterestCollectionInput(
            subjectID: "bgm-\(id)",
            title: title ?? "Show \(id)",
            collectionType: type,
            rate: rate,
            tags: tags,
            audience: audience
        )
    }

    @Test("Watching without a score is not a seed; DONE unrated is")
    func seedAffinity() {
        let profile = InterestProfile.compute([
            item(id: 1, type: 3, rate: 0), // watching, unrated
            item(id: 2, type: 2, rate: 0), // done, unrated
            item(id: 3, type: 2, rate: 9), // done, loved
            item(id: 4, type: 2, rate: 3), // done, disliked
        ])
        #expect(profile.seeds.map(\.subjectID) == ["bgm-3", "bgm-2"])
        #expect(profile.seeds.first?.explicitlyLiked == true)
        #expect(profile.seeds.last?.explicitlyLiked == false)
    }

    @Test("Low-rated watching still not a seed; score 6+ watching is")
    func watchingWithScore() {
        let profile = InterestProfile.compute([
            item(id: 1, type: 3, rate: 8, tags: ["奇幻"]),
            item(id: 2, type: 3, rate: 4, tags: ["科幻"]),
        ])
        #expect(profile.seeds.map(\.subjectID) == ["bgm-1"])
        #expect(profile.seeds.first?.explicitlyLiked == true)
    }

    @Test("Cold-audience seeds are dropped")
    func coldSeedDropped() {
        let profile = InterestProfile.compute([
            item(id: 1, type: 2, rate: 9, audience: 50),
            item(id: 2, type: 2, rate: 8, audience: 2000),
        ])
        #expect(profile.seeds.map(\.subjectID) == ["bgm-2"])
    }

    @Test("Liked tags come only from affirmed works")
    func likedTags() {
        let profile = InterestProfile.compute([
            item(id: 1, type: 2, rate: 9, tags: ["日常", "治愈"]),
            item(id: 2, type: 3, rate: 0, tags: ["战斗"]), // watching unrated → not liked
            item(id: 3, type: 1, rate: 0, tags: ["悬疑"]), // wish → not seed/liked
        ])
        #expect(Set(profile.likedTags.map(\.name)).isSubset(of: ["日常", "治愈"]))
        #expect(!profile.likedTags.map(\.name).contains("战斗"))
        #expect(profile.key.contains("bgm-1!"))
    }

    @Test("Taste score prefers overlapping liked tags")
    func tasteScore() {
        let profile = InterestProfile.compute([
            item(id: 1, type: 2, rate: 9, tags: ["日常"]),
            item(id: 2, type: 2, rate: 8, tags: ["日常", "治愈"]),
        ])
        #expect(profile.tasteScore(tags: ["日常", "校园"]) > profile.tasteScore(tags: ["战斗"]))
    }

    @Test("Interest tags drop year and format noise from full Bangumi lists")
    func interestTagsFilter() {
        let tags = InterestProfile.interestTags(from: [
            "日常", "2024年4月", "TV", "京都动画", "治愈", "漫画改", "日本"
        ])
        #expect(tags.contains("日常"))
        #expect(tags.contains("治愈"))
        #expect(!tags.contains("TV"))
        #expect(!tags.contains("漫画改"))
        #expect(!tags.contains("2024年4月"))
        let search = InterestProfile.interestTags(from: [
            "日常", "漫画改", "TV"
        ], allowSource: true)
        #expect(search.contains("漫画改"))
        #expect(!search.contains("TV"))
    }

    @Test("Liked tags exclude source tags even when search tags keep them")
    func likedTagsDropSource() {
        let profile = InterestProfile.compute([
            item(id: 1, type: 2, rate: 9, tags: ["日常", "漫画改"]),
            item(id: 2, type: 2, rate: 8, tags: ["治愈", "漫画改"]),
            item(id: 3, type: 2, rate: 8, tags: ["校园", "漫画改"]),
        ])
        #expect(!profile.likedTags.map(\.name).contains("漫画改"))
        #expect(Set(profile.likedTags.map(\.name)).isSubset(of: ["日常", "治愈", "校园"]))
    }

    @Test("Watching tags soft-boost taste without becoming seeds")
    func watchingSoftTags() {
        let profile = InterestProfile.compute([
            item(id: 1, type: 2, rate: 9, tags: ["日常"]),
            item(id: 2, type: 3, rate: 0, tags: ["战斗"]),
        ])
        #expect(profile.seeds.map(\.subjectID) == ["bgm-1"])
        #expect(profile.watchingTags.map(\.name).contains("战斗"))
        #expect(profile.softTasteScore(tags: ["战斗"]) > profile.tasteScore(tags: ["战斗"]))
    }

    @Test("Change-taste picks neighbors away from top liked tags")
    func changeTasteNeighbors() {
        let profile = InterestProfile.compute([
            item(id: 1, type: 2, rate: 9, tags: ["日常", "治愈"]),
            item(id: 2, type: 2, rate: 8, tags: ["日常"]),
            item(id: 3, type: 3, rate: 0, tags: ["战斗", "奇幻"]),
        ])
        let change = profile.changeTasteTags
        #expect(!change.isEmpty)
        let topLiked = Set(profile.likedTags.prefix(3).map(\.name))
        #expect(Set(change).isDisjoint(with: topLiked) || change.contains(where: { !topLiked.contains($0) }))
    }

    @Test("Disliked tags penalize matches, avoid top liked bans, and filter change-taste")
    func dislikedAndWeightedTaste() {
        let profile = InterestProfile.compute([
            item(id: 1, type: 2, rate: 9, tags: ["日常", "治愈"]),
            item(id: 2, type: 5, rate: 3, tags: ["机战", "后宫"]),
            item(id: 3, type: 2, rate: 4, tags: ["日常", "后宫"]),
        ])
        #expect(profile.dislikedTags.map(\.name).contains("后宫"))
        #expect(!profile.dislikedTags.map(\.name).contains("日常"))
        #expect(!profile.changeTasteTags.contains("后宫"))

        let pureGood = [CatalogSubject.Tag(name: "日常", count: 500), CatalogSubject.Tag(name: "治愈", count: 400)]
        let mixedBad = [CatalogSubject.Tag(name: "日常", count: 500), CatalogSubject.Tag(name: "后宫", count: 500)]
        let trollTag = [CatalogSubject.Tag(name: "战斗", count: 1000), CatalogSubject.Tag(name: "日常", count: 20)]
        #expect(profile.tasteMatchScore(tags: pureGood) > profile.tasteMatchScore(tags: mixedBad))
        #expect(profile.tasteMatchScore(tags: trollTag) == 0)
    }

    @Test("Seeds collapse sequels in the same series")
    func seedSeriesDedupe() {
        let profile = InterestProfile.compute([
            item(id: 10, type: 2, rate: 9, tags: ["奇幻"], audience: 9000, title: "葬送的芙莉莲"),
            item(id: 11, type: 2, rate: 9, tags: ["奇幻"], audience: 5000, title: "葬送的芙莉莲 第二季"),
            item(id: 12, type: 2, rate: 8, tags: ["恋爱"], audience: 6000, title: "你的名字。"),
        ])
        #expect(profile.seeds.map(\.subjectID) == ["bgm-10", "bgm-12"])
    }
}
