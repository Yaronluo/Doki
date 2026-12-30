import Foundation

// MARK: - Block AST

public enum AIMarkdownTableAlignment: String, Sendable, Equatable, Hashable {
    case leading
    case center
    case trailing
}

public enum AIMarkdownListKind: Sendable, Equatable, Hashable {
    case bullet
    case ordered(String)
    case task(checked: Bool)
}

public struct AIMarkdownTableData: Sendable, Equatable, Hashable {
    public let headers: [String]
    public let alignments: [AIMarkdownTableAlignment]
    public let rows: [[String]]
    public let isStreamingIncomplete: Bool

    public init(
        headers: [String],
        alignments: [AIMarkdownTableAlignment],
        rows: [[String]],
        isStreamingIncomplete: Bool = false
    ) {
        self.headers = headers
        self.alignments = alignments
        self.rows = rows
        self.isStreamingIncomplete = isStreamingIncomplete
    }

    public var columnCount: Int { headers.count }

    /// Estimates the visual width of a column in Latin-equivalent character units
    /// (CJK / full-width glyphs count as ~1.8 units) so mobile layouts can keep short
    /// columns like "评分 / 6.5" crisp on one line while capping descriptive columns.
    public func maxVisualUnits(inColumn column: Int) -> Double {
        guard column >= 0, column < headers.count else { return 0 }
        var maxUnits = Self.visualUnits(of: headers[column])
        for row in rows where column < row.count {
            maxUnits = max(maxUnits, Self.visualUnits(of: row[column]))
        }
        return maxUnits
    }

    /// True when the header and every non-empty value in this column are compact
    /// (e.g. "评分", "6.5", "12话", "2026", "TV").
    public func isCompactColumn(_ column: Int) -> Bool {
        maxVisualUnits(inColumn: column) <= 9.5
    }

    /// True when non-empty data cells in this column are primarily numeric / score-like
    /// so the UI can render them with monospaced digits.
    public func isNumericColumn(_ column: Int) -> Bool {
        guard column >= 0, column < headers.count else { return false }
        let nonEmpty = rows.compactMap { row -> String? in
            guard column < row.count else { return nil }
            let trimmed = row[column].trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        guard !nonEmpty.isEmpty else { return false }
        let numericLikeCount = nonEmpty.filter { cell in
            let stripped = cell.replacingOccurrences(of: "*", with: "")
                .replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !stripped.isEmpty else { return false }
            let digits = stripped.filter(\.isNumber).count
            guard digits > 0 else { return false }
            let allowedPunct = CharacterSet(charactersIn: "0123456789.,:/-+%★☆分话集季年月日 ")
            return stripped.unicodeScalars.allSatisfy { allowedPunct.contains($0) }
        }.count
        return numericLikeCount * 2 >= nonEmpty.count
    }

    private static func visualUnits(of text: String) -> Double {
        // Strip common inline Markdown tokens before estimating rendered width.
        let cleaned = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var units = 0.0
        for scalar in cleaned.unicodeScalars {
            if scalar.value >= 0x2E80 {
                units += 1.8
            } else {
                units += 1.0
            }
        }
        return units
    }
}

public enum AIMarkdownBlock: Identifiable, Sendable, Equatable, Hashable {
    case heading(id: Int, level: Int, text: String)
    case thematicBreak(id: Int)
    case table(id: Int, data: AIMarkdownTableData)
    case listItem(id: Int, kind: AIMarkdownListKind, indentLevel: Int, text: String)
    case quote(id: Int, text: String)
    case code(id: Int, language: String, code: String)
    case paragraph(id: Int, text: String)

    public var id: Int {
        switch self {
        case .heading(let id, _, _),
             .thematicBreak(let id),
             .table(let id, _),
             .listItem(let id, _, _, _),
             .quote(let id, _),
             .code(let id, _, _),
             .paragraph(let id, _):
            return id
        }
    }
}

// MARK: - Inline AST

public struct AIMarkdownInlineStyle: OptionSet, Sendable, Equatable, Hashable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let bold = AIMarkdownInlineStyle(rawValue: 1 << 0)
    public static let italic = AIMarkdownInlineStyle(rawValue: 1 << 1)
    public static let strikethrough = AIMarkdownInlineStyle(rawValue: 1 << 2)
    public static let code = AIMarkdownInlineStyle(rawValue: 1 << 3)
    public static let spoiler = AIMarkdownInlineStyle(rawValue: 1 << 4)
}

public struct AIMarkdownInlineSpan: Sendable, Equatable, Hashable {
    public let text: String
    public let style: AIMarkdownInlineStyle
    public let linkURL: URL?
    public let timestampSeconds: Int?

    public init(
        text: String,
        style: AIMarkdownInlineStyle = [],
        linkURL: URL? = nil,
        timestampSeconds: Int? = nil
    ) {
        self.text = text
        self.style = style
        self.linkURL = linkURL
        self.timestampSeconds = timestampSeconds
    }
}

// MARK: - Pure Swift GFM + CJK-Safe Markdown Parser

public enum AIMarkdownParser {

    // MARK: Block Parsing

    public static func parseBlocks(_ raw: String) -> [AIMarkdownBlock] {
        guard !raw.isEmpty else { return [] }
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [AIMarkdownBlock] = []
        var paragraphBuffer: [String] = []
        var quoteBuffer: [String] = []
        var inCodeFence = false
        var fenceChar: Character = "`"
        var fenceLength = 3
        var codeLanguage = ""
        var codeLines: [String] = []
        var nextID = 0

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            paragraphBuffer.removeAll(keepingCapacity: true)
            guard !joined.isEmpty else { return }
            blocks.append(.paragraph(id: nextID, text: joined))
            nextID += 1
        }

        func flushQuote() {
            guard !quoteBuffer.isEmpty else { return }
            let joined = quoteBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            quoteBuffer.removeAll(keepingCapacity: true)
            guard !joined.isEmpty else { return }
            blocks.append(.quote(id: nextID, text: joined))
            nextID += 1
        }

        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 1. Fenced code block open / close
            if inCodeFence {
                if isClosingFence(trimmed, char: fenceChar, minLength: fenceLength) {
                    blocks.append(.code(id: nextID, language: codeLanguage, code: codeLines.joined(separator: "\n")))
                    nextID += 1
                    inCodeFence = false
                    codeLanguage = ""
                    codeLines.removeAll(keepingCapacity: true)
                } else {
                    codeLines.append(line)
                }
                index += 1
                continue
            }

            if let fence = parseOpeningFence(trimmed) {
                flushParagraph()
                flushQuote()
                inCodeFence = true
                fenceChar = fence.char
                fenceLength = fence.length
                codeLanguage = fence.language
                index += 1
                continue
            }

            // 2. Blank line
            if trimmed.isEmpty {
                flushParagraph()
                flushQuote()
                index += 1
                continue
            }

            // 3. Blockquote (merge consecutive `>` lines into one block)
            if let quoteContent = parseQuoteLine(trimmed) {
                flushParagraph()
                quoteBuffer.append(quoteContent)
                index += 1
                continue
            } else if !quoteBuffer.isEmpty {
                flushQuote()
            }

            // 4. GFM Pipe Table (including streaming partial delimiter detection)
            if let (tableData, nextIndex) = parseTable(lines: lines, startIndex: index) {
                flushParagraph()
                blocks.append(.table(id: nextID, data: tableData))
                nextID += 1
                index = nextIndex
                continue
            }

            // 5. ATX Headings (# through ######)
            if let heading = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(.heading(id: nextID, level: heading.level, text: heading.text))
                nextID += 1
                index += 1
                continue
            }

            // 6. Thematic break (---, ***, ___) — checked before bullet list so `* * *` works
            if isThematicBreak(trimmed) {
                flushParagraph()
                blocks.append(.thematicBreak(id: nextID))
                nextID += 1
                index += 1
                continue
            }

            // 7. Task / bullet / ordered list items (preserving indentation level)
            if let item = parseListItem(line) {
                flushParagraph()
                blocks.append(.listItem(id: nextID, kind: item.kind, indentLevel: item.indentLevel, text: item.text))
                nextID += 1
                index += 1
                continue
            }

            // 8. Default paragraph line
            paragraphBuffer.append(line)
            index += 1
        }

        if inCodeFence {
            blocks.append(.code(id: nextID, language: codeLanguage, code: codeLines.joined(separator: "\n")))
        } else {
            flushQuote()
            flushParagraph()
        }

        return blocks
    }

    // MARK: Block Helpers

    private static func parseOpeningFence(_ trimmed: String) -> (char: Character, length: Int, language: String)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        var count = 0
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex, trimmed[idx] == first {
            count += 1
            idx = trimmed.index(after: idx)
        }
        guard count >= 3 else { return nil }
        let rest = String(trimmed[idx...]).trimmingCharacters(in: .whitespaces)
        // Backtick info strings cannot contain backticks (prevents matching inline ```code``` on one line).
        if first == "`" && rest.contains("`") { return nil }
        let language = rest.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        return (first, count, language)
    }

    private static func isClosingFence(_ trimmed: String, char: Character, minLength: Int) -> Bool {
        guard !trimmed.isEmpty else { return false }
        var count = 0
        for ch in trimmed {
            if ch == char {
                count += 1
            } else {
                return false
            }
        }
        return count >= minLength
    }

    private static func parseQuoteLine(_ trimmed: String) -> String? {
        guard trimmed.hasPrefix(">") else { return nil }
        let after = trimmed.dropFirst()
        if after.first == " " {
            return String(after.dropFirst())
        }
        return String(after)
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        guard trimmed.hasPrefix("#") else { return nil }
        var level = 0
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex, trimmed[idx] == "#", level < 6 {
            level += 1
            idx = trimmed.index(after: idx)
        }
        guard level >= 1, idx < trimmed.endIndex, trimmed[idx] == " " else { return nil }
        var content = String(trimmed[trimmed.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
        // Strip optional closing ATX hashes (`### Title ###`).
        while content.hasSuffix("#") {
            let candidate = content.dropLast()
            if candidate.last == " " || candidate.last == "#" {
                content = String(candidate)
            } else {
                break
            }
        }
        content = content.trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return nil }
        return (level, content)
    }

    private static func isThematicBreak(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { !$0.isWhitespace }
        guard compact.count >= 3, let marker = compact.first else { return false }
        guard marker == "-" || marker == "*" || marker == "_" else { return false }
        return compact.allSatisfy { $0 == marker }
    }

    private static func parseListItem(_ rawLine: String) -> (kind: AIMarkdownListKind, indentLevel: Int, text: String)? {
        var leadingSpaces = 0
        var idx = rawLine.startIndex
        while idx < rawLine.endIndex {
            let ch = rawLine[idx]
            if ch == " " {
                leadingSpaces += 1
            } else if ch == "\t" {
                leadingSpaces += 4
            } else {
                break
            }
            idx = rawLine.index(after: idx)
        }
        let rest = String(rawLine[idx...])
        let indentLevel = min(3, leadingSpaces / 2)

        // Task list: `- [ ] `, `- [x] `, `- [X] `, `* [ ] `, `+ [x] `
        if let first = rest.first, first == "-" || first == "*" || first == "+" {
            let afterMarker = rest.dropFirst()
            if afterMarker.hasPrefix(" [ ] ") {
                let body = String(afterMarker.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if !body.isEmpty {
                    return (.task(checked: false), indentLevel, body)
                }
            } else if afterMarker.hasPrefix(" [x] ") || afterMarker.hasPrefix(" [X] ") {
                let body = String(afterMarker.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if !body.isEmpty {
                    return (.task(checked: true), indentLevel, body)
                }
            }
        }

        // Bullet list: `- `, `* `, `+ `, `• `, `◦ `, `▪ `
        if let first = rest.first,
           first == "-" || first == "*" || first == "+" || first == "•" || first == "◦" || first == "▪" {
            let afterMarker = rest.dropFirst()
            if afterMarker.first == " " {
                let body = String(afterMarker.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !body.isEmpty {
                    return (.bullet, indentLevel, body)
                }
            }
        }

        // Ordered list: `1. ` or `1) `
        var numEnd = rest.startIndex
        var digitCount = 0
        while numEnd < rest.endIndex, rest[numEnd].isNumber, digitCount < 3 {
            digitCount += 1
            numEnd = rest.index(after: numEnd)
        }
        if digitCount > 0, numEnd < rest.endIndex {
            let punct = rest[numEnd]
            if punct == "." || punct == ")" {
                let afterPunct = rest.index(after: numEnd)
                if afterPunct < rest.endIndex, rest[afterPunct] == " " {
                    let number = String(rest[..<numEnd])
                    let body = String(rest[rest.index(after: afterPunct)...]).trimmingCharacters(in: .whitespaces)
                    if !body.isEmpty {
                        return (.ordered(number), indentLevel, body)
                    }
                }
            }
        }

        return nil
    }

    // MARK: GFM Table Parsing

    private static func parseTable(lines: [String], startIndex: Int) -> (AIMarkdownTableData, Int)? {
        guard startIndex + 1 < lines.count else { return nil }
        guard let headers = splitTableCells(lines[startIndex], requireMultiple: true) else { return nil }

        let delimiterLine = lines[startIndex + 1]
        if let alignments = parseTableDelimiterRow(delimiterLine, expectedColumnCount: headers.count) {
            var rows: [[String]] = []
            var isStreamingIncomplete = false
            var rowIndex = startIndex + 2

            while rowIndex < lines.count {
                let rowLine = lines[rowIndex]
                let trimmed = rowLine.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty
                    || parseOpeningFence(trimmed) != nil
                    || parseHeading(trimmed) != nil
                    || parseQuoteLine(trimmed) != nil
                    || (!trimmed.contains("|") && isThematicBreak(trimmed))
                    || !containsUnescapedPipe(rowLine) {
                    break
                }

                guard let rawCells = splitTableCells(rowLine, requireMultiple: false) else { break }
                let normalized = normalizeRowCells(rawCells, columnCount: headers.count)
                if rowIndex == lines.count - 1 && rawCells.count < headers.count {
                    isStreamingIncomplete = true
                }
                rows.append(normalized)
                rowIndex += 1
            }

            let data = AIMarkdownTableData(
                headers: headers,
                alignments: alignments,
                rows: rows,
                isStreamingIncomplete: isStreamingIncomplete
            )
            return (data, rowIndex)
        }

        // Streaming tolerance: if the delimiter row is the very last line and is still being streamed
        // (e.g. `|---` or `|---|--`), treat it as a table header right away to prevent raw-pipe flicker.
        if startIndex + 1 == lines.count - 1, isPartialTableDelimiterLine(delimiterLine) {
            let data = AIMarkdownTableData(
                headers: headers,
                alignments: Array(repeating: .leading, count: headers.count),
                rows: [],
                isStreamingIncomplete: true
            )
            return (data, startIndex + 2)
        }

        return nil
    }

    private static func containsUnescapedPipe(_ line: String) -> Bool {
        var escaped = false
        var inCode = false
        for ch in line {
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" && !inCode {
                escaped = true
                continue
            }
            if ch == "`" {
                inCode.toggle()
                continue
            }
            if ch == "|" && !inCode {
                return true
            }
        }
        return false
    }

    private static func splitTableCells(_ rawLine: String, requireMultiple: Bool) -> [String]? {
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, containsUnescapedPipe(trimmed) else { return nil }

        var slice = trimmed[...]
        if slice.first == "|" {
            slice = slice.dropFirst()
        }
        if slice.last == "|" {
            // Make sure the trailing pipe is not escaped (`\|`).
            let beforeLast = slice.dropLast()
            var backslashCount = 0
            for ch in beforeLast.reversed() {
                if ch == "\\" { backslashCount += 1 } else { break }
            }
            if backslashCount.isMultiple(of: 2) {
                slice = beforeLast
            }
        }

        var cells: [String] = []
        var current = ""
        var escaped = false
        var inCode = false

        for ch in slice {
            if escaped {
                if ch == "|" {
                    current.append("|")
                } else {
                    current.append("\\")
                    current.append(ch)
                }
                escaped = false
                continue
            }
            if ch == "\\" && !inCode {
                escaped = true
                continue
            }
            if ch == "`" {
                inCode.toggle()
                current.append(ch)
                continue
            }
            if ch == "|" && !inCode {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current.removeAll(keepingCapacity: true)
                continue
            }
            current.append(ch)
        }
        if escaped {
            current.append("\\")
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))

        if requireMultiple {
            guard cells.count >= 2 else { return nil }
            guard cells.contains(where: { !$0.isEmpty }) else { return nil }
        } else {
            guard !cells.isEmpty else { return nil }
        }
        return cells.map { cell in
            cell.replacingOccurrences(
                of: #"<br\s*/?>"#,
                with: "\n",
                options: [.regularExpression, .caseInsensitive]
            )
        }
    }

    private static func parseTableDelimiterRow(_ line: String, expectedColumnCount: Int) -> [AIMarkdownTableAlignment]? {
        guard let cells = splitTableCells(line, requireMultiple: expectedColumnCount >= 2) else { return nil }
        guard cells.count == expectedColumnCount else { return nil }

        var alignments: [AIMarkdownTableAlignment] = []
        alignments.reserveCapacity(cells.count)

        for rawCell in cells {
            let cell = rawCell.trimmingCharacters(in: .whitespaces)
            guard !cell.isEmpty else { return nil }
            let startsColon = cell.hasPrefix(":")
            let endsColon = cell.hasSuffix(":")
            var middle = cell[...]
            if startsColon { middle = middle.dropFirst() }
            if endsColon, !middle.isEmpty { middle = middle.dropLast() }
            guard !middle.isEmpty, middle.allSatisfy({ $0 == "-" }) else { return nil }

            if startsColon && endsColon {
                alignments.append(.center)
            } else if endsColon {
                alignments.append(.trailing)
            } else {
                alignments.append(.leading)
            }
        }
        return alignments
    }

    private static func isPartialTableDelimiterLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        let allowed = Set<Character>(["|", "-", ":", " "])
        guard trimmed.allSatisfy({ allowed.contains($0) }) else { return false }
        return trimmed.contains("-") && (trimmed.contains("|") || trimmed.filter({ $0 == "-" }).count >= 2)
    }

    private static func normalizeRowCells(_ cells: [String], columnCount: Int) -> [String] {
        if cells.count == columnCount {
            return cells
        }
        if cells.count < columnCount {
            return cells + Array(repeating: "", count: columnCount - cells.count)
        }
        var result = Array(cells.prefix(columnCount - 1))
        result.append(cells.dropFirst(columnCount - 1).joined(separator: " | "))
        return result
    }

    // MARK: Inline Parsing (CJK-Punctuation Safe)

    public static func parseInline(_ raw: String) -> [AIMarkdownInlineSpan] {
        guard !raw.isEmpty else { return [] }
        let chars = Array(raw)
        var spans: [AIMarkdownInlineSpan] = []
        parseInlineSlice(chars, start: 0, end: chars.count, style: [], linkURL: nil, depth: 0, into: &spans)
        return mergeAdjacentSpans(spans)
    }

    private static func parseInlineSlice(
        _ chars: [Character],
        start: Int,
        end: Int,
        style: AIMarkdownInlineStyle,
        linkURL: URL?,
        depth: Int,
        into output: inout [AIMarkdownInlineSpan]
    ) {
        guard start < end else { return }
        if depth > 4 {
            output.append(AIMarkdownInlineSpan(text: String(chars[start..<end]), style: style, linkURL: linkURL))
            return
        }

        var buffer = ""
        var i = start

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            output.append(AIMarkdownInlineSpan(text: buffer, style: style, linkURL: linkURL))
            buffer.removeAll(keepingCapacity: true)
        }

        while i < end {
            let ch = chars[i]

            // 1. Backslash escape
            if ch == "\\", i + 1 < end, isEscapableMarkdownPunctuation(chars[i + 1]) {
                buffer.append(chars[i + 1])
                i += 2
                continue
            }

            // 2. Inline code span (`...` or ``...``)
            if ch == "`" {
                var tickCount = 0
                var k = i
                while k < end, chars[k] == "`" {
                    tickCount += 1
                    k += 1
                }
                if let closeStart = findClosingTicks(chars, from: k, end: end, count: tickCount) {
                    flushBuffer()
                    var codeContent = String(chars[k..<closeStart])
                    if codeContent.count >= 2, codeContent.hasPrefix(" "), codeContent.hasSuffix(" "),
                       codeContent.contains(where: { $0 != " " }) {
                        codeContent = String(codeContent.dropFirst().dropLast())
                    }
                    output.append(
                        AIMarkdownInlineSpan(
                            text: codeContent,
                            style: style.union(.code),
                            linkURL: linkURL
                        )
                    )
                    i = closeStart + tickCount
                    continue
                } else {
                    buffer.append(contentsOf: chars[i..<k])
                    i = k
                    continue
                }
            }

            // 3. Inline link `[label](url)` (only when not already inside a link).
            // Real http/https links stay clickable; hallucinated custom schemes (e.g. `doki://play?...`,
            // `javascript:...`) render only their clean label text so raw URL noise never leaks.
            if ch == "[", linkURL == nil,
               let linkMatch = parseInlineLink(chars, from: i, end: end) {
                flushBuffer()
                parseInlineSlice(
                    chars,
                    start: linkMatch.labelStart,
                    end: linkMatch.labelEnd,
                    style: style,
                    linkURL: linkMatch.url,
                    depth: depth + 1,
                    into: &output
                )
                i = linkMatch.nextIndex
                continue
            }

            // 4. Bold + Italic `***...***`
            if ch == "*", i + 2 < end, chars[i + 1] == "*", chars[i + 2] == "*",
               let closeIdx = findClosingDelimiter(chars, delimiter: "*", count: 3, from: i + 3, end: end, forbidOuterWhitespace: false) {
                flushBuffer()
                parseInlineSlice(
                    chars,
                    start: i + 3,
                    end: closeIdx,
                    style: style.union([.bold, .italic]),
                    linkURL: linkURL,
                    depth: depth + 1,
                    into: &output
                )
                i = closeIdx + 3
                continue
            }

            // 5. Bold `**...**` (intentionally allows CJK punctuation like **《作品名》** or **（说明）**)
            if ch == "*", i + 1 < end, chars[i + 1] == "*" {
                if let closeIdx = findClosingDelimiter(chars, delimiter: "*", count: 2, from: i + 2, end: end, forbidOuterWhitespace: false) {
                    flushBuffer()
                    parseInlineSlice(
                        chars,
                        start: i + 2,
                        end: closeIdx,
                        style: style.union(.bold),
                        linkURL: linkURL,
                        depth: depth + 1,
                        into: &output
                    )
                    i = closeIdx + 2
                    continue
                } else {
                    // Unclosed `**` (e.g. mid-stream): emit literally so the second `*` cannot falsely open italic.
                    buffer.append("**")
                    i += 2
                    continue
                }
            }

            // 6. Bold `__...__` (only outside ASCII word identifiers)
            if ch == "_", i + 1 < end, chars[i + 1] == "_" {
                if !isASCIIWordChar(at: i - 1, in: chars, lowerBound: start),
                   let closeIdx = findClosingDelimiter(chars, delimiter: "_", count: 2, from: i + 2, end: end, forbidOuterWhitespace: false),
                   !isASCIIWordChar(at: closeIdx + 2, in: chars, upperBound: end) {
                    flushBuffer()
                    parseInlineSlice(
                        chars,
                        start: i + 2,
                        end: closeIdx,
                        style: style.union(.bold),
                        linkURL: linkURL,
                        depth: depth + 1,
                        into: &output
                    )
                    i = closeIdx + 2
                    continue
                } else {
                    buffer.append("__")
                    i += 2
                    continue
                }
            }

            // 7. Strikethrough `~~...~~`
            if ch == "~", i + 1 < end, chars[i + 1] == "~" {
                if let closeIdx = findClosingDelimiter(chars, delimiter: "~", count: 2, from: i + 2, end: end, forbidOuterWhitespace: false) {
                    flushBuffer()
                    parseInlineSlice(
                        chars,
                        start: i + 2,
                        end: closeIdx,
                        style: style.union(.strikethrough),
                        linkURL: linkURL,
                        depth: depth + 1,
                        into: &output
                    )
                    i = closeIdx + 2
                    continue
                } else {
                    buffer.append("~~")
                    i += 2
                    continue
                }
            }

            // 7.5. Spoiler `||...||`
            if ch == "|", i + 1 < end, chars[i + 1] == "|" {
                if let closeIdx = findClosingDelimiter(chars, delimiter: "|", count: 2, from: i + 2, end: end, forbidOuterWhitespace: false) {
                    flushBuffer()
                    parseInlineSlice(
                        chars,
                        start: i + 2,
                        end: closeIdx,
                        style: style.union(.spoiler),
                        linkURL: linkURL,
                        depth: depth + 1,
                        into: &output
                    )
                    i = closeIdx + 2
                    continue
                } else {
                    buffer.append("||")
                    i += 2
                    continue
                }
            }

            // 8. Italic `*...*` (requires non-whitespace after opening `*` and before closing `*` to preserve `3 * 4`)
            if ch == "*",
               (i + 1 >= end || chars[i + 1] != "*"),
               let closeIdx = findClosingDelimiter(chars, delimiter: "*", count: 1, from: i + 1, end: end, forbidOuterWhitespace: true) {
                flushBuffer()
                parseInlineSlice(
                    chars,
                    start: i + 1,
                    end: closeIdx,
                    style: style.union(.italic),
                    linkURL: linkURL,
                    depth: depth + 1,
                    into: &output
                )
                i = closeIdx + 1
                continue
            }

            // 9. Italic `_..._` (only outside ASCII word identifiers so `get_subject_detail` is untouched)
            if ch == "_",
               (i + 1 >= end || chars[i + 1] != "_"),
               !isASCIIWordChar(at: i - 1, in: chars, lowerBound: start),
               let closeIdx = findClosingDelimiter(chars, delimiter: "_", count: 1, from: i + 1, end: end, forbidOuterWhitespace: true),
               !isASCIIWordChar(at: closeIdx + 1, in: chars, upperBound: end) {
                flushBuffer()
                parseInlineSlice(
                    chars,
                    start: i + 1,
                    end: closeIdx,
                    style: style.union(.italic),
                    linkURL: linkURL,
                    depth: depth + 1,
                    into: &output
                )
                i = closeIdx + 1
                continue
            }

            buffer.append(ch)
            i += 1
        }

        flushBuffer()
    }

    private static func isEscapableMarkdownPunctuation(_ ch: Character) -> Bool {
        switch ch {
        case "\\", "`", "*", "_", "{", "}", "[", "]", "(", ")", "#", "+", "-", ".", "!", "|", "~":
            return true
        default:
            return false
        }
    }

    private static func isASCIIWordChar(at index: Int, in chars: [Character], lowerBound: Int = 0, upperBound: Int? = nil) -> Bool {
        let upper = upperBound ?? chars.count
        guard index >= lowerBound, index < upper else { return false }
        let ch = chars[index]
        return ch.isASCII && (ch.isLetter || ch.isNumber)
    }

    private static func findClosingTicks(_ chars: [Character], from start: Int, end: Int, count: Int) -> Int? {
        var i = start
        while i < end {
            if chars[i] == "`" {
                var run = 0
                while i + run < end, chars[i + run] == "`" {
                    run += 1
                }
                if run == count {
                    return i
                }
                i += run
            } else {
                i += 1
            }
        }
        return nil
    }

    private static func findClosingDelimiter(
        _ chars: [Character],
        delimiter: Character,
        count: Int,
        from start: Int,
        end: Int,
        forbidOuterWhitespace: Bool
    ) -> Int? {
        guard start < end else { return nil }
        if forbidOuterWhitespace && chars[start].isWhitespace {
            return nil
        }

        var i = start
        var inCode = false
        while i + count <= end {
            let ch = chars[i]
            if ch == "\\" && !inCode {
                i += 2
                continue
            }
            if ch == "`" {
                inCode.toggle()
                i += 1
                continue
            }
            if !inCode && ch == delimiter {
                var run = 0
                while i + run < end, chars[i + run] == delimiter {
                    run += 1
                }
                if run >= count {
                    let closeIdx = i + (run - count)
                    if closeIdx > start {
                        let innerSlice = chars[start..<closeIdx]
                        let hasNonWhitespace = innerSlice.contains { !$0.isWhitespace }
                        let okWhitespace = !forbidOuterWhitespace || !chars[closeIdx - 1].isWhitespace
                        if hasNonWhitespace && okWhitespace {
                            return closeIdx
                        }
                    }
                }
                i += run
                continue
            }
            i += 1
        }
        return nil
    }

    private static func parseInlineLink(
        _ chars: [Character],
        from start: Int,
        end: Int
    ) -> (labelStart: Int, labelEnd: Int, url: URL?, nextIndex: Int)? {
        guard start < end, chars[start] == "[" else { return nil }
        var bracketDepth = 1
        var i = start + 1
        var labelEnd: Int?
        while i < end {
            if chars[i] == "\\" {
                i += 2
                continue
            }
            if chars[i] == "[" {
                bracketDepth += 1
            } else if chars[i] == "]" {
                bracketDepth -= 1
                if bracketDepth == 0 {
                    labelEnd = i
                    break
                }
            }
            i += 1
        }
        guard let closeBracket = labelEnd, closeBracket > start + 1 else { return nil }
        let openParen = closeBracket + 1
        guard openParen < end, chars[openParen] == "(" else { return nil }

        var parenDepth = 1
        var j = openParen + 1
        var closeParen: Int?
        while j < end {
            if chars[j] == "\\" {
                j += 2
                continue
            }
            if chars[j] == "(" {
                parenDepth += 1
            } else if chars[j] == ")" {
                parenDepth -= 1
                if parenDepth == 0 {
                    closeParen = j
                    break
                }
            }
            j += 1
        }
        guard let urlEnd = closeParen else { return nil }
        let rawURL = String(chars[(openParen + 1)..<urlEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: rawURL),
              let scheme = url.scheme?.lowercased(),
              !scheme.isEmpty else {
            return nil
        }
        if scheme == "https" || scheme == "http" {
            return (start + 1, closeBracket, url, urlEnd + 1)
        }
        // Disallowed or hallucinated custom schemes (e.g. `doki://play?...`, `javascript:...`):
        // strip the fake URL and keep only the clean label text.
        if rawURL.contains("://") || scheme == "javascript" || scheme == "data" {
            return (start + 1, closeBracket, nil, urlEnd + 1)
        }
        return nil
    }

    /// Extracts deduplicated playback timestamps (`04:23`, `1:02:15`) in order of appearance
    /// across non-code blocks so player watch-along bubbles can render a native capsule seek strip.
    public static func extractTimestamps(
        from markdown: String,
        limit: Int = 6
    ) -> [(label: String, seconds: Int)] {
        guard limit > 0 else { return [] }
        var seenSeconds = Set<Int>()
        var results: [(label: String, seconds: Int)] = []

        func scan(_ text: String) {
            guard results.count < limit else { return }
            let spans = splitTimestamps(in: parseInline(text))
            for span in spans {
                guard let sec = span.timestampSeconds, seenSeconds.insert(sec).inserted else { continue }
                results.append((span.text, sec))
                if results.count >= limit { return }
            }
        }

        for block in parseBlocks(markdown) {
            switch block {
            case .paragraph(_, let t), .heading(_, _, let t), .listItem(_, _, _, let t), .quote(_, let t):
                scan(t)
            case .table(_, let data):
                for cell in data.headers { scan(cell) }
                for row in data.rows {
                    for cell in row { scan(cell) }
                }
            case .code, .thematicBreak:
                break
            }
            if results.count >= limit { break }
        }
        return results
    }

    /// Splits playback timestamp tokens (`04:23`, `12:05`, `1:02:15`) out of normal prose spans
    /// so player watch-along drawers can turn them into clickable Seek pills.
    public static func splitTimestamps(in spans: [AIMarkdownInlineSpan]) -> [AIMarkdownInlineSpan] {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![0-9:])(\d{1,2}:\d{2}(?::\d{2})?)(?![0-9:])"#) else {
            return spans
        }
        var output: [AIMarkdownInlineSpan] = []
        for span in spans {
            if span.style.contains(.code) || span.style.contains(.spoiler) || span.linkURL != nil || span.timestampSeconds != nil {
                output.append(span)
                continue
            }
            let nsText = span.text as NSString
            let matches = regex.matches(in: span.text, range: NSRange(location: 0, length: nsText.length))
            guard !matches.isEmpty else {
                output.append(span)
                continue
            }
            var cursor = 0
            for match in matches {
                let tokenRange = match.range(at: 1)
                let token = nsText.substring(with: tokenRange)
                guard let seconds = parsePlayerTimestampSeconds(token) else { continue }
                if tokenRange.location > cursor {
                    let prefix = nsText.substring(with: NSRange(location: cursor, length: tokenRange.location - cursor))
                    if !prefix.isEmpty {
                        output.append(AIMarkdownInlineSpan(text: prefix, style: span.style, linkURL: nil))
                    }
                }
                output.append(
                    AIMarkdownInlineSpan(
                        text: token,
                        style: span.style,
                        linkURL: nil,
                        timestampSeconds: seconds
                    )
                )
                cursor = tokenRange.location + tokenRange.length
            }
            if cursor < nsText.length {
                let tail = nsText.substring(with: NSRange(location: cursor, length: nsText.length - cursor))
                if !tail.isEmpty {
                    output.append(AIMarkdownInlineSpan(text: tail, style: span.style, linkURL: nil))
                }
            }
        }
        return output
    }

    public static func parsePlayerTimestampSeconds(_ token: String) -> Int? {
        let parts = token.split(separator: ":").compactMap { Int($0) }
        if parts.count == 2 {
            let m = parts[0], s = parts[1]
            guard (0...179).contains(m), (0...59).contains(s) else { return nil }
            return m * 60 + s
        } else if parts.count == 3 {
            let h = parts[0], m = parts[1], s = parts[2]
            guard (0...5).contains(h), (0...59).contains(m), (0...59).contains(s) else { return nil }
            return h * 3600 + m * 60 + s
        }
        return nil
    }

    private static func mergeAdjacentSpans(_ spans: [AIMarkdownInlineSpan]) -> [AIMarkdownInlineSpan] {
        var result: [AIMarkdownInlineSpan] = []
        result.reserveCapacity(spans.count)
        for span in spans where !span.text.isEmpty {
            if let last = result.last,
               last.style == span.style,
               last.linkURL == span.linkURL,
               last.timestampSeconds == span.timestampSeconds {
                result[result.count - 1] = AIMarkdownInlineSpan(
                    text: last.text + span.text,
                    style: last.style,
                    linkURL: last.linkURL,
                    timestampSeconds: last.timestampSeconds
                )
            } else {
                result.append(span)
            }
        }
        return result
    }
}
