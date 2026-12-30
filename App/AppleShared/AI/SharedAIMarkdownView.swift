#if os(iOS) || os(macOS)
import SwiftUI
import DokiUI
import DokiAI

/// Visual density preset for shared AI Markdown rendering across the full-screen chat,
/// contextual half-sheet, and dark player watch-along drawer.
enum SharedAIMarkdownStyle: Equatable {
    case editorial
    case compact
}

/// Shared native Markdown renderer for AI companion replies.
///
/// Uses `AIMarkdownParser` (pure Swift, CJK-punctuation safe) to render GFM tables,
/// 6-level headings, horizontal rules, nested & task lists, merged blockquotes,
/// copyable fenced code blocks, and styled inline text with `.textSelection(.enabled)`.
@MainActor
private enum SharedAIMarkdownBlockCache {
    private final class Box: NSObject {
        let blocks: [AIMarkdownBlock]
        init(_ blocks: [AIMarkdownBlock]) { self.blocks = blocks }
    }

    private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 120
        return c
    }()

    static func blocks(for text: String) -> [AIMarkdownBlock] {
        let key = text as NSString
        if let hit = cache.object(forKey: key) {
            return hit.blocks
        }
        let parsed = AIMarkdownParser.parseBlocks(text)
        cache.setObject(Box(parsed), forKey: key)
        return parsed
    }
}

struct SharedAIMarkdownView: View {
    let text: String
    let scheme: ColorScheme
    var style: SharedAIMarkdownStyle = .editorial
    /// When `false`, short plain-text replies hug their content width naturally
    /// inside a chat bubble while tables, code blocks, and dividers still expand.
    var expandsToFullWidth: Bool = true
    /// Optional playback seek callback; when non-nil, timestamps (`04:23`, `1:02:15`)
    /// render as clickable pills that jump directly to that second in the active player.
    var onSeekToTime: ((Int) -> Void)? = nil

    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var revealedSpoilers: Set<String> = []

    private var blocks: [AIMarkdownBlock] {
        SharedAIMarkdownBlockCache.blocks(for: text)
    }

    private func requiresFullWidth(_ parsed: [AIMarkdownBlock]) -> Bool {
        if expandsToFullWidth { return true }
        return parsed.contains { block in
            switch block {
            case .table, .code, .thematicBreak:
                return true
            case .heading, .listItem, .quote, .paragraph:
                return false
            }
        }
    }

    var body: some View {
        let parsed = blocks
        let shouldExpand = requiresFullWidth(parsed)
        let seekTargets: [(label: String, seconds: Int)] = onSeekToTime != nil
            ? AIMarkdownParser.extractTimestamps(from: text, limit: 6)
            : []
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(parsed.enumerated()), id: \.element.id) { index, block in
                blockView(block)
                    .padding(.top, topSpacing(at: index, in: parsed))
            }

            if let onSeekToTime, !seekTargets.isEmpty {
                timestampSeekBar(seekTargets, onSeek: onSeekToTime)
                    .padding(.top, 10)
            }
        }
        .frame(maxWidth: shouldExpand ? .infinity : nil, alignment: .leading)
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            guard let scheme = url.scheme?.lowercased() else { return .systemAction }
            if scheme == "doki-ai-spoiler", let key = url.host, !key.isEmpty {
                withAnimation(.easeOut(duration: 0.16)) {
                    if revealedSpoilers.contains(key) {
                        revealedSpoilers.remove(key)
                    } else {
                        revealedSpoilers.insert(key)
                    }
                }
                return .handled
            }
            if scheme == "doki-ai-seek",
               let raw = url.host,
               let seconds = Int(raw),
               let onSeekToTime {
                onSeekToTime(seconds)
                return .handled
            }
            return .systemAction
        })
    }

    // MARK: - Block Spacing Rhythm

    @ViewBuilder
    private func timestampSeekBar(
        _ targets: [(label: String, seconds: Int)],
        onSeek: @escaping (Int) -> Void
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(targets, id: \.seconds) { item in
                    Button {
                        onSeek(item.seconds)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 8.5, weight: .bold))
                            Text(item.label)
                                .font(.caption.monospacedDigit().weight(.semibold))
                        }
                        .foregroundStyle(style == .compact ? Color.white.opacity(0.95) : SharedAITheme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(
                                    style == .compact
                                    ? SharedAITheme.accent.opacity(0.24)
                                    : SharedAITheme.accent.opacity(scheme == .dark ? 0.18 : 0.11)
                                )
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    SharedAITheme.accent.opacity(style == .compact ? 0.55 : 0.32),
                                    lineWidth: 0.75
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("跳转到 \(item.label)")
                    .accessibilityIdentifier("ai-seek-pill-\(item.seconds)")
                }
            }
            .padding(.vertical, 1)
        }
        .textSelection(.disabled)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai-seek-pills-bar")
    }

    private func topSpacing(at index: Int, in blocks: [AIMarkdownBlock]) -> CGFloat {
        guard index > 0 else { return 0 }
        let current = blocks[index]
        let previous = blocks[index - 1]
        let isEditorial = (style == .editorial)

        switch current {
        case .heading:
            return isEditorial ? 14 : 10
        case .thematicBreak:
            return isEditorial ? 12 : 8
        case .table, .code:
            if case .heading = previous {
                return isEditorial ? 7 : 5
            }
            return isEditorial ? 11 : 8
        case .listItem:
            if case .listItem = previous {
                return isEditorial ? 5 : 3.5
            }
            if case .heading = previous {
                return isEditorial ? 6 : 4
            }
            return isEditorial ? 9 : 6
        case .quote, .paragraph:
            if case .heading = previous {
                return isEditorial ? 6 : 4
            }
            return isEditorial ? 10 : 7
        }
    }

    // MARK: - Block Views

    @ViewBuilder
    private func blockView(_ block: AIMarkdownBlock) -> some View {
        switch block {
        case .heading(_, let level, let content):
            inlineText(
                content,
                baseFont: headingFont(for: level),
                fontKey: "h\(level)",
                defaultBold: true,
                textColor: headingColor(for: level)
            )
            .lineSpacing(style == .editorial ? 3 : 2)
            .fixedSize(horizontal: false, vertical: true)

        case .thematicBreak:
            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.75)
                .padding(.vertical, 2)

        case .table(_, let tableData):
            SharedAIMarkdownTableView(
                table: tableData,
                scheme: scheme,
                style: style,
                reduceTransparency: reduceTransparency
            )

        case .listItem(_, let kind, let indentLevel, let content):
            listItemView(kind: kind, indentLevel: indentLevel, content: content)

        case .quote(_, let content):
            HStack(alignment: .top, spacing: style == .editorial ? 10 : 8) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(SharedAITheme.accent.opacity(style == .compact ? 0.75 : 0.55))
                    .frame(width: 3)
                inlineText(
                    content,
                    baseFont: style == .editorial ? .subheadline : .caption,
                    fontKey: "quote",
                    defaultBold: false,
                    textColor: secondaryTextColor
                )
                .lineSpacing(style == .editorial ? 4 : 3)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

        case .code(_, let language, let code):
            SharedAIMarkdownCodeBlock(
                language: language,
                code: code,
                scheme: scheme,
                style: style,
                reduceTransparency: reduceTransparency
            )

        case .paragraph(_, let content):
            inlineText(
                content,
                baseFont: bodyFont,
                fontKey: "body",
                defaultBold: false,
                textColor: primaryTextColor
            )
            .lineSpacing(bodyLineSpacing)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func listItemView(kind: AIMarkdownListKind, indentLevel: Int, content: String) -> some View {
        let indentStep: CGFloat = style == .editorial ? 16 : 12
        let baseLeading: CGFloat = style == .editorial ? 2 : 1
        let leadingPadding = baseLeading + CGFloat(indentLevel) * indentStep

        return HStack(alignment: .firstTextBaseline, spacing: style == .editorial ? 8 : 6) {
            switch kind {
            case .bullet:
                bulletMarker(indentLevel: indentLevel)
            case .ordered(let number):
                Text("\(number).")
                    .font((style == .editorial ? Font.subheadline : Font.caption).monospacedDigit().weight(.semibold))
                    .foregroundStyle(secondaryTextColor)
                    .frame(minWidth: style == .editorial ? 18 : 15, alignment: .trailing)
            case .task(let checked):
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(style == .editorial ? .footnote.weight(.semibold) : .caption.weight(.semibold))
                    .foregroundStyle(checked ? SharedAITheme.accent : secondaryTextColor)
            }

            inlineText(
                content,
                baseFont: bodyFont,
                fontKey: "body",
                defaultBold: false,
                textColor: primaryTextColor
            )
            .lineSpacing(bodyLineSpacing)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, leadingPadding)
    }

    @ViewBuilder
    private func bulletMarker(indentLevel: Int) -> some View {
        let dotSize: CGFloat = style == .editorial ? 5 : 4.5
        if indentLevel == 0 {
            Circle()
                .fill(bulletTint)
                .frame(width: dotSize, height: dotSize)
                .offset(y: -2)
        } else {
            Circle()
                .strokeBorder(bulletTint, lineWidth: 1.1)
                .frame(width: dotSize, height: dotSize)
                .offset(y: -2)
        }
    }

    // MARK: - Typography & Colors

    private var bodyFont: Font {
        style == .editorial ? .body : .subheadline
    }

    private var bodyLineSpacing: CGFloat {
        style == .editorial ? 5 : 4
    }

    private var primaryTextColor: Color {
        style == .compact ? Color.white.opacity(0.94) : .primary
    }

    private var secondaryTextColor: Color {
        style == .compact ? Color.white.opacity(0.68) : .secondary
    }

    private var bulletTint: Color {
        style == .compact ? Color.white.opacity(0.55) : Color.secondary.opacity(0.58)
    }

    private var dividerColor: Color {
        if style == .compact {
            return Color.white.opacity(0.14)
        }
        return scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.09)
    }

    private func headingFont(for level: Int) -> Font {
        if style == .compact {
            switch level {
            case 1, 2: return .subheadline.weight(.bold)
            default: return .footnote.weight(.bold)
            }
        }
        switch level {
        case 1: return .title3.weight(.bold)
        case 2: return .headline
        case 3: return .subheadline.weight(.bold)
        default: return .subheadline.weight(.semibold)
        }
    }

    private func headingColor(for level: Int) -> Color {
        if level >= 5 { return secondaryTextColor }
        return primaryTextColor
    }

    // MARK: - Inline AttributedString Rendering

    private func inlineText(
        _ raw: String,
        baseFont: Font,
        fontKey: String,
        defaultBold: Bool,
        textColor: Color
    ) -> Text {
        let revealedKey = revealedSpoilers.isEmpty ? "" : revealedSpoilers.sorted().joined(separator: ",")
        return Text(
            SharedAIMarkdownInlineRenderer.attributedString(
                from: raw,
                baseFont: baseFont,
                codeFont: style == .editorial ? .callout.monospaced() : .caption.monospaced(),
                defaultBold: defaultBold,
                textColor: textColor,
                scheme: scheme,
                isCompactDark: style == .compact,
                enableTimestamps: onSeekToTime != nil,
                revealedSpoilers: revealedSpoilers,
                cacheKeySuffix: "\(fontKey)|\(style == .editorial ? 1 : 0)|\(defaultBold ? 1 : 0)|\(scheme == .dark ? 1 : 0)|\(onSeekToTime != nil ? 1 : 0)|\(revealedKey)"
            )
        )
    }
}

// MARK: - Inline AttributedString Builder

@MainActor
enum SharedAIMarkdownInlineRenderer {
    private final class Box: NSObject {
        let value: AttributedString
        init(_ value: AttributedString) { self.value = value }
    }

    private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 400
        return c
    }()

    static func attributedString(
        from raw: String,
        baseFont: Font,
        codeFont: Font,
        defaultBold: Bool,
        textColor: Color,
        scheme: ColorScheme,
        isCompactDark: Bool,
        enableTimestamps: Bool = false,
        revealedSpoilers: Set<String> = [],
        cacheKeySuffix: String? = nil
    ) -> AttributedString {
        let cacheKey: NSString? = cacheKeySuffix.map { "\($0)|\(raw)" as NSString }
        if let cacheKey, let hit = cache.object(forKey: cacheKey) {
            return hit.value
        }

        let parsedSpans = AIMarkdownParser.parseInline(raw)
        let spans = enableTimestamps ? AIMarkdownParser.splitTimestamps(in: parsedSpans) : parsedSpans
        var result = AttributedString()

        let codeBg: Color = {
            if isCompactDark { return Color.white.opacity(0.14) }
            return scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.065)
        }()
        let spoilerMaskedBg: Color = {
            if isCompactDark { return Color.white.opacity(0.22) }
            return scheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.13)
        }()
        let spoilerRevealedBg: Color = SharedAITheme.accent.opacity(isCompactDark ? 0.22 : (scheme == .dark ? 0.18 : 0.11))

        for (idx, span) in spans.enumerated() {
            let isBold = defaultBold || span.style.contains(.bold)
            let isItalic = span.style.contains(.italic)

            if span.style.contains(.spoiler) {
                let spoilerKey = "sp-\(idx)-\(abs(span.text.hashValue % 100_000))"
                let isRevealed = revealedSpoilers.contains(spoilerKey)
                var segment = AttributedString(isRevealed ? "\u{00A0}\(span.text)\u{00A0}" : "\u{00A0}剧透·点此揭晓\u{00A0}")
                var f = baseFont
                if isBold || !isRevealed { f = f.bold() }
                if isItalic && isRevealed { f = f.italic() }
                segment.font = f
                segment.foregroundColor = isRevealed ? textColor : (isCompactDark ? Color.white.opacity(0.88) : Color.secondary)
                segment.backgroundColor = isRevealed ? spoilerRevealedBg : spoilerMaskedBg
                segment.link = URL(string: "doki-ai-spoiler://\(spoilerKey)")
                result.append(segment)
                continue
            }

            if let seconds = span.timestampSeconds {
                var segment = AttributedString(span.text)
                segment.font = baseFont.monospacedDigit().weight(.semibold)
                segment.foregroundColor = SharedAITheme.accent
                segment.underlineStyle = .single
                segment.link = URL(string: "doki-ai-seek://\(seconds)")
                result.append(segment)
                continue
            }

            var segment = AttributedString(span.text)
            if span.style.contains(.code) {
                var f = codeFont
                if isBold { f = f.bold() }
                if isItalic { f = f.italic() }
                segment.font = f
                segment.backgroundColor = codeBg
                segment.foregroundColor = span.linkURL != nil ? SharedAITheme.accent : textColor
            } else {
                var f = baseFont
                if isBold { f = f.bold() }
                if isItalic { f = f.italic() }
                segment.font = f
                segment.foregroundColor = span.linkURL != nil ? SharedAITheme.accent : textColor
            }

            if span.style.contains(.strikethrough) {
                segment.strikethroughStyle = .single
            }
            if let url = span.linkURL {
                segment.link = url
                segment.underlineStyle = .single
            }

            result.append(segment)
        }

        if let cacheKey {
            cache.setObject(Box(result), forKey: cacheKey)
        }
        return result
    }
}

// MARK: - Frosted Native GFM Table View

private struct SharedAIMarkdownTableView: View {
    let table: AIMarkdownTableData
    let scheme: ColorScheme
    let style: SharedAIMarkdownStyle
    let reduceTransparency: Bool

    @State private var measuredWidth: CGFloat = 0

    private var cornerRadius: CGFloat {
        style == .editorial ? 16 : 12
    }

    private var cellHorizontalPadding: CGFloat {
        style == .editorial ? 11 : 9
    }

    private var cellVerticalPadding: CGFloat {
        style == .editorial ? 9 : 7
    }

    private var headerFont: Font {
        style == .editorial ? .caption.weight(.semibold) : .caption2.weight(.semibold)
    }

    private var cellFont: Font {
        style == .editorial ? .subheadline : .caption
    }

    private var primaryTextColor: Color {
        style == .compact ? Color.white.opacity(0.92) : .primary
    }

    private var secondaryTextColor: Color {
        style == .compact ? Color.white.opacity(0.68) : .secondary
    }

    private var tableBackground: Color {
        if style == .compact {
            return reduceTransparency ? Color(white: 0.14) : Color.white.opacity(0.06)
        }
        if reduceTransparency {
            return SharedAITheme.surface(for: scheme)
        }
        return scheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.74)
    }

    private var headerBackground: Color {
        if style == .compact {
            return Color.white.opacity(0.08)
        }
        return scheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.032)
    }

    private var oddRowTint: Color {
        if style == .compact {
            return Color.white.opacity(0.025)
        }
        return scheme == .dark ? Color.white.opacity(0.022) : Color.black.opacity(0.016)
    }

    private var borderColor: Color {
        if style == .compact {
            return Color.white.opacity(0.14)
        }
        return scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
    }

    private var rowDividerColor: Color {
        if style == .compact {
            return Color.white.opacity(0.10)
        }
        return scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.065)
    }

    private var effectiveAvailableWidth: CGFloat {
        if measuredWidth > 40 {
            return measuredWidth
        }
        return style == .editorial ? 360 : 320
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let colCount = max(1, table.columnCount)
        let colWidths = Self.computeColumnWidths(
            for: table,
            availableWidth: effectiveAvailableWidth,
            style: style,
            horizontalPadding: cellHorizontalPadding
        )
        let totalWidth = max(effectiveAvailableWidth, colWidths.reduce(0, +))
        let needsHorizontalScroll = colWidths.reduce(0, +) > effectiveAvailableWidth + 1

        Group {
            if needsHorizontalScroll {
                ScrollView(.horizontal, showsIndicators: true) {
                    tableContent(colCount: colCount, colWidths: colWidths, totalWidth: totalWidth)
                }
            } else {
                tableContent(colCount: colCount, colWidths: colWidths, totalWidth: totalWidth)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tableBackground)
        .clipShape(shape)
        .overlay(shape.strokeBorder(borderColor, lineWidth: 0.65))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width.rounded(.down)
        } action: { newWidth in
            if newWidth > 40 && abs(newWidth - measuredWidth) > 0.5 {
                measuredWidth = newWidth
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios-ai-markdown-table")
    }

    private func tableContent(colCount: Int, colWidths: [CGFloat], totalWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header Row
            HStack(alignment: .top, spacing: 0) {
                ForEach(0..<colCount, id: \.self) { col in
                    headerCell(at: col, width: colWidths[col])
                }
            }
            .frame(width: totalWidth, alignment: .leading)
            .background(headerBackground)

            Rectangle()
                .fill(borderColor)
                .frame(width: totalWidth, height: 0.75)

            if table.rows.isEmpty && table.isStreamingIncomplete {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("正在整理表格…")
                        .font(.caption)
                        .foregroundStyle(secondaryTextColor)
                }
                .padding(.horizontal, cellHorizontalPadding)
                .padding(.vertical, cellVerticalPadding)
                .frame(width: totalWidth, alignment: .leading)
            } else {
                ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIdx, row in
                    if rowIdx > 0 {
                        Rectangle()
                            .fill(rowDividerColor)
                            .frame(width: totalWidth, height: 0.5)
                    }

                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<colCount, id: \.self) { col in
                            let value = col < row.count ? row[col] : ""
                            dataCell(value, column: col, width: colWidths[col])
                        }
                    }
                    .frame(width: totalWidth, alignment: .leading)
                    .background(rowIdx.isMultiple(of: 2) ? Color.clear : oddRowTint)
                }
            }
        }
        .frame(width: totalWidth, alignment: .leading)
    }

    /// Computes explicit column widths so:
    /// 1) Text wraps strictly within each cell width (preventing vertical row overlap).
    /// 2) Narrow tables stretch cleanly to fill 100% of the card width (no half-painted header).
    /// 3) Standard 3-column mobile tables gently fit on-screen without clipping short numeric columns.
    /// 4) Genuinely wide tables (4+ columns) keep readable minimums and enable horizontal scrolling.
    static func computeColumnWidths(
        for table: AIMarkdownTableData,
        availableWidth: CGFloat,
        style: SharedAIMarkdownStyle,
        horizontalPadding: CGFloat
    ) -> [CGFloat] {
        let count = table.columnCount
        guard count > 0 else { return [availableWidth] }

        let unitWidth: CGFloat = style == .editorial ? 8.2 : 7.0
        let scale: CGFloat = style == .editorial ? 1.0 : 0.84
        let pad = horizontalPadding * 2

        var minWidths: [CGFloat] = []
        var desiredWidths: [CGFloat] = []
        var isCompact: [Bool] = []

        for col in 0..<count {
            let units = max(2.0, table.maxVisualUnits(inColumn: col))
            let compact = table.isCompactColumn(col)
            isCompact.append(compact)

            let raw = ceil(CGFloat(units) * unitWidth) + pad
            if compact {
                let minW = max(50 * scale, min(raw, 88 * scale))
                let maxW = max(minW, 100 * scale)
                minWidths.append(minW)
                desiredWidths.append(min(max(raw, minW), maxW))
            } else if count <= 2 {
                let minW: CGFloat = (col == 0 ? 88 : 132) * scale
                let maxW: CGFloat = (col == 0 ? 156 : 240) * scale
                minWidths.append(minW)
                desiredWidths.append(min(max(raw, minW), maxW))
            } else {
                let minW: CGFloat = (col == 0 ? 94 : 114) * scale
                let maxW: CGFloat = (col == 0 ? 142 : 196) * scale
                minWidths.append(minW)
                desiredWidths.append(min(max(raw, minW), maxW))
            }
        }

        let desiredSum = desiredWidths.reduce(0, +)

        // Case 1: Table is narrower than available card width -> expand cleanly to fill edge-to-edge.
        if desiredSum < availableWidth {
            let extra = availableWidth - desiredSum
            let expandableIndices = (0..<count).filter { !isCompact[$0] }
            let targetIndices = expandableIndices.isEmpty ? Array(0..<count) : expandableIndices
            let weightSum = targetIndices.reduce(CGFloat(0)) { $0 + desiredWidths[$1] }
            if weightSum > 0 {
                for idx in targetIndices {
                    desiredWidths[idx] += extra * (desiredWidths[idx] / weightSum)
                }
            }
            return desiredWidths.map { $0.rounded(.down) }
        }

        // Case 2: Table slightly exceeds available width, but fits above readable minimums -> fit without scrolling.
        let minSum = minWidths.reduce(0, +)
        if minSum <= availableWidth && desiredSum <= availableWidth * 1.25 {
            let excess = desiredSum - availableWidth
            let shrinkable = (0..<count).map { max(0, desiredWidths[$0] - minWidths[$0]) }
            let shrinkCapacity = shrinkable.reduce(0, +)
            if shrinkCapacity > 0 {
                for idx in 0..<count {
                    let share = excess * (shrinkable[idx] / shrinkCapacity)
                    desiredWidths[idx] -= min(shrinkable[idx], share)
                }
            }
            return desiredWidths.map { $0.rounded(.down) }
        }

        // Case 3: Truly wide table -> keep desired readable widths and scroll horizontally.
        return desiredWidths.map { $0.rounded(.down) }
    }

    private func resolvedAlignment(for col: Int) -> Alignment {
        let explicit = col < table.alignments.count ? table.alignments[col] : .leading
        switch explicit {
        case .center:
            return .center
        case .trailing:
            return .trailing
        case .leading:
            // Right-align compact numeric columns (e.g. "评分 / 6.5") for crisp Apple-native scanning.
            if table.isCompactColumn(col) && table.isNumericColumn(col) {
                return .trailing
            }
            return .leading
        }
    }

    private func textAlignment(for alignment: Alignment) -> TextAlignment {
        switch alignment {
        case .center: return .center
        case .trailing: return .trailing
        default: return .leading
        }
    }

    @ViewBuilder
    private func headerCell(at col: Int, width: CGFloat) -> some View {
        let align = resolvedAlignment(for: col)
        let raw = col < table.headers.count ? table.headers[col] : ""

        Text(
            SharedAIMarkdownInlineRenderer.attributedString(
                from: raw,
                baseFont: headerFont,
                codeFont: .caption2.monospaced(),
                defaultBold: true,
                textColor: secondaryTextColor,
                scheme: scheme,
                isCompactDark: style == .compact
            )
        )
        .multilineTextAlignment(textAlignment(for: align))
        .lineLimit(table.isCompactColumn(col) ? 1 : 2)
        .frame(width: max(12, width - cellHorizontalPadding * 2), alignment: align)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, cellHorizontalPadding)
        .padding(.vertical, cellVerticalPadding)
    }

    @ViewBuilder
    private func dataCell(_ raw: String, column col: Int, width: CGFloat) -> some View {
        let align = resolvedAlignment(for: col)
        let isNumeric = table.isNumericColumn(col)
        let baseFont: Font = {
            if isNumeric {
                return cellFont.monospacedDigit()
            }
            if col == 0 && !table.isCompactColumn(col) {
                return cellFont.weight(.medium)
            }
            return cellFont
        }()

        Text(
            SharedAIMarkdownInlineRenderer.attributedString(
                from: raw,
                baseFont: baseFont,
                codeFont: style == .editorial ? .footnote.monospaced() : .caption2.monospaced(),
                defaultBold: false,
                textColor: primaryTextColor,
                scheme: scheme,
                isCompactDark: style == .compact
            )
        )
        .lineSpacing(style == .editorial ? 2.5 : 2)
        .multilineTextAlignment(textAlignment(for: align))
        .frame(width: max(12, width - cellHorizontalPadding * 2), alignment: align)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, cellHorizontalPadding)
        .padding(.vertical, cellVerticalPadding)
    }
}

// MARK: - Copyable Fenced Code Block

private struct SharedAIMarkdownCodeBlock: View {
    let language: String
    let code: String
    let scheme: ColorScheme
    let style: SharedAIMarkdownStyle
    let reduceTransparency: Bool

    @State private var copied = false

    private var surfaceFill: Color {
        if style == .compact {
            return reduceTransparency ? Color(white: 0.14) : Color.white.opacity(0.07)
        }
        if reduceTransparency {
            return SharedAITheme.surface(for: scheme)
        }
        return scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.045)
    }

    private var borderColor: Color {
        if style == .compact {
            return Color.white.opacity(0.12)
        }
        return scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: style == .editorial ? 14 : 10, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language.isEmpty ? "代码" : language)
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(style == .compact ? Color.white.opacity(0.62) : .secondary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                Button {
                    SharedAIClipboard.copy(code)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.4))
                        copied = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10, weight: .semibold))
                        Text(copied ? "已复制" : "复制")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(style == .compact ? Color.white.opacity(0.76) : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "已复制代码" : "复制代码")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                style == .compact
                    ? Color.white.opacity(0.05)
                    : Color.primary.opacity(scheme == .dark ? 0.05 : 0.03)
            )

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font((style == .editorial ? Font.footnote : Font.caption2).monospaced())
                    .foregroundStyle(style == .compact ? Color.white.opacity(0.92) : .primary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surfaceFill)
        .clipShape(shape)
        .overlay(shape.strokeBorder(borderColor, lineWidth: 0.6))
    }
}
#endif
