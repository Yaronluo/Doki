import SwiftUI
import DokiCore
import DokiDanmaku
import DokiUI
import DokiAppCore

struct PlayerPlaybackInfoSheet: View {
    let title: String
    let episode: String
    let source: String
    let time: String
    let duration: String
    let buffered: String
    let danmaku: String
    let speed: String
    let picture: String
    let artworkAsset: String?
    let artworkURL: URL?
    let accentHex: String
    var mediaSpecs: String? = nil
    var transportInfo: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            DokiArtworkView(
                assetName: artworkAsset,
                title: title,
                accentHex: accentHex,
                contentMode: .fill,
                remoteURL: artworkURL
            )
            .frame(width: 360, height: 203)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                Text("播放信息")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 30, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(episode)
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Grid(alignment: .leading, horizontalSpacing: 46, verticalSpacing: 18) {
                    GridRow {
                        fact("线路", source)
                        fact("弹幕", danmaku)
                    }
                    GridRow {
                        fact("播放速度", speed)
                        fact("画面", picture)
                    }
                    if mediaSpecs != nil || transportInfo != nil {
                        GridRow {
                            fact("视频规格", mediaSpecs ?? "探测中")
                            fact("传输与过滤", transportInfo ?? "直连")
                        }
                    }
                }
                .padding(.top, 12)
            }
            .frame(maxWidth: 640, alignment: .leading)

            Spacer(minLength: 16)

            VStack(alignment: .trailing, spacing: 6) {
                Text("进度")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(time)
                    .font(.system(size: 40, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                Text("/ \(duration)")
                    .font(.system(size: 18, weight: .regular).monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("前方缓冲 \(buffered)")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)
            }
            .frame(width: 260, alignment: .trailing)
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 32)
        .frame(width: 1_500, height: (mediaSpecs != nil || transportInfo != nil) ? 430 : 360, alignment: .center)
        .presentationSizing(.fitted)
    }

    @ViewBuilder
    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 20, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(width: 280, alignment: .leading)
    }
}

struct PlayerEpisodeInfoSnapshot {
    let id: String
    let subjectTitle: String
    let episodeLine: String
    let synopsis: String
    let workSynopsis: String
    let metadata: String
    let artworkAsset: String?
    let artworkURL: URL?
    let accentHex: String
    let totalEpisodes: Int
    let nextSubtitle: String?
    let canNext: Bool
}

/// The player's 本集 info-panel tab. AVKit hosts it inside the Info panel
/// (`customInfoViewControllers`); the tab, panel material, focus and Menu stay
/// with the system. No nested glass card: a concentric 16:9 still on the left,
/// 10-foot readable copy in the middle, hairline divider, and two action pills.
struct PlayerEpisodeInfoPanel: View {
    let snapshot: PlayerEpisodeInfoSnapshot
    let onRestart: () -> Void
    let onNext: () -> Void
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var synopsisExpanded = false
    @FocusState private var primaryFocused: Bool

    private let stillShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    private let contentHeight: CGFloat = 242

    var body: some View {
        HStack(alignment: .center, spacing: 28) {
            artwork
            copy
            divider
            actions
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(width: 1_600, height: 298)
        .tvPlayerInfoCard()
        .tvPlayerInfoPanelSlot()
        .environment(\.colorScheme, .dark)
        .defaultFocus($primaryFocused, true)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: synopsisExpanded)
    }

    private var artwork: some View {
        DokiArtworkView(
            assetName: snapshot.artworkAsset,
            title: snapshot.subjectTitle,
            accentHex: snapshot.accentHex,
            contentMode: .fill,
            remoteURL: snapshot.artworkURL
        )
        .frame(width: 430, height: contentHeight)
        .clipShape(stillShape)
        .overlay {
            stillShape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.24), Color.white.opacity(0.06)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
        }
        .shadow(color: .black.opacity(0.36), radius: 14, y: 6)
        .accessibilityHidden(true)
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(snapshot.subjectTitle)
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)

            Text(snapshot.episodeLine)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.white.opacity(0.90))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 6)

            Text(displayedSynopsis)
                .font(.system(size: synopsisExpanded ? 18 : 20, weight: .regular))
                .foregroundStyle(.white.opacity(0.82))
                .lineSpacing(synopsisExpanded ? 4 : 5)
                .lineLimit(synopsisExpanded ? 4 : 2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)

            HStack(alignment: .center, spacing: 16) {
                Text(snapshot.metadata)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(1)
                Spacer(minLength: 12)
                Button {
                    synopsisExpanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Text(synopsisExpanded ? "收起" : "简介")
                        Image(systemName: synopsisExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .frame(height: 36)
                }
                .buttonStyle(PlayerEpisodeLinkButtonStyle())
                .accessibilityIdentifier("player-info-synopsis-toggle")
                .accessibilityLabel(synopsisExpanded ? "收起简介" : "展开简介")
            }
            .padding(.top, synopsisExpanded ? 14 : 20)
        }
        .frame(maxWidth: .infinity, minHeight: contentHeight, maxHeight: contentHeight, alignment: .leading)
        .focusSection()
    }

    private var divider: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [.clear, Color.white.opacity(0.16), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: 1, height: 196)
            .accessibilityHidden(true)
    }

    private var actions: some View {
        VStack(spacing: 14) {
            Button(action: onRestart) {
                HStack(spacing: 10) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 18, weight: .semibold))
                    Text("从头播放")
                        .font(.system(size: 20, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 64)
            }
            .buttonStyle(PlayerEpisodeActionButtonStyle())
            .focused($primaryFocused)
            .accessibilityLabel("从头播放")

            if snapshot.canNext {
                Button(action: onNext) {
                    if let subtitle = snapshot.nextSubtitle, !subtitle.isEmpty {
                        VStack(spacing: 3) {
                            HStack(spacing: 8) {
                                Image(systemName: "forward.end.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                Text("下一集")
                                    .font(.system(size: 19, weight: .semibold))
                            }
                            Text(subtitle)
                                .font(.system(size: 14, weight: .medium))
                                .opacity(0.72)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .padding(.horizontal, 18)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 68)
                    } else {
                        HStack(spacing: 10) {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 17, weight: .semibold))
                            Text("下一集")
                                .font(.system(size: 20, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 64)
                    }
                }
                .buttonStyle(PlayerEpisodeActionButtonStyle())
                .accessibilityLabel(nextAccessibilityLabel)
            } else if snapshot.totalEpisodes > 1 {
                Text("已是最后一集")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.50))
                    .frame(height: 22)
                    .accessibilityLabel("已是最后一集")
            }
        }
        .frame(width: 304, height: contentHeight, alignment: .center)
        .focusSection()
    }

    private var displayedSynopsis: String {
        synopsisExpanded ? expandedSynopsisText : snapshot.synopsis
    }

    private var expandedSynopsisText: String {
        let episode = snapshot.synopsis.trimmingCharacters(in: .whitespacesAndNewlines)
        let work = snapshot.workSynopsis.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !work.isEmpty, work != episode else { return snapshot.synopsis }
        return "\(snapshot.synopsis)\n作品简介：\(work)"
    }

    private var nextAccessibilityLabel: String {
        guard snapshot.canNext else { return "下一集，已是最后一集" }
        guard let subtitle = snapshot.nextSubtitle, !subtitle.isEmpty else { return "下一集" }
        return "下一集 \(subtitle)"
    }
}

/// Both card actions are frosted glass at rest and turn solid white only while
/// focused, matching the app's established cinema glass button language.
private struct PlayerEpisodeActionButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(focused ? Color.black : Color.white)
            .background {
                if focused {
                    Capsule().fill(Color.white)
                } else if reduceTransparency {
                    Capsule().fill(Color.white.opacity(0.16))
                } else {
                    Capsule().fill(Color.white.opacity(0.12))
                }
            }
            .overlay {
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: focused
                                ? [.clear, .clear]
                                : [Color.white.opacity(0.28), Color.white.opacity(0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
            .shadow(color: focused ? Color.white.opacity(0.20) : .clear, radius: 14, y: 4)
            .scaleEffect(focused ? 1.04 : (configuration.isPressed ? 0.98 : 1))
            .opacity(enabled ? 1 : 0.38)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focused)
            .contentShape(Capsule())
    }
}

/// The 简介 toggle presents as a quiet frosted micro-pill at rest and turns
/// crisp solid white while focused, staying secondary to the main actions.
private struct PlayerEpisodeLinkButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(focused ? Color.black : Color.white.opacity(0.84))
            .padding(.horizontal, 16)
            .background {
                if focused {
                    Capsule().fill(Color.white)
                } else if reduceTransparency {
                    Capsule().fill(Color.white.opacity(0.15))
                } else {
                    Capsule().fill(Color.white.opacity(0.10))
                }
            }
            .overlay {
                Capsule()
                    .strokeBorder(Color.white.opacity(focused ? 0 : 0.18), lineWidth: 1)
            }
            .shadow(color: focused ? Color.white.opacity(0.16) : .clear, radius: 10, y: 3)
            .scaleEffect(focused ? 1.04 : (configuration.isPressed ? 0.98 : 1))
            .opacity(enabled ? 1 : 0.38)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focused)
            .contentShape(Capsule())
    }
}

struct PlayerEpisodeListSheet: View {
    let episodes: [Episode]
    let currentEpisodeID: String
    let onSelect: (Episode) -> Void
    @FocusState private var focusedEpisodeID: String?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(episodes) { item in
                    Button {
                        onSelect(item)
                    } label: {
                        HStack(spacing: 16) {
                            Text(EpisodeDisplayFormatter.shortLabel(for: item))
                                .font(.system(size: 21, weight: .medium))
                                .frame(width: 110, alignment: .leading)
                            Text(item.title)
                                .font(.system(size: 21, weight: .regular))
                                .lineLimit(1)
                            Spacer(minLength: 12)
                            if item.id == currentEpisodeID {
                                Text("正在播放")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(DokiTheme.accent)
                                Image(systemName: "checkmark")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(DokiTheme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .id(item.id)
                    .focused($focusedEpisodeID, equals: item.id)
                }
                .defaultFocus($focusedEpisodeID, currentEpisodeID)
                .onAppear {
                    focusedEpisodeID = currentEpisodeID
                    proxy.scrollTo(currentEpisodeID, anchor: .center)
                }
                .onChange(of: currentEpisodeID) { _, newValue in
                    focusedEpisodeID = newValue
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
            .navigationTitle("选集")
        }
        .frame(width: 900, height: 760)
        .presentationSizing(.fitted)
    }
}

// MARK: - tvOS Native Danmaku Input Sheets

struct PlayerDanmakuKeywordSearchSheet: View {
    @Bindable var model: AppModel
    let episode: Episode
    let initialKeyword: String
    let onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query: String

    init(model: AppModel, episode: Episode, initialKeyword: String, onDone: @escaping () -> Void) {
        self.model = model
        self.episode = episode
        self.initialKeyword = initialKeyword
        self.onDone = onDone
        _query = State(initialValue: initialKeyword)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("搜索弹弹play 弹幕库") {
                    TextField("输入番剧关键词…", text: $query)
                        .accessibilityIdentifier("tv-danmaku-search-field")
                    Button(model.isDanmakuLoading(episode) ? "正在搜索…" : "搜索候选") {
                        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task {
                            await model.searchRealDanmaku(episode, query: trimmed.isEmpty ? nil : trimmed, autoConfirm: false)
                            onDone()
                        }
                    }
                    .disabled(model.isDanmakuLoading(episode))
                    .accessibilityIdentifier("tv-danmaku-search-submit")
                }

                let candidates = model.danmakuCandidates(for: episode)
                Section("搜索结果（\(candidates.count)）") {
                    if candidates.isEmpty {
                        Text(model.danmakuErrors[episode.id] ?? "输入关键词后点击“搜索候选”。")
                            .foregroundStyle(.secondary)
                    } else {
                        let currentID = model.mapping(for: episode.id)?.danmakuEpisodeID
                        ForEach(candidates.prefix(20)) { candidate in
                            Button {
                                model.confirmDanmaku(candidate, for: episode)
                                onDone()
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(candidate.title)
                                        Text(candidate.detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if currentID == candidate.danmakuEpisodeID {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(DokiTheme.accent)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("按关键词搜索弹幕库")
        }
        .frame(width: 980, height: 780)
        .presentationSizing(.fitted)
    }
}

struct PlayerDanmakuBlockKeywordSheet: View {
    @Bindable var model: AppModel
    let onDone: () -> Void

    @State private var draft = ""

    var body: some View {
        NavigationStack {
            List {
                Section("添加屏蔽关键词") {
                    TextField("输入不想看到的词，例如剧透", text: $draft)
                        .accessibilityIdentifier("tv-danmaku-block-field")
                    Button("添加屏蔽词") {
                        let word = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !word.isEmpty else { return }
                        if !model.danmakuPreferences.blockedKeywords.contains(where: {
                            $0.caseInsensitiveCompare(word) == .orderedSame
                        }) {
                            model.danmakuPreferences.blockedKeywords.append(String(word.prefix(60)))
                            onDone()
                        }
                        draft = ""
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("tv-danmaku-block-add")
                }

                Section("已屏蔽关键词（\(model.danmakuPreferences.blockedKeywords.count)）") {
                    if model.danmakuPreferences.blockedKeywords.isEmpty {
                        Text("还没有屏蔽词，添加后立即对当前播放生效。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.danmakuPreferences.blockedKeywords, id: \.self) { keyword in
                            Button(role: .destructive) {
                                model.danmakuPreferences.blockedKeywords.removeAll { $0 == keyword }
                                onDone()
                            } label: {
                                HStack {
                                    Text(keyword)
                                    Spacer()
                                    Text("移除")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("屏蔽关键词")
        }
        .frame(width: 900, height: 720)
        .presentationSizing(.fitted)
    }
}

struct PlayerDanmakuCustomOffsetSheet: View {
    let currentOffset: Double
    let onApply: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var value: Double
    @State private var inputDraft: String

    init(currentOffset: Double, onApply: @escaping (Double) -> Void) {
        self.currentOffset = currentOffset
        self.onApply = onApply
        _value = State(initialValue: currentOffset)
        _inputDraft = State(initialValue: abs(currentOffset) < 0.05 ? "0" : String(format: "%.1f", currentOffset))
    }

    var body: some View {
        NavigationStack {
            List {
                Section("当前时间偏移（-300 至 +300 秒）") {
                    Text(abs(value) < 0.05 ? "已同步 (0.0 秒)" : String(format: "%+.1f 秒", value))
                        .font(.title3.monospacedDigit())
                    HStack(spacing: 16) {
                        Button("-30s") { adjust(-30) }
                        Button("-5s") { adjust(-5) }
                        Button("-0.5s") { adjust(-0.5) }
                        Button("归零") { setExact(0) }
                        Button("+0.5s") { adjust(0.5) }
                        Button("+5s") { adjust(5) }
                        Button("+30s") { adjust(30) }
                    }
                }

                Section("直接输入秒数") {
                    TextField("例如 -85 或 12.5", text: $inputDraft)
                        .accessibilityIdentifier("tv-danmaku-offset-field")
                    Button("应用偏移") {
                        if let parsed = Double(inputDraft.trimmingCharacters(in: .whitespacesAndNewlines)), parsed.isFinite {
                            setExact(parsed)
                            dismiss()
                        }
                    }
                    .accessibilityIdentifier("tv-danmaku-offset-apply")
                }
            }
            .navigationTitle("自定义时间偏移")
        }
        .frame(width: 960, height: 640)
        .presentationSizing(.fitted)
    }

    private func adjust(_ delta: Double) {
        setExact(value + delta)
    }

    private func setExact(_ raw: Double) {
        let clamped = min(max(raw, DanmakuPreferences.offsetRange.lowerBound), DanmakuPreferences.offsetRange.upperBound)
        let rounded = (clamped * 10).rounded() / 10
        value = rounded
        inputDraft = abs(rounded) < 0.05 ? "0" : String(format: "%.1f", rounded)
        onApply(rounded)
    }
}

struct PlayerSourceKeywordSheet: View {
    let initialKeyword: String
    let onApply: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: String

    init(initialKeyword: String, onApply: @escaping (String) -> Void) {
        self.initialKeyword = initialKeyword
        self.onApply = onApply
        _draft = State(initialValue: initialKeyword)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("自定义片源搜索词") {
                    TextField("输入番剧名或别名…", text: $draft)
                        .accessibilityIdentifier("tv-source-keyword-field")
                    Button("开始搜索") {
                        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        onApply(trimmed)
                        dismiss()
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("tv-source-keyword-submit")
                }
            }
            .navigationTitle("自定义搜索词")
        }
        .frame(width: 900, height: 480)
        .presentationSizing(.fitted)
    }
}

/// Native system-styled diagnostics sheet reached from 更多 → 播放与音频诊断…
/// Replaces the old custom 播放信息 drawer tab with a plain tvOS List.
struct TVPlayerDiagnosticsSheet: View {
    let playerModel: PlayerViewModel
    let audioCoordinator: TVAudioSessionCoordinator
    let displayTitle: String
    let episodeLine: String
    let sourceName: String
    let danmakuStatus: String
    let enhanceSummary: String
    let transportSummary: String
    let onRefreshAudio: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("本集") {
                    diagRow("作品", displayTitle)
                    diagRow("分集", episodeLine)
                    diagRow("线路", sourceName)
                }
                Section("视频与传输") {
                    diagRow("视频规格", videoSpecsSummary)
                    diagRow("画质增强", enhanceSummary)
                    diagRow("传输与过滤", transportSummary)
                    diagRow("弹幕状态", danmakuStatus)
                }
                Section("音频状态与自救") {
                    diagRow("输出设备", audioCoordinator.diagnostics.routeLine)
                    diagRow("音频轨道", audioTrackSummary)
                    diagRow(
                        "会话状态",
                        audioCoordinator.diagnostics.sessionActive
                            ? "活跃 · 已恢复 \(audioCoordinator.diagnostics.recoveryCount) 次"
                            : "待激活"
                    )
                    if let lastEvent = audioCoordinator.diagnostics.lastEvent ?? playerModel.lastMediaErrorLogSummary {
                        diagRow("最近事件", lastEvent)
                    }
                    Button {
                        onRefreshAudio()
                    } label: {
                        Label("刷新音频管线（无声自救）", systemImage: "speaker.wave.2.circle.fill")
                    }
                    .accessibilityIdentifier("tv-diagnostics-refresh-audio")
                }
            }
            .navigationTitle("播放与音频诊断")
            .accessibilityIdentifier("tv-player-diagnostics-sheet")
        }
        .frame(width: 1_000, height: 820)
        .presentationSizing(.fitted)
    }

    private func diagRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 100, alignment: .leading)
            Text(value)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var videoSpecsSummary: String {
        let specs = [
            playerModel.videoResolutionText,
            playerModel.videoCodec,
            playerModel.videoFPS.map { String(format: "%.0f fps", $0) },
            playerModel.videoBitrateText,
        ].compactMap { $0 }
        return specs.isEmpty ? "探测中" : specs.joined(separator: " · ")
    }

    private var audioTrackSummary: String {
        let codec = playerModel.audioCodec ?? "检测中"
        let muted = playerModel.player.isMuted ? "已静音" : "正常"
        if playerModel.audioTrackCount > 0 {
            return "\(codec) · \(playerModel.audioTrackCount) 轨 · \(muted)"
        }
        return "\(codec) · \(muted)"
    }
}
