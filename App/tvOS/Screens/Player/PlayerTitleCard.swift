import SwiftUI
import DokiCore
import DokiUI

/// The player's only title surface. It is deliberately transient: the logo and
/// one plain episode line, no clock/source/status stack.
struct PlayerTitleCard: View {
    let subject: Subject?
    let title: String
    let episodeNumber: Int
    var episodeSort: Double? = nil
    let episodeTitle: String
    let logoOverrideURL: URL?
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private var logoURL: URL? {
        logoOverrideURL ?? subject?.titleLogoURL
    }

    private var logoSubject: Subject? {
        guard var copy = subject else { return nil }
        if let logoOverrideURL {
            copy.titleLogoURL = logoOverrideURL
            copy.titleLogoAspect = 1.547
        }
        return copy
    }

    private var logoWidth: CGFloat { 300 }
    private var logoHeight: CGFloat {
        guard let aspect = logoSubject?.titleLogoAspect, aspect > 0.2 else { return 194 }
        return min(220, logoWidth / CGFloat(aspect))
    }

    private var line: String {
        Self.episodeLine(sort: episodeSort ?? Double(episodeNumber), title: episodeTitle)
    }

    static func episodeLine(number: Int, title: String) -> String {
        episodeLine(sort: Double(number), title: title)
    }

    static func episodeLine(sort: Double, title: String) -> String {
        var cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = EpisodeDisplayFormatter.shortLabel(sort: sort)
        if cleaned.hasPrefix(prefix) {
            cleaned = String(cleaned.dropFirst(prefix.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: " ·-—:："))
        }
        if let separator = cleaned.range(of: " / ") {
            cleaned = String(cleaned[..<separator.lowerBound])
        }
        return EpisodeDisplayFormatter.fullLine(sort: sort, title: cleaned)
    }

    private var fallbackTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "正在播放" : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let logoSubject, logoURL != nil {
                DokiTitleArtwork(subject: logoSubject, width: logoWidth, height: logoHeight)
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 5)
            } else {
                Text(fallbackTitle)
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.55), radius: 8, y: 2)
            }

            Text(line)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(.white.opacity(0.84))
                .lineLimit(1)
                .truncationMode(.tail)
                .shadow(color: .black.opacity(0.55), radius: 5, y: 1)
        }
        .frame(maxWidth: 760, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player-title-card")
        .accessibilityLabel("\(fallbackTitle)，\(line)")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: logoURL)
        .allowsHitTesting(false)
    }
}
