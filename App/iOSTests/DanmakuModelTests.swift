import XCTest
@testable import DokiiOS
import DokiCore
import DokiDanmaku
import DokiAppCore

final class DanmakuModelTests: XCTestCase {
    func testCompositorMovesBetweenDuplicateMediaSamplesAndStopsDuringBuffering() throws {
        var clock = IOSDanmakuMotionClock()
        XCTAssertTrue(clock.synchronize(mediaTime: 20, hostTime: 100, rate: 1))
        XCTAssertFalse(clock.synchronize(mediaTime: 20, hostTime: 100 + 1.0 / 120, rate: 1))
        XCTAssertEqual(try XCTUnwrap(clock.mediaTime(at: 100 + 1.0 / 60)), 20 + 1.0 / 60, accuracy: 0.0001)

        XCTAssertTrue(clock.synchronize(mediaTime: 20.5, hostTime: 100.5, rate: 0))
        XCTAssertEqual(try XCTUnwrap(clock.mediaTime(at: 103)), 20.5, accuracy: 0.0001)
        XCTAssertTrue(clock.synchronize(mediaTime: 20.5, hostTime: 103, rate: 2))
        XCTAssertEqual(try XCTUnwrap(clock.mediaTime(at: 103.25)), 21, accuracy: 0.0001)
    }

    func testExplicitMediaJumpReanchorsEvenWithinClockTolerance() throws {
        var clock = IOSDanmakuMotionClock()
        XCTAssertTrue(clock.synchronize(mediaTime: 5, hostTime: 100, rate: 0))
        XCTAssertTrue(clock.synchronize(mediaTime: 5.04, hostTime: 101, rate: 0, force: true))
        XCTAssertEqual(try XCTUnwrap(clock.mediaTime(at: 102)), 5.04, accuracy: 0.0001)
    }

    @MainActor
    func testFixtureMappingAndCompactMenuActions() async throws {
        let suite = "com.doki.ios.dan.\(UUID().uuidString)"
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
        XCTAssertTrue(model.isDanmakuMapped(episode))
        XCTAssertNotNil(model.timeline(for: episode))

        let menu = PlayerDanmakuMenu(
            model: model,
            episode: episode,
            offsetSeconds: 0,
            setOffset: { _ in },
            onRefresh: {},
            onSearchCandidates: {},
            onChanged: {},
            onKeywordSearch: {},
            onAddBlockedKeyword: {},
            onCustomOffset: {}
        ).make()
        let allTitles = Self.flattenTitles(menu)
        XCTAssertFalse(allTitles.contains("发送弹幕…"))
        XCTAssertFalse(allTitles.contains("弹幕详细设置…"))
        XCTAssertTrue(allTitles.contains("按关键词搜索弹幕库…"))
        XCTAssertTrue(allTitles.contains("自定义偏移秒数…"))
        XCTAssertTrue(allTitles.contains("添加屏蔽词…"))
    }

    private static func flattenTitles(_ menu: UIMenu) -> [String] {
        var result: [String] = []
        for element in menu.children {
            if let action = element as? UIAction {
                result.append(action.title)
            } else if let sub = element as? UIMenu {
                result.append(sub.title)
                result.append(contentsOf: flattenTitles(sub))
            }
        }
        return result
    }
}
