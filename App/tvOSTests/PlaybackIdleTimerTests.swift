#if os(tvOS)
import XCTest
import UIKit
import DokiPlayback
@testable import Doki

@MainActor
final class PlaybackIdleTimerTests: XCTestCase {
    override func tearDown() {
        UIApplication.shared.isIdleTimerDisabled = false
        super.tearDown()
    }

    func testTVIdleTimerControllerTracksActivePlaybackAndReleasesWhenInactive() {
        let controller = TVPlaybackIdleTimerController()

        controller.sync(phase: .preparing, playWhenReady: false, isExternalPlaybackActive: false, isSceneActive: true)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(phase: .playing, playWhenReady: true, isExternalPlaybackActive: false, isSceneActive: true)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(phase: .buffering, playWhenReady: true, isExternalPlaybackActive: false, isSceneActive: true)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(phase: .seeking, playWhenReady: true, isExternalPlaybackActive: false, isSceneActive: true)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(phase: .playing, playWhenReady: true, isExternalPlaybackActive: false, isSceneActive: false)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(phase: .playing, playWhenReady: true, isExternalPlaybackActive: true, isSceneActive: true)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(phase: .playing, playWhenReady: true, isExternalPlaybackActive: false, isSceneActive: true)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(phase: .paused, playWhenReady: false, isExternalPlaybackActive: false, isSceneActive: true)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(phase: .ended, playWhenReady: false, isExternalPlaybackActive: false, isSceneActive: true)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(phase: .failed, playWhenReady: false, isExternalPlaybackActive: false, isSceneActive: true)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(phase: .playing, playWhenReady: true, isExternalPlaybackActive: false, isSceneActive: true)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        controller.release()
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }
}
#endif
