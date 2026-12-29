#if os(iOS) || os(macOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Unified single-header thinking & tool-execution panel shared across iOS and macOS
/// (editorial chat and dark compact player drawer):
/// 1. Tool execution and reasoning share ONE persistent disclosure block so expanded
///    reasoning never vanishes and reappears across multi-round tool calls.
/// 2. Only one calm status line is shown while thinking or querying.
/// 3. Expanded reasoning lives inside a height-capped, paragraph-segmented nested
///    `ScrollView` that yields immediately on scroll so reading never fights the outer stream.
struct SharedAIProcessSection: View {
    let reasoning: String
    let toolStatusNotes: [String]
    var toolTraces: [AIToolTraceRecord] = []
    let activeToolStatus: String?
    let isStreaming: Bool
    let hasVisibleReply: Bool
    @Binding var isExpanded: Bool
    let scheme: ColorScheme
    let reduceMotion: Bool
    var onDarkPlayerSurface: Bool = false
    var accessibilityID: String = "ai-reasoning-toggle"

    private var hasReasoning: Bool { !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var completedToolCount: Int {
        !toolTraces.isEmpty ? toolTraces.count : toolStatusNotes.count
    }
    private var hasExpandableDetails: Bool {
        hasReasoning || completedToolCount > 0
    }
    private var isActivelyRunningProcess: Bool {
        isStreaming && (activeToolStatus != nil || !hasVisibleReply)
    }

    private var summaryTitle: String {
        let toolCount = completedToolCount
        if let activeToolStatus, !activeToolStatus.isEmpty {
            if isExpanded && hasExpandableDetails {
                return hasReasoning ? "深度思考与查询中" : "查询资料中"
            }
            if toolCount > 0 {
                return "\(activeToolStatus)（已完成 \(toolCount) 项）"
            }
            return activeToolStatus
        }
        if isStreaming && !hasVisibleReply {
            if hasReasoning {
                return toolCount > 0 ? "深度思考中 · 已完成 \(toolCount) 项查询" : "深度思考中"
            }
            if toolCount > 0 {
                return "正在整理回复 · 已完成 \(toolCount) 项查询"
            }
            return "思考中…"
        }
        if hasReasoning && toolCount > 0 {
            return "已深度思考 · 完成 \(toolCount) 项查询"
        }
        if hasReasoning {
            return "已深度思考"
        }
        return "已完成 \(toolCount) 项查询"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasExpandableDetails {
                Button {
                    withAnimation(SharedAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                        isExpanded.toggle()
                    }
                } label: {
                    headerLabel(showChevron: true)
                }
                .buttonStyle(SharedAIPressableStyle(pressedScale: 0.98))
                .accessibilityIdentifier(accessibilityID)
            } else {
                headerLabel(showChevron: false)
            }

            if isExpanded && hasExpandableDetails {
                expandedBody
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .move(edge: .top))
                    )
            }
        }
    }

    private func headerLabel(showChevron: Bool) -> some View {
        let secondaryTone: Color = onDarkPlayerSurface ? Color.white.opacity(0.68) : .secondary
        let tertiaryTone: Color = onDarkPlayerSurface ? Color.white.opacity(0.45) : .secondary.opacity(0.7)

        return HStack(spacing: 8) {
            if isActivelyRunningProcess {
                SharedAIProcessPulseDot(tint: SharedAITheme.accent, size: onDarkPlayerSurface ? 5.5 : 6.5)
            } else {
                Image(systemName: hasReasoning ? "sparkles" : "checkmark.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(hasReasoning ? secondaryTone : SharedAITheme.accent)
                    .frame(width: 13)
            }

            if isActivelyRunningProcess {
                SharedAIShimmerText(
                    text: summaryTitle,
                    font: onDarkPlayerSurface ? .caption.weight(.medium) : .subheadline.weight(.medium),
                    baseColor: secondaryTone
                )
                .lineLimit(1)
            } else {
                Text(summaryTitle)
                    .font(onDarkPlayerSurface ? .caption.weight(.medium) : .footnote.weight(.medium))
                    .foregroundStyle(secondaryTone)
                    .lineLimit(1)
            }

            if showChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tertiaryTone)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func formatDuration(_ ms: Int) -> String {
        if ms >= 1000 {
            return String(format: "%.1fs", Double(ms) / 1000.0)
        }
        return "\(max(1, ms))ms"
    }

    private var expandedBody: some View {
        let hasSteps = completedToolCount > 0 || activeToolStatus != nil
        let secondaryTone: Color = onDarkPlayerSurface ? Color.white.opacity(0.68) : .secondary
        let tertiaryTone: Color = onDarkPlayerSurface ? Color.white.opacity(0.44) : .secondary.opacity(0.65)
        let activeTone: Color = onDarkPlayerSurface ? Color.white.opacity(0.88) : .primary.opacity(0.75)

        return VStack(alignment: .leading, spacing: 10) {
            if hasSteps {
                VStack(alignment: .leading, spacing: 6) {
                    if !toolTraces.isEmpty {
                        ForEach(toolTraces) { trace in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                switch trace.status {
                                case .succeeded:
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(SharedAITheme.accent)
                                        .frame(width: 12)
                                case .failed:
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.orange)
                                        .frame(width: 12)
                                case .empty:
                                    Image(systemName: "minus.circle")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(tertiaryTone)
                                        .frame(width: 12)
                                case .running:
                                    SharedAIProcessPulseDot(tint: SharedAITheme.accent, size: 5.5)
                                        .frame(width: 12)
                                }
                                Text(trace.summaryNote?.isEmpty == false ? trace.summaryNote! : trace.label)
                                    .font(.caption)
                                    .foregroundStyle(trace.status == .failed ? .orange : secondaryTone)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let ms = trace.durationMs, ms > 0 {
                                    Spacer(minLength: 6)
                                    Text(formatDuration(ms))
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(tertiaryTone)
                                }
                            }
                        }
                    } else {
                        ForEach(Array(toolStatusNotes.enumerated()), id: \.offset) { _, note in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(SharedAITheme.accent)
                                    .frame(width: 12)
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(secondaryTone)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    if let activeToolStatus, !activeToolStatus.isEmpty {
                        HStack(alignment: .center, spacing: 7) {
                            SharedAIProcessPulseDot(tint: SharedAITheme.accent, size: 5.5)
                                .frame(width: 12)
                            Text(activeToolStatus)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(activeTone)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if hasSteps && hasReasoning {
                Rectangle()
                    .fill(onDarkPlayerSurface ? Color.white.opacity(0.10) : (scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)))
                    .frame(height: 0.5)
            }

            if hasReasoning {
                SharedAIReasoningScrollBox(
                    reasoning: reasoning,
                    isStreaming: isStreaming && !hasVisibleReply,
                    scheme: scheme,
                    onDarkPlayerSurface: onDarkPlayerSurface
                )
            }
        }
        .padding(.leading, 11)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(onDarkPlayerSurface ? Color.white.opacity(0.18) : (scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)))
                .frame(width: 2)
        }
    }
}

struct SharedAIReasoningScrollBox: View {
    let reasoning: String
    let isStreaming: Bool
    let scheme: ColorScheme
    var onDarkPlayerSurface: Bool = false

    private struct ClampedMetrics: Equatable {
        let clampedHeight: CGFloat
        let isOverflowing: Bool
    }

    @State private var metrics = ClampedMetrics(clampedHeight: 0, isOverflowing: false)
    @State private var userTookScrollControl = false
    @State private var scrollPhase: ScrollPhase = .idle

    private var maxHeight: CGFloat {
        if onDarkPlayerSurface {
            return isStreaming ? 140 : 180
        }
        return isStreaming ? 210 : 260
    }

    private var paragraphs: [String] {
        reasoning
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var resolvedHeight: CGFloat {
        if metrics.clampedHeight > 0 {
            return metrics.clampedHeight
        }
        let approxLines = max(1, (reasoning.count + 22) / 24 + paragraphs.count - 1)
        return min(maxHeight, max(24, CGFloat(approxLines) * 20))
    }

    var body: some View {
        let items = paragraphs
        let cap = maxHeight

        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: metrics.isOverflowing) {
                VStack(alignment: .leading, spacing: 0) {
                    paragraphStack(items)
                        .padding(.top, metrics.isOverflowing ? 8 : 0)
                        .padding(.bottom, metrics.isOverflowing ? 6 : 0)
                        .padding(.trailing, metrics.isOverflowing ? 6 : 0)
                    Color.clear
                        .frame(height: 2)
                        .id("reasoning-tail")
                }
                .onGeometryChange(for: ClampedMetrics.self) { geo in
                    let natural = ceil(geo.size.height)
                    return ClampedMetrics(
                        clampedHeight: min(natural, cap),
                        isOverflowing: natural > cap + 1
                    )
                } action: { _, newMetrics in
                    metrics = newMetrics
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: resolvedHeight)
            .mask {
                if metrics.isOverflowing {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.09),
                            .init(color: .black, location: 0.94),
                            .init(color: .black.opacity(0.85), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    Rectangle()
                }
            }
            .onScrollPhaseChange { _, newPhase in
                scrollPhase = newPhase
                if newPhase == .interacting {
                    userTookScrollControl = true
                }
            }
            .onAppear {
                if isStreaming && !userTookScrollControl {
                    proxy.scrollTo("reasoning-tail", anchor: .bottom)
                }
            }
            .onChange(of: reasoning.count) { _, _ in
                if isStreaming && !userTookScrollControl && scrollPhase == .idle {
                    proxy.scrollTo("reasoning-tail", anchor: .bottom)
                }
            }
        }
    }

    @ViewBuilder
    private func paragraphStack(_ items: [String]) -> some View {
        let textTone: Color = onDarkPlayerSurface ? Color.white.opacity(0.66) : .secondary
        let stack = VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(onDarkPlayerSurface ? .caption : .footnote)
                    .lineSpacing(3.5)
                    .foregroundStyle(textTone)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if isStreaming {
            stack
        } else {
            stack.textSelection(.enabled)
        }
    }
}
#endif
