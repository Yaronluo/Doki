import Foundation

/// Smooths small sampling jitter in the player's media clock. Display timestamps
/// supply the elapsed interval between draws, including missed refreshes.
public struct MediaClockSmoother: Sendable {
    private var lastSample: (mediaTime: Double, wallTime: Double)?
    private var smoothedMediaTime: Double = 0

    public init() {}

    public mutating func reset() {
        lastSample = nil
        smoothedMediaTime = 0
    }

    public mutating func advance(rawMediaTime: Double, wallTime: Double, playbackRate: Double, active: Bool) -> Double {
        guard rawMediaTime.isFinite, rawMediaTime >= 0 else { return smoothedMediaTime }
        guard active, playbackRate.isFinite, playbackRate > 0, wallTime.isFinite else {
            lastSample = nil
            smoothedMediaTime = rawMediaTime
            return rawMediaTime
        }
        let previous = lastSample
        lastSample = (rawMediaTime, wallTime)
        guard let previous else {
            smoothedMediaTime = rawMediaTime
            return rawMediaTime
        }
        let wallDelta = wallTime - previous.wallTime
        let mediaDelta = rawMediaTime - previous.mediaTime
        let elapsed = wallDelta * playbackRate
        if wallDelta <= 0 || wallDelta > 0.25 || mediaDelta < -0.04 || mediaDelta - elapsed > 0.25 {
            smoothedMediaTime = rawMediaTime
            return rawMediaTime
        }
        // The media timebase can stop before the observable player phase updates.
        guard mediaDelta > 0 else { return smoothedMediaTime }

        let predicted = smoothedMediaTime + elapsed
        let correction = (rawMediaTime - predicted) * 0.20
        let maxLead = min(elapsed, 1.0 / 30.0 * playbackRate)
        smoothedMediaTime = max(smoothedMediaTime, min(predicted + correction, rawMediaTime + maxLead))
        return smoothedMediaTime
    }
}
