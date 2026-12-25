import Foundation
import Testing
@testable import DokiCore

struct SourceObservationTests {
    @Test func emptyHealthHasNoObservationRows() {
        let observation = SourceObservation(health: nil)
        #expect(observation.isEmpty)
        #expect(SourceObservation.emptyMessage == "这台电视暂无实播记录。")
        #expect(SourceObservation(health: SourceHealth()).isEmpty)
    }

    @Test func enabledSourceWithOnlyFailuresReportsTheStage() {
        var health = SourceHealth()
        health.recordFailure(now: Date(timeIntervalSince1970: 1_800_000_000))
        health.lastFailureStage = "resolution"
        let observation = SourceObservation(health: health, now: Date(timeIntervalSince1970: 1_800_000_100))
        #expect(observation.entries.contains { $0.id == "failure" && $0.value.contains("解析失败") })
        #expect(observation.entries.contains { $0.id == "counts" })
    }

    @Test func laterFailureHidesAnOlderSuccessButKeepsStatistics() {
        var health = SourceHealth()
        health.recordSuccess(now: Date(timeIntervalSince1970: 100))
        health.lastHeight = 1080
        health.recordFailure(now: Date(timeIntervalSince1970: 200))
        health.lastFailureStage = "search"
        let observation = SourceObservation(health: health, now: Date(timeIntervalSince1970: 300))
        // Both observations stay visible: an old success is still a fact, and
        // the newer failure is marked as the current outcome.
        #expect(observation.entries.contains { $0.id == "success" })
        #expect(observation.entries.contains { $0.id == "failure" && $0.isFailure })
        let failure = observation.entries.first { $0.id == "failure" }
        #expect(failure?.value.contains("搜索无结果") == true)
    }

    @Test func playbackObservationCarriesResolutionAndStalls() {
        var health = SourceHealth()
        health.recordPlayback(.init(sessionID: UUID(), startupSeconds: 1.25, playedSeconds: 42,
                                    stalls: 1, stalledSeconds: 0.5, height: 1080))
        let observation = SourceObservation(health: health, now: .now)
        #expect(observation.entries.contains { $0.id == "success" && $0.value.contains("1080p") })
        #expect(observation.entries.contains { $0.id == "startup" && $0.value.contains("起播 1.2") })
        #expect(observation.entries.contains { $0.id == "stalls" })
    }

    @Test func openCircuitIsReportedAsAutomaticSchedulingOnly() {
        var health = SourceHealth()
        health.circuitOpenUntil = Date(timeIntervalSince1970: 1_800_000_600)
        let observation = SourceObservation(health: health, now: Date(timeIntervalSince1970: 1_800_000_000))
        let cooldown = observation.entries.first { $0.id == "cooldown" }
        #expect(cooldown?.value.contains("手动仍可尝试") == true)
    }

    @Test func subscriptionCatalogCountsStationsAndDecodesAnimekoMediaSources() throws {
        // Main repository ships zero bundled streaming site rules; verify catalog
        // counting and Animeko-compatible subscription decoding with synthetic rules.
        let animekoJSON = """
        {
          "name": "社区聚合测试",
          "mediaSources": [
            {
              "id": "animeko-web-one",
              "factoryId": "web-selector",
              "version": 2,
              "arguments": {
                "name": "站点甲",
                "tier": "t0",
                "searchConfig": {
                  "searchUrl": "https://site-a.example/search?wd={keyword}",
                  "subjectFormatId": "a",
                  "channelFormatId": "index-grouped"
                }
              }
            },
            {
              "id": "animeko-maccms",
              "factoryId": "maccms-json-api",
              "arguments": {
                "name": "站点乙",
                "tier": 1,
                "searchConfig": {
                  "searchUrl": "https://site-b.example/api.php/provide/vod/?ac=detail&wd={keyword}"
                }
              }
            },
            {
              "id": "mikan-bt",
              "factoryId": "mikan",
              "version": 1,
              "arguments": { "name": "蜜柑计划 BT" }
            },
            {
              "id": "dmhy-rss",
              "factoryId": "rss",
              "version": 1,
              "arguments": { "name": "动漫花园 RSS" }
            },
            {
              "id": "leaked-cred",
              "factoryId": "web-selector",
              "version": 2,
              "arguments": {
                "name": "敏感源",
                "authorization": "Bearer secret",
                "searchConfig": {
                  "searchUrl": "https://bad.example/search?wd={keyword}",
                  "subjectFormatId": "a",
                  "channelFormatId": "index-grouped"
                }
              }
            }
          ]
        }
        """
        let report = try SourceRuleCatalog.decodeSubscription(Data(animekoJSON.utf8))
        #expect(report.catalogName == "社区聚合测试")
        #expect(report.rules.count == 2)
        #expect(report.rules[0].id == "animeko-web-one")
        #expect(report.rules[0].arguments.tier == 0)
        #expect(report.rules[1].id == "animeko-maccms")
        #expect(report.rules[1].version == 1)
        #expect(report.skippedNonOnline == 2)
        #expect(report.skippedUnsafe == 1)
        #expect(report.skippedCount == 3)
        #expect(report.skippedSummary?.contains("2 条 BT/RSS") == true)
        #expect(OnlineSourceSites.summary(report.rules.map(\.name)) == "2 条规则 · 2 个站点")
        #expect(OnlineSourceSites.siteName("稀饭动漫 Next · 维护") == OnlineSourceSites.siteName("稀饭动漫 · 维护"))

        // URL validation allows benign query params (?raw=1) and rejects credential params & HTTP.
        #expect(SourceSubscriptionURL.validate("https://example.com/css1.json?raw=1&v=2") != nil)
        #expect(SourceSubscriptionURL.validate("http://example.com/css1.json") == nil)
        #expect(SourceSubscriptionURL.validate("https://example.com/css1.json?token=abc") == nil)
        #expect(SourceSubscriptionURL.validate("https://user:pass@example.com/css1.json") == nil)

        // Deep link round-trip for doki://subscribe?url=...&name=...
        let subDeepLink = try #require(DokiDeepLink.subscribeURL(url: "https://example.com/css1.json?raw=1", name: "聚合源"))
        #expect(DokiDeepLink.parse(subDeepLink) == .subscribe(url: "https://example.com/css1.json?raw=1", name: "聚合源"))
        #expect(DokiDeepLink.parse(URL(string: "doki://subscribe?url=http%3A%2F%2Fexample.com%2Fbad.json")!) == nil)
    }

    @Test func multiEcosystemDecodersCoverMajoSissiTVBoxLibreTVAndKazumiXPath() throws {
        // 1. MajoSissi nested `exportedMediaSourceDataList.mediaSources`
        let majoJSON = """
        {
          "exportedMediaSourceDataList": {
            "mediaSources": [
              {
                "factoryId": "web-selector",
                "version": 2,
                "arguments": {
                  "name": "MajoSissi 番剧站",
                  "searchConfig": {
                    "searchUrl": "https://majo.example/search?wd={keyword}",
                    "subjectFormatId": "indexed",
                    "channelFormatId": "index-grouped"
                  }
                }
              }
            ]
          }
        }
        """
        let majoReport = try SourceRuleCatalog.decodeSubscription(Data(majoJSON.utf8))
        #expect(majoReport.rules.count == 1)
        #expect(majoReport.rules[0].name == "MajoSissi 番剧站")

        // 2. TVBox / ZY-Player `sites` (accepts type 1 MacCMS, skips type 3 Android jar spiders)
        let tvboxJSON = """
        {
          "sites": [
            {"key": "anime_zy", "name": "动漫资源站", "type": 1, "api": "https://anime.example/api.php/provide/vod/"},
            {"key": "csp_android", "name": "Android 爬虫", "type": 3, "api": "csp_Bili"}
          ]
        }
        """
        let tvboxReport = try SourceRuleCatalog.decodeSubscription(Data(tvboxJSON.utf8))
        #expect(tvboxReport.rules.count == 1)
        #expect(tvboxReport.rules[0].factoryId == "maccms-json-api")
        #expect(tvboxReport.rules[0].name == "动漫资源站")
        #expect(tvboxReport.rules[0].arguments.searchConfig.searchUrl.contains("ac=detail&wd={keyword}"))
        #expect(tvboxReport.skippedNonOnline == 1)

        // 3. LibreTV / MoonTV `api_site` map
        let libreJSON = """
        {
          "api_site": {
            "bangumi_api": {
              "api": "https://libre.example/api.php/provide/vod",
              "name": "Libre 番剧源"
            }
          }
        }
        """
        let libreReport = try SourceRuleCatalog.decodeSubscription(Data(libreJSON.utf8))
        #expect(libreReport.rules.count == 1)
        #expect(libreReport.rules[0].factoryId == "maccms-json-api")
        #expect(libreReport.rules[0].name == "Libre 番剧源")

        // 4. Kazumi rule JSON + kazumi:// Base64 + real libxml2 XPath HTML parsing
        let kazumiRuleJSON = """
        {
          "api": "4",
          "type": "anime",
          "name": "KazumiTest",
          "version": "1.3",
          "useWebview": true,
          "baseURL": "https://kz.example/",
          "searchURL": "https://kz.example/search?wd=@keyword",
          "searchList": "//div[@class='card']",
          "searchName": "//h3/a/text()",
          "searchResult": "//h3/a",
          "chapterRoads": "//ul[@class='road']",
          "chapterResult": "//li/a"
        }
        """
        let kzReport = try SourceRuleCatalog.decodeSubscription(Data(kazumiRuleJSON.utf8))
        #expect(kzReport.rules.count == 1)
        let kzRule = kzReport.rules[0]
        #expect(kzRule.factoryId == "kazumi-xpath")
        #expect(kzRule.supported)

        let kazumiLink = "kazumi://" + Data(kazumiRuleJSON.utf8).base64EncodedString()
        let importedFromLink = try SourceRuleCatalog.decodeCustomImport(Data(kazumiLink.utf8))
        #expect(importedFromLink.count == 1)
        #expect(importedFromLink[0].factoryId == "kazumi-xpath")

        let searchHTML = """
        <html><body>
          <div class="card"><h3><a href="/anime/101">葬送的芙莉莲</a></h3></div>
          <div class="card"><h3><a href="/anime/102">孤独摇滚！</a></h3></div>
        </body></html>
        """
        let baseURL = URL(string: "https://kz.example/")!
        let subjects = OnlineSourceClient.parseKazumiSubjects(html: searchHTML, baseURL: baseURL, rule: kzRule)
        #expect(subjects.map(\.name) == ["葬送的芙莉莲", "孤独摇滚！"])
        #expect(subjects[0].url.absoluteString == "https://kz.example/anime/101")

        let detailHTML = """
        <html><body>
          <ul class="road">
            <li><a href="/play/101-1">第01话</a></li>
            <li><a href="/play/101-2">第02话</a></li>
          </ul>
          <ul class="road">
            <li><a href="/play/101-b-1">EP01</a></li>
          </ul>
        </body></html>
        """
        let episodes = OnlineSourceClient.parseKazumiEpisodes(
            html: detailHTML,
            baseURL: baseURL,
            subjectURL: subjects[0].url,
            rule: kzRule
        )
        #expect(episodes.count == 3)
        #expect(episodes[0].number == 1)
        #expect(episodes[0].channel == "线路 1")
        #expect(episodes[1].number == 2)
        #expect(episodes[2].number == 1)
        #expect(episodes[2].channel == "线路 2")

        // 5. Kazumi repository index.json detection
        let indexJSON = """
        [
          {"name": "7sefun", "version": "1.3", "useNativePlayer": true, "antiCrawlerEnabled": false, "lastUpdate": 1786362131000},
          {"name": "AGE", "version": "1.6", "useNativePlayer": true, "antiCrawlerEnabled": false, "lastUpdate": 1793200411000}
        ]
        """
        let entries = try #require(SourceRuleCatalog.detectKazumiIndex(Data(indexJSON.utf8)))
        #expect(entries.map(\.name) == ["7sefun", "AGE"])
    }

    @Test func siteGroupingKeepsDistinctStationsApart() {
        #expect(OnlineSourceSites.siteCount(["A", "B", "C"]) == 3)
        #expect(OnlineSourceSites.siteCount(["A · 维护", "A"]) == 1)
        #expect(OnlineSourceSites.siteName("AkiAnime · 维护") == "AkiAnime")
        #expect(OnlineSourceSites.siteName("七色番") == "七色番")
        // A bare "Next" never collapses to an empty name.
        #expect(OnlineSourceSites.siteName("Next") == "Next")
    }
}
