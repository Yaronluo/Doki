import Testing
import DokiDanmaku

@Suite("Danmaku media clock")
struct MediaClockSmootherTests {
    @Test("A missed display refresh advances by the elapsed media time at 1× and 2×", arguments: [1.0, 2.0])
    func missedRefresh(rate: Double) {
        var clock = MediaClockSmoother()
        for frame in 0..<12 {
            let elapsed = Double(frame) / 60
            _ = clock.advance(rawMediaTime: 10 + elapsed * rate, wallTime: elapsed, playbackRate: rate, active: true)
        }

        let elapsed = 17.0 / 60
        let expected = 10 + elapsed * rate
        let rendered = clock.advance(rawMediaTime: expected, wallTime: elapsed, playbackRate: rate, active: true)
        #expect(abs(rendered - expected) < 0.002)
    }

    @Test("A stalled clock freezes even before the player's phase changes")
    func stallDoesNotCreep() {
        var clock = MediaClockSmoother()
        let initial = clock.advance(rawMediaTime: 10, wallTime: 1, playbackRate: 1, active: true)
        for frame in 1...12 {
            let rendered = clock.advance(rawMediaTime: 10, wallTime: 1 + Double(frame) / 60, playbackRate: 1, active: true)
            #expect(rendered == initial)
        }
        let resumed = clock.advance(rawMediaTime: 10 + 1.0 / 60, wallTime: 1 + 13.0 / 60, playbackRate: 1, active: true)
        #expect(abs(resumed - (10 + 1.0 / 60)) < 0.002)
    }

    @Test("Seeks and a new display link re-anchor to the actual media time")
    func discontinuitiesReanchor() {
        var clock = MediaClockSmoother()
        _ = clock.advance(rawMediaTime: 10, wallTime: 1, playbackRate: 1, active: true)
        #expect(clock.advance(rawMediaTime: 4, wallTime: 1.02, playbackRate: 1, active: true) == 4)
        #expect(clock.advance(rawMediaTime: 65, wallTime: 1.04, playbackRate: 1, active: true) == 65)
        #expect(clock.advance(rawMediaTime: 68, wallTime: 2, playbackRate: 0, active: false) == 68)
        clock.reset()
        #expect(clock.advance(rawMediaTime: 68, wallTime: 3, playbackRate: 2, active: true) == 68)
    }
}
