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

/// Pure-Swift `.srt`, `.vtt` (WebVTT), and `.ass`/`.ssa` (SubStation Alpha dialogue extractor) parser.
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

        let ext = (fileName as NSString).pathExtension.lowercased()
        if ext == "ass" || ext == "ssa" || normalized.contains("[Events]") && normalized.contains("Dialogue:") {
            return parseASS(normalized, fileName: fileName)
        }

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

    private static func parseASS(_ normalized: String, fileName: String) -> ExternalSubtitleTrack? {
        var inEvents = false
        var startCol = 1
        var endCol = 2
        var textCol = 9
        var cues: [ExternalSubtitleCue] = []
        var nextID = 1

        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inEvents = line.caseInsensitiveCompare("[Events]") == .orderedSame
                continue
            }
            guard inEvents || line.hasPrefix("Dialogue:") else { continue }
            if line.hasPrefix("Format:") {
                let cols = line.dropFirst("Format:".count)
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                if let idx = cols.firstIndex(of: "start") { startCol = idx }
                if let idx = cols.firstIndex(of: "end") { endCol = idx }
                if let idx = cols.firstIndex(of: "text") { textCol = idx }
                continue
            }
            guard line.hasPrefix("Dialogue:") else { continue }
            let payload = String(line.dropFirst("Dialogue:".count))
            // Split only up to `textCol` commas so commas inside dialogue text stay intact!
            let fields = splitKeepingTail(payload, maxSplits: textCol)
            guard fields.count > max(startCol, endCol, textCol),
                  let start = parseTimestamp(fields[startCol]),
                  let end = parseTimestamp(fields[endCol]),
                  end > start
            else { continue }

            // Skip vector drawing commands (`{\p1}...`) commonly used for ASS shapes/logos.
            let rawText = fields[textCol]
            if rawText.range(of: #"\{\\[^}]*p[1-9][^}]*\}"#, options: .regularExpression) != nil {
                continue
            }
            let withNewlines = rawText
                .replacingOccurrences(of: "\\N", with: "\n")
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\h", with: " ")
            let cleaned = cleanCueText(withNewlines)
            guard !cleaned.isEmpty else { continue }
            cues.append(ExternalSubtitleCue(id: nextID, startTime: start, endTime: end, text: cleaned))
            nextID += 1
        }

        guard !cues.isEmpty else { return nil }
        cues.sort { $0.startTime < $1.startTime }
        return ExternalSubtitleTrack(fileName: fileName, cues: cues)
    }

    private static func splitKeepingTail(_ text: String, maxSplits: Int) -> [String] {
        var result: [String] = []
        result.reserveCapacity(maxSplits + 1)
        var start = text.startIndex
        var splits = 0
        while splits < maxSplits, let comma = text[start...].firstIndex(of: ",") {
            result.append(String(text[start..<comma]).trimmingCharacters(in: .whitespaces))
            start = text.index(after: comma)
            splits += 1
        }
        result.append(String(text[start...]).trimmingCharacters(in: .whitespaces))
        return result
    }

    static func parseTimestamp(_ raw: String) -> Double? {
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
            .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
