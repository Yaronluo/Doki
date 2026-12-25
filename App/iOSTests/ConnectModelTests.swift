import XCTest
@testable import DokiiOS
import DokiCore
import DokiAppCore

final class ConnectModelTests: XCTestCase {
    @MainActor
    func testPreferenceDirtyQueueAndOffsetTimestamp() {
        let suite = "com.doki.ios.connect.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = false
        model.setDanmakuOffset(-2.5, forSourceID: "src-test")
        XCTAssertEqual(model.danmakuOffsets["src-test"]?.seconds, -2.5)
        XCTAssertTrue(
            model.preferenceSyncState.dirtyKeys.contains(
                PreferenceSyncRecordKey(kind: .danmakuOffset, recordKey: "src-test").storageKey
            )
        )
        model.markManualMemoryDirty(subjectID: "bgm-1")
        XCTAssertTrue(
            model.preferenceSyncState.dirtyKeys.contains(
                PreferenceSyncRecordKey(kind: .manualMemory, recordKey: "bgm-1").storageKey
            )
        )
    }
}
