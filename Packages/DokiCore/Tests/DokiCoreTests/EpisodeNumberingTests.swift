import Foundation
import Testing
@testable import DokiCore

struct EpisodeNumberingTests {
    private func makeEpisodes(
        subjectID: String = "bgm-s2",
        sorts: [Double],
        dirtyEpEqualsSort: Bool = false
    ) -> [Episode] {
        sorts.enumerated().map { idx, sort in
            let num = dirtyEpEqualsSort ? Int(sort.rounded()) : (idx + 1)
            return Episode(
                id: "\(subjectID)-ep-\(idx + 1)",
                bgmEpisodeId: 5000 + idx,
                subjectID: subjectID,
                number: num,
                sort: sort,
                title: idx == 0 ? "平安夜" : "第 \(Int(sort)) 话标题",
                synopsis: "",
                durationSeconds: 1440,
                airDate: nil,
                availability: .available
            )
        }
    }

    private func siteEpisode(_ number: Double, _ title: String, channel: String = "线路 1") -> OnlineSourceEpisode {
        OnlineSourceEpisode(
            id: "\(channel)-\(number)",
            number: number,
            title: title,
            channel: channel,
            url: URL(string: "https://source.example/play/\(channel)/\(number)")!
        )
    }

    @Test func coordinatesDeriveWithinSubjectOrdinalEvenWhenBangumiEpIsDirty() {
        let episodes = makeEpisodes(sorts: (13...25).map(Double.init), dirtyEpEqualsSort: true)
        let first = episodes[0]
        let coords = EpisodeCoordinates.resolve(for: first, in: episodes, declaredTotalEpisodes: 13)

        #expect(coords.seriesSort == 13)
        #expect(coords.withinSubjectOrdinal == 1)
        #expect(coords.isContinuation)
        #expect(coords.seasonSpan?.minSort == 13)
        #expect(coords.seasonSpan?.maxSort == 25)
        #expect(coords.seasonSpan?.expectedSeasonCount == 13)
        #expect(coords.seasonSpan?.isContinuationSeason == true)

        #expect(EpisodeDisplayFormatter.badge(for: first) == "EP 13")
        #expect(EpisodeDisplayFormatter.shortLabel(for: first) == "第 13 话")
        #expect(EpisodeDisplayFormatter.fullLine(for: first, ordinal: coords.withinSubjectOrdinal) == "第 13 话 · 平安夜")
        #expect(EpisodeDisplayFormatter.matchingLabel(coordinates: coords) == "第 13 话（本季第 1 话）")
        #expect(EpisodeDisplayFormatter.rangeSummary(for: episodes) == "第 13–25 话")
    }

    @Test func formatterDeduplicatesGenericTitlesAndLargeNumbers() {
        #expect(EpisodeDisplayFormatter.formatNumber(13.0) == "13")
        #expect(EpisodeDisplayFormatter.formatNumber(13.5) == "13.5")
        #expect(EpisodeDisplayFormatter.formatNumber(1000.0) == "1000")
        #expect(EpisodeDisplayFormatter.fullLine(sort: 13, title: "第 13 话") == "第 13 话")
        #expect(EpisodeDisplayFormatter.fullLine(sort: 13, title: "Episode 13") == "第 13 话")
        #expect(EpisodeDisplayFormatter.fullLine(sort: 13, title: "EP 01", ordinal: 1) == "第 13 话")
        #expect(EpisodeDisplayFormatter.fullLine(sort: 13, title: "平安夜", ordinal: 1) == "第 13 话 · 平安夜")
        #expect(EpisodeDisplayFormatter.shortLabel(sort: 1, isMovie: true) == "正片")
        #expect(EpisodeDisplayFormatter.badge(sort: 1, isMovie: true) == "正片")
    }

    @Test func continuationSeasonNeverAutoPlaysFinaleOnSeasonRestartedSite() {
        // Real case: 《正相反的你与我 第2期》 (13 episodes, sort = 13..25, ep = 1..13)
        // Site has dedicated Season 2 page numbered 1..13.
        let episodes = makeEpisodes(sorts: (13...25).map(Double.init), dirtyEpEqualsSort: true)
        let coords = EpisodeCoordinates.resolve(for: episodes[0], in: episodes, declaredTotalEpisodes: 13)
        let ctx = SourceMatchContext(
            searchNames: ["正相反的你与我 第二季", "正反対な君と僕 第2期"],
            totalEpisodes: 13,
            sort: coords.seriesSort,
            ep: coords.withinSubjectOrdinal.map(Double.init),
            seasonSpan: coords.seasonSpan
        )
        let verdict = SourceTitleMatcher(context: ctx).identify("正相反的你与我 第二季")
        #expect(verdict.confidence == .definite)

        // 1. Dedicated S2 restarted 1..13 -> MUST pick EP 1, NEVER EP 13 (finale)!
        let restarted = (1...13).map { siteEpisode(Double($0), "第\($0)集") }
        let restartedMap = SourceEpisodeMapper().map(restarted, context: ctx, verdict: verdict)
        #expect(restartedMap.exact.count == 1)
        #expect(restartedMap.exact.first?.episode.number == 1)
        #expect(restartedMap.exact.first?.kind == .exactEp)
        #expect(restartedMap.exact.first?.coordinateSystem == .seasonRestarted)

        // 2. Ongoing S2 restarted 1..6 -> picks EP 1.
        let ongoing = (1...6).map { siteEpisode(Double($0), "第\($0)集") }
        let ongoingMap = SourceEpisodeMapper().map(ongoing, context: ctx, verdict: verdict)
        #expect(ongoingMap.exact.first?.episode.number == 1)
        #expect(ongoingMap.exact.first?.coordinateSystem == .seasonRestarted)

        // 3. Series continuation 13..25 -> picks EP 13.
        let continued = (13...25).map { siteEpisode(Double($0), "第\($0)话") }
        let continuedMap = SourceEpisodeMapper().map(continued, context: ctx, verdict: verdict)
        #expect(continuedMap.exact.first?.episode.number == 13)
        #expect(continuedMap.exact.first?.kind == .exactSort)
        #expect(continuedMap.exact.first?.coordinateSystem == .seriesContinuation)

        // 4. Multi-season combined 1..25 -> picks EP 13.
        let combined = (1...25).map { siteEpisode(Double($0), "第\($0)集") }
        let combinedMap = SourceEpisodeMapper().map(combined, context: ctx, verdict: verdict)
        #expect(combinedMap.exact.first?.episode.number == 13)
        #expect(combinedMap.exact.first?.kind == .exactSort)
        #expect(combinedMap.exact.first?.coordinateSystem == .multiSeasonCombined)
    }

    @Test func twentyFourEpisodeContinuationSeasonMatchesFirstHalfToSeasonRestarted() {
        let episodes = makeEpisodes(sorts: (13...36).map(Double.init))
        let siteList = (1...24).map { siteEpisode(Double($0), "第\($0)集") }
        for offset in 0..<12 {
            let coords = EpisodeCoordinates.resolve(for: episodes[offset], in: episodes, declaredTotalEpisodes: 24)
            let ctx = SourceMatchContext(
                searchNames: ["测试番剧 第二季"],
                totalEpisodes: 24,
                sort: coords.seriesSort,
                ep: coords.withinSubjectOrdinal.map(Double.init),
                seasonSpan: coords.seasonSpan
            )
            let verdict = SourceTitleMatcher(context: ctx).identify("测试番剧 第二季")
            let mapped = SourceEpisodeMapper().map(siteList, context: ctx, verdict: verdict)
            #expect(mapped.exact.first?.episode.number == Double(offset + 1))
            #expect(mapped.exact.first?.coordinateSystem == .seasonRestarted)
        }
    }

    @Test func unknownTotalWithOverlappingRangeStaysAmbiguousInsteadOfSpoiling() {
        let ctx = SourceMatchContext(
            searchNames: ["未知总集数番剧 第二季"],
            totalEpisodes: nil,
            sort: 13,
            ep: 1
        )
        let verdict = SourceTitleMatcher(context: ctx).identify("未知总集数番剧 第二季")
        let siteList = (1...24).map { siteEpisode(Double($0), "第\($0)集") }
        let mapped = SourceEpisodeMapper().map(siteList, context: ctx, verdict: verdict)
        #expect(mapped.exact.isEmpty, "Must not silently autoplay when restarted vs combined is unproven")
        #expect(mapped.probable.contains { $0.episode.number == 1 })
        #expect(mapped.probable.contains { $0.episode.number == 13 })
    }

    @Test func sourceNumberParserHandlesSeasonEpisodeNotationAndRejectsPreviews() throws {
        let regex = try NSRegularExpression(pattern: #"第\s*(?<ep>[0-9.]+)\s*[话集]"#)
        #expect(OnlineSourceClient.recognizedNumber("S02E01 1080P", regex: regex) == 1)
        #expect(OnlineSourceClient.recognizedNumber("S2E13", regex: regex) == 13)
        #expect(OnlineSourceClient.recognizedNumber("第13话 抢先版", regex: regex) == nil)
        #expect(OnlineSourceClient.recognizedNumber("第13话 预告", regex: regex) == nil)
    }

    @Test func manualMemoryBridgesInterleavedRecapAndRelocatesShiftedAnchor() async throws {
        let json = """
        {"factoryId":"web-selector","version":2,"arguments":{"name":"source.example","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"},"matchVideo":{"matchVideoUrl":"(?<v>https://cdn\\\\.example/[^\\\" ]+)"}}}}
        """
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8))
        let initialHTML = "<a href='/play/1'>第1话</a><a href='/play/1.5'>第1.5话 总集篇</a><a href='/play/2'>第2话</a>"
        let initialList = try OnlineSourceClient.parseEpisodes(
            initialHTML,
            url: URL(string: "https://source.example/show")!,
            rule: rule
        )
        let subject = OnlineSourceSubject(id: "s2", name: "正相反的你与我 第二季", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let memory = try #require(ManualSourceMemory.make(
            subjectID: "bgm-s2",
            rule: rule,
            subject: subject,
            episodes: initialList,
            selected: initialList[0],
            playedAsSort: 13
        ))
        #expect(memory.episodeOffset == -12)
        #expect(memory.coordinateSystem == .seasonRestarted)

        // Later the site also prepends a trailer/PV so anchor shifted from index 0 to index 1!
        let updatedHTML = "<a href='/play/pv'>PV预告</a>" + initialHTML
        let http = DirectHTTP { request, _ in
            if request.url!.path == "/show" {
                return DirectResponse(data: Data(updatedHTML.utf8), status: 200, url: request.url!)
            }
            if request.url!.path == "/play/2" {
                return DirectResponse(data: Data("<video src='https://cdn.example/ep2.m3u8'></video>".utf8), status: 200, url: request.url!)
            }
            if request.url!.host == "cdn.example" {
                let body = request.url!.path.hasSuffix(".ts")
                    ? String(repeating: "synthetic-media-", count: 20)
                    : "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
                return DirectResponse(data: Data(body.utf8), status: 200, url: request.url!)
            }
            throw DirectServiceError("unexpected \(request.url!.absoluteString)")
        }

        let replay = try await OnlinePlaybackCoordinator(client: .init(http: http))
            .replayManual(memory, targetSort: 14, rules: [rule])
        guard case let .hit(playback, updated) = replay else {
            Issue.record("Expected manual replay to bridge 1.5 recap and relocate shifted anchor")
            return
        }
        #expect(playback.candidate.episode.number == 2)
        #expect(updated.playedAsSort == 14)
        #expect(updated.episodeOffset == -12)
    }

    @Test func danmakuLibraryCoordinateInferencePreventsFinaleCollisionAndHonorsRememberedOffset() async throws {
        // Dedicated 1..13 dandanplay S2 entry for a 13-ep continuation season (sort = 13..25):
        let episodesJSON = (1...13).map { ep in
            """
            {"episodeId":\(180000000 + ep),"episodeTitle":"第\(ep)话 \(ep == 1 ? "平安夜" : "标题\(ep)")","episodeNumber":"\(ep)"}
            """
        }.joined(separator: ",")
        let payload = """
        {"bangumi":{"animeId":18000,"animeTitle":"正相反的你与我 第二季","episodes":[\(episodesJSON)]}}
        """
        let http = DirectHTTP { request, _ in
            DirectResponse(data: Data(payload.utf8), status: 200, url: request.url!)
        }
        let client = DirectDanmakuClient(appID: "id", secret: "secret", http: http)
        let span = SeasonNumberingSpan(minSort: 13, maxSort: 25, mainEpisodeCount: 13, declaredTotalEpisodes: 13)
        let lookup = DirectDanmakuLookup(
            subjectID: 999999,
            title: "正相反的你与我 第二季",
            episodeNumbers: [1, 13],
            episodeTitles: ["平安夜"],
            splitSeason: true,
            seasonNumber: 13,
            partEpisodeCount: 13,
            seasonSpan: span
        )
        let candidates = try await client.candidates(for: lookup)
        #expect(candidates.count == 1, "Must NOT return episode 13 finale alongside episode 1")
        #expect(candidates.first?.id == "180000001")
        #expect(candidates.first?.animeID == 18000)
        #expect(candidates.first?.coordinateSystem == .seasonRestarted)

        // Remembered per-subject binding automatically resolves episode 14 -> ep 2!
        let binding = SubjectDanmakuBinding(animeID: 18000, animeTitle: "正相反的你与我 第二季", episodeOffset: -12)
        let encodedPref = try JSONEncoder().encode(SubjectTrackPreference(danmakuBinding: binding))
        let decodedPref = try JSONDecoder().decode(SubjectTrackPreference.self, from: encodedPref)
        #expect(decodedPref.danmakuBinding == binding)

        let nextCtx = DanmakuMatchContext(
            source: SourceMatchContext(searchNames: ["正相反的你与我 第二季"], totalEpisodes: 13, sort: 14, ep: 2, seasonSpan: span),
            preferredBinding: binding
        )
        let nextLookup = DirectDanmakuLookup(
            subjectID: 999999,
            title: "正相反的你与我 第二季",
            episodeNumbers: nextCtx.episodeNumbers,
            splitSeason: true,
            seasonNumber: 14,
            partEpisodeCount: 13,
            seasonSpan: span,
            preferredBinding: binding
        )
        let nextCandidates = try await client.candidates(for: nextLookup)
        let matcher = DanmakuMatcher(context: nextCtx)
        let ranked = matcher.rank(nextCandidates)
        #expect(matcher.autoMatch(ranked)?.candidate.id == "180000002")
    }

    @Test func historyAndContinueWatchingUseCanonicalSeriesSort() {
        let subject = Subject(
            id: "bgm-s2", bgmSubjectId: 4000, title: "正相反的你与我 第二季",
            originalTitle: "正反対な君と僕 第2期", tagline: "", synopsis: "",
            year: 2026, season: "TV", genres: [], posterAsset: nil, backdropAsset: nil,
            accentHex: "#FB7299", rating: 8.1, totalEpisodes: 13,
            weekday: 1, broadcastTime: "23:00", followState: .watching,
            updateState: .available, isSeasonPick: false
        )
        let ep13 = Episode(
            id: "bgm-ep-13", bgmEpisodeId: 13001, subjectID: subject.id,
            number: 1, sort: 13, title: "平安夜", synopsis: "",
            durationSeconds: 1440, airDate: nil, availability: .available
        )
        let pos = PlaybackPosition(
            subjectID: subject.id, episodeID: ep13.id,
            positionSeconds: 300, durationSeconds: 1440,
            subjectTitle: subject.title, episodeTitle: ep13.title,
            episodeNumber: 1, episodeSort: 13
        )
        let history = PlaybackHistoryItem(entry: pos, subject: subject, episode: ep13, watched: false)
        #expect(history.episodeNumber == 13)
        #expect(history.episodeSort == 13)
        #expect(history.episodeLine == "第 13 话 · 平安夜")

        // Even when cached catalog Episode is evicted, journal `episodeSort` preserves "第 13 话"!
        let coldHistory = PlaybackHistoryItem(entry: pos, subject: nil, episode: nil, watched: false)
        #expect(coldHistory.episodeNumber == 13)
        #expect(coldHistory.episodeLine == "第 13 话 · 平安夜")

        let cw = ContinueWatchingItem(subject: subject, episode: ep13, positionSeconds: 300, durationSeconds: 1440, updatedAt: .now)
        #expect(cw.episodeLine == "第 13 话 · 平安夜")
    }
}
