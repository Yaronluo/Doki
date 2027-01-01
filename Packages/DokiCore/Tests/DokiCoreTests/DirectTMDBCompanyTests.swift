import Foundation
import Testing
@testable import DokiCore

@Suite("TMDB company logos")
struct DirectTMDBCompanyTests {
    @Test func searchCompaniesDecodesLogoPathAndBuildsCDNURL() async throws {
        let query = "Kyoto Animation fixture \(UUID().uuidString)"
        let client = DirectTMDBClient(
            token: "fixture-token",
            http: DirectHTTP { request, _ in
                let path = request.url?.path ?? ""
                #expect(path == "/3/search/company")
                #expect(request.url?.query?.contains("query=Kyoto%20Animation") == true)
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token")
                let body = #"{"page":1,"results":[{"id":5438,"name":"Kyoto Animation","logo_path":"/leZ8GPCL0GneHHayPVnXtB3p0We.png","origin_country":"JP"}],"total_pages":1,"total_results":1}"#
                return DirectResponse(data: Data(body.utf8), status: 200, url: request.url!)
            }
        )
        let companies = try await client.searchCompanies(query: query)
        #expect(companies.count == 1)
        #expect(companies[0].id == 5438)
        #expect(companies[0].name == "Kyoto Animation")
        #expect(companies[0].logoPath == "/leZ8GPCL0GneHHayPVnXtB3p0We.png")
        #expect(
            companies[0].logoURL(width: 780)?.absoluteString
                == "https://image.tmdb.org/t/p/w780/leZ8GPCL0GneHHayPVnXtB3p0We.png"
        )
    }

    @Test func companyWithoutLogoHasNoImageURL() {
        let company = TMDBCompany(id: 1, name: "No Logo", logoPath: nil)
        #expect(company.logoURL() == nil)
        #expect(TMDBCompany(id: 1, name: "Bad", logoPath: "not-a-path").logoURL() == nil)
    }

    @Test func studioSearchAliasesMapsJapaneseStudiosPublishersAndNetworks() {
        #expect(StudioSearchAliases.queries(for: ["芳文社"]).contains("Houbunsha"))
        #expect(StudioSearchAliases.queries(for: ["动画工房"]).contains("Doga Kobo"))
        #expect(StudioSearchAliases.queries(for: ["毎日放送"]).contains("MBS"))
        #expect(StudioSearchAliases.queries(for: ["ムービック"]).contains("Movic"))
        #expect(StudioSearchAliases.queries(for: ["株式会社ムービック"]).contains("Movic"))
        #expect(StudioSearchAliases.queries(for: ["Unknown Brand"]).isEmpty)
    }

    @Test func tmdbClientHarvestsProductionCompaniesAndNetworksFromTVDetail() async throws {
        let tvID = 987654
        let client = DirectTMDBClient(
            token: "fixture-token",
            http: DirectHTTP { request, _ in
                let path = request.url?.path ?? ""
                if path == "/3/tv/\(tvID)" {
                    let body = """
                    {
                      "id": \(tvID),
                      "name": "Test Anime",
                      "production_companies": [
                        {"id": 1001, "name": "Doga Kobo", "logo_path": "/dogakobo.png"},
                        {"id": 1002, "name": "No Logo Co", "logo_path": null}
                      ],
                      "networks": [
                        {"id": 2001, "name": "Tokyo MX", "logo_path": "/tokyomx.png"}
                      ]
                    }
                    """
                    return DirectResponse(data: Data(body.utf8), status: 200, url: request.url!)
                }
                return DirectResponse(data: Data("{}".utf8), status: 200, url: request.url!)
            }
        )

        let detail = try await client.detailSecondaryFallback(mediaType: "tv", mediaID: tvID)
        #expect(detail.studios.count == 3)
        let harvestedStudio = await client.harvestedCompany(matching: ["dogakobo"])
        #expect(harvestedStudio?.id == 1001)
        #expect(harvestedStudio?.logoPath == "/dogakobo.png")

        let harvestedNetwork = await client.harvestedCompany(matching: ["tokyomx"])
        #expect(harvestedNetwork?.id == 2001)
        #expect(harvestedNetwork?.logoPath == "/tokyomx.png")

        let harvestedNoLogo = await client.harvestedCompany(matching: ["nologoco"])
        #expect(harvestedNoLogo == nil)
    }

    @Test func wikidataClientResolvesMovicPNGAndStripsUTMParams() async {
        let client = WikidataStudioLogoClient(
            http: DirectHTTP { request, _ in
                #expect(request.value(forHTTPHeaderField: "User-Agent") == WikidataStudioLogoClient.userAgent)
                let host = request.url?.host ?? ""
                let query = request.url?.query ?? ""
                if host == "www.wikidata.org", query.contains("wbsearchentities") {
                    let body = #"{"search":[{"id":"Q6926811"}]}"#
                    return DirectResponse(data: Data(body.utf8), status: 200, url: request.url!)
                }
                if host == "www.wikidata.org", query.contains("wbgetentities") {
                    let body = """
                    {
                      "entities": {
                        "Q6926811": {
                          "labels": {"en": {"value": "Movic"}, "ja": {"value": "ムービック"}},
                          "claims": {
                            "P31": [{"mainsnak": {"datavalue": {"value": {"id": "Q4830453"}}}}],
                            "P154": [{"mainsnak": {"datavalue": {"value": "Movic logo.png"}}}]
                          }
                        }
                      }
                    }
                    """
                    return DirectResponse(data: Data(body.utf8), status: 200, url: request.url!)
                }
                if host == "commons.wikimedia.org" {
                    let body = """
                    {
                      "query": {
                        "pages": {
                          "1": {
                            "imageinfo": [{
                              "url": "https://upload.wikimedia.org/wikipedia/commons/e/e1/Movic_logo.png?utm_source=test",
                              "thumburl": "https://upload.wikimedia.org/wikipedia/commons/e/e1/Movic_logo.png?utm_source=test",
                              "mime": "image/png",
                              "width": 342,
                              "height": 62
                            }]
                          }
                        }
                      }
                    }
                    """
                    return DirectResponse(data: Data(body.utf8), status: 200, url: request.url!)
                }
                return DirectResponse(data: Data("{}".utf8), status: 404, url: request.url!)
            }
        )

        let (url, sawResponse) = await client.resolveLogo(queries: ["Movic"])
        #expect(sawResponse == true)
        #expect(url?.absoluteString == "https://upload.wikimedia.org/wikipedia/commons/e/e1/Movic_logo.png")
    }

    @Test func wikidataClientAcceptsRasterizedSVGAndRejectsJPEGHumansAndTinyPNGs() async {
        // 1. SVG with PNG thumburl is accepted.
        let svgInfo = WikidataStudioLogoClient.CommonsImageInfo(
            url: "https://upload.wikimedia.org/wikipedia/commons/a/a1/Studio.svg",
            thumburl: "https://upload.wikimedia.org/wikipedia/commons/thumb/a/a1/Studio.svg/800px-Studio.svg.png",
            mime: "image/svg+xml",
            width: 120,
            height: 30
        )
        #expect(
            WikidataStudioLogoClient.selectAcceptableCommonsURL(from: svgInfo)?.absoluteString
                == "https://upload.wikimedia.org/wikipedia/commons/thumb/a/a1/Studio.svg/800px-Studio.svg.png"
        )

        // 2. JPEG is rejected.
        let jpgInfo = WikidataStudioLogoClient.CommonsImageInfo(
            url: "https://upload.wikimedia.org/wikipedia/commons/1/11/Hdymp.JPG",
            thumburl: "https://upload.wikimedia.org/wikipedia/commons/thumb/1/11/Hdymp.JPG/800px-Hdymp.JPG",
            mime: "image/jpeg",
            width: 1000,
            height: 400
        )
        #expect(WikidataStudioLogoClient.selectAcceptableCommonsURL(from: jpgInfo) == nil)

        // 3. Tiny PNG (< 240x40) is rejected (e.g. Futabasha 108x20).
        let tinyPNG = WikidataStudioLogoClient.CommonsImageInfo(
            url: "https://upload.wikimedia.org/wikipedia/commons/2/22/Futabasha_logo.png",
            thumburl: nil,
            mime: "image/png",
            width: 108,
            height: 20
        )
        #expect(WikidataStudioLogoClient.selectAcceptableCommonsURL(from: tinyPNG) == nil)

        // 4. Human entity (P31=Q5) is rejected even if P154 exists.
        let humanClient = WikidataStudioLogoClient(
            http: DirectHTTP { request, _ in
                let query = request.url?.query ?? ""
                if query.contains("wbsearchentities") {
                    return DirectResponse(data: Data(#"{"search":[{"id":"Q999"}]}"#.utf8), status: 200, url: request.url!)
                }
                let body = """
                {
                  "entities": {
                    "Q999": {
                      "labels": {"en": {"value": "Test Person"}},
                      "claims": {
                        "P31": [{"mainsnak": {"datavalue": {"value": {"id": "Q5"}}}}],
                        "P154": [{"mainsnak": {"datavalue": {"value": "Signature.png"}}}]
                      }
                    }
                  }
                }
                """
                return DirectResponse(data: Data(body.utf8), status: 200, url: request.url!)
            }
        )
        let (humanURL, answered) = await humanClient.resolveLogo(queries: ["Test Person"])
        #expect(answered == true)
        #expect(humanURL == nil)
    }
}
