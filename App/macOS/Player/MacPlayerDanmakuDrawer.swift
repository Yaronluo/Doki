#if os(macOS)
import SwiftUI
import DokiCore
import DokiDanmaku
import DokiUI
import DokiAppCore

/// Right-side dark cinema drawer for complete macOS danmaku control:
/// - Display (preset, sliders, area, line spacing, subtitle avoidance, modes, conversion)
/// - Timing & Sources (±300s clip offset, per-source toggle & shift, duration warning, reload)
/// - Matching & Filters (keyword re-search, candidate switch, instant blocked keywords & regex)
struct MacPlayerDanmakuDrawer: View {
    enum Tab: String, CaseIterable, Identifiable {
        case display = "显示"
        case timing = "时间与来源"
        case matching = "匹配与屏蔽"
        var id: String { rawValue }
    }

    @Bindable var model: AppModel
    let episode: Episode?
    let subject: Subject?
    let sourceID: String?
    let videoDuration: Double?
    let onClose: () -> Void
    let onChanged: () -> Void

    @State private var selectedTab: Tab = .display
    @State private var customOffsetDraft = ""
    @State private var searchQueryDraft = ""
    @State private var blockedKeywordDraft = ""
    @State private var regexDraft = ""

    private var currentOffset: Double {
        model.danmakuOffset(forSourceID: sourceID)
    }

    private var currentTimeline: DanmakuTimeline? {
        episode.flatMap { model.timeline(for: $0) }
    }

    private var durationWarning: String? {
        guard let episode else { return nil }
        return model.danmakuDurationWarning(for: episode, videoDuration: videoDuration)
    }

    private var statusSummary: String {
        guard let episode else { return "暂无当前章节" }
        if !model.danmakuPreferences.enabled { return "弹幕已关闭" }
        if !model.isPlayerDanmakuEnabled(for: episode) { return "当前所有弹幕来源已关闭" }
        if model.isDanmakuLoading(episode) {
            if let timeline = currentTimeline {
                return "已加载 \(timeline.items.count) 条 · 正在刷新…"
            }
            return "正在读取弹幕…"
        }
        if let timeline = currentTimeline {
            if let err = model.danmakuErrors[episode.id], !err.isEmpty {
                return "已加载 \(timeline.items.count) 条 · \(err)"
            }
            return "已加载 \(timeline.items.count) 条 · 弹弹play"
        }
        if let err = model.danmakuErrors[episode.id], !err.isEmpty {
            return err
        }
        return model.isDanmakuMapped(episode) ? "准备加载弹幕…" : "等待匹配弹幕库"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            Divider().overlay(Color.white.opacity(0.10))

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .display:
                        displayTab
                    case .timing:
                        timingAndSourcesTab
                    case .matching:
                        matchingAndFiltersTab
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            }
        }
        .onAppear {
            if searchQueryDraft.isEmpty {
                searchQueryDraft = subject?.title ?? ""
            }
            customOffsetDraft = Self.formatOffsetInput(currentOffset)
        }
        .onChange(of: currentOffset) { _, newValue in
            customOffsetDraft = Self.formatOffsetInput(newValue)
        }
        .accessibilityIdentifier("mac-player-danmaku-drawer")
    }

    // MARK: - Header & Tabs

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("弹幕设置")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Text(statusSummary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.64))
                    .lineLimit(1)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .help("关闭 (Esc)")
            .accessibilityIdentifier("mac-danmaku-drawer-close")
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases) { tab in
                let selected = selectedTab == tab
                Button {
                    selectedTab = tab
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? .white : .white.opacity(0.64))
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selected ? MacPlayerCinemaLogic.brandAccent.opacity(0.90) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mac-danmaku-tab-\(tab.rawValue)")
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    // MARK: - Tab 1: Display

    private var displayTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let warning = durationWarning {
                warningBanner(warning)
            }

            sectionCard {
                HStack {
                    Text("启用弹幕")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { model.isPlayerDanmakuEnabled(for: episode) },
                        set: {
                            model.setPlayerDanmakuEnabled($0, for: episode)
                            notifyChanged()
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityIdentifier("mac-danmaku-drawer-enabled")
                }
            }

            sectionCard(title: "一键显示预设") {
                HStack(spacing: 6) {
                    ForEach(DanmakuPreferences.Preset.allCases) { preset in
                        let active = model.danmakuPreferences.matchingPreset == preset
                        Button {
                            model.danmakuPreferences.apply(preset: preset)
                            notifyChanged()
                        } label: {
                            Text(preset.shortTitle)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(active ? .white : .white.opacity(0.80))
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(active ? MacPlayerCinemaLogic.brandAccent : Color.white.opacity(0.09))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mac-danmaku-preset-\(preset.rawValue)")
                    }
                }
                if let matched = model.danmakuPreferences.matchingPreset {
                    Text(matched.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.58))
                }
            }

            sectionCard(title: "字号、透明、速度与描边") {
                sliderRow(
                    title: "字号缩放",
                    valueText: "\(Int((model.danmakuPreferences.fontScale * 100).rounded()))%",
                    value: Binding(
                        get: { model.danmakuPreferences.fontScale },
                        set: { model.danmakuPreferences.fontScale = $0; notifyChanged() }
                    ),
                    range: 0.70...1.60,
                    step: 0.05
                )
                sliderRow(
                    title: "不透明度",
                    valueText: "\(Int((model.danmakuPreferences.opacity * 100).rounded()))%",
                    value: Binding(
                        get: { model.danmakuPreferences.opacity },
                        set: { model.danmakuPreferences.opacity = $0; notifyChanged() }
                    ),
                    range: 0.25...1.00,
                    step: 0.05
                )
                sliderRow(
                    title: "滚动速度",
                    valueText: String(format: "%.2g×", model.danmakuPreferences.speedScale),
                    value: Binding(
                        get: { model.danmakuPreferences.speedScale },
                        set: { model.danmakuPreferences.speedScale = $0; notifyChanged() }
                    ),
                    range: 0.50...2.00,
                    step: 0.10
                )
                sliderRow(
                    title: "描边宽度",
                    valueText: model.danmakuPreferences.strokeWidth <= 0.01 ? "关闭" : String(format: "%.0f pt", model.danmakuPreferences.strokeWidth),
                    value: Binding(
                        get: { model.danmakuPreferences.strokeWidth },
                        set: { model.danmakuPreferences.strokeWidth = $0; notifyChanged() }
                    ),
                    range: 0...4,
                    step: 1
                )
            }

            sectionCard(title: "区域与排版") {
                pickerRow(title: "弹幕密度") {
                    Picker("", selection: Binding(
                        get: { model.danmakuPreferences.density },
                        set: { model.danmakuPreferences.density = $0; notifyChanged() }
                    )) {
                        ForEach(DanmakuPreferences.Density.allCases, id: \.self) { density in
                            Text(density.title).tag(density)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 156)
                }

                pickerRow(title: "显示区域") {
                    Picker("", selection: Binding(
                        get: { model.danmakuPreferences.area },
                        set: { model.danmakuPreferences.area = $0; notifyChanged() }
                    )) {
                        ForEach(DanmakuPreferences.Area.allCases, id: \.self) { area in
                            Text(area.title).tag(area)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }

                pickerRow(title: "轨道行距") {
                    Picker("", selection: Binding(
                        get: { model.danmakuPreferences.lineSpacing },
                        set: { model.danmakuPreferences.lineSpacing = $0; notifyChanged() }
                    )) {
                        ForEach(DanmakuPreferences.LineSpacing.allCases, id: \.self) { spacing in
                            Text(spacing.title).tag(spacing)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 156)
                }

                pickerRow(title: "字体粗细") {
                    Picker("", selection: Binding(
                        get: { model.danmakuPreferences.fontWeight },
                        set: { model.danmakuPreferences.fontWeight = $0; notifyChanged() }
                    )) {
                        ForEach(DanmakuPreferences.Weight.allCases, id: \.self) { weight in
                            Text(weight.title).tag(weight)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }

                pickerRow(title: "简繁转换") {
                    Picker("", selection: Binding(
                        get: { model.danmakuPreferences.textConversion },
                        set: { model.danmakuPreferences.textConversion = $0; notifyChanged() }
                    )) {
                        ForEach(DanmakuTextConversion.allCases, id: \.self) { conv in
                            Text(conv.title).tag(conv)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 156)
                }
            }

            sectionCard(title: "显示类型与防挡") {
                toggleRow("彩色弹幕", binding: Binding(
                    get: { model.danmakuPreferences.showsColor },
                    set: { model.danmakuPreferences.showsColor = $0; notifyChanged() }
                ))
                toggleRow("防挡底部字幕", binding: Binding(
                    get: { model.danmakuPreferences.avoidsSubtitleArea },
                    set: { model.danmakuPreferences.avoidsSubtitleArea = $0; notifyChanged() }
                ))
                toggleRow("滚动弹幕", binding: Binding(
                    get: { model.danmakuPreferences.showsScroll },
                    set: { model.danmakuPreferences.showsScroll = $0; notifyChanged() }
                ))
                toggleRow("顶部固定弹幕", binding: Binding(
                    get: { model.danmakuPreferences.showsTop },
                    set: { model.danmakuPreferences.showsTop = $0; notifyChanged() }
                ))
                toggleRow("底部固定弹幕", binding: Binding(
                    get: { model.danmakuPreferences.showsBottom },
                    set: { model.danmakuPreferences.showsBottom = $0; notifyChanged() }
                ))
                toggleRow("密集时允许重叠", binding: Binding(
                    get: { model.danmakuPreferences.allowOverlap },
                    set: { model.danmakuPreferences.allowOverlap = $0; notifyChanged() }
                ))
                toggleRow("刷屏重复合并", binding: Binding(
                    get: { model.danmakuPreferences.deduplicateBurst },
                    set: { model.danmakuPreferences.deduplicateBurst = $0; notifyChanged() }
                ))
            }
        }
    }

    // MARK: - Tab 2: Timing & Sources

    private var timingAndSourcesTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let warning = durationWarning {
                warningBanner(warning)
            }

            sectionCard(title: "本线路时间偏移（±300s）") {
                HStack {
                    Text(abs(currentOffset) < 0.05 ? "已同步 (0.0s)" : String(format: "%+.1f 秒", currentOffset))
                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                    Spacer()
                    Text(currentOffset > 0.05 ? "弹幕延后出现" : (currentOffset < -0.05 ? "弹幕提前出现" : "与原时间轴一致"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.60))
                }

                HStack(spacing: 4) {
                    ForEach([-30.0, -5.0, -0.5], id: \.self) { delta in
                        offsetStepButton(title: String(format: "%.1g", delta), delta: delta)
                    }
                    Button("归零") {
                        applyClipOffset(0)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .background(MacPlayerCinemaLogic.brandAccent.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    ForEach([0.5, 5.0, 30.0], id: \.self) { delta in
                        offsetStepButton(title: String(format: "+%.1g", delta), delta: delta)
                    }
                }

                HStack(spacing: 6) {
                    TextField("输入秒数，如 -85 或 12.5", text: $customOffsetDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12).monospacedDigit())
                        .onSubmit { commitCustomOffset() }
                        .accessibilityIdentifier("mac-danmaku-custom-offset-field")
                    Button("应用") { commitCustomOffset() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(MacPlayerCinemaLogic.brandAccent)
                }
            }

            sectionCard(title: "弹弹play 聚合来源") {
                let counts = currentTimeline?.sourceCounts ?? [:]
                let activeSources = DanmakuSource.known.filter { source in
                    (counts[source] ?? 0) > 0
                        || !model.danmakuPreferences.isSourceEnabled(source)
                        || abs(model.danmakuPreferences.sourceOffsetSeconds(source)) >= 0.05
                        || counts.isEmpty
                }
                if activeSources.isEmpty {
                    Text("当前集尚未加载到来源数据")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                } else {
                    ForEach(activeSources) { source in
                        let count = counts[source] ?? 0
                        let pref = model.danmakuPreferences.sourcePreference(for: source)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle(isOn: Binding(
                                    get: { pref.enabled },
                                    set: { newValue in
                                        if let episode {
                                            model.setPlayerDanmakuSourceEnabled(source, newValue, for: episode)
                                        } else {
                                            model.danmakuPreferences.setSourceEnabled(source, newValue)
                                        }
                                        notifyChanged()
                                    }
                                )) {
                                    HStack(spacing: 6) {
                                        Text(source.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(.white)
                                        if count > 0 {
                                            Text("\(count) 条")
                                                .font(.system(size: 11).monospacedDigit())
                                                .foregroundStyle(.white.opacity(0.58))
                                        }
                                    }
                                }
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                            }
                            HStack(spacing: 6) {
                                Text("独立偏移")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.55))
                                Spacer()
                                Button("-1s") {
                                    model.danmakuPreferences.setSourceOffset(source, pref.offsetSeconds - 1)
                                    notifyChanged()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                Text(String(format: "%+.1fs", pref.offsetSeconds))
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.85))
                                    .frame(width: 48)
                                Button("+1s") {
                                    model.danmakuPreferences.setSourceOffset(source, pref.offsetSeconds + 1)
                                    notifyChanged()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                if abs(pref.offsetSeconds) >= 0.05 {
                                    Button("归零") {
                                        model.danmakuPreferences.setSourceOffset(source, 0)
                                        notifyChanged()
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.system(size: 10.5))
                                }
                            }
                        }
                        if source.id != activeSources.last?.id {
                            Divider().overlay(Color.white.opacity(0.08))
                        }
                    }
                }
            }

            if let episode {
                Button {
                    Task {
                        await model.loadRealDanmaku(episode)
                        notifyChanged()
                    }
                } label: {
                    Label("重新加载本集弹幕", systemImage: "arrow.clockwise")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(Color.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityIdentifier("mac-danmaku-drawer-reload")
            }
        }
    }

    // MARK: - Tab 3: Matching & Filters

    private var matchingAndFiltersTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let episode {
                let mapping = model.mapping(for: episode.id)
                sectionCard(title: "当前弹幕库匹配") {
                    if let mapping {
                        Text(mapping.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(mapping.provenance)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.60))
                        if let warning = durationWarning {
                            Text(warning)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.orange)
                        }
                        HStack(spacing: 8) {
                            Button("重新加载") {
                                Task {
                                    await model.loadRealDanmaku(episode)
                                    notifyChanged()
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("取消匹配", role: .destructive) {
                                model.clearDanmakuMapping(for: episode)
                                notifyChanged()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    } else {
                        Text("尚未匹配弹幕库")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.80))
                        Text("可在下方输入作品名搜索弹弹play 候选。")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }

                sectionCard(title: "搜索与切换弹幕库") {
                    HStack(spacing: 6) {
                        TextField("输入作品关键词搜索…", text: $searchQueryDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .onSubmit { triggerCandidateSearch(episode: episode) }
                            .accessibilityIdentifier("mac-danmaku-search-field")
                        Button(model.isDanmakuLoading(episode) ? "搜索中…" : "搜索") {
                            triggerCandidateSearch(episode: episode)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(MacPlayerCinemaLogic.brandAccent)
                        .disabled(model.isDanmakuLoading(episode))
                        .accessibilityIdentifier("mac-danmaku-search-submit")
                    }

                    let candidates = model.danmakuCandidates(for: episode)
                    if candidates.isEmpty {
                        Text(model.danmakuErrors[episode.id] ?? "暂无候选，点击「搜索」按关键词重新查找。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.55))
                    } else {
                        VStack(spacing: 6) {
                            ForEach(candidates.prefix(20)) { candidate in
                                let isCurrent = mapping?.danmakuEpisodeID == candidate.danmakuEpisodeID
                                Button {
                                    model.confirmDanmaku(candidate, for: episode)
                                    notifyChanged()
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: isCurrent
                                              ? "checkmark.circle.fill"
                                              : (candidate.isRecommended ? "sparkles" : (candidate.confidence == .conflict ? "exclamationmark.triangle" : "circle")))
                                            .font(.system(size: 12))
                                            .foregroundStyle(isCurrent
                                                             ? MacPlayerCinemaLogic.brandAccent
                                                             : (candidate.isRecommended ? .green : (candidate.confidence == .conflict ? .orange : .white.opacity(0.45))))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(candidate.title)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                            Text(candidate.detail)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.white.opacity(0.56))
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(isCurrent ? MacPlayerCinemaLogic.brandAccent.opacity(0.18) : Color.white.opacity(0.06))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            sectionCard(title: "实时屏蔽关键词（\(model.danmakuPreferences.blockedKeywords.count)）") {
                HStack(spacing: 6) {
                    TextField("输入屏蔽词（如 剧透）", text: $blockedKeywordDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit { addBlockedKeyword() }
                        .accessibilityIdentifier("mac-danmaku-block-keyword-field")
                    Button("添加") { addBlockedKeyword() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(MacPlayerCinemaLogic.brandAccent)
                        .disabled(blockedKeywordDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("mac-danmaku-block-keyword-add")
                }

                if model.danmakuPreferences.blockedKeywords.isEmpty {
                    Text("不区分大小写匹配，添加后立即生效。")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                } else {
                    VStack(spacing: 4) {
                        ForEach(model.danmakuPreferences.blockedKeywords, id: \.self) { keyword in
                            HStack {
                                Text(keyword)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.90))
                                Spacer()
                                Button {
                                    model.danmakuPreferences.blockedKeywords.removeAll { $0 == keyword }
                                    notifyChanged()
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                }
            }

            sectionCard(title: "正则屏蔽规则（\(model.danmakuPreferences.regexRules.filter(\.enabled).count)/\(model.danmakuPreferences.regexRules.count)）") {
                HStack(spacing: 6) {
                    TextField("输入正则表达式", text: $regexDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit { addRegexRule() }
                    Button("添加") { addRegexRule() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(regexDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                ForEach(model.danmakuPreferences.regexRules) { rule in
                    HStack {
                        Toggle(rule.pattern, isOn: Binding(
                            get: { rule.enabled },
                            set: { enabled in
                                if let idx = model.danmakuPreferences.regexRules.firstIndex(where: { $0.id == rule.id }) {
                                    model.danmakuPreferences.regexRules[idx].enabled = enabled
                                    notifyChanged()
                                }
                            }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        Spacer()
                        Button {
                            model.danmakuPreferences.regexRules.removeAll { $0.id == rule.id }
                            notifyChanged()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func warningBanner(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("弹幕时长异常提醒")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
            }
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.86))
            if selectedTab != .matching {
                Button("去切换弹幕库候选") {
                    selectedTab = .matching
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.75)
        }
    }

    private func sectionCard<Content: View>(title: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.62))
            }
            content()
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75)
        }
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
                Text(valueText)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.70))
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.mini)
                .tint(MacPlayerCinemaLogic.brandAccent)
        }
    }

    private func pickerRow<Content: View>(title: String, @ViewBuilder control: () -> Content) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.88))
            Spacer()
            control()
        }
    }

    private func toggleRow(_ title: String, binding: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.88))
            Spacer()
            Toggle("", isOn: binding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }

    private func offsetStepButton(title: String, delta: Double) -> some View {
        Button(title) {
            applyClipOffset(currentOffset + delta)
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.90))
        .frame(maxWidth: .infinity)
        .frame(height: 26)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func applyClipOffset(_ value: Double) {
        let clamped = min(max(value, DanmakuPreferences.offsetRange.lowerBound), DanmakuPreferences.offsetRange.upperBound)
        let rounded = (clamped * 10).rounded() / 10
        if let sourceID {
            model.setDanmakuOffset(rounded, forSourceID: sourceID)
        } else {
            model.danmakuPreferences.offsetSeconds = rounded
        }
        notifyChanged()
    }

    private func commitCustomOffset() {
        let trimmed = customOffsetDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Double(trimmed), parsed.isFinite else {
            model.showToast("请输入有效的偏移秒数（-300 到 +300）")
            return
        }
        applyClipOffset(parsed)
    }

    private func triggerCandidateSearch(episode: Episode) {
        let trimmed = searchQueryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            await model.searchRealDanmaku(episode, query: trimmed.isEmpty ? nil : trimmed, autoConfirm: false)
            notifyChanged()
        }
    }

    private func addBlockedKeyword() {
        let word = blockedKeywordDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        let exists = model.danmakuPreferences.blockedKeywords.contains {
            $0.compare(word, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        if !exists {
            model.danmakuPreferences.blockedKeywords.append(String(word.prefix(60)))
            notifyChanged()
        }
        blockedKeywordDraft = ""
    }

    private func addRegexRule() {
        let pat = regexDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pat.isEmpty else { return }
        let rule = DanmakuRegexRule(name: pat, pattern: pat)
        if rule.isValidRegex {
            model.danmakuPreferences.regexRules.append(rule)
            regexDraft = ""
            notifyChanged()
        } else {
            model.showToast("正则表达式语法无效")
        }
    }

    private func notifyChanged() {
        model.danmakuRevision &+= 1
        onChanged()
    }

    private static func formatOffsetInput(_ value: Double) -> String {
        abs(value) < 0.05 ? "0" : String(format: "%.1f", value)
    }
}
#endif
