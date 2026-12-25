import Foundation

public struct ExternalSubtitleCue: Equatable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let startTime: Double
    public let endTime: Double
    public let text: String

    public init(id: Int, startTime: Double, endTime: Double, text: String) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.text = text
    }
}

public struct ExternalSubtitleTrack: Equatable, Sendable {
    public let fileName: String
    public let cues: [ExternalSubtitleCue]

    public init(fileName: String, cues: [ExternalSubtitleCue]) {
        self.fileName = fileName
        self.cues = cues
    }

    /// Binary-searches active cues at `mediaTime` (in seconds).
    public func activeText(at mediaTime: Double, offsetSeconds: Double = 0) -> String? {
        guard !cues.isEmpty, mediaTime.isFinite else { return nil }
        let t = mediaTime - offsetSeconds
        var low = 0
        var high = cues.count - 1
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].startTime <= t {
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        // Scan backwards from `high` to support overlapping cues cleanly.
        var matches: [String] = []
        var idx = high
        while idx >= 0 {
            let cue = cues[idx]
            if cue.endTime >= t {
                matches.append(cue.text)
            } else if t - cue.startTime > 30 {
                break
            }
            idx -= 1
        }
        guard !matches.isEmpty else { return nil }
        return matches.reversed().joined(separator: "\n")
    }
}

/// Pure-Swift `.srt` and `.vtt` (WebVTT) parser.
public enum ExternalSubtitleParser {
    public static func parse(data: Data, fileName: String) -> ExternalSubtitleTrack? {
        let text: String
        if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else if let utf16 = String(data: data, encoding: .utf16) {
            text = utf16
        } else {
            return nil
        }
        return parse(string: text, fileName: fileName)
    }

    public static func parse(string raw: String, fileName: String) -> ExternalSubtitleTrack? {
        let normalized = raw
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [ExternalSubtitleCue] = []
        var nextID = 1

        for rawBlock in blocks {
            let lines = rawBlock
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            let nonEmpty = lines.filter { !$0.isEmpty }
            guard !nonEmpty.isEmpty else { continue }
            if nonEmpty[0].hasPrefix("WEBVTT") || nonEmpty[0].hasPrefix("NOTE") || nonEmpty[0].hasPrefix("STYLE") {
                continue
            }

            guard let timingIdx = nonEmpty.firstIndex(where: { $0.contains("-->") }) else {
                continue
            }
            let timingLine = nonEmpty[timingIdx]
            let parts = timingLine.components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = parseTimestamp(parts[0]),
                  let end = parseTimestamp(parts[1]),
                  end > start else {
                continue
            }

            let bodyLines = nonEmpty.dropFirst(timingIdx + 1)
            let cleanedText = cleanCueText(bodyLines.joined(separator: "\n"))
            guard !cleanedText.isEmpty else { continue }
            cues.append(ExternalSubtitleCue(id: nextID, startTime: start, endTime: end, text: cleanedText))
            nextID += 1
        }

        guard !cues.isEmpty else { return nil }
        cues.sort { $0.startTime < $1.startTime }
        return ExternalSubtitleTrack(fileName: fileName, cues: cues)
    }

    static func parseTimestamp(_ raw: String) -> Double? {
        // Strip trailing WebVTT cue settings such as "align:start position:0%"
        let token = raw.trimmingCharacters(in: .whitespaces)
            .split(separator: " ", maxSplits: 1)
            .first
            .map(String.init) ?? ""
        let normalized = token.replacingOccurrences(of: ",", with: ".")
        let pieces = normalized.split(separator: ":").map(String.init)
        switch pieces.count {
        case 3:
            guard let h = Double(pieces[0]), let m = Double(pieces[1]), let s = Double(pieces[2]) else { return nil }
            return h * 3600 + m * 60 + s
        case 2:
            guard let m = Double(pieces[0]), let s = Double(pieces[1]) else { return nil }
            return m * 60 + s
        default:
            return nil
        }
    }

    private static func cleanCueText(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: #"\{\\[^}]*\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
