import Foundation
import Testing
@testable import DokiCore

struct DanmakuMatchingTests {
    private func context(_ title: String, aliases: [String] = [], year: Int? = nil,
                         sort: Double = 1, ep: Double? = 1, medium: String? = nil) -> DanmakuMatchContext {
        .init(source: .init(searchNames: [title], aliases: aliases, year: year,
                            sort: sort, ep: ep, medium: medium))
    }

    private func candidate(_ anime: String, _ episode: String, number: String? = "1",
                           source: DirectDanmakuCandidateSource = .search,
                           id: String = UUID().uuidString) -> DirectDanmakuCandidate {
        .init(id: id, animeTitle: anime, episodeTitle: episode,
              episodeNumber: number, source: source)
    }

    @Test func exactTitleAndRegularEpisodeIsTheOnlyAutomaticChoice() {
        let matcher = DanmakuMatcher(context: context("轻音少女 第二季"))
        let rows = matcher.rank([candidate("轻音少女 第二季", "第1话 废部！")])
        #expect(rows.count == 1)
        #expect(rows[0].confidence == .definite)
        #expect(rows[0].isRecommended)
        #expect(matcher.autoMatch(rows)?.candidate.id == rows[0].candidate.id)
    }

    @Test func bangumiAliasAndOriginalTitleAreIdentityNames() {
        let matcher = DanmakuMatcher(context: context(
            "无职转生 第二季",
            aliases: ["無職転生 Ⅱ ～異世界行ったら本気だす～"]
        ))
        let rows = matcher.rank([
            candidate("無職転生 Ⅱ ～異世界行ったら本気だす～", "第1话 失意的魔术师")
        ])
        #expect(rows[0].confidence == .definite)
        #expect(rows[0].isRecommended)
    }

    @Test func anotherSeasonIsNeverRecommended() {
        let matcher = DanmakuMatcher(context: context("轻音少女 第二季"))
        let rows = matcher.rank([candidate("轻音少女 第一季", "第1话")])
        #expect(rows[0].confidence == .conflict)
        #expect(!rows[0].isRecommended)
        #expect(matcher.autoMatch(rows) == nil)
    }

    @Test func missingSeasonIsOnlyProbableAndNeedsManualConfirmation() {
        let matcher = DanmakuMatcher(context: context("轻音少女 第二季"))
        let rows = matcher.rank([candidate("轻音少女", "第1话")])
        #expect(rows[0].confidence == .probable)
        #expect(!rows[0].isRecommended)
        #expect(matcher.autoMatch(rows) == nil)
    }

    @Test func wrongEpisodeNumberIsRejectedEvenWhenTitleMatches() {
        let matcher = DanmakuMatcher(context: context("轻音少女"))
        let rows = matcher.rank([candidate("轻音少女", "第2话 开学", number: "2")])
        #expect(rows[0].confidence == .conflict)
        #expect(rows[0].reason.contains("集号"))
        #expect(!rows[0].isRecommended)
    }

    @Test func splitSeasonAcceptsSeasonLocalNumberAndSeriesSort() {
        let matcher = DanmakuMatcher(context: context("无职转生 第二季", sort: 13, ep: 1))
        let local = matcher.rank([candidate("无职转生 第二季", "第1话", number: "1")])
        #expect(local[0].confidence == .definite)
        let absolute = matcher.rank([candidate("无职转生 第二季", "第13话", number: "13")])
        #expect(absolute[0].confidence == .definite)
        #expect(absolute[0].reason.contains("系列顺位"))

        let other = matcher.rank([candidate("无职转生 第二季", "第2话", number: "2")])
        #expect(other[0].confidence == .conflict)
    }

    @Test func specialEpisodesNeverBecomeRegularDanmaku() {
        let matcher = DanmakuMatcher(context: context("轻音少女"))
        let rows = matcher.rank([
            candidate("轻音少女", "S1 迷你动画 第1话", number: "S1", id: "s1"),
            candidate("轻音少女", "C1 Opening 1", number: "C1", id: "c1"),
            candidate("轻音少女", "第1话 正片", number: "1", id: "regular"),
        ])
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.candidate.id, $0) })
        #expect(byID["s1"]?.confidence == .conflict)
        #expect(byID["c1"]?.confidence == .conflict)
        #expect(byID["regular"]?.confidence == .definite)
        #expect(matcher.autoMatch(rows)?.candidate.id == "regular")
    }

    @Test func twoEquallyDefinitePagesStayManual() {
        let matcher = DanmakuMatcher(context: context("轻音少女 第二季"))
        let rows = matcher.rank([
            candidate("轻音少女 第二季", "第1话 A", id: "a"),
            candidate("轻音少女 第二季", "第1话 B", id: "b"),
        ])
        #expect(rows.allSatisfy { !$0.isRecommended })
        #expect(matcher.autoMatch(rows) == nil)
    }

    @Test func bangumiMappingIsAuthoritativeButStillChecksEpisode() {
        let matcher = DanmakuMatcher(context: context("无职转生 第二季", sort: 13, ep: 1))
        let mapped = matcher.rank([
            candidate("无职转生Ⅱ ～到了异世界就拿出真本事～", "第1话", number: "1", source: .bangumiMapping)
        ])
        #expect(mapped[0].confidence == .definite)
        #expect(mapped[0].isRecommended)

        let wrong = matcher.rank([
            candidate("无职转生Ⅱ ～到了异世界就拿出真本事～", "第2话", number: "2", source: .bangumiMapping)
        ])
        #expect(wrong[0].confidence == .conflict)
        #expect(!wrong[0].isRecommended)
    }

    @Test func movieWithoutEpisodeNumberCanMatchItsSingleEntry() {
        let matcher = DanmakuMatcher(context: context("铃芽之旅", medium: "剧场版"))
        let rows = matcher.rank([candidate("铃芽之旅", "铃芽之旅", number: nil)])
        #expect(rows[0].confidence == .definite)
        #expect(rows[0].isRecommended)
    }

    @Test func episodeNumberParserSeparatesSpecialsAndRegularNumbers() {
        #expect(DanmakuEpisodeNumber.parse(number: "1.5", title: "第1.5话") == 1.5)
        #expect(DanmakuEpisodeNumber.parse(number: nil, title: "第12话 某集") == 12)
        #expect(DanmakuEpisodeNumber.parse(number: nil, title: "Episode 7") == 7)
        #expect(DanmakuEpisodeNumber.parse(number: nil, title: "S1 迷你动画 第1话") == nil)
        #expect(DanmakuEpisodeNumber.parse(number: "S1", title: "第1话") == nil)
        #expect(DanmakuEpisodeNumber.parse(number: nil, title: "第0话") == nil)
        #expect(DanmakuEpisodeNumber.isSpecial("C1 Opening 1"))
    }
}

struct DanmakuMatchingTitleTieBreakTests {
    private func candidate(_ anime: String, _ episode: String, number: String? = "1",
                           id: String, titleMatched: Bool) -> DirectDanmakuCandidate {
        .init(id: id, animeTitle: anime, episodeTitle: episode, episodeNumber: number,
              source: .search, titleMatched: titleMatched)
    }

    @Test func exactEpisodeTitleBreaksATwoPageTie() {
        let context = DanmakuMatchContext(source: .init(
            searchNames: ["轻音少女 第二季"], sort: 1, ep: 1
        ))
        let matcher = DanmakuMatcher(context: context)
        let rows = matcher.rank([
            candidate("轻音少女 第二季", "第1话 A", id: "a", titleMatched: false),
            candidate("轻音少女 第二季", "第1话 废部！", id: "b", titleMatched: true),
        ])
        #expect(rows.first(where: { $0.candidate.id == "b" })?.isRecommended == true)
        #expect(rows.first(where: { $0.candidate.id == "a" })?.isRecommended == false)
        #expect(matcher.autoMatch(rows)?.candidate.id == "b")
    }

    @Test func twoTitleMatchesStillNeedManualChoice() {
        let context = DanmakuMatchContext(source: .init(
            searchNames: ["轻音少女 第二季"], sort: 1, ep: 1
        ))
        let matcher = DanmakuMatcher(context: context)
        let rows = matcher.rank([
            candidate("轻音少女 第二季", "第1话 A", id: "a", titleMatched: true),
            candidate("轻音少女 第二季", "第1话 A", id: "b", titleMatched: true),
        ])
        #expect(matcher.autoMatch(rows) == nil)
    }
}
