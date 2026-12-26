import Foundation
import Testing
@testable import DokiCore

struct SubjectSearchTests {
    private func subject(
        id: Int,
        title: String,
        original: String = "",
        aliases: [String] = [],
        season: String = "TV",
        year: Int = 2020,
        rating: Double? = 8.0
    ) -> Subject {
        Subject(
            id: "bgm-\(id)",
            bgmSubjectId: id,
            title: title,
            originalTitle: original,
            tagline: "",
            synopsis: "",
            year: year,
            season: season,
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "8BB8C8",
            rating: rating,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "时间未公布",
            followState: .planned,
            updateState: .scheduled,
            isSeasonPick: false,
            aliases: aliases
        )
    }

    @Test func compactKeyFoldsPunctuationWidthCaseAndScript() {
        #expect(SubjectSearch.key("K-ON!") == "kon")
        #expect(SubjectSearch.key("ＫＯＮ") == "kon")
        #expect(SubjectSearch.key("k on") == "kon")
        #expect(SubjectSearch.key("Kón") == "kon")
        #expect(SubjectSearch.key("輕音少女") == SubjectSearch.key("轻音少女"))
        #expect(SubjectSearch.key("豊崎愛生") == SubjectSearch.key("丰崎爱生"))
        #expect(SubjectSearch.key("沢城みゆき") == SubjectSearch.key("泽城みゆき"))
        #expect(SubjectSearch.key("櫻井孝宏") == SubjectSearch.key("樱井孝宏"))
        #expect(SubjectSearch.key("黒沢ともよ") == SubjectSearch.key("黑泽ともよ"))
        #expect(SubjectSearch.key("斉藤壮馬") == SubjectSearch.key("齐藤壮马"))
    }

    @Test func literalTiersSeparateAliasesFromSubstringNoise() {
        #expect(SubjectSearch.tier(query: "KON", name: "K-ON!") == .exact)
        #expect(SubjectSearch.tier(query: "KON", name: "K-ON! 剧场版") == .prefix)
        #expect(SubjectSearch.tier(query: "KON", name: "Kong — The Origin") == .contains)
        #expect(SubjectSearch.tier(query: "KON", name: "Konec stalinismu v Čechách") == .contains)
        #expect(SubjectSearch.tier(query: "KON", name: "Kon`yakuhaki Sareta Reijou o Hirotta Ore") == .contains)
        #expect(SubjectSearch.tier(query: "KON", name: "婚約破棄された令嬢を拾った俺が、イケナイことを教え込む") == .none)
        #expect(SubjectSearch.tier(query: "轻音", name: "轻音少女") == .prefix)
    }

    @Test func localMatchesKeepMainEntryBeforeSequelAndFilm() {
        let main = subject(id: 1424, title: "轻音少女", original: "けいおん！", aliases: ["K-ON!"], year: 2009, rating: 8.3)
        let sequel = subject(id: 3774, title: "轻音少女 第二季", original: "けいおん！！", aliases: ["K-ON!!"], year: 2010, rating: 8.4)
        let film = subject(id: 12426, title: "轻音少女 剧场版", original: "映画けいおん！", aliases: ["K-ON! 剧场版"], season: "剧场版", year: 2010, rating: 8.2)
        let kong = subject(id: 96633, title: "悟空", original: "Kong — The Origin", season: "剧场版")
        let romance = subject(id: 398922, title: "捡走被人悔婚的千金", original: "婚約破棄された令嬢を拾った俺が、イケナイことを教え込む")

        let exact = SubjectSearch.matches(
            query: "KON",
            subjects: [romance, kong, sequel, film, main],
            limit: 10
        )
        #expect(exact.map(\.subject.id) == [main.id, sequel.id, film.id])

        let wider = SubjectSearch.matches(
            query: "KON",
            subjects: [romance, kong, sequel, film, main],
            limit: 10,
            includeContains: true
        )
        #expect(wider.map(\.subject.id).prefix(3) == [main.id, sequel.id, film.id])
        #expect(wider.contains { $0.subject.id == kong.id })
        #expect(!wider.contains { $0.subject.id == romance.id })
    }

    @Test func rankingDemotesUpstreamFuzzyHitsAndDeduplicates() {
        let main = subject(id: 1424, title: "轻音少女", aliases: ["K-ON!"], year: 2009, rating: 8.3)
        let horse = subject(id: 137418, title: "马", original: "Koń", season: "其他", year: 1967, rating: 5.5)
        let kong = subject(id: 96633, title: "悟空", original: "Kong — The Origin", season: "剧场版", year: 2017, rating: 9.0)
        let romance = subject(id: 398922, title: "捡走被人悔婚的千金", original: "婚約破棄された令嬢を拾った俺が、イケナイことを教え込む", year: 2025, rating: 5.7)

        let ranked = SubjectSearch.ranked([
            .init(subject: main, tier: .exact, sequence: 1),
            .init(subject: romance, tier: .none, sequence: 2),
            .init(subject: kong, tier: .contains, sequence: 2),
            .init(subject: horse, tier: .exact, sequence: 3),
            .init(subject: main, tier: .prefix, sequence: 4)
        ])
        #expect(ranked.map(\.id) == [main.id, horse.id, kong.id, romance.id])
    }

    @Test func seedCoversReportedAliasCases() throws {
        let seed = try #require(SubjectAliasSeed.shared)
        #expect(seed.count > 8_000)
        #expect(seed.hasExactMatch("KON", bangumiID: 1424))
        #expect(seed.hasExactMatch("K-ON!", bangumiID: 1424))
        #expect(seed.hasExactMatch("onepunchman", bangumiID: 127563))
        #expect(seed.hasExactMatch("one punch man", bangumiID: 127563))
        #expect(seed.hasExactMatch("steinsgate", bangumiID: 10380))
        #expect(seed.hasExactMatch("oshinoko", bangumiID: 386809))
    }
}
