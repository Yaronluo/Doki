import XCTest
@testable import DokiMac
import DokiCore
import DokiAppCore

final class ExclusiveModelTests: XCTestCase {
    @MainActor
    func testOfflinePackAndMenuBarSummaries() throws {
        let suite = "com.doki.mac.exclusive.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac-offline-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("SharedResources", isDirectory: true)
        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: resources
        )
        let model = AppModel(defaults: defaults, environment: env)
        model.configureOfflinePackStoreRoot(root)

        let manifest = try model.installDemoOfflinePack()
        XCTAssertEqual(model.listedOfflinePacks().count, 1)
        model.playOfflinePack(manifest)
        XCTAssertEqual(model.playerRoute?.sourceDisplayName, "离线包")

        // Menu bar reads this summary; ensure it is a non-empty string.
        XCTAssertFalse(model.progressSyncOverviewValue.isEmpty)
    }
}
