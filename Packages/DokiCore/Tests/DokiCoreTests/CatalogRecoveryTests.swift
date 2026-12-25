import Foundation
import Testing
@testable import DokiCore

struct CatalogRecoveryTests {
    @Test(arguments: [URLError.Code.networkConnectionLost, .timedOut, .cannotConnectToHost])
    func transientReadRetriesOnce(_ code: URLError.Code) async throws {
        let transport = RecoveryTransport([.failure(code), .response(200)])
        let client = client(transport)
        #expect(try await client.calendar().count == 1)
        #expect(await transport.count == 2)
    }

    @Test(arguments: [502, 503, 504])
    func gatewayFailureRetriesOnce(_ status: Int) async throws {
        let transport = RecoveryTransport([.response(status), .response(200)])
        #expect(try await client(transport).calendar().count == 1)
        #expect(await transport.count == 2)
    }

    @Test(arguments: [400, 401, 403, 404, 429])
    func clientErrorsDoNotRetry(_ status: Int) async {
        let transport = RecoveryTransport([.response(status), .response(200)])
        await #expect(throws: CatalogError.self) { try await client(transport).calendar() }
        #expect(await transport.count == 1)
    }

    @Test func officialRetryKeepsTheSelectedRouteAndStopsAfterTwoAttempts() async {
        let transport = RecoveryTransport([.failure(.networkConnectionLost), .failure(.networkConnectionLost), .response(200)])
        let policy = BangumiRoutePolicy(configuration: .init(mode: .official), transport: transport)
        let client = CatalogClient(routePolicy: policy, cacheIdentity: UUID().uuidString)
        await #expect(throws: URLError.self) { try await client.calendar() }
        #expect(await transport.hosts == ["api.bgm.tv", "api.bgm.tv"])
    }

    @Test func cancellationAndOfflineDoNotRetry() async {
        let cancelled = RecoveryTransport([.cancelled, .response(200)])
        await #expect(throws: CancellationError.self) { try await client(cancelled).calendar() }
        #expect(await cancelled.count == 1)
        let offline = RecoveryTransport([.failure(.notConnectedToInternet), .response(200)])
        await #expect(throws: URLError.self) { try await client(offline).calendar() }
        #expect(await offline.count == 1)
    }

    @Test func retriedSearchPreservesItsMethodAndBody() async throws {
        let transport = RecoveryTransport([.failure(.networkConnectionLost), .search])
        _ = try await client(transport).search("self-made")
        let requests = await transport.requests
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.httpMethod == "POST" })
        #expect(requests[0].httpBody == requests[1].httpBody)
    }

    private func client(_ transport: RecoveryTransport) -> CatalogClient {
        CatalogClient(routePolicy: BangumiRoutePolicy(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
    }
}

private actor RecoveryTransport: BangumiTransport {
    enum Outcome: Sendable {
        case failure(URLError.Code), response(Int), search, cancelled
    }
    private var outcomes: [Outcome]
    private(set) var requests: [URLRequest] = []
    var count: Int { requests.count }
    var hosts: [String] { requests.compactMap { $0.url?.host } }
    init(_ outcomes: [Outcome]) { self.outcomes = outcomes }
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        requests.append(request)
        switch outcomes.removeFirst() {
        case .failure(let code): throw URLError(code)
        case .cancelled: throw CancellationError()
        case .search: return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200)
        case .response(let status):
            return .init(data: Data(#"[{"weekday":{"id":1,"en":"Mon","cn":"星期一","ja":"月曜日"},"items":[]}]"#.utf8), statusCode: status)
        }
    }
}
