import Foundation
import Testing
@testable import DokiCore

struct SourceTitleMatchingTests {
    private func context(_ title: String, aliases: [String] = [], year: Int? = nil, total: Int? = nil,
                         sort: Double = 1, ep: Double? = nil, medium: String? = nil) -> SourceMatchContext {
        .init(searchNames: [title], aliases: aliases, year: year, totalEpisodes: total,
              sort: sort, ep: ep, medium: medium)
    }

    @Test func traditionalPunctuationWidthAndSeasonWritingsAreEquivalent() {
        let matcher = SourceTitleMatcher(context: context("葬送的芙莉莲"))
        #expect(matcher.identify("葬送的芙莉蓮").confidence == .definite)
        #expect(matcher.identify("葬送的芙莉莲！").confidence == .definite)

        let season = SourceTitleMatcher(context: context("赛马娘 Pretty Derby 第二季"))
        #expect(season.identify("赛马娘 Pretty Derby Season 2").confidence == .definite)
        #expect(season.identify("赛马娘 Ｐｒｅｔｔｙ Ｄｅｒｂｙ 第２季").confidence == .definite)
        #expect(season.identify("赛马娘 Pretty Derby 第三季").confidence == .conflict)
    }

    @Test func subtitleAfterDistinctiveSeriesNameIsStillDefiniteWhenSeasonsAgree() {
        let matcher = SourceTitleMatcher(context: context("无职转生 第二季"))
        let verdict = matcher.identify("无职转生：到了异世界就拿出真本事～第二季")
        #expect(verdict.confidence == .definite)
        #expect(matcher.identify("无职转生：到了异世界就拿出真本事 第三季").confidence == .conflict)
        #expect(matcher.identify("无职转生：到了异世界就拿出真本事").confidence == .probable)
    }

    @Test func shortSeriesNameDoesNotMixAnotherSeasonIntoAutoplay() {
        let matcher = SourceTitleMatcher(context: context("无职转生 第二季"))
        let other = matcher.identify("无职转生 第三季")
        #expect(other.confidence == .conflict)
        #expect(other.doubt.contains("第3季"))
        let missingSeason = matcher.identify("无职转生")
        #expect(missingSeason.confidence == .probable)
    }

    @Test func explicitYearMediumAndSpecialConflictsAreRejected() {
        let yearly = SourceTitleMatcher(context: context("凉宫春日的忧郁", year: 2006))
        #expect(yearly.identify("凉宫春日的忧郁2009").confidence == .conflict)
        #expect(yearly.identify("凉宫春日的忧郁2006").confidence == .definite)

        let tv = SourceTitleMatcher(context: context("某科学的超电磁炮", medium: "TV"))
        #expect(tv.identify("某科学的超电磁炮 剧场版").confidence == .conflict)
        #expect(tv.identify("某科学的超电磁炮 SP 第1话").confidence == .conflict)

        let movie = SourceTitleMatcher(context: context("铃芽之旅", medium: "剧场版"))
        #expect(movie.identify("铃芽之旅").confidence == .definite)
        #expect(movie.identify("铃芽之旅 TV 第1话").confidence == .conflict)
    }

    @Test func oneCharacterDifferenceIsOnlyProbableNeverDefinite() {
        let matcher = SourceTitleMatcher(context: context("欢迎来到实力至上主义的教室"))
        let verdict = matcher.identify("欢迎来到实力至上主义教室")
        #expect(verdict.confidence == .probable)
    }

    @Test func aliasesAreIdentityOnlyAndCanResolveOriginalNames() {
        let matcher = SourceTitleMatcher(context: context("无职转生 第二季", aliases: ["無職転生 Ⅱ ～異世界行ったら本気だす～"]))
        #expect(matcher.identify("無職転生 Ⅱ ～異世界行ったら本気だす～").confidence == .definite)
        #expect(matcher.identify("無職転生 Ⅲ ～異世界行ったら本気だす～").confidence == .conflict)
    }

    @Test func searchPlanSeparatesSearchNamesFromAliasesAndAddsSeasonlessFallback() {
        let context = SourceMatchContext(searchNames: ["无职转生 第二季", "無職転生 Ⅱ ～異世界行ったら本気だす～"],
                                         aliases: ["无职转生 ～到了异世界就拿出真本事～"], sort: 1)
        let plan = SourceSearchPlan(context: context)
        let rule = try! searchRule()
        let words = plan.keywords(for: rule)
        // The shortest safe form comes first; the full literal spelling is still
        // present for sites that require it.
        #expect(words.first == "无职转生")
        #expect(words.contains("无职转生"))
        #expect(words.contains("无职转生 ～到了异世界就拿出真本事～"))
    }

    /// Real sample: Bangumi's Chinese name ends in "叛逆的物语", the site's
    /// title is "剧场版魔法少女小圆 新篇 叛逆的故事" (no space, no brackets),
    /// and the site search is a literal substring match. The one form that can
    /// match must survive the 12-term budget and come first.
    @Test func searchPlanStripsMarkersBeforeLiteralSpellings() {
        let context = SourceMatchContext(
            searchNames: ["剧场版 魔法少女小圆 [新篇] 叛逆的物语",
                          "劇場版 魔法少女まどか☆マギカ [新編] 叛逆の物語"],
            aliases: ["Gekijouban Mahou Shoujo Madoka Magica",
                      "Puella Magi Madoka Magica the Movie",
                      "剧场版 魔法少女小圆 [新篇] 叛逆的故事",
                      "Puella Magi Madoka Magica the Movie: Rebellion"],
            year: 2013, totalEpisodes: 1, sort: 1, medium: "剧场版")
        let words = SourceSearchPlan(context: context).keywords(for: try! searchRule())
        #expect(words.first == "魔法少女小圆")
        #expect(words.contains("魔法少女小圆 新篇 叛逆的故事"))
        #expect(words.count <= 12)
    }

    @Test func searchPlanKeepsEveryChineseNameDerivedFormInsideTheBudget() {
        let context = SourceMatchContext(
            searchNames: ["剧场版 魔法少女小圆 [新篇] 叛逆的物语"],
            aliases: ["剧场版 魔法少女小圆 [新篇] 叛逆的故事",
                      "劇場版 魔法少女まどか☆マギカ [新編] 叛逆の物語",
                      "Gekijouban Mahou Shoujo Madoka Magica",
                      "Puella Magi Madoka Magica the Movie",
                      "Puella Magi Madoka Magica the Movie: Rebellion"],
            sort: 1)
        let words = SourceSearchPlan(context: context).keywords(for: try! searchRule())
        #expect(words.contains("魔法少女小圆 新篇 叛逆的故事"))
        #expect(words.contains("魔法少女小圆 新篇 叛逆的物语"))
    }

    @Test func originalNameStaysInsideTheBudgetWithManyChineseAliases() {
        let context = SourceMatchContext(
            searchNames: ["中文名", "オリジナルタイトル"],
            aliases: ["别名一", "别名二", "别名三", "别名四"], sort: 1)
        let words = SourceSearchPlan(context: context).keywords(for: try! searchRule())
        #expect(words.contains("オリジナルタイトル"))
    }

    @Test func asciiMediumTokensDoNotCorruptLatinTitles() {
        let context = SourceMatchContext(searchNames: ["SPY×FAMILY 间谍过家家"], sort: 1)
        let words = SourceSearchPlan(context: context).keywords(for: try! searchRule())
        #expect(words.contains { $0.hasPrefix("SPY") && $0.contains("FAMILY") })
    }

    @Test func rememberedKeywordLeadsAndStaysInsideTheBudget() {
        let context = SourceMatchContext(searchNames: ["葬送的芙莉莲"], sort: 1)
        let words = SourceSearchPlan(context: context)
            .keywords(for: try! searchRule(), preferred: "魔法少女小圆 新篇 叛逆的故事")
        #expect(words.first == "魔法少女小圆 新篇 叛逆的故事")
        #expect(words.count <= 12)
    }

    @Test func userKeywordIsSearchedInItsDerivedFormFirst() {
        let rule = try! searchRule()
        let forms = SourceSearchPlan.derivedForms(for: "剧场版 魔法少女小圆 [新篇] 叛逆的故事",
                                                  config: rule.arguments.searchConfig)
        #expect(forms.first == "魔法少女小圆")
        #expect(forms.contains("魔法少女小圆 新篇 叛逆的故事"))
        #expect(forms.contains("剧场版 魔法少女小圆 [新篇] 叛逆的故事"))
    }

    @Test func seriesSeasonAliasesAreSynthesizedFromTheStatedSeason() {
        let context = SourceMatchContext(
            searchNames: ["无职转生 第二季 ～到了异世界就拿出真本事～"],
            seriesNames: ["无职转生"], sort: 1)
        let words = SourceSearchPlan(context: context).keywords(for: try! searchRule())
        #expect(words.contains("无职转生 第二季"))
    }

    @Test func exactNameOutranksAnotherAliasSeasonMarker() {
        let context = SourceMatchContext(searchNames: ["更多 出包王女"],
                                         aliases: ["出包王女 第二季"], sort: 1)
        #expect(SourceTitleMatcher(context: context).identify("更多 出包王女").confidence == .definite)
    }

    @Test func longerRelatedWorkNameWinsOverSeasonAndAlias() {
        let context = SourceMatchContext(
            searchNames: ["更多 出包王女"], aliases: ["出包王女 第二季"],
            otherWorkNames: ["出包王女 OVA", "出包王女Darkness"], sort: 1)
        let matcher = SourceTitleMatcher(context: context)
        #expect(matcher.identify("出包王女 第二季").confidence == .definite)
        let other = matcher.identify("出包王女Darkness 第二季")
        #expect(other.confidence == .conflict)
        #expect(other.doubt.contains("同系列"))
    }

    @Test func seriesBaseNamesWidenSearchAndOtherWorksAreRejected() {
        let hints = SourceSeriesHints(ownNames: ["更多 出包王女"],
                                      relatedNames: ["出包王女", "出包王女 Darkness"])
        #expect(hints.seriesNames.contains("出包王女"))
        #expect(hints.otherWorkNames.contains("出包王女 Darkness"))

        let context = SourceMatchContext(searchNames: ["更多 出包王女"],
                                         seriesNames: hints.seriesNames,
                                         otherWorkNames: hints.otherWorkNames, sort: 1)
        let words = SourceSearchPlan(context: context).keywords(for: try! searchRule())
        #expect(words.contains("出包王女"))

        let matcher = SourceTitleMatcher(context: context)
        #expect(matcher.identify("更多 出包王女").confidence == .definite)
        let other = matcher.identify("出包王女")
        #expect(other.confidence == .conflict)
        #expect(other.doubt.contains("同系列"))
    }

    private func searchRule() throws -> OnlineSourceRule {
        try JSONDecoder().decode(OnlineSourceRule.self, from: Data("""
        {"factoryId":"web-selector","version":2,"arguments":{"name":"Test","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}
        """.utf8))
    }
}

struct SourceEpisodeMappingTests {
    private func episode(_ number: Double, _ title: String, channel: String = "线路 1") -> OnlineSourceEpisode {
        .init(id: "\(channel)-\(number)", number: number, title: title, channel: channel,
              url: URL(string: "https://source.example/play/\(channel)/\(number)")!)
    }

    private func context(sort: Double, ep: Double?, total: Int?) -> SourceMatchContext {
        .init(searchNames: ["Test"], totalEpisodes: total, sort: sort, ep: ep)
    }

    private func definite(_ context: SourceMatchContext) -> SourceTitleVerdict {
        SourceTitleMatcher(context: context).identify("Test")
    }

    @Test func sortAndEpAreBothUsedWithoutOneGlobalOffset() {
        let direct = SourceEpisodeMapper().map(
            [episode(13, "第13话"), episode(14, "第14话")],
            context: context(sort: 13, ep: 13, total: 2), verdict: definite(context(sort: 13, ep: 13, total: 2))
        )
        #expect(direct.exact.first?.episode.number == 13)
        #expect(direct.exact.first?.kind == .exactSort)

        let restarted = SourceEpisodeMapper().map(
            [episode(1, "第1话"), episode(2, "第2话")],
            context: context(sort: 13, ep: 1, total: 12), verdict: definite(context(sort: 13, ep: 1, total: 12))
        )
        #expect(restarted.exact.first?.episode.number == 1)
        #expect(restarted.exact.first?.kind == .exactEp)
    }

    @Test func provenZeroBasedNumberingMapsTheWholeSubject() {
        let list = (0...12).map { episode(Double($0), "第\($0)话") }
        let ctx = context(sort: 13, ep: 13, total: 13)
        let result = SourceEpisodeMapper().map(list, context: ctx, verdict: definite(ctx))
        #expect(result.exact.first?.episode.number == 12)
        #expect(result.exact.first?.kind == .zeroBased)
    }

    @Test func zeroBasedNumberingNeedsTheEpisodeCountToMatch() {
        let list = (0...12).map { episode(Double($0), "第\($0)话") }
        let ctx = context(sort: 13, ep: 1, total: 12)
        let result = SourceEpisodeMapper().map(list, context: ctx, verdict: definite(ctx))
        #expect(result.exact.isEmpty, "第0话 may be an extra or episode 1; the count mismatch requires confirmation")
        #expect(result.probable.contains { $0.episode.number == 1 })
    }

    @Test func splitSeasonRestartAndCombinedPageUseDifferentAnchors() {
        let restarted = (1...12).map { episode(Double($0), "第\($0)话") }
        let ctx = context(sort: 13, ep: 1, total: 12)
        let restartedResult = SourceEpisodeMapper().map(restarted, context: ctx, verdict: definite(ctx))
        #expect(restartedResult.exact.first?.episode.number == 1)
        #expect(restartedResult.exact.first?.kind == .exactEp)

        let combined = (1...24).map { episode(Double($0), "第\($0)话") }
        let combinedResult = SourceEpisodeMapper().map(combined, context: ctx, verdict: definite(ctx))
        #expect(combinedResult.exact.first?.episode.number == 13)
        #expect(combinedResult.exact.first?.kind == .exactSort)
    }

    @Test func asymmetricPartMarkersNeedConfirmation() {
        let pagePartTwo = SourceTitleVerdict(confidence: .definite, reasons: [], pagePart: 2, ownPart: nil)
        let ctx = context(sort: 13, ep: 1, total: 12)
        let result = SourceEpisodeMapper().map(
            (13...24).map { episode(Double($0), "第\($0)话") }, context: ctx, verdict: pagePartTwo
        )
        #expect(result.exact.isEmpty)
        #expect(!result.probable.isEmpty)
        #expect(result.probable.first?.reason.contains("没有分段信息") == true)
    }

    @Test func crossLineSortAndEpAnchorsUseTheLineWhoseCountMatchesTheSubject() {
        func list(_ channel: String, _ numbers: ClosedRange<Int>) -> [OnlineSourceEpisode] {
            numbers.map { episode(Double($0), "第\($0)话", channel: channel) }
        }
        let twelve = context(sort: 13, ep: 1, total: 12)
        let twelveResult = SourceEpisodeMapper().map(
            list("长线", 1...13) + list("短线", 1...12),
            context: twelve,
            verdict: definite(twelve)
        )
        #expect(twelveResult.exact.count == 1)
        #expect(twelveResult.exact.first?.episode.channel == "短线")
        #expect(twelveResult.exact.first?.episode.number == 1)
        #expect(twelveResult.exact.first?.kind == .exactEp)

        let thirteen = context(sort: 13, ep: 1, total: 13)
        let thirteenResult = SourceEpisodeMapper().map(
            list("续号线", 13...25) + list("短线", 1...12),
            context: thirteen,
            verdict: definite(thirteen)
        )
        #expect(thirteenResult.exact.count == 1)
        #expect(thirteenResult.exact.first?.episode.channel == "续号线")
        #expect(thirteenResult.exact.first?.episode.number == 13)
        #expect(thirteenResult.exact.first?.kind == .exactSort)
    }

    @Test func unmatchedEpisodeKeepsTheSubjectAndNumberingForManualChoice() {
        let ctx = context(sort: 13, ep: 1, total: 12)
        let result = SourceEpisodeMapper().map(
            [episode(5, "第5话"), episode(6, "第6话")], context: ctx,
            verdict: SourceTitleVerdict(confidence: .definite, reasons: [])
        )
        #expect(result.exact.isEmpty)
        #expect(result.numbering.contains("5–6"))
    }
}
