import XCTest
@testable import DokiMac
import DokiCore
import DokiAppCore

final class ShellModelTests: XCTestCase {
    @MainActor
    func testPlatformEnvironmentUsesMacIdentity() {
        let env = PlatformEnvironment.macOS()
        XCTAssertEqual(env.clientTokenName, "Doki Mac")
        XCTAssertEqual(DokiClientIdentity.defaultTokenName, "Doki Mac")
        XCTAssertTrue(DokiClientIdentity.platformTag.contains("macOS"))
    }
}
