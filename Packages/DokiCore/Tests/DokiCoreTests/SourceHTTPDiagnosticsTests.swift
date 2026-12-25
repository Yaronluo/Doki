import Foundation
import Testing
@testable import DokiCore

/// Host HTTP evidence only. It is never an AVPlayer or tvOS playback pass.
struct SourceHTTPDiagnosticsTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DOKI_SOURCE_HTTP_DIAGNOSTIC"] == "1"))
    func dm84PublicHTTPStages() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["DOKI_VALIDATION_CATALOG"])
        let rules = try SourceRuleCatalog.decode(Data(contentsOf: URL(fileURLWithPath: path))).rules
        let rule = try #require(rules.first { $0.arguments.searchConfig.nativeResolver == "dm84-player-api" })
        let base = DirectHTTP()
        let http = DirectHTTP { request, limit in
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            let response = try await base.send(request, maxBytes: limit)
            let host = request.url?.host ?? ""
            let stage = host == "dmbus.cc" ? "page" : request.url?.path == "/api/parse" ? "parse_api" : request.url?.pathExtension == "m3u8" ? "manifest" : "player"
            print("HOST_SOURCE_HTTP stage=\(stage) method=\(request.httpMethod ?? "GET") status=\(response.status)")
            return response
        }
        let client = OnlineSourceClient(http: http)
        let works = try await client.search("葬送的芙莉莲", rule: rule)
        let work = try #require(works.first { OnlinePlaybackCoordinator.normalizedTitle($0.name) == OnlinePlaybackCoordinator.normalizedTitle("葬送的芙莉莲") })
        let episodes = try await client.episodes(work, rule: rule).filter { $0.number == 1 }
        var resolved = 0
        for episode in episodes.prefix(2) {
            do { _ = try await client.resolve(episode, rule: rule); resolved += 1 }
            catch { print("HOST_SOURCE_HTTP failed=\(error.localizedDescription)") }
        }
        #expect(resolved > 0)
    }
}
