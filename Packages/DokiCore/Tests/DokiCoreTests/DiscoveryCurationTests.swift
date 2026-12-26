import Foundation
import Testing
@testable import DokiCore

@Suite("Discovery curation engine")
struct DiscoveryCurationTests {
    private func makeSubject(
        id: Int,
        title: String? = nil,
        rating: Double? = 8.2,
        totalEpisodes: Int = 12,
        airDate: String = "2026-10-05",
        genres: [String] = ["奇幻"],
        watching: Int = 500,
        broadcastTime: String = "23:00",
        posterURL: String? = nil
    ) -> Subject {
        var subject = Subject(
            id: "bgm-\(id)",
            bgmSubjectId: id,
            title: title ?? "测试番剧 \(id)",
            originalTitle: "Test Anime \(id)",
            tagline: "\(airDate) · TV",
            synopsis: "自造简介 \(id)",
            year: Int(airDate.prefix(4)) ?? 2026,
            season: "TV",
            genres: genres,
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "FB7299",
            rating: rating,
            totalEpisodes: totalEpisodes,
            weekday: 6,
            broadcastTime: broadcastTime,
            followState: .planned,
            updateState: .scheduled,
            isSeasonPick: true,
            posterURL: posterURL.flatMap(URL.init(string:)) ?? URL(string: "https://lain.bgm.tv/pic/cover/l/test/\(id).jpg"),
            cardPosterURL: posterURL.flatMap(URL.init(string:)) ?? URL(string: "https://lain.bgm.tv/r/600/pic/cover/l/test/\(id).jpg"),
            airDate: airDate
        )
        subject.statistics = SubjectStatistics(
            rank: id,
            ratingCount: 1200,
            distribution: [:],
            watching: watching,
            wish: 300,
            collected: 900
        )
        return subject
    }

    @Test("Featured collections keep a daily context, scenario stride, and visible capsule")
    func editorialCollectionsRotation() {
        let all = DiscoveryCuration.allCollections()
        #expect(all.count >= 22)

        let formatter = ISO8601DateFormatter()
        let calendar = DiscoveryPolicy.calendar
        let start = formatter.date(from: "2026-11-20T12:00:00+08:00")!
        var previousRow: [String]?
        var previousEditorials: Set<String>?

        for offset in 0..<21 {
            let date = calendar.date(byAdding: .day, value: offset, to: start)!
            let row = DiscoveryCuration.featuredCollections(at: date, limit: 6)
            #expect(row.count == 6)
            #expect(Set(row.map(\.id)).count == 6)
            #expect(row == DiscoveryCuration.featuredCollections(at: date, limit: 6))

            let weekday = calendar.component(.weekday, from: date)
            let month = calendar.component(.month, from: date)
            if [1, 6, 7].contains(weekday) {
                #expect(row[0].id == "weekend-binge-12")
            } else if (3...5).contains(month) {
                #expect(row[0].id == "spring-campus")
            } else if (6...8).contains(month) {
                #expect(row[0].id == "summer-adventure")
            } else if (9...11).contains(month) {
                #expect(row[0].id == "autumn-drama")
            } else {
                #expect(row[0].id == "winter-warmth")
            }

            let capsules = all.filter(\.isDecadeCapsule)
            let day = DiscoveryPolicy.dayIndex(date)
            #expect(row[2].id == capsules[day % capsules.count].id)

            let editorials = [row[1], row[3], row[4], row[5]]
            #expect(editorials.allSatisfy { item in
                !item.isDecadeCapsule && item.preferredSeasons.isEmpty && item.id != row[0].id
            })
            let pool = all.filter { !$0.isDecadeCapsule && $0.preferredSeasons.isEmpty && $0.id != row[0].id }
            let indexes = editorials.map { item in pool.firstIndex { $0.id == item.id }! }
            #expect(indexes[1] == (indexes[0] + 5) % pool.count)
            #expect(indexes[2] == (indexes[0] + 10) % pool.count)
            #expect(indexes[3] == (indexes[0] + 15) % pool.count)

            let ids = row.map(\.id)
            let editorialIDs = Set(editorials.map(\.id))
            if let previousRow, let previousEditorials {
                #expect(ids != previousRow)
                #expect(editorialIDs != previousEditorials)
            }
            previousRow = ids
            previousEditorials = editorialIDs

            let trio = DiscoveryCuration.featuredCollections(at: date, limit: 3)
            #expect(trio.map(\.id) == [row[0].id, row[1].id, row[2].id])
        }

        let friday = formatter.date(from: "2026-11-27T12:00:00+08:00")!
        let saturday = formatter.date(from: "2026-11-28T12:00:00+08:00")!
        let sunday = formatter.date(from: "2026-11-29T12:00:00+08:00")!
        #expect(DiscoveryCuration.featuredCollections(at: friday, limit: 6).map(\.id) !=
                DiscoveryCuration.featuredCollections(at: saturday, limit: 6).map(\.id))
        #expect(DiscoveryCuration.featuredCollections(at: sunday, limit: 6).map(\.id) == [
            "weekend-binge-12", "scifi-odyssey", "capsule-2023",
            "mecha-steel", "light-novel-adaptations", "food-hearth"
        ])
        #expect(DiscoveryCuration.featuredCollections(at: saturday, limit: 0).isEmpty)
        #expect(DiscoveryCuration.featuredCollections(at: saturday, limit: 1).map(\.id) == ["weekend-binge-12"])

        let noon = formatter.date(from: "2026-11-29T12:00:00+08:00")!
        let beforeMidnight = formatter.date(from: "2026-11-28T23:30:00+08:00")!
        let afterMidnight = formatter.date(from: "2026-11-29T00:30:00+08:00")!
        #expect(DiscoveryPolicy.dayIndex(afterMidnight) == DiscoveryPolicy.dayIndex(beforeMidnight) + 1)
        #expect(DiscoveryPolicy.dayIndex(noon) == DiscoveryPolicy.dayIndex(afterMidnight))
        #expect(DiscoveryPolicy.week(noon) == (DiscoveryPolicy.dayIndex(noon) + 3) / 7)
    }

    @Test("20 studios, 8 rankings, 20 genres, and 12 verified creators are well-formed")
    func catalogsMetadata() throws {
        let all = DiscoveryCuration.allCollections()
        #expect(all.count == 38)
        #expect(Set(all.map(\.id)).count == 38)
        #expect(DiscoveryCuration.collection(id: "manga-adaptations")?.query.filter.meta_tags == ["漫画改"])
        #expect(DiscoveryCuration.collection(id: "ova-selections")?.query.filter.meta_tags == ["OVA"])
        #expect(DiscoveryCuration.collection(id: "food-hearth")?.query.filter.meta_tags == ["美食"])
        let shortGems = try #require(DiscoveryCuration.collection(id: "three-episode-gems"))
        #expect(shortGems.minEpisodes == 2)
        #expect(shortGems.maxEpisodes == 6)
        #expect(shortGems.excludesMovies)
        #expect(DiscoveryCuration.collection(id: "aftertaste")?.minimumTagCount == 200)
        #expect(DiscoveryCuration.collection(id: "ghost-stories")?.minimumTagCount == 60)

        #expect(DiscoveryCuration.studios.count == 20)
        #expect(Set(DiscoveryCuration.studios.map(\.id)).count == 20)
        #expect(DiscoveryCuration.studio(id: "ghibli")?.bangumiTag == "吉卜力")
        #expect(DiscoveryCuration.studio(id: "production-ig")?.bangumiTag == "Production.I.G")
        #expect(DiscoveryCuration.studio(id: "comixwave")?.bangumiTag == "CoMixWave")
        #expect(DiscoveryCuration.studio(id: "whitefox")?.bangumiTag == "WHITEFOX")
        #expect(DiscoveryCuration.studio(id: "davidproduction")?.bangumiTag == "DavidProduction")

        #expect(DiscoveryCuration.rankings.count == 8)
        let longForm = try #require(DiscoveryCuration.ranking(id: "long-form"))
        #expect(longForm.minEpisodes == 26)
        #expect(longForm.query().sort == "rank")
        let shortRank = try #require(DiscoveryCuration.ranking(id: "short-complete"))
        #expect(shortRank.maxEpisodes == 13)
        #expect(shortRank.excludesMovies)
        #expect(shortRank.needsWiderScan)
        let hidden = try #require(DiscoveryCuration.ranking(id: "hidden-acclaim"))
        #expect(hidden.query().sort == "score")
        #expect(hidden.query().filter.rating_count == [">=300", "<2500"])
        #expect(DiscoveryCuration.ranking(id: "past-year")?.query().filter.air_date?.count == 2)

        #expect(DiscoveryCuration.genres.count == 20)
        #expect(DiscoveryCuration.genres.allSatisfy { $0.blurb.count == 4 })
        #expect(DiscoveryCuration.genres.contains { $0.id == "isekai" && $0.tag == "异世界" })
        #expect(DiscoveryCuration.creators.count == 12)
        #expect(DiscoveryCuration.creators.allSatisfy { $0.personID > 0 && ($0.defaultAvatarURL?.hasPrefix("https://") ?? false) })

        let kyoani = DiscoveryCuration.studio(id: "kyoani")!
        let scoreQuery = kyoani.query(sort: .score)
        #expect(scoreQuery.sort == "rank")
        #expect(scoreQuery.filter.tag == ["京阿尼"])
        #expect(kyoani.query(sort: .latest).sort == "heat")
        #expect(kyoani.query(sort: .latest).filter.rating == nil)
        #expect(kyoani.query(sort: .latest).filter.rating_count == nil)
        #expect(kyoani.query(sort: .heat).sort == "heat")

        let recentFive = DiscoveryCuration.ranking(id: "recent-five-years")!.query()
        #expect(recentFive.sort == "rank")
        #expect((recentFive.filter.air_date ?? []).count == 2)
    }

    @Test("Plan A Hero lineup anchors Trending #1 first, avoids duplicates, and emits curation badges")
    func planAHeroLineup() {
        let p1 = makeSubject(id: 1, title: "热播榜首")
        let p2 = makeSubject(id: 2, title: "热播第二")
        let p3 = makeSubject(id: 3, title: "热播第三")
        let dh = makeSubject(id: 10, title: "黑马作品", rating: 8.5)
        let personal = makeSubject(id: 20, title: "合拍作品", rating: 8.1)
        let season = makeSubject(id: 30, title: "本季新番", rating: 7.9)

        let lineup = DiscoveryCuration.buildHeroLineup(
            popular: [p1, p2, p3],
            darkHorses: [dh, p1],
            seasonPicks: [season, p2],
            personalPicks: [personal, p1],
            limit: 6
        )

        #expect(lineup.count == 6)
        #expect(lineup[0].subject.id == "bgm-1")
        #expect(lineup[0].badge == "全站热播 #1")
        #expect(Set(lineup.map(\.subject.id)).count == 6)
        #expect(lineup.contains { $0.subject.id == "bgm-20" && $0.badge.contains("合拍") })
        #expect(lineup.contains { $0.subject.id == "bgm-10" && $0.badge.contains("黑马") })
    }

    @Test("Collection preview entries keep TV/NSFW/episode rules and cap the card slice")
    func collectionPreviewEntriesFilter() throws {
        func raw(_ id: Int, type: Int = 2, nsfw: Bool = false, eps: Int? = 12) throws -> CatalogSubject {
            var json: [String: Any] = ["id": id, "type": type, "nsfw": nsfw, "name": "P \(id)"]
            if let eps { json["eps"] = eps; json["total_episodes"] = eps }
            return try JSONDecoder().decode(CatalogSubject.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let entries = try [
            raw(1),
            raw(2, nsfw: true),
            raw(3, type: 1),
            raw(4, eps: 50),
            raw(5, eps: nil),
            raw(6)
        ]

        let weekend = try #require(DiscoveryCuration.collection(id: "weekend-binge-12"))
        #expect(DiscoveryCuration.previewEntries(entries, for: weekend).map(\.id) == [1, 6])

        // Collections without an episode ceiling keep every valid TV entry.
        let hiddenGems = try #require(DiscoveryCuration.collection(id: "hidden-gems"))
        #expect(DiscoveryCuration.previewEntries(entries, for: hiddenGems).map(\.id) == [1, 4, 5, 6])
        #expect(DiscoveryCuration.previewEntries(entries, for: hiddenGems, limit: 2).map(\.id) == [1, 4])

        func tagged(_ id: Int, eps: Int, platform: String, tags: [[String: Any]]) throws -> CatalogSubject {
            let json: [String: Any] = [
                "id": id, "type": 2, "nsfw": false, "name": "T \(id)",
                "platform": platform, "eps": eps, "total_episodes": eps, "tags": tags
            ]
            return try JSONDecoder().decode(CatalogSubject.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let shaped = try [
            tagged(10, eps: 4, platform: "OVA", tags: [["name": "致郁", "count": 500]]),
            tagged(11, eps: 1, platform: "剧场版", tags: [["name": "剧场版", "count": 80]]),
            tagged(12, eps: 1, platform: "TV", tags: []),
            tagged(13, eps: 26, platform: "TV", tags: [["name": "恐怖", "count": 40]]),
            tagged(14, eps: 12, platform: "TV", tags: [["name": "恐怖", "count": 90], ["name": "致郁", "count": 20]])
        ]
        let gems = try #require(DiscoveryCuration.collection(id: "three-episode-gems"))
        #expect(DiscoveryCuration.previewEntries(shaped, for: gems).map(\.id) == [10])
        let aftertaste = try #require(DiscoveryCuration.collection(id: "aftertaste"))
        #expect(DiscoveryCuration.previewEntries(shaped, for: aftertaste).map(\.id) == [10])
        let horror = try #require(DiscoveryCuration.collection(id: "ghost-stories"))
        #expect(DiscoveryCuration.previewEntries(shaped, for: horror).map(\.id) == [14])

        let longForm = try #require(DiscoveryCuration.ranking(id: "long-form"))
        #expect(DiscoveryCuration.rankingEntries(shaped, for: longForm).map(\.id) == [13])
        let shortRank = try #require(DiscoveryCuration.ranking(id: "short-complete"))
        #expect(DiscoveryCuration.rankingEntries(shaped, for: shortRank).map(\.id) == [10, 12, 14])
    }

    @Test("Dark horse filter excludes popular/hero items and respects 6-month window and score floor")
    func darkHorseFiltering() throws {
        let now = ISO8601DateFormatter().date(from: "2026-11-22T12:00:00+08:00")!
        func raw(_ id: Int, date: String, score: Double, votes: Int) throws -> CatalogSubject {
            let json: [String: Any] = [
                "id": id, "type": 2, "nsfw": false, "name": "DH \(id)",
                "date": date, "rating": ["score": score, "total": votes]
            ]
            return try JSONDecoder().decode(CatalogSubject.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let candidates = try [
            raw(1, date: "2026-10-05", score: 8.4, votes: 800), // excluded
            raw(2, date: "2026-10-10", score: 8.1, votes: 300), // valid
            raw(3, date: "2025-01-01", score: 8.8, votes: 1200), // too old
            raw(4, date: "2026-11-01", score: 6.9, votes: 500), // score < 7.4
            raw(5, date: "2026-10-20", score: 7.7, votes: 50) // votes < 150
        ]
        let filtered = DiscoveryCuration.filterDarkHorses(candidates, excluding: ["bgm-1"], at: now)
        #expect(filtered.map(\.id) == [2])
    }

    @Test("Wish alerts classify airing-now, completed short binge, and high-rated short series")
    func wishAlertsClassification() {
        let now = ISO8601DateFormatter().date(from: "2026-11-22T12:00:00+08:00")!
        let airing = makeSubject(id: 1, rating: 7.5, totalEpisodes: 12, airDate: "2026-10-12")
        let completed = makeSubject(id: 2, rating: 7.6, totalEpisodes: 12, airDate: "2024-04-01")
        let shortHigh = makeSubject(id: 3, rating: 8.4, totalEpisodes: 12, airDate: "")
        let longOld = makeSubject(id: 4, rating: 8.0, totalEpisodes: 64, airDate: "2020-01-01")

        let alerts = DiscoveryCuration.buildWishAlerts(
            wishSubjects: [longOld, shortHigh, completed, airing],
            todayCalendarIDs: ["bgm-1"],
            seasonStart: "2026-10-01",
            at: now
        )
        #expect(alerts.map(\.subject.id) == ["bgm-1", "bgm-2", "bgm-3"])
        #expect(alerts[0].kind == .airingThisSeason)
        #expect(alerts[1].kind == .completedReady)
        #expect(alerts[1].badge.contains("全 12 话"))
        #expect(alerts[2].kind == .highRatedShort)
    }

    @Test("Schedule strip prioritizes followed shows and marks next airing item")
    func scheduleStripSortingAndNextHighlight() {
        // 2026-11-22 20:00 UTC+8 (Sunday = weekday 1, Monday = weekday 2)
        let now = ISO8601DateFormatter().date(from: "2026-11-22T20:00:00+08:00")!
        let airedEarlier = makeSubject(id: 1, title: "早播完")
        let nextTonight = makeSubject(id: 2, title: "下一部")
        let tomorrowShow = makeSubject(id: 3, title: "明晚播")
        let unfollowed = makeSubject(id: 4, title: "未追")

        let result = DiscoveryCuration.buildScheduleItems(
            days: [1: [airedEarlier, nextTonight, unfollowed], 2: [tomorrowShow]],
            followedIDs: ["bgm-1", "bgm-2", "bgm-3"],
            times: ["bgm-1": "18:00", "bgm-2": "22:30", "bgm-3": "21:00", "bgm-4": "19:00"],
            now: now
        )
        #expect(result.isPersonal)
        #expect(result.items.map(\.subject.id) == ["bgm-1", "bgm-2", "bgm-3"])
        #expect(result.items[0].statusLabel == "今日已播")
        #expect(result.items[1].isNext)
        #expect(result.items[1].statusLabel == "下一部将播")
        #expect(result.items[2].dayLabel == "明天")
    }

    @Test("Schedule strip avoids duplicate badges, false followed labels, and false next highlight for untimed items")
    func scheduleStripUntimedAndPostMidnightBehavior() {
        // 2026-12-26 21:48 UTC+8 (Saturday = Apple weekday 7)
        let now = ISO8601DateFormatter().date(from: "2026-12-26T21:48:00+08:00")!
        let earlyAired = makeSubject(id: 11, title: "梦境世界", broadcastTime: "时间未公布")
        let postMidnight = makeSubject(id: 12, title: "深夜新番", broadcastTime: "时间未公布")
        let untimed = makeSubject(id: 13, title: "名侦探柯南", broadcastTime: "时间未公布")

        // Case 1: Only aired + untimed public shows -> no false isNext highlight, no "今日在追", single badge on untimed.
        let noUpcoming = DiscoveryCuration.buildScheduleItems(
            days: [7: [earlyAired, untimed]],
            followedIDs: [],
            times: ["bgm-11": "01:00"],
            sortMinutes: ["bgm-11": 60],
            now: now
        )
        #expect(!noUpcoming.isPersonal)
        #expect(noUpcoming.items.count == 2)
        #expect(noUpcoming.items[0].timeLabel == "01:00")
        #expect(noUpcoming.items[0].hasDistinctTimeBadge)
        #expect(noUpcoming.items[0].statusLabel == "今日已播")
        #expect(!noUpcoming.items[0].isNext)

        #expect(noUpcoming.items[1].timeLabel.isEmpty)
        #expect(!noUpcoming.items[1].hasDistinctTimeBadge)
        #expect(noUpcoming.items[1].statusLabel == "今日更新")
        #expect(!noUpcoming.items[1].isNext)
        #expect(!noUpcoming.items[1].isFollowed)

        // Case 2: Post-midnight show ("周日 01:00" with sortMinutes 1500) is upcoming next-up, not aired.
        let withMidnight = DiscoveryCuration.buildScheduleItems(
            days: [7: [earlyAired, postMidnight, untimed]],
            followedIDs: [],
            times: ["bgm-11": "01:00", "bgm-12": "周日 01:00"],
            sortMinutes: ["bgm-11": 60, "bgm-12": 1500],
            now: now
        )
        #expect(withMidnight.items[1].subject.id == "bgm-12")
        #expect(withMidnight.items[1].timeLabel == "周日 01:00")
        #expect(withMidnight.items[1].hasDistinctTimeBadge)
        #expect(withMidnight.items[1].isNext)
        #expect(withMidnight.items[1].statusLabel == "下一部将播")

        // Case 3: Untimed followed show gets honest "在追 · 今日更新" single badge without false next-up highlight.
        let followedUntimed = DiscoveryCuration.buildScheduleItems(
            days: [7: [untimed]],
            followedIDs: ["bgm-13"],
            times: [:],
            now: now
        )
        #expect(followedUntimed.isPersonal)
        #expect(followedUntimed.items[0].timeLabel.isEmpty)
        #expect(!followedUntimed.items[0].hasDistinctTimeBadge)
        #expect(followedUntimed.items[0].statusLabel == "在追 · 今日更新")
        #expect(!followedUntimed.items[0].isNext)
    }

    @Test("Genre poster extraction reuses loaded subjects without duplicates")
    func genrePosterExtraction() {
        let a = makeSubject(id: 1, genres: ["奇幻", "冒险"])
        let b = makeSubject(id: 2, genres: ["奇幻"])
        let c = makeSubject(id: 3, genres: ["科幻"])
        let urls = DiscoveryCuration.genrePosterURLs(for: "奇幻", from: [a, a, b, c])
        #expect(urls.count == 2)
    }

    @Test("Section layout persistence toggles and resets cleanly")
    func sectionLayoutToggleAndReset() throws {
        var layout = DiscoverySectionLayout()
        #expect(layout.isVisible(.studios))
        layout.setVisible(.studios, false)
        #expect(!layout.isVisible(.studios))

        let encoded = try JSONEncoder().encode(layout)
        let decoded = try JSONDecoder().decode(DiscoverySectionLayout.self, from: encoded)
        #expect(!decoded.isVisible(.studios))
        #expect(decoded.isVisible(.rankings))

        var reset = decoded
        reset.reset()
        #expect(reset.isVisible(.studios))
    }

    @Test("Random mystery box prefers unseen titles and builds informative reason")
    func randomMysteryBox() {
        let a = makeSubject(id: 1, genres: ["治愈", "日常"])
        let b = makeSubject(id: 2, genres: ["悬疑"])
        let pick = DiscoveryCuration.pickRandomBox(pool: [a, b], excluded: ["bgm-1"], lastID: nil)
        #expect(pick?.subject.id == "bgm-2")
        #expect(pick?.reason.contains("悬疑") == true)
    }

    @Test("Editorial covers in one row do not repeat the same title or backdrop")
    func distinctCollectionCovers() {
        var kenshin = makeSubject(id: 10, title: "追忆篇")
        kenshin.backdropURL = URL(string: "https://image.tmdb.org/t/p/w1280/kenshin.jpg")
        var twin = makeSubject(id: 99, title: "同图")
        twin.backdropURL = kenshin.backdropURL
        let logh = makeSubject(id: 11, title: "银河英雄传说")
        let flcl = makeSubject(id: 12, title: "FLCL")
        let ghost = makeSubject(id: 13, title: "攻壳")
        let covers = DiscoveryCuration.distinctCollectionCovers(for: [
            [kenshin, logh],
            [kenshin, flcl],
            [kenshin, ghost],
            [twin, logh]
        ])
        #expect(covers.map(\.?.id) == ["bgm-10", "bgm-12", "bgm-13", "bgm-11"])

        let onlyKenshin = DiscoveryCuration.distinctCollectionCovers(for: [[kenshin], [kenshin]])
        #expect(onlyKenshin.map(\.?.id) == ["bgm-10", "bgm-10"])
    }
}
