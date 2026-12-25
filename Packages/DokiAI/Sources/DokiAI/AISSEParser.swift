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
    private var buffer = Data()
    private var didCheckBOM = false
    private var currentEvent: String?
    private var currentDataLines: [String] = []

    public init() {}

    public mutating func append(_ chunk: Data) -> [AISSEEvent] {
        guard !chunk.isEmpty else { return [] }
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
