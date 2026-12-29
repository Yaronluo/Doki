#if os(tvOS)
import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

struct TVPlayerAIGuidePanelData {
    let model: AppModel
    let subject: Subject
    let episode: Episode
    let allEpisodes: [Episode]
    let episodeLabel: String
    let currentTimeSecondsProvider: () -> Int
}

final class TVPlayerAIGuidePanelHost: TVPlayerInfoPanelBaseHost<TVPlayerAIGuidePanel> {}

/// Living-room 10-foot AI Guide Info-panel tab inside AVPlayerViewController:
/// zero keyboard typing — 4 one-click Siri Remote presets on the left, large-type
/// spoiler-safe streaming answer on the right inside the unified 1600pt frosted card.
struct TVPlayerAIGuidePanel: View {
    let data: TVPlayerAIGuidePanelData

    private enum Preset: String, CaseIterable, Identifiable {
        case recap
        case castAndStaff
        case roadmap
        case mood

        var id: String { rawValue }

        var title: String {
            switch self {
            case .recap: "前情回顾（防剧透）"
            case .castAndStaff: "本集声优与看点"
            case .roadmap: "系列观看顺序"
            case .mood: "聊聊本集氛围"
            }
        }

        var icon: String {
            switch self {
            case .recap: "clock.arrow.circlepath"
            case .castAndStaff: "mic.fill"
            case .roadmap: "map.fill"
            case .mood: "sparkles"
            }
        }
    }

    private enum FocusTarget: Hashable {
        case preset(Preset)
        case stop
    }

    @State private var selectedPreset: Preset? = nil
    @FocusState private var focusedTarget: FocusTarget?

    private var ai: AICompanionModel { data.model.ai }

    private var playerContext: AIPageContext {
        .player(
            subjectID: data.subject.id,
            subjectTitle: data.subject.title,
            episodeID: data.episode.id,
            episodeLabel: data.episodeLabel,
            episodeTitle: data.episode.title,
            episodeSort: data.episode.sort,
            currentTimeSeconds: data.currentTimeSecondsProvider()
        )
    }

    private var latestReplyMessage: AIMessageRecord? {
        let epScoped = ai.playerMessages(forSubjectID: data.subject.id)
        return epScoped.last(where: {
            $0.role == .assistant
                && ($0.contextEpisodeLabel == nil || $0.contextEpisodeLabel == data.episodeLabel)
        })
    }

    private var activeAnswerText: String {
        guard let msg = latestReplyMessage else { return "" }
        if ai.activeStream.messageID == msg.id && msg.state == .streaming {
            return ai.activeStream.content
        }
        return msg.visibleText
    }

    private var activeErrorText: String? {
        guard let msg = latestReplyMessage else { return nil }
        if case .failed(let err) = msg.state, !err.isEmpty {
            return err
        }
        return nil
    }
    private var activeStatusText: String? {
        guard let msg = latestReplyMessage,
              ai.activeStream.messageID == msg.id,
              msg.state == .streaming else { return nil }
        if let tool = ai.activeStream.activeToolStatus, !tool.isEmpty {
            return tool
        }
        if activeAnswerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(ai.activePersona.name) 正在整理本集导览…"
        }
        return nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(DokiTheme.accent)
                    Text("\(ai.activePersona.name) · AI 导览")
                        .font(.system(size: 23, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if ai.isStreaming {
                        let isStopFocused = focusedTarget == .stop
                        Button {
                            ai.stopStreaming()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "stop.circle.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                Text("停止")
                                    .font(.system(size: 16, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(Color.red.opacity(isStopFocused ? 0.95 : 0.78), in: Capsule())
                            .overlay {
                                Capsule()
                                    .strokeBorder(isStopFocused ? Color.white.opacity(0.95) : Color.clear, lineWidth: 2)
                            }
                            .scaleEffect(isStopFocused ? 1.04 : 1.0)
                            .animation(.easeOut(duration: 0.14), value: isStopFocused)
                        }
                        .buttonStyle(.plain)
                        .focused($focusedTarget, equals: .stop)
                        .accessibilityLabel("停止生成")
                        .accessibilityIdentifier("tv-player-ai-stop")
                    }
                }

                VStack(spacing: 8) {
                    ForEach(Preset.allCases) { preset in
                        let isFocused = focusedTarget == .preset(preset)
                        Button {
                            trigger(preset)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: preset.icon)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(selectedPreset == preset ? .white : DokiTheme.accent)
                                    .frame(width: 24)
                                Text(preset.title)
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 18)
                            .frame(height: 48)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                selectedPreset == preset
                                    ? DokiTheme.accent.opacity(isFocused ? 0.62 : 0.42)
                                    : Color.white.opacity(isFocused ? 0.24 : 0.09),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        isFocused ? Color.white.opacity(0.92) : Color.clear,
                                        lineWidth: 2
                                    )
                            }
                            .scaleEffect(isFocused ? 1.02 : 1.0)
                            .animation(.easeOut(duration: 0.14), value: isFocused)
                        }
                        .buttonStyle(.plain)
                        .focused($focusedTarget, equals: .preset(preset))
                        .disabled(!ai.isActiveProviderReady)
                        .accessibilityIdentifier("tv-player-ai-preset-\(preset.rawValue)")
                    }
                }
            }
            .frame(width: 390, alignment: .topLeading)

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1)
                .padding(.vertical, 8)

            VStack(alignment: .leading, spacing: 10) {
                if !ai.isActiveProviderReady {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("尚未配置 AI 模型")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                        Text("前往「设置 → AI 助手」配置云端模型，或用手机助手扫码一键推送 API Key。")
                            .font(.system(size: 21))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else if let status = activeStatusText, activeAnswerText.isEmpty {
                    HStack(spacing: 14) {
                        ProgressView()
                            .tint(DokiTheme.accent)
                        Text(status)
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else if let error = activeErrorText, activeAnswerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("请求失败", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 23, weight: .bold))
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.system(size: 20))
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(4)
                        Text("可再次点选左侧任意导览项重试。")
                            .font(.system(size: 18))
                            .foregroundStyle(.white.opacity(0.58))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else if activeAnswerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("免打字客厅一键导览 · 《\(data.subject.title)》\(data.episodeLabel)")
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("在左侧点选任意问题，\(ai.activePersona.name) 会结合当前集数与追番进度给出防剧透精简解答。")
                            .font(.system(size: 21))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineSpacing(6)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else {
                    ScrollView {
                        Text(cleanedAnswer(activeAnswerText))
                            .font(.system(size: 22))
                            .lineSpacing(8)
                            .foregroundStyle(.white.opacity(0.94))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .focusable()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .frame(width: 1_600, height: 308, alignment: .topLeading)
        .tvPlayerInfoCard()
        .tvPlayerInfoPanelSlot()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tv-player-ai-guide-panel")
    }

    private func trigger(_ preset: Preset) {
        if ai.isStreaming {
            ai.stopStreaming()
        }
        selectedPreset = preset
        ai.openPlayerConversation(context: playerContext)
        switch preset {
        case .recap:
            ai.sendEpisodeRecap(
                subject: data.subject,
                currentEpisode: data.episode,
                allEpisodes: data.allEpisodes,
                pageContext: playerContext
            )
        case .castAndStaff:
            ai.sendMessage(
                "用简洁精炼的客厅大屏口吻（150字以内），无剧透介绍《\(data.subject.title)》\(data.episodeLabel) 的声优与制作看点",
                displayText: "客厅导览：\(data.episodeLabel) 声优与制作看点",
                pageContext: playerContext
            )
        case .roadmap:
            ai.sendMessage(
                "用简洁精炼的条列方式（150字以内），说明《\(data.subject.title)》所属系列的推荐观看顺序",
                displayText: "客厅导览：《\(data.subject.title)》系列观看顺序",
                pageContext: playerContext
            )
        case .mood:
            ai.sendMessage(
                "用轻松简短的一段话（120字以内），无剧透聊聊《\(data.subject.title)》看到 \(data.episodeLabel) 的观感与亮点",
                displayText: "客厅导览：聊聊 \(data.episodeLabel) 氛围与亮点",
                pageContext: playerContext
            )
        }
    }

    private func cleanedAnswer(_ raw: String) -> String {
        var text = AIInlineThinkTagSplitter.stripThinkTags(raw)
        // Strip Markdown links `[label](url)` -> `label` for clean 10-foot reading.
        if let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^\)]+\)"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
        }
        return text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "### ", with: "")
            .replacingOccurrences(of: "## ", with: "")
            .replacingOccurrences(of: "# ", with: "")
            .replacingOccurrences(of: "`", with: "")
    }
}

/// Non-focusable, large-type living-room watch-along bubble overlaid at bottom-left
/// during tvOS playback when `watchAlongBubblesEnabled` is on.
struct TVPlayerWatchAlongBubble: View {
    let personaName: String
    let text: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "sparkles")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(DokiTheme.accent)
                .frame(width: 44, height: 44)
                .background(DokiTheme.accent.opacity(0.22), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(personaName)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(DokiTheme.accent)
                Text(text)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .frame(maxWidth: 740, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.42), radius: 20, y: 8)
        .allowsHitTesting(false)
        .accessibilityIdentifier("tv-player-watchalong-bubble")
    }
}
#endif
