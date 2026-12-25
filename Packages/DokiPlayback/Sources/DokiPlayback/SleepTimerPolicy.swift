import Foundation

/// Sleep timer options for bedtime anime watching.
public enum SleepTimerOption: Hashable, Sendable, Identifiable {
    case off
    case endOfEpisode
    case minutes(Int)

    public static let allOptions: [SleepTimerOption] = [
        .off,
        .endOfEpisode,
        .minutes(15),
        .minutes(30),
        .minutes(60),
    ]

    public var id: String {
        switch self {
        case .off: "off"
        case .endOfEpisode: "endOfEpisode"
        case .minutes(let m): "minutes-\(m)"
        }
    }

    public var title: String {
        switch self {
        case .off: "关闭"
        case .endOfEpisode: "播完本集暂停"
        case .minutes(let m): "\(m) 分钟后暂停"
        }
    }

    public var compactTitle: String {
        switch self {
        case .off: "定时"
        case .endOfEpisode: "本集完"
        case .minutes(let m): "\(m)m"
        }
    }

    public var durationSeconds: TimeInterval? {
        switch self {
        case .off, .endOfEpisode: nil
        case .minutes(let m): TimeInterval(m * 60)
        }
    }
}

/// Computes smooth volume fade-out over the last 25 seconds of a sleep timer.
public enum SleepTimerFadeCalculator {
    public static let defaultFadeDurationSeconds: TimeInterval = 25.0

    public static func volumeMultiplier(
        remainingSeconds: TimeInterval,
        fadeDurationSeconds: TimeInterval = defaultFadeDurationSeconds
    ) -> Float {
        guard remainingSeconds.isFinite, fadeDurationSeconds > 0 else { return 1.0 }
        if remainingSeconds <= 0 { return 0.0 }
        if remainingSeconds >= fadeDurationSeconds { return 1.0 }
        let linear = max(0.0, min(1.0, remainingSeconds / fadeDurationSeconds))
        // Quadratic ease-in fade sounds perceptually smooth to the human ear.
        return Float(linear * linear)
    }

    public static func formatRemaining(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0:00" }
        let clamped = max(0, Int(seconds.rounded(.down)))
        let mins = clamped / 60
        let secs = clamped % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
