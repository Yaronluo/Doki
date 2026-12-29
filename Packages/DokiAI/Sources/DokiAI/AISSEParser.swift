import Foundation

/// Incremental Server-Sent Events (SSE) parser supporting arbitrary chunk
/// boundaries, CRLF/LF line endings, multi-line `data:` payloads and `event:` fields.
public struct AISSEEvent: Sendable, Equatable {
    public let event: String?
    public let data: String

    public init(event: String?, data: String) {
        self.event = event
        self.data = data
    }
}

public struct AISSEParser: Sendable {
    public static let maxBufferBytes = 4 * 1024 * 1024

    private var buffer = Data()
    private var didCheckBOM = false
    private var currentEvent: String?
    private var currentDataLines: [String] = []

    public init() {}

    public mutating func append(_ chunk: Data) -> [AISSEEvent] {
        guard !chunk.isEmpty else { return [] }
        if buffer.count + chunk.count > Self.maxBufferBytes {
            buffer.removeAll(keepingCapacity: false)
            currentEvent = nil
            currentDataLines.removeAll(keepingCapacity: false)
        }
        buffer.append(chunk)
        if !didCheckBOM {
            if buffer.count >= 3 {
                didCheckBOM = true
                if buffer[buffer.startIndex] == 0xEF,
                   buffer[buffer.index(buffer.startIndex, offsetBy: 1)] == 0xBB,
                   buffer[buffer.index(buffer.startIndex, offsetBy: 2)] == 0xBF {
                    buffer.removeFirst(3)
                }
            } else {
                let isBOMPrefix: Bool
                if buffer.count == 1 {
                    isBOMPrefix = buffer[buffer.startIndex] == 0xEF
                } else {
                    isBOMPrefix = buffer[buffer.startIndex] == 0xEF
                        && buffer[buffer.index(buffer.startIndex, offsetBy: 1)] == 0xBB
                }
                if isBOMPrefix {
                    // Wait for the remaining BOM byte(s) before draining lines.
                    return []
                }
                didCheckBOM = true
            }
        }
        return drainLines(flushTail: false)
    }

    public mutating func finish() -> [AISSEEvent] {
        didCheckBOM = true
        var events = drainLines(flushTail: true)
        if let final = flushCurrentEvent() {
            events.append(final)
        }
        return events
    }

    private mutating func drainLines(flushTail: Bool) -> [AISSEEvent] {
        var events: [AISSEEvent] = []
        while !buffer.isEmpty {
            // Find earliest LF (0x0A) or CR (0x0D) per WHATWG SSE line-ending rules.
            let lfIndex = buffer.firstIndex(of: 0x0A)
            let crIndex = buffer.firstIndex(of: 0x0D)
            let breakIndex: Data.Index?
            let isCR: Bool
            switch (lfIndex, crIndex) {
            case let (lf?, cr?):
                if cr < lf {
                    breakIndex = cr
                    isCR = true
                } else {
                    breakIndex = lf
                    isCR = false
                }
            case let (lf?, nil):
                breakIndex = lf
                isCR = false
            case let (nil, cr?):
                breakIndex = cr
                isCR = true
            case (nil, nil):
                breakIndex = nil
                isCR = false
            }

            guard let idx = breakIndex else { break }
            if isCR {
                let nextIdx = buffer.index(after: idx)
                if nextIdx == buffer.endIndex {
                    if !flushTail {
                        // Wait for next chunk in case this trailing CR is part of CRLF.
                        break
                    }
                    let lineData = buffer[..<idx]
                    buffer.removeSubrange(...idx)
                    let line = String(decoding: lineData, as: UTF8.self)
                    if let event = processLine(line) {
                        events.append(event)
                    }
                    continue
                }
                let lineData = buffer[..<idx]
                if buffer[nextIdx] == 0x0A {
                    buffer.removeSubrange(...nextIdx)
                } else {
                    buffer.removeSubrange(...idx)
                }
                let line = String(decoding: lineData, as: UTF8.self)
                if let event = processLine(line) {
                    events.append(event)
                }
            } else {
                let lineData = buffer[..<idx]
                buffer.removeSubrange(...idx)
                let line = String(decoding: lineData, as: UTF8.self)
                if let event = processLine(line) {
                    events.append(event)
                }
            }
        }
        if flushTail, !buffer.isEmpty {
            var lineData = buffer[...]
            buffer.removeAll(keepingCapacity: false)
            if lineData.last == 0x0D {
                lineData = lineData.dropLast()
            }
            let line = String(decoding: lineData, as: UTF8.self)
            if let event = processLine(line) {
                events.append(event)
            }
        }
        return events
    }

    private mutating func processLine(_ line: String) -> AISSEEvent? {
        if line.isEmpty {
            return flushCurrentEvent()
        }
        if line.hasPrefix(":") {
            return nil
        }
        if line.hasPrefix("event:") {
            var value = String(line.dropFirst("event:".count))
            if value.hasPrefix(" ") { value.removeFirst() }
            currentEvent = value
            return nil
        }
        if line.hasPrefix("data:") {
            var value = String(line.dropFirst("data:".count))
            if value.hasPrefix(" ") { value.removeFirst() }
            currentDataLines.append(value)
            return nil
        }
        return nil
    }

    private mutating func flushCurrentEvent() -> AISSEEvent? {
        guard !currentDataLines.isEmpty else {
            currentEvent = nil
            return nil
        }
        let payload = currentDataLines.joined(separator: "\n")
        let name = currentEvent
        currentEvent = nil
        currentDataLines.removeAll(keepingCapacity: true)
        return AISSEEvent(event: name, data: payload)
    }
}

/// Stateful streaming splitter that extracts inline `<think>...</think>` reasoning blocks
/// emitted inside OpenAI-compatible `delta.content` (Ollama `deepseek-r1`/`qwen3`, vLLM,
/// OneAPI, OpenRouter/SiliconFlow models) across arbitrary chunk boundaries so raw
/// reasoning tags never leak into chat bubbles, cached translations, or JSON extractors.
public struct AIInlineThinkTagSplitter: Sendable {
    private var insideThink = false
    private var pending = ""
    private var leadingWhitespacePending = true

    public init() {}

    public mutating func feed(_ chunk: String) -> [(isReasoning: Bool, text: String)] {
        guard !chunk.isEmpty else { return [] }
        pending += chunk
        return drain(flushTail: false)
    }

    public mutating func finish() -> [(isReasoning: Bool, text: String)] {
        drain(flushTail: true)
    }

    /// Non-streaming convenience helper removing `<think>...</think>` (including unclosed
    /// leading `<think>` blocks if a response truncated mid-thought) from a full text reply.
    public static func stripThinkTags(_ raw: String) -> String {
        var splitter = AIInlineThinkTagSplitter()
        var parts = splitter.feed(raw)
        parts.append(contentsOf: splitter.finish())
        let visible = parts
            .filter { !$0.isReasoning }
            .map(\.text)
            .joined()
        return visible.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private mutating func drain(flushTail: Bool) -> [(isReasoning: Bool, text: String)] {
        var emitted: [(isReasoning: Bool, text: String)] = []
        let openTag = "<think>"
        let closeTag = "</think>"

        while !pending.isEmpty {
            let target = insideThink ? closeTag : openTag
            if let range = pending.range(of: target, options: [.caseInsensitive]) {
                let prefix = String(pending[..<range.lowerBound])
                if !prefix.isEmpty {
                    appendSegment(isReasoning: insideThink, text: prefix, to: &emitted)
                }
                pending.removeSubrange(..<range.upperBound)
                insideThink.toggle()
                if !insideThink {
                    // Trim immediate newlines directly following `</think>` so answer bubbles
                    // don't start with leading blank lines.
                    leadingWhitespacePending = true
                }
                continue
            }

            if flushTail {
                appendSegment(isReasoning: insideThink, text: pending, to: &emitted)
                pending = ""
                break
            }

            // Retain a possible partial tag suffix (e.g. `<thi` or `</th`) for the next chunk.
            let holdCount = Self.partialTagSuffixLength(in: pending, tag: target)
            let safeCount = pending.count - holdCount
            if safeCount > 0 {
                let splitIdx = pending.index(pending.startIndex, offsetBy: safeCount)
                let safePrefix = String(pending[..<splitIdx])
                appendSegment(isReasoning: insideThink, text: safePrefix, to: &emitted)
                pending.removeSubrange(..<splitIdx)
            }
            break
        }

        return emitted
    }

    private mutating func appendSegment(
        isReasoning: Bool,
        text: String,
        to emitted: inout [(isReasoning: Bool, text: String)]
    ) {
        var slice = text
        if !isReasoning && leadingWhitespacePending {
            let trimmedLeading = slice.drop(while: { $0 == "\n" || $0 == "\r" })
            if trimmedLeading.isEmpty {
                return
            }
            slice = String(trimmedLeading)
            leadingWhitespacePending = false
        }
        guard !slice.isEmpty else { return }
        if !isReasoning {
            leadingWhitespacePending = false
        }
        if let last = emitted.last, last.isReasoning == isReasoning {
            emitted[emitted.count - 1] = (isReasoning, last.text + slice)
        } else {
            emitted.append((isReasoning, slice))
        }
    }

    private static func partialTagSuffixLength(in text: String, tag: String) -> Int {
        let maxLen = min(text.count, tag.count - 1)
        guard maxLen > 0 else { return 0 }
        let lowerText = text.lowercased()
        let lowerTag = tag.lowercased()
        for len in stride(from: maxLen, through: 1, by: -1) {
            if lowerText.hasSuffix(lowerTag.prefix(len)) {
                return len
            }
        }
        return 0
    }
}

/// Strips leaked model-internal tool-call markup such as DeepSeek's
/// `<｜DSML｜function_calls>...</｜DSML｜function_calls>`, `<｜｜DSML｜｜ calls>...</｜｜DSML｜｜ calls>`,
/// `<|DSML|...>`, and `<｜tool▁calls▁begin｜>...<｜tool▁calls▁end｜>` across streaming chunks
/// and final persisted replies so raw XML/DSML never reaches chat bubbles.
public struct AIProtocolMarkupSanitizer: Sendable {
    private var insideMarkupBlock = false
    private var pending = ""

    public init() {}

    public mutating func feed(_ chunk: String) -> String {
        guard !chunk.isEmpty else { return "" }
        pending += chunk
        return drain(flushTail: false)
    }

    public mutating func finish() -> String {
        drain(flushTail: true)
    }

    public static func stripInternalToolMarkup(_ raw: String) -> String {
        var sanitizer = AIProtocolMarkupSanitizer()
        var cleaned = sanitizer.feed(raw)
        cleaned += sanitizer.finish()
        // Final regex sweep for any standalone or malformed single-tag DSML / tool token lines.
        let patterns = [
            #"(?is)<[|｜]+\s*DSML\s*[|｜]+[^>]*>.*?</[|｜]+\s*DSML\s*[|｜]+[^>]*>"#,
            #"(?is)</?[|｜]+\s*DSML\s*[|｜]+[^>]*>"#,
            #"(?is)<[|｜]+tool[▁_]?calls[▁_]?begin[|｜]+>.*?<[|｜]+tool[▁_]?calls[▁_]?end[|｜]+>"#,
            #"(?is)<[|｜]+tool[▁_]?calls[▁_]?(?:begin|end)[|｜]+>"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
                cleaned = regex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
            }
        }
        while cleaned.contains("\n\n\n") {
            cleaned = cleaned.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private mutating func drain(flushTail: Bool) -> String {
        var emitted = ""
        while !pending.isEmpty {
            if insideMarkupBlock {
                if let endRange = Self.firstClosingMarkerRange(in: pending) {
                    pending.removeSubrange(..<endRange.upperBound)
                    insideMarkupBlock = false
                    continue
                }
                if flushTail {
                    // Unclosed leaked tool markup at end of stream: discard entirely.
                    pending = ""
                    break
                }
                // Keep only a small tail window so a closing tag split across chunks is still matched.
                let keepCount = 48
                if pending.count > keepCount {
                    let dropIdx = pending.index(pending.endIndex, offsetBy: -keepCount)
                    pending.removeSubrange(..<dropIdx)
                }
                break
            } else {
                if let openRange = Self.firstOpeningMarkerRange(in: pending) {
                    let safePrefix = String(pending[..<openRange.lowerBound])
                    emitted += safePrefix
                    pending.removeSubrange(..<openRange.upperBound)
                    insideMarkupBlock = true
                    continue
                }
                if flushTail {
                    emitted += pending
                    pending = ""
                    break
                }
                let holdCount = Self.potentialOpenPrefixHoldLength(in: pending)
                let safeCount = pending.count - holdCount
                if safeCount > 0 {
                    let splitIdx = pending.index(pending.startIndex, offsetBy: safeCount)
                    emitted += String(pending[..<splitIdx])
                    pending.removeSubrange(..<splitIdx)
                }
                break
            }
        }
        return emitted
    }

    private static let openingRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)<[|｜]+\s*(?:DSML\s*[|｜]+|tool[▁_]?calls[▁_]?begin\s*[|｜]+)"#
    )

    private static let closingRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)(?:</[|｜]+\s*DSML\s*[|｜]+\s*(?:function_calls|calls)\s*>|<[|｜]+\s*tool[▁_]?calls[▁_]?end\s*[|｜]+>)"#
    )

    private static func firstOpeningMarkerRange(in text: String) -> Range<String.Index>? {
        guard let regex = openingRegex else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: nsRange) else { return nil }
        return Range(match.range, in: text)
    }

    private static func firstClosingMarkerRange(in text: String) -> Range<String.Index>? {
        guard let regex = closingRegex else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: nsRange) else { return nil }
        return Range(match.range, in: text)
    }

    private static func potentialOpenPrefixHoldLength(in text: String) -> Int {
        // Hold back only if the tail starts with `<` followed by characters that could build `<｜DSML｜` or `<｜tool▁calls▁begin｜`.
        let window = min(text.count, 28)
        guard window > 0 else { return 0 }
        let startIdx = text.index(text.endIndex, offsetBy: -window)
        let tail = text[startIdx...]
        guard let ltIdx = tail.lastIndex(of: "<") else { return 0 }
        let suffix = String(tail[ltIdx...])
        let allowed = CharacterSet(charactersIn: "<|｜ /DSMLdsmlTOOLtoolCALLScallsBEGINbegin▁_")
        if suffix.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
            return suffix.count
        }
        return 0
    }
}
