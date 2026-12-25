#if os(iOS)
import XCTest
import UIKit
import DokiPlayback
@testable import DokiiOS

@MainActor
final class PlaybackIdleTimerTests: XCTestCase {
    override func tearDown() {
        UIApplication.shared.isIdleTimerDisabled = false
        super.tearDown()
    }

    func testControllerTracksActivePlaybackAndReleasesOnPauseBackgroundPiPAndClosing() {
        let controller = IOSPlaybackIdleTimerController()

        controller.sync(
            phase: .playing,
            playWhenReady: true,
            isExternalPlaybackActive: false,
            isPictureInPicture: false,
            isSceneActive: true,
            isPlayerClosing: false
        )
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(
            phase: .buffering,
            playWhenReady: true,
            isExternalPlaybackActive: false,
            isPictureInPicture: false,
            isSceneActive: true,
            isPlayerClosing: false
        )
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(
            phase: .preparing,
            playWhenReady: false,
            isExternalPlaybackActive: false,
            isPictureInPicture: false,
            isSceneActive: true,
            isPlayerClosing: false
        )
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(
            phase: .seeking,
            playWhenReady: true,
            isExternalPlaybackActive: false,
            isPictureInPicture: false,
            isSceneActive: true,
            isPlayerClosing: false
        )
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(
            phase: .playing,
            playWhenReady: true,
            isExternalPlaybackActive: false,
            isPictureInPicture: false,
            isSceneActive: true,
            isPlayerClosing: true
        )
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(
            phase: .playing,
            playWhenReady: true,
            isExternalPlaybackActive: false,
            isPictureInPicture: false,
            isSceneActive: true,
            isPlayerClosing: false
        )
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(
            phase: .playing,
            playWhenReady: true,
            isExternalPlaybackActive: false,
            isPictureInPicture: true,
            isSceneActive: true,
            isPlayerClosing: false
        )
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(
            phase: .playing,
            playWhenReady: true,
            isExternalPlaybackActive: false,
            isPictureInPicture: false,
            isSceneActive: false,
            isPlayerClosing: false
        )
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(
            phase: .playing,
            playWhenReady: true,
            isExternalPlaybackActive: true,
            isPictureInPicture: false,
            isSceneActive: true,
            isPlayerClosing: false
        )
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(
            phase: .playing,
            playWhenReady: true,
            isExternalPlaybackActive: false,
            isPictureInPicture: false,
            isSceneActive: true,
            isPlayerClosing: false
        )
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(
            phase: .paused,
            playWhenReady: false,
            isExternalPlaybackActive: false,
            isPictureInPicture: false,
            isSceneActive: true,
            isPlayerClosing: false
        )
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        controller.sync(
            phase: .playing,
            playWhenReady: true,
            isExternalPlaybackActive: false,
            isPictureInPicture: false,
            isSceneActive: true,
            isPlayerClosing: false
        )
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        controller.release()
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }
}
#endif
