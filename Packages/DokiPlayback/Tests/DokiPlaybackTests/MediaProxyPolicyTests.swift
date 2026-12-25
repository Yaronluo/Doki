import Foundation
import Testing
@testable import DokiPlayback

struct MediaProxyPolicyTests {
    @Test("UA and browser hints alone use the direct AVPlayer path")
    func userAgentOnlyDoesNotNeedProxy() {
        #expect(!MediaProxyPolicy.requiresProxy(headers: [
            "User-Agent": "Mozilla/5.0",
            "Sec-Fetch-Dest": "video",
            "Sec-Fetch-Mode": "no-cors",
            "Sec-Fetch-Site": "cross-site",
        ]))
        #expect(!MediaProxyPolicy.requiresProxy(headers: [:]))
    }

    @Test("Referer, Origin and Cookie require the public-API proxy")
    func requiredHeadersNeedProxy() {
        #expect(MediaProxyPolicy.requiresProxy(headers: ["Referer": "https://source.example/"]))
        #expect(MediaProxyPolicy.requiresProxy(headers: ["Origin": "https://source.example"]))
        #expect(MediaProxyPolicy.requiresProxy(headers: ["Cookie": "e=1"]))
        #expect(MediaProxyPolicy.requiresProxy(headers: [
            "User-Agent": "Mozilla/5.0",
            "Referer": "https://source.example/",
        ]))
    }

    @Test("Header matching is case insensitive")
    func headerNamesAreCaseInsensitive() {
        #expect(MediaProxyPolicy.requiresProxy(headers: ["REFERER": "https://source.example/"]))
        #expect(!MediaProxyPolicy.requiresProxy(headers: ["USER-AGENT": "Mozilla/5.0"]))
    }
}
