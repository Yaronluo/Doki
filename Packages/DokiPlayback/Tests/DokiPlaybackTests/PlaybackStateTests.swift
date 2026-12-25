import Testing
@testable import DokiPlayback

@Suite("Playback state")
struct PlaybackStateTests {
    @Test("A normal session reaches playing and ends")
    func normalFlow() {
        var state = PlaybackStateMachine()
        state.begin()
        #expect(state.phase == .preparing)
        let playing = state.transition(to: .playing)
        let paused = state.transition(to: .paused)
        let seeking = state.transition(to: .seeking)
        let resumed = state.transition(to: .playing)
        let ended = state.transition(to: .ended)
        #expect(playing)
        #expect(paused)
        #expect(seeking)
        #expect(resumed)
        #expect(ended)
        #expect(state.phase == .ended)
    }

    @Test("Stale idle callbacks cannot move a session")
    func staleTransitions() {
        var state = PlaybackStateMachine()
        let idlePlay = state.transition(to: .playing)
        #expect(!idlePlay)
        state.begin()
        let cancelled = state.transition(to: .cancelled)
        #expect(cancelled)
        let stalePlay = state.transition(to: .playing)
        #expect(!stalePlay)
        let restarted = state.transition(to: .preparing)
        #expect(restarted)
        #expect(state.phase == .preparing)
    }

    @Test("Failure keeps the stage and recovery begins a new preparation")
    func failureRecovery() {
        var state = PlaybackStateMachine()
        state.begin()
        state.fail(PlaybackFailure(stage: .firstFrame, message: "首帧超时", retryable: true))
        #expect(state.phase == .failed)
        #expect(state.lastFailure?.stage == .firstFrame)
        let recovered = state.transition(to: .preparing)
        #expect(recovered)
        #expect(state.lastFailure == nil)
        #expect(state.phase == .preparing)
    }

    @Test("Seek stays inside a finite duration")
    func seekClamp() {
        #expect(PlaybackTiming.clampedSeek(-5, duration: 100) == 0)
        #expect(PlaybackTiming.clampedSeek(50, duration: 100) == 50)
        #expect(PlaybackTiming.clampedSeek(200, duration: 100) == 99.5)
        #expect(PlaybackTiming.clampedSeek(.nan, duration: 100) == 0)
        #expect(PlaybackTiming.clampedSeek(50, duration: .infinity) == 0)
    }

    @Test("Resume position is validated against the media that actually loaded")
    func validResume() {
        #expect(PlaybackTiming.validResumePosition(requested: 0, duration: 100) == 0)
        #expect(PlaybackTiming.validResumePosition(requested: 50, duration: 100) == 50)
        // Saved position from a longer cut: do not jump to the end of a short
        // resource and immediately trigger the ended overlay.
        #expect(PlaybackTiming.validResumePosition(requested: 900, duration: 90) == 0)
        #expect(PlaybackTiming.validResumePosition(requested: 97, duration: 100) == 0)
        #expect(PlaybackTiming.validResumePosition(requested: 50, duration: 0) == 0)
    }

    @Test("Skip-intro zero disables the control and non-zero keeps exact seconds")
    func skipIntroSemantics() {
        #expect(PlaybackPreferences(opEdSkipSeconds: 0).skipIntroSeconds == nil)
        #expect(PlaybackPreferences(opEdSkipSeconds: 30).skipIntroSeconds == 30)
        #expect(PlaybackPreferences(opEdSkipSeconds: 95).skipIntroSeconds == 95)
        var preferences = PlaybackPreferences(opEdSkipSeconds: 0)
        #expect(preferences.normalized().opEdSkipSeconds == 0)
        preferences.opEdSkipSeconds = 95
        #expect(preferences.normalized().opEdSkipSeconds == 95)
        preferences.opEdSkipSeconds = 400
        #expect(preferences.normalized().opEdSkipSeconds == 180)
        preferences.opEdSkipSeconds = -10
        #expect(preferences.normalized().opEdSkipSeconds == 0)
    }

    @Test("Initial speed honors the remember toggle without rewriting it")
    func initialSpeedSemantics() {
        var preferences = PlaybackPreferences(rememberPlaybackSpeed: true, defaultPlaybackSpeed: 1.5)
        #expect(preferences.initialPlaybackSpeed == 1.5)
        preferences.rememberPlaybackSpeed = false
        #expect(preferences.initialPlaybackSpeed == 1.0)
        #expect(preferences.defaultPlaybackSpeed == 1.5)
    }

    @Test("Allows valid transitions across buffering, seeking, preparing, and ended")
    func extendedTransitions() {
        var state = PlaybackStateMachine()
        state.begin()
        for next: PlaybackPhase in [.paused, .playing, .buffering, .seeking, .ended, .seeking, .playing, .buffering, .ended, .playing] {
            let transitioned = state.transition(to: next)
            #expect(transitioned)
        }
    }

    @Test("Hold fast-forward speed defaults to 2x and clamps legacy 2.5x/3x values")
    func holdFastForwardNormalizedToTwoX() {
        #expect(PlaybackPreferences().holdFastForwardSpeed == 2.0)
        #expect(PlaybackPreferences(holdFastForwardSpeed: 2.5).normalized().holdFastForwardSpeed == 2.0)
        #expect(PlaybackPreferences(holdFastForwardSpeed: 3.0).normalized().holdFastForwardSpeed == 2.0)
        #expect(PlaybackPreferences(holdFastForwardSpeed: 1.5).normalized().holdFastForwardSpeed == 1.5)
    }
}
