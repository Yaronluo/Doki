import Foundation
import Testing
@testable import DokiCore

@Suite("Bangumi route policy")
struct BangumiRouteTests {
    private let request = URLRequest(url: URL(string: "https://api.bgm.tv/calendar")!)

    @Test("Cloud mode routes to built-in or custom acceleration root with full request timeout")
    func cloudPrioritizesCustomWithFullTimeout() async throws {
        let stub = StubBangumiTransport([
            "api.bgm.relay.example": [.response(statusCode: 200, body: "{}", contentType: "application/json")],
            "api.bgm.tv": [.response(statusCode: 200, body: "{}", contentType: "application/json")],
        ])
        let policy = BangumiRoutePolicy(
            configuration: .init(
                mode: .cloud,
                customRoot: "bgm.relay.example",
                isBuiltInCustomRoot: true,
                requestTimeout: 12
            ),
            transport: stub
        )
        #expect(policy.preferredRoute.label == "内置云端加速")
        let response = try await policy.send(request)
        #expect(response.route.kind == .custom)
        #expect(response.route.isBuiltIn == true)
        #expect(response.route.label == "内置云端加速")
        let sent = await stub.requests
        #expect(sent.map(\.host) == ["api.bgm.relay.example"])
        #expect(sent[0].timeout == 12, "Cloud acceleration must always use the full request timeout")
    }

    @Test("Cloud mode falls back to official on failure, cools down after repeated failures, then auto-recovers")
    func cloudFailureFallsBackToOfficialCoolsDownAndRecovers() async throws {
        let clock = RouteClock()
        let stub = StubBangumiTransport([
            "api.bgm.relay.example": [
                .response(statusCode: 502, body: "Bad Gateway", contentType: "text/plain"),
                .response(statusCode: 502, body: "Bad Gateway", contentType: "text/plain"),
                .response(statusCode: 200, body: "{}", contentType: "application/json"),
            ],
            "api.bgm.tv": [
                .response(statusCode: 200, body: "{}", contentType: "application/json"),
                .response(statusCode: 200, body: "{}", contentType: "application/json"),
                .response(statusCode: 200, body: "{}", contentType: "application/json"),
            ],
        ])
        let policy = BangumiRoutePolicy(
            configuration: .init(
                mode: .cloud,
                customRoot: "bgm.relay.example",
                isBuiltInCustomRoot: true,
                requestTimeout: 12,
                customCooldown: 60
            ),
            transport: stub,
            clock: { clock.now }
        )

        // First transient failure falls back for this request without immediately cooling down cloud.
        let r1 = try await policy.send(request)
        #expect(r1.route == .official)
        #expect(policy.currentStatus.active == .official)

        // Second consecutive public failure arms the 60s cooldown.
        let r2 = try await policy.send(request)
        #expect(r2.route == .official)

        // During cooldown (30s): skips failed cloud root and goes straight to official.
        clock.advance(30)
        let r3 = try await policy.send(request)
        #expect(r3.route == .official)

        // After cooldown (61s): cloud root is healthy again and automatically regains primary.
        clock.advance(31)
        let r4 = try await policy.send(request)
        #expect(r4.route.kind == .custom)
        #expect(await stub.requestedHosts == [
            "api.bgm.relay.example",
            "api.bgm.tv",
            "api.bgm.relay.example",
            "api.bgm.tv",
            "api.bgm.tv",
            "api.bgm.relay.example",
        ])
    }

    @Test("Authenticated upstream 5xx via cloud falls back without poisoning public cloud archive")
    func authenticatedFailureDoesNotPoisonPublicCloudRoute() async throws {
        let stub = StubBangumiTransport([
            "api.bgm.relay.example": [
                .response(statusCode: 502, body: "Bad Gateway", contentType: "text/plain"),
                .response(statusCode: 502, body: "Bad Gateway", contentType: "text/plain"),
                .response(statusCode: 200, body: "{}", contentType: "application/json"),
            ],
            "api.bgm.tv": [
                .response(statusCode: 200, body: "{}", contentType: "application/json"),
                .response(statusCode: 200, body: "{}", contentType: "application/json"),
            ],
        ])
        let policy = BangumiRoutePolicy(
            configuration: .init(
                mode: .cloud,
                customRoot: "bgm.relay.example",
                isBuiltInCustomRoot: true,
                requestTimeout: 12,
                customCooldown: 60
            ),
            transport: stub
        )
        var authed = URLRequest(url: URL(string: "https://api.bgm.tv/v0/me")!)
        authed.setValue("Bearer secret", forHTTPHeaderField: "Authorization")

        let a1 = try await policy.send(authed)
        let a2 = try await policy.send(authed)
        #expect(a1.route == .official)
        #expect(a2.route == .official)

        // Public catalog request still tries healthy cloud archive immediately.
        let pub = try await policy.send(request)
        #expect(pub.route.kind == .custom)
    }

    @Test("Official mode strictly uses official bgm.tv and ignores configured cloud root")
    func officialModeStrictlyUsesOfficial() async throws {
        let stub = StubBangumiTransport([
            "api.bgm.relay.example": [.response(statusCode: 200, body: "{}", contentType: "application/json")],
            "api.bgm.tv": [.failure(.timedOut)],
        ])
        let policy = BangumiRoutePolicy(
            configuration: .init(
                mode: .official,
                customRoot: "bgm.relay.example",
                isBuiltInCustomRoot: true,
                requestTimeout: 12
            ),
            transport: stub
        )
        #expect(policy.preferredRoute == .official)
        #expect(policy.preferredRoute.label == "官方直连")
        await #expect(throws: URLError.self) {
            _ = try await policy.send(request)
        }
        #expect(await stub.requestedHosts == ["api.bgm.tv"])
    }

    @Test("Cloud mode without a custom root falls directly to official")
    func cloudWithoutRootUsesOfficial() async throws {
        let stub = StubBangumiTransport([
            "api.bgm.tv": [.response(statusCode: 200, body: "{}", contentType: "application/json")],
        ])
        let policy = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: nil),
            transport: stub
        )
        #expect(policy.preferredRoute == .official)
        let res = try await policy.send(request)
        #expect(res.route == .official)
        #expect(await stub.requestedHosts == ["api.bgm.tv"])
    }

    @Test("A non-retryable request never falls back to another route")
    func nonRetryableStopsAfterFirstFailure() async throws {
        let stub = StubBangumiTransport([
            "api.bgm.relay.example": [.failure(.timedOut)],
            "api.bgm.tv": [.response(statusCode: 200, body: "{}", contentType: "application/json")],
        ])
        let policy = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: "bgm.relay.example", requestTimeout: 1),
            transport: stub
        )

        do {
            _ = try await policy.send(request, retryable: false)
            Issue.record("Expected the non-retryable request to throw")
        } catch {
            #expect(await stub.requestedHosts == ["api.bgm.relay.example"])
        }
    }

    @Test("A 404 is an answer, not a route failure")
    func clientErrorDoesNotFallBack() async throws {
        let stub = StubBangumiTransport([
            "api.bgm.relay.example": [.response(statusCode: 404, body: "{}", contentType: "application/json")],
            "api.bgm.tv": [.response(statusCode: 200, body: "{}", contentType: "application/json")],
        ])
        let policy = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: "bgm.relay.example", requestTimeout: 1),
            transport: stub
        )

        let result = try await policy.send(request)
        #expect(result.statusCode == 404)
        #expect(await stub.requestedHosts == ["api.bgm.relay.example"])
    }

    @Test("An HTML anti-bot page on an API host falls back to official")
    func htmlFallsBack() async throws {
        let stub = StubBangumiTransport([
            "api.bgm.relay.example": [.response(statusCode: 200, body: "<html>challenge</html>", contentType: "text/html; charset=utf-8")],
            "api.bgm.tv": [.response(statusCode: 200, body: "{}", contentType: "application/json")],
        ])
        let policy = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: "bgm.relay.example", requestTimeout: 1),
            transport: stub
        )

        let result = try await policy.send(request)
        #expect(result.route == .official)
        #expect(result.statusCode == 200)
    }

    @Test("HTTP 429 rate-limit fails over to official instead of sticking")
    func rateLimitFailsOverToOfficial() async throws {
        let stub = StubBangumiTransport([
            "api.bgm.relay.example": [.response(statusCode: 429, body: "Too Many Requests", contentType: "text/plain")],
            "api.bgm.tv": [.response(statusCode: 200, body: "{}", contentType: "application/json")],
        ])
        let policy = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: "bgm.relay.example", isBuiltInCustomRoot: true, requestTimeout: 8),
            transport: stub
        )
        let response = try await policy.send(request)
        #expect(response.statusCode == 200)
        #expect(response.route == .official)
        #expect(policy.currentStatus.active == .official)
        #expect(await stub.requestedHosts == ["api.bgm.relay.example", "api.bgm.tv"])
    }

    @Test("Idempotent account writes fail over from cloud root to official")
    func idempotentWritesFailOverFromCloudToOfficial() async throws {
        let stub = StubBangumiTransport([
            "api.bgm.relay.example": [.response(statusCode: 502, body: "Bad Gateway", contentType: "text/plain")],
            "api.bgm.tv": [.response(statusCode: 204, body: "", contentType: "application/json")],
        ])
        let policy = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: "bgm.relay.example", isBuiltInCustomRoot: true, requestTimeout: 10),
            transport: stub
        )
        let client = DirectBangumiClient(routePolicy: policy)
        try await client.setEpisodeWatched(subjectID: 400602, episodeIDs: [1001], watched: true, token: "secret-token")
        #expect(await stub.requestedHosts == ["api.bgm.relay.example", "api.bgm.tv"])
    }

    @Test("Image hosts map between cloud root and official while rewriting legacy mirror hosts")
    func imageMapping() {
        let cloud = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: "bgm.example", isBuiltInCustomRoot: false),
            transport: StubBangumiTransport([:])
        )
        #expect(cloud.currentImageHost == "lain.bgm.example")
        #expect(cloud.imageURL("https://lain.bgm.tv/pic/cover/l/test.jpg")?.host == "lain.bgm.example")
        #expect(cloud.imageURL("https://lain.bangumi.lat/pic/cover/l/test.jpg")?.host == "lain.bgm.example")
        #expect(cloud.imageURL("https://lain.agm.lat/pic/cover/l/test.jpg")?.host == "lain.bgm.example")
        #expect(cloud.imageURL("https://lain.bgm.tv.evil.example/pic/cover/l/test.jpg") == nil)
        #expect(cloud.imageURL("https://user:password@lain.bgm.tv/test.jpg") == nil)
        #expect(cloud.imageURL("https://lain.bgm.tv:8443/test.jpg") == nil)
        #expect(cloud.imageURL("https://127.0.0.1/test.jpg") == nil)
        #expect(cloud.alternateImageURL(URL(string: "https://lain.bgm.example/pic/cover/l/test.jpg"))?.host == "lain.bgm.tv")
        #expect(cloud.alternateImageURL(URL(string: "https://lain.bgm.tv/pic/cover/l/test.jpg"))?.host == "lain.bgm.example")
        #expect(cloud.alternateImageURL(URL(string: "https://evil.example/test.jpg")) == nil)

        let official = BangumiRoutePolicy(
            configuration: .init(mode: .official, customRoot: "bgm.example"),
            transport: StubBangumiTransport([:])
        )
        #expect(official.imageURL("https://lain.bangumi.lat/pic/cover/l/test.jpg")?.host == "lain.bgm.tv")
        #expect(official.imageURL("https://lain.bgm.example/pic/cover/l/test.jpg")?.host == "lain.bgm.tv")
        #expect(official.alternateImageURL(URL(string: "https://lain.bgm.tv/pic/cover/l/test.jpg")) == nil)

        let cloudWithoutRoot = BangumiRoutePolicy(configuration: .init(mode: .cloud), transport: StubBangumiTransport([:]))
        #expect(cloudWithoutRoot.currentImageHost == "lain.bgm.tv")
        #expect(cloudWithoutRoot.alternateImageURL(URL(string: "https://lain.bgm.tv/pic/cover/l/test.jpg")) == nil)
    }

    @Test("Custom roots reject ports, IPs and malformed labels")
    func rootNormalization() {
        #expect(BangumiRoute.normalizedRoot("https://api.bgm.example/path") == "bgm.example")
        #expect(BangumiRoute.normalizedRoot("bgm.example") == "bgm.example")
        #expect(BangumiRoute.normalizedRoot("api.bgm.example") == "bgm.example")
        #expect(BangumiRoute.normalizedRoot("bgm.example:443") == nil)
        #expect(BangumiRoute.normalizedRoot("127.0.0.1") == nil)
        #expect(BangumiRoute.normalizedRoot("localhost") == nil)
        #expect(BangumiRoute.normalizedRoot("https://bgm.example/a/b") == "bgm.example")
    }

    @Test("Legacy stored route raw values migrate cleanly to two-mode BangumiRouteMode")
    func legacyRawValueMigration() throws {
        #expect(BangumiRouteMode.fromStoredRawValue("cloud") == .cloud)
        #expect(BangumiRouteMode.fromStoredRawValue("auto") == .cloud)
        #expect(BangumiRouteMode.fromStoredRawValue("custom") == .cloud)
        #expect(BangumiRouteMode.fromStoredRawValue("encrypted") == .cloud)
        #expect(BangumiRouteMode.fromStoredRawValue("mirror") == .cloud)
        #expect(BangumiRouteMode.fromStoredRawValue("official") == .official)
        #expect(BangumiRouteMode.fromStoredRawValue("unknown") == nil)

        let decodedLegacy = try JSONDecoder().decode(BangumiRouteMode.self, from: Data(#""encrypted""#.utf8))
        #expect(decodedLegacy == .cloud)
    }

    @Test("A cloud image accepted by the route policy reaches Subject.posterURL")
    func cloudImageInSubject() throws {
        let policy = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: "bgm.example"),
            transport: StubBangumiTransport([:])
        )
        let data = Data(#"{"id":1,"name":"x","images":{"large":"https://lain.bgm.tv/pic/cover/l/x.jpg"}}"#.utf8)
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: data)
            .subject(imageURL: { policy.imageURL($0) })
        #expect(subject.posterURL?.host == "lain.bgm.example")
    }

    @Test("preferredImageURL, preferredWebURL, and upgradedCardCoverURL respect user custom vs built-in root")
    func customImageAndWebURLHelpers() {
        let userCustomPolicy = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: "bgm.example", isBuiltInCustomRoot: false),
            transport: StubBangumiTransport([:])
        )
        let avatar = URL(string: "https://lain.bgm.tv/r/400/pic/crt/l/1.jpg")!
        #expect(userCustomPolicy.preferredImageURL(avatar).host == "lain.bgm.example")
        let subjectWeb = URL(string: "https://bgm.tv/subject/42")!
        #expect(userCustomPolicy.preferredWebURL(for: subjectWeb).absoluteString == "https://bgm.example/subject/42")

        // Built-in cloud acceleration keeps canonical bgm.tv external links so browser opens never hit API-only relays.
        let builtInPolicy = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: "bgm.relay.example", isBuiltInCustomRoot: true),
            transport: StubBangumiTransport([:])
        )
        #expect(builtInPolicy.preferredImageURL(avatar).host == "lain.bgm.relay.example")
        #expect(builtInPolicy.preferredWebURL(for: subjectWeb).absoluteString == "https://bgm.tv/subject/42")

        let customCover = URL(string: "https://lain.bgm.example/r/400/pic/cover/l/test.jpg")!
        #expect(CatalogSubject.upgradedCardCoverURL(customCover, width: 600)?.absoluteString == "https://lain.bgm.example/r/600/pic/cover/l/test.jpg")
        #expect(CatalogSubject.originalCoverURL(customCover)?.absoluteString == "https://lain.bgm.example/pic/cover/l/test.jpg")
    }

    @Test func routePolicyAllowsHTMLOnTokenCreatePageWhileRejectingHTMLOnOtherNextAPIPaths() async throws {
        let transport = StubBangumiTransport([
            "next.bgm.tv": [
                .response(statusCode: 200, body: "<input name=csrf_token value=ok>", contentType: "text/html; charset=utf-8"),
                .response(statusCode: 200, body: "<html>blocked</html>", contentType: "text/html; charset=utf-8"),
            ],
        ])
        let policy = BangumiRoutePolicy(
            configuration: .init(mode: .official),
            transport: transport
        )

        var createReq = URLRequest(url: URL(string: "https://next.bgm.tv/demo/access-token/create")!)
        createReq.setValue("chii_auth=synthetic", forHTTPHeaderField: "Cookie")
        let htmlResp = try await policy.send(createReq, retryable: false, requireMainSite: true)
        #expect(htmlResp.statusCode == 200)
        #expect(String(decoding: htmlResp.data, as: UTF8.self).contains("csrf_token"))

        let apiReq = URLRequest(url: URL(string: "https://next.bgm.tv/p1/calendar")!)
        await #expect(throws: URLError.self) {
            _ = try await policy.send(apiReq, retryable: false, requireMainSite: true)
        }
    }
}

private actor StubBangumiTransport: BangumiTransport {
    struct SentRequest: Sendable {
        let host: String
        let timeout: TimeInterval
    }

    enum Reply: Sendable {
        case response(statusCode: Int, body: String, contentType: String)
        case failure(URLError.Code)
    }

    private var replies: [String: [Reply]]
    private(set) var requests: [SentRequest] = []

    var requestedHosts: [String] { requests.map(\.host) }

    init(_ replies: [String: [Reply]]) {
        self.replies = replies
    }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let host = request.url?.host ?? ""
        requests.append(SentRequest(host: host, timeout: request.timeoutInterval))
        guard var queue = replies[host], !queue.isEmpty else {
            throw URLError(.cannotFindHost)
        }
        let reply = queue.removeFirst()
        replies[host] = queue
        switch reply {
        case let .response(statusCode, body, contentType):
            return BangumiHTTPResult(
                data: Data(body.utf8),
                statusCode: statusCode,
                headers: ["content-type": contentType]
            )
        case let .failure(code):
            throw URLError(code)
        }
    }
}

private final class RouteClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_000_000)

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock()
        value = value.addingTimeInterval(seconds)
        lock.unlock()
    }
}
