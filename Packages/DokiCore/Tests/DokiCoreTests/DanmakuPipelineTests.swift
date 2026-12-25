import Foundation
import Testing
@testable import DokiCore

private final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0
    var value: Int { lock.withLock { storage } }
    func increment() { lock.withLock { storage += 1 } }
}

private final class ClockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ value: Date = .now) { self.value = value }
    func now() -> Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

struct DanmakuPipelineTests {
    private func comment(_ id: String, _ text: String = "test") -> DirectDanmakuComment {
        .init(id: id, seconds: 1, mode: 1, color: 0xFFFFFF, text: text)
    }

    @Test func relatedCommentsAreClassifiedWithoutStoringUserIDs() {
        let raw = Data(#"""
        [{"cid":1,"p":"1,1,16777215,[BiliBili]user-a","m":"bili"},
         {"cid":2,"p":"1,1,16777215,[Acfun]user-b","m":"acfun"},
         {"cid":3,"p":"1,1,16777215,[Gamer]user-c","m":"baha"},
         {"cid":4,"p":"1,1,16777215,plain-user","m":"dd"},
         {"cid":5,"p":"1,1,16777215,[Tucao]user-d","m":"tucao"}]
        """#.utf8)
        let rows = DirectDanmakuClient.normalize(try! JSONDecoder().decode([DanmakuRawComment].self, from: raw))
        let services = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.service) })
        #expect(services["1"] == .bilibili)
        #expect(services["2"] == .acfun)
        #expect(services["3"] == .baha)
        #expect(services["4"] == .dandanplay)
        #expect(services["5"] == .tucao)
    }

    @Test func episodeTitleNormalizationStripsOnlyTheNumberPrefix() {
        #expect(DanmakuEpisodeTitle.normalize("第18话 ラム") == "ラム")
        #expect(DanmakuEpisodeTitle.normalize("第 3 話：开学") == ":开学")
        #expect(DanmakuEpisodeTitle.normalize("Episode 7") == "episode7")
        #expect(DanmakuEpisodeTitle.normalize("第1话") == "")
    }

    @Test func diskCacheRespectsAgeAndClears() async throws {
        let clock = ClockBox()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-danmaku-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = DanmakuCache(directory: directory, now: { clock.now() })
        await cache.save(key: "episode:1", comments: [comment("1")])
        #expect(await cache.load(key: "episode:1", maxAge: 60)?.count == 1)
        clock.advance(120)
        #expect(await cache.load(key: "episode:1", maxAge: 60) == nil)
        #expect(await cache.load(key: "episode:1", maxAge: 600)?.count == 1)
        await cache.clear()
        #expect(await cache.size() == 0)
    }

    @Test func quotaStopsFurtherRequestsAndKeepsTheMessageDistinct() async throws {
        let counter = CounterBox()
        let http = DirectHTTP { request, _ in
            counter.increment()
            let body = #"{"success":false,"errorCode":429,"errorMessage":"quota exhausted"}"#
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }
        let client = DirectDanmakuClient(appID: "test", secret: "secret", http: http)
        await #expect(throws: (any Error).self) {
            try await client.comments(episodeID: "1")
        }
        await #expect(throws: (any Error).self) {
            try await client.comments(episodeID: "1")
        }
        #expect(counter.value == 1)
    }

    @Test func invalidTimestampIsCorrectedFromTheDateHeaderOnce() async throws {
        let counter = CounterBox()
        let serverDate = Date.now.addingTimeInterval(600)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        let http = DirectHTTP { request, _ in
            counter.increment()
            if counter.value == 1 {
                return .init(
                    data: Data(),
                    status: 403,
                    headers: [
                        "x-error-message": "Invalid Timestamp",
                        "date": formatter.string(from: serverDate),
                    ],
                    url: request.url!
                )
            }
            let body = #"{"comments":[{"cid":1,"p":"1,1,16777215,user","m":"ok"}]}"#
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }
        let client = DirectDanmakuClient(appID: "test", secret: "secret", http: http)
        let rows = try await client.comments(episodeID: "1")
        #expect(rows.map(\.id) == ["1"])
        #expect(counter.value == 2)
    }

    @Test func lookupUsesAliasesTitleMatchAndCombinedSeasonNumbering() async throws {
        let requests = CounterBox()
        let http = DirectHTTP { request, _ in
            requests.increment()
            let path = request.url!.path
            if path.contains("/bangumi/bgmtv/42") {
                let body = #"""
                {"success":true,"bangumi":{"animeTitle":"Synthetic","episodes":[
                  {"episodeId":1,"episodeTitle":"第1话","episodeNumber":"1"},
                  {"episodeId":18,"episodeTitle":"第18话 ラム","episodeNumber":"18"}
                ]}}
                """#
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            }
            let body = #"{"success":true,"animes":[]}"#
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }
        let client = DirectDanmakuClient(appID: "test", secret: "secret", http: http)
        let lookup = DirectDanmakuLookup(
            subjectID: 42,
            title: "Synthetic Season 2",
            aliases: ["Synthetic Alias"],
            episodeNumbers: [7, 18],
            episodeTitles: ["ラム"],
            splitSeason: true,
            seasonNumber: 18,
            partEpisodeCount: 12
        )
        let candidates = try await client.candidates(for: lookup)
        #expect(candidates.map(\.id) == ["18"])
        #expect(candidates.first?.titleMatched == true)
        #expect(requests.value == 1)
    }

    @Test func titleSearchOmitsTheEpisodeQueryAndMergesAliasResults() async throws {
        let queries = CounterBox()
        let http = DirectHTTP { request, _ in
            queries.increment()
            let url = request.url!.absoluteString
            #expect(!url.contains("episode="))
            let body: String
            if url.contains("K-ON") {
                body = #"{"success":true,"animes":[{"animeTitle":"K-ON!!","episodes":[{"episodeId":9,"episodeTitle":"第1话 正片","episodeNumber":"1"}]}]}"#
            } else {
                body = #"{"success":true,"animes":[]}"#
            }
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }
        let client = DirectDanmakuClient(appID: "test", secret: "secret", http: http)
        let lookup = DirectDanmakuLookup(
            subjectID: 0,
            title: "轻音少女",
            aliases: ["K-ON!!"],
            episodeNumbers: [1],
            episodeTitles: ["正片"]
        )
        let candidates = try await client.candidates(for: lookup)
        #expect(candidates.map(\.id) == ["9"])
        #expect(candidates.first?.titleMatched == true)
        #expect(queries.value == 2)
    }

    @Test func legacyUnknownServiceInCachedCommentDecodesSafelyAsOther() throws {
        let raw = #"{"id":"1001","seconds":12.5,"mode":1,"color":16777215,"text":"legacy","service":"animeko"}"#
        let decoded = try JSONDecoder().decode(DirectDanmakuComment.self, from: Data(raw.utf8))
        #expect(decoded.id == "1001")
        #expect(decoded.service == .other)
    }
}
