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
}
