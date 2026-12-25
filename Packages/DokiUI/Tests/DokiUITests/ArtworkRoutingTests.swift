import Foundation
import Testing
@testable import DokiUI
import DokiCore

@MainActor
@Suite("DokiArtworkView routing invariants", .serialized)
struct ArtworkRoutingTests {
    // Minimal 1x1 opaque PNG so CGImageSource decodes cleanly offline.
    private static let png1x1 = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!

    @Test("Official mode strict primary routing drops legacy mirror URL and alternate candidates")
    func officialStrictPrimaryDropsMirrorFallback() async throws {
        let prevPrimary = DokiArtworkView.primaryImageURLProvider
        let prevAlt = DokiArtworkView.alternateImageURLProvider
        let prevExtra = DokiArtworkView.additionalImageCandidatesProvider
        let prevStrict = DokiArtworkView.strictPrimaryImageRouting
        let prevTransport = DokiArtworkView.imageTransportProvider
        defer {
            DokiArtworkView.primaryImageURLProvider = prevPrimary
            DokiArtworkView.alternateImageURLProvider = prevAlt
            DokiArtworkView.additionalImageCandidatesProvider = prevExtra
            DokiArtworkView.strictPrimaryImageRouting = prevStrict
            DokiArtworkView.imageTransportProvider = prevTransport
            DokiArtworkView.clearMemoryCache()
        }

        DokiArtworkView.clearMemoryCache()
        let policy = BangumiRoutePolicy(configuration: .init(mode: .official, customRoot: "bgm.example"))
        let recorder = ImageTransportRecorder(payload: Self.png1x1)

        DokiArtworkView.primaryImageURLProvider = { policy.preferredImageURL($0) }
        DokiArtworkView.alternateImageURLProvider = { policy.alternateImageURL($0) }
        DokiArtworkView.additionalImageCandidatesProvider = nil
        DokiArtworkView.strictPrimaryImageRouting = { url in
            guard policy.currentMode == .official,
                  let host = url.host?.lowercased() else { return false }
            return policy.knownImageHosts.contains(host)
        }
        DokiArtworkView.imageTransportProvider = { _ in recorder }

        let legacyMirror = URL(string: "https://lain.bangumi.lat/pic/cover/l/official-strict-\(UUID().uuidString).jpg")!
        _ = try await DokiArtworkView.loadImage(at: legacyMirror, pixelLimit: 200)

        let hosts = await recorder.requestedHosts
        #expect(hosts == ["lain.bgm.tv"])
    }

    @Test("Cloud mode image falls back to official lain.bgm.tv when cloud host fails")
    func cloudModeFallsBackToOfficialImageHost() async throws {
        let prevPrimary = DokiArtworkView.primaryImageURLProvider
        let prevAlt = DokiArtworkView.alternateImageURLProvider
        let prevExtra = DokiArtworkView.additionalImageCandidatesProvider
        let prevStrict = DokiArtworkView.strictPrimaryImageRouting
        let prevTransport = DokiArtworkView.imageTransportProvider
        defer {
            DokiArtworkView.primaryImageURLProvider = prevPrimary
            DokiArtworkView.alternateImageURLProvider = prevAlt
            DokiArtworkView.additionalImageCandidatesProvider = prevExtra
            DokiArtworkView.strictPrimaryImageRouting = prevStrict
            DokiArtworkView.imageTransportProvider = prevTransport
            DokiArtworkView.clearMemoryCache()
        }

        DokiArtworkView.clearMemoryCache()
        let policy = BangumiRoutePolicy(configuration: .init(mode: .cloud, customRoot: "bgm.relay.example", isBuiltInCustomRoot: true))
        let recorder = SelectiveFallbackImageTransport(failingHost: "lain.bgm.relay.example", payload: Self.png1x1)

        DokiArtworkView.primaryImageURLProvider = { policy.preferredImageURL($0) }
        DokiArtworkView.alternateImageURLProvider = { policy.alternateImageURL($0) }
        DokiArtworkView.strictPrimaryImageRouting = { _ in false }
        DokiArtworkView.additionalImageCandidatesProvider = nil
        DokiArtworkView.imageTransportProvider = { _ in recorder }

        let cover = URL(string: "https://lain.bgm.tv/pic/cover/l/cloud-fallback-\(UUID().uuidString).jpg")!
        _ = try await DokiArtworkView.loadImage(at: cover, pixelLimit: 200)

        let hosts = await recorder.requestedHosts
        #expect(hosts.contains("lain.bgm.relay.example"))
        #expect(hosts.contains("lain.bgm.tv"))
        DokiArtworkView.resetHostPreference()
    }
}

private actor ImageTransportRecorder: BangumiTransport {
    let payload: Data
    private(set) var requestedHosts: [String] = []

    init(payload: Data) { self.payload = payload }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        requestedHosts.append(request.url?.host ?? "")
        return BangumiHTTPResult(data: payload, statusCode: 200, headers: ["content-type": "image/png"])
    }
}

private actor SelectiveFallbackImageTransport: BangumiTransport {
    let failingHost: String
    let payload: Data
    private(set) var requestedHosts: [String] = []

    init(failingHost: String, payload: Data) {
        self.failingHost = failingHost
        self.payload = payload
    }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let host = request.url?.host ?? ""
        requestedHosts.append(host)
        if host == failingHost {
            throw URLError(.cannotConnectToHost)
        }
        return BangumiHTTPResult(data: payload, statusCode: 200, headers: ["content-type": "image/png"])
    }
}
