import Foundation
import Testing
@testable import DokiCore

@Suite("Hub and upstream credential boundaries")
struct HubAccountErrorTests {
    @Test func bangumiExpiryDoesNotRevokeTVPairing() {
        let error = HubAccountError.response(status: 401, data: Data(#"{"code":"BGM_SESSION_EXPIRED"}"#.utf8))
        #expect(!error.requiresPairing)
        #expect(error.code == "BGM_SESSION_EXPIRED")
        #expect(error.message.contains("Bangumi"))
    }

    @Test func invalidDeviceAndLegacy401RequirePairing() {
        for body in [#"{"code":"HUB_AUTH_REQUIRED"}"#, "<html>401</html>"] {
            #expect(HubAccountError.response(status: 401, data: Data(body.utf8)).requiresPairing)
        }
        #expect(!HubAccountError.response(status: 502, data: Data()).requiresPairing)
        #expect(!HubAccountError.response(status: 401, data: Data(#"{"code":"OTHER_UPSTREAM_AUTH_ERROR"}"#.utf8)).requiresPairing)
    }
}
