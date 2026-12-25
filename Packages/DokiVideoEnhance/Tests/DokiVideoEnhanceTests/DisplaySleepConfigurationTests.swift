import Testing
@testable import DokiVideoEnhance

@MainActor
@Suite("Video Enhancement Display Sleep Configuration")
struct DisplaySleepConfigurationTests {
    @Test("Sample buffer display layer explicitly prevents display sleep during playback")
    func sampleBufferLayerPreventsDisplaySleep() {
        let session = VideoEnhancementSession(store: .shared, platform: .current)
        #expect(session.displayLayer.preventsDisplaySleepDuringVideoPlayback)
    }
}
