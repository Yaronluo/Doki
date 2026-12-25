import XCTest
@testable import DokiiOS
import DokiCore
import DokiAppCore

final class ShellModelTests: XCTestCase {
    @MainActor
    func testPlatformEnvironmentUsesiPhoneIdentity() {
        let env = PlatformEnvironment.iOS()
        XCTAssertEqual(env.clientTokenName, "Doki iPhone")
        XCTAssertEqual(DokiClientIdentity.defaultTokenName, "Doki iPhone")
        XCTAssertTrue(DokiClientIdentity.platformTag.contains("iOS"))
    }
}
