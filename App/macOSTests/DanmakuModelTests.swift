import XCTest
@testable import DokiMac
import DokiCore
import DokiDanmaku
import DokiAppCore

final class DanmakuModelTests: XCTestCase {
    @MainActor
    func testFixtureTimelineAndLocalVideoDanmakuSupport() async throws {
        let suite = "com.doki.mac.dan.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        guard let subject = model.library.subjects.first(where: { !$0.isRealCatalog }),
              let episode = model.library.episodes(for: subject).first else {
            XCTFail("demo library required")
            return
        }
        model.ensureFixtureDanmakuMapping(for: episode)
        XCTAssertNotNil(model.timeline(for: episode))

        let localEpisode = Episode(
            id: "local-frieren-ep-1",
            bgmEpisodeId: 0,
            subjectID: "local-frieren",
            number: 1,
            sort: 1,
            title: "Frieren - 01.mp4",
            synopsis: "",
            durationSeconds: 1440,
            airDate: nil,
            availability: .available
        )
        XCTAssertTrue(model.usesRealDanmaku(for: localEpisode))
    }
}
