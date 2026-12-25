import Foundation
import Testing
@testable import DokiCore

@Suite("DokiCore Optimization Upgrades")
struct OptimizationUpgradesTests {
    @Test func sourceReferer403AutoStripRecovery() async throws {
        let m3u8URL = URL(string: "https://cdn.example.com/video/index.m3u8")!
        let segURL = URL(string: "https://cdn.example.com/video/seg0.ts")!
        let ruleJSON = """
        {
          "factoryId": "web-selector",
          "version": 2,
          "arguments": {
            "name": "TestSource",
            "searchConfig": {
              "searchUrl": "https://site.example.com/search?q={keyword}",
              "subjectFormatId": "a",
              "channelFormatId": "no-channel",
              "matchVideo": {
                "addHeadersToVideo": {
                  "referer": "https://site.example.com/",
                  "userAgent": "DokiTestUA/1.0"
                }
              }
            }
          }
        }
        """
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(ruleJSON.utf8))
        _ = rule
        let transport = DirectHTTP { request, _ in
            let hasReferer = request.value(forHTTPHeaderField: "Referer") != nil
            if request.url == m3u8URL {
                let body = "#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6.0,\nseg0.ts\n#EXT-X-ENDLIST\n"
                return DirectResponse(data: Data(body.utf8), status: 200, url: m3u8URL)
            }
            if request.url == segURL {
                if hasReferer {
                    return DirectResponse(data: Data("forbidden".utf8), status: 403, url: segURL)
                }
                return DirectResponse(data: Data(repeating: 0x47, count: 188), status: 200, url: segURL)
            }
            return DirectResponse(data: Data(), status: 404, url: request.url!)
        }
        let client = OnlineSourceClient(http: transport)
        let headers = [
            "Referer": "https://site.example.com/",
            "User-Agent": "DokiTestUA/1.0"
        ]
        let initial = DirectResolvedAsset(mediaID: "ep-1", url: m3u8URL, mediaType: "m3u8", headers: headers)
        let probed = try await client.probe(initial)
        #expect(probed.headers["Referer"] == nil)
        #expect(probed.headers["User-Agent"] == "DokiTestUA/1.0")
        #expect(probed.probe?.sampledBytes == 188)
    }

    @Test func catalogAdvancedFiltersBuildExpectedPayloadAndFilterItems() throws {
        var query = CatalogLibraryQuery(
            year: 2024,
            season: .fall,
            sort: .score,
            minimumRating: 7.5,
            minimumVotes: 500,
            excludeFollowed: true,
            nsfwPolicy: .hide
        )
        #expect(query.allowsLatestSort == false)
        #expect(query.appliedConditionCount == 6)

        let req = query.searchRequest(offset: 0)
        #expect(req.body.filter.rating == [">=7.5"])
        #expect(req.body.filter.rating_count == [">=500"])
        #expect(req.body.filter.nsfw == false)
        #expect(CatalogLibraryQuery(minimumVotes: 500).allowsLatestSort == false)

        func makeSubject(id: Int, name: String, score: Double, total: Int) throws -> CatalogSubject {
            let json = """
            {"id":\(id),"type":2,"name":"\(name)","rating":{"score":\(score),"total":\(total)},"nsfw":false}
            """
            return try JSONDecoder().decode(CatalogSubject.self, from: Data(json.utf8))
        }
        let strongSubject = try makeSubject(id: 100, name: "Strong", score: 8.2, total: 1200)
        let weakVotes = try makeSubject(id: 101, name: "LowVotes", score: 8.5, total: 80)
        let followed = try makeSubject(id: 102, name: "Followed", score: 9.0, total: 5000)
        let nsfwSubject = try JSONDecoder().decode(CatalogSubject.self, from: Data(
            #"{"id":103,"type":2,"name":"R18","nsfw":true}"#.utf8
        ))
        #expect(query.matchesClientFilters(strongSubject, followedIDs: ["bgm-102"]) == true)
        #expect(query.matchesClientFilters(weakVotes, followedIDs: ["bgm-102"]) == false)
        #expect(query.matchesClientFilters(followed, followedIDs: ["bgm-102"]) == false)

        // Unsupported R18 policies decode for old caches but are normalized to
        // the safe public-catalogue policy; R18 rows still never pass.
        var unsupported = query
        unsupported.nsfwPolicy = .allow
        #expect(unsupported.normalized.nsfwPolicy == .hide)
        #expect(unsupported.searchRequest(offset: 0).body.filter.nsfw == false)
        unsupported.nsfwPolicy = .only
        #expect(unsupported.normalized.nsfwPolicy == .hide)
        #expect(CatalogLibraryQuery(nsfwPolicy: .only).matchesClientFilters(nsfwSubject) == false)
        #expect(CatalogLibraryQuery(nsfwPolicy: .allow).matchesClientFilters(nsfwSubject) == false)
    }

    @Test func sourceRuleFlexibleImportSupportsSingleArrayAndCatalog() throws {
        let singleJSON = """
        {
          "factoryId": "web-selector",
          "version": 2,
          "arguments": {
            "name": "SingleSite",
            "searchConfig": {
              "searchUrl": "https://single.example.com/s/{keyword}",
              "subjectFormatId": "a",
              "channelFormatId": "no-channel"
            }
          }
        }
        """
        let fromSingle = try SourceRuleCatalog.decodeCustomImport(Data(singleJSON.utf8))
        #expect(fromSingle.count == 1)
        #expect(fromSingle[0].name == "SingleSite")

        let fromArray = try SourceRuleCatalog.decodeCustomImport(Data(("[" + singleJSON + "]").utf8))
        #expect(fromArray.count == 1)

        let encoded = try SourceRuleCatalog.encodeCustomRules(fromArray)
        let roundTrip = try SourceRuleCatalog.decodeCustomImport(encoded)
        #expect(roundTrip.count == 1)
        #expect(roundTrip[0].id == fromSingle[0].id)
    }

    @Test func danmakuSimilarityTieBreakerAndTrackLanguageMatching() {
        let candidates = [
            DirectDanmakuCandidate(id: "1", animeTitle: "葬送的芙莉莲 第二季", episodeTitle: "第1话", episodeNumber: "1", source: .search, titleMatched: false),
            DirectDanmakuCandidate(id: "2", animeTitle: "葬送的芙莉莲", episodeTitle: "第1话", episodeNumber: "1", source: .search, titleMatched: false),
        ]
        let ctx = DanmakuMatchContext(source: SourceMatchContext(searchNames: ["葬送的芙莉莲"], sort: 1, ep: 1))
        let verdicts = DanmakuMatcher(context: ctx).rank(candidates)
        #expect(verdicts.first?.candidate.id == "2")

        let trackIdx = SubjectTrackPreference.bestMatchIndex(
            preferredCode: "zh-Hans",
            preferredName: "简体中文",
            options: [
                (languageCode: "en", displayName: "English"),
                (languageCode: "zh-hant", displayName: "繁體中文"),
                (languageCode: "zh", displayName: "简体中文")
            ]
        )
        #expect(trackIdx == 2)
    }

    @Test func sourceSelectionPreferencesRewatchAndTopShelfDeepLinks() {
        let prefs = SourceSelectionPreferences(
            orderedRuleIDs: ["r2", "r1"],
            resolution: .p1080,
            channel: .chineseSubtitle
        )
        let b2 = prefs.scoreBonus(ruleID: "r2", channelName: "简繁中字", episodeTitle: "第1话", height: 1080)
        let b1 = prefs.scoreBonus(ruleID: "r1", channelName: "国语配音", episodeTitle: "第1话", height: 720)
        #expect(b2 > b1)

        let playURL = DokiDeepLink.playURL(subjectID: "bgm-400602", episodeID: "ep-99")!
        #expect(DokiDeepLink.parse(playURL) == .play(subjectID: "bgm-400602", episodeID: "ep-99"))
        let subjectURL = DokiDeepLink.subjectURL(subjectID: "bgm-400602")!
        #expect(DokiDeepLink.parse(subjectURL) == .subject(subjectID: "bgm-400602"))
        let tabURL = DokiDeepLink.tabURL("calendar")!
        #expect(DokiDeepLink.parse(tabURL) == .tab("calendar"))
    }
}
