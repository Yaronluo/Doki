import SwiftUI
import DokiCore
import DokiDanmaku
import DokiUI
import DokiAppCore

/// 弹幕设置: the first screen keeps the five everyday preferences, each as a
/// "current value → option list" row. Everything else moves to a second page.
/// The player keeps using `PlayerDanmakuMenu` inside AVKit.
struct DanmakuSettingsView: View {
    @Bindable var model: AppModel

    private var fontOptions: [SettingsChoice<Double>] {
        [0.80, 0.90, 1.00, 1.15, 1.30, 1.50].map {
            SettingsChoice(title: Self.fontTitle($0), value: $0)
        }
    }

    private var opacityOptions: [SettingsChoice<Double>] {
        [0.40, 0.55, 0.70, 0.85, 0.90, 1.00].map {
            SettingsChoice(title: "\(Int(($0 * 100).rounded()))%", value: $0)
        }
    }

    private var densityOptions: [SettingsChoice<DanmakuPreferences.Density>] {
        DanmakuPreferences.Density.allCases.map {
            SettingsChoice(title: $0.title, detail: "最多同时在屏 \($0.maximumOnScreen) 条", value: $0)
        }
    }

    private var areaOptions: [SettingsChoice<DanmakuPreferences.Area>] {
        DanmakuPreferences.Area.allCases.map { SettingsChoice(title: $0.title, value: $0) }
    }

    var body: some View {
        SettingsPage(
            title: "弹幕",
            subtitle: "本机默认显示效果。",
            footnote: "本集匹配与临时偏移在播放器菜单里调。"
        ) {
            SettingsPanel {
                SettingsGroup {
                    SettingsToggleRow(
                        title: "启用弹幕",
                        isOn: $model.danmakuPreferences.enabled,
                        identifier: "danmaku-enabled"
                    )
                }
                if !model.serviceCredentials.hasDanmaku {
                    SettingsGroup {
                        SettingsDestinationRow(
                            title: "弹弹play",
                            value: "未配置",
                            identifier: "danmaku-configure-service"
                        ) {
                            DanmakuServiceDetailView(model: model)
                        }
                    }
                }
                SettingsGroup(title: "显示") {
                    SettingsChoiceLink(
                        title: "一键预设",
                        valueText: model.danmakuPreferences.matchingPreset?.shortTitle ?? "自定义",
                        options: DanmakuPreferences.Preset.allCases.map {
                            SettingsChoice(title: $0.title, detail: $0.summary, value: Optional($0))
                        },
                        selection: Binding<DanmakuPreferences.Preset?>(
                            get: { model.danmakuPreferences.matchingPreset },
                            set: { if let preset = $0 { model.danmakuPreferences.apply(preset: preset) } }
                        )
                    )
                    .accessibilityIdentifier("danmaku-row-preset")
                    SettingsChoiceLink(
                        title: "字号",
                        valueText: Self.fontTitle(model.danmakuPreferences.fontScale),
                        options: fontOptions,
                        selection: $model.danmakuPreferences.fontScale
                    )
                    .accessibilityIdentifier("danmaku-row-font")
                    SettingsChoiceLink(
                        title: "不透明度",
                        valueText: "\(Int((model.danmakuPreferences.opacity * 100).rounded()))%",
                        options: opacityOptions,
                        selection: $model.danmakuPreferences.opacity
                    )
                    .accessibilityIdentifier("danmaku-row-opacity")
                    SettingsChoiceLink(
                        title: "密度",
                        valueText: model.danmakuPreferences.density.title,
                        options: densityOptions,
                        selection: $model.danmakuPreferences.density
                    )
                    .accessibilityIdentifier("danmaku-row-density")
                    SettingsChoiceLink(
                        title: "显示区域",
                        valueText: model.danmakuPreferences.area.title,
                        options: areaOptions,
                        selection: $model.danmakuPreferences.area
                    )
                    .accessibilityIdentifier("danmaku-row-area")
                }
                SettingsGroup(
                    footer: "速度、描边、字重、彩色、显示类型、文本转换、来源开关与偏移、屏蔽词、缓存和匹配都在下一页。"
                ) {
                    SettingsDestinationRow(
                        title: "更多弹幕设置",
                        value: "来源与屏蔽",
                        identifier: "danmaku-advanced"
                    ) {
                        DanmakuAdvancedSettingsView(model: model)
                    }
                }
            }
        }
        .task { await model.refreshDanmakuCacheInfo() }
    }

    static func fontTitle(_ value: Double) -> String {
        switch value {
        case ..<0.85: "小 · \(String(format: "%.2f", value))x"
        case ..<0.96: "较小 · \(String(format: "%.2f", value))x"
        case ..<1.08: "标准 · \(String(format: "%.2f", value))x"
        case ..<1.23: "较大 · \(String(format: "%.2f", value))x"
        case ..<1.42: "大 · \(String(format: "%.2f", value))x"
        default: "特大 · \(String(format: "%.2f", value))x"
        }
    }
}

/// Second page: everything that is not needed on every visit. The values write
/// to the same `DanmakuPreferences` the player menu reads.
struct DanmakuAdvancedSettingsView: View {
    @Bindable var model: AppModel
    @State private var keywordDraft = ""

    var body: some View {
        SettingsPage(
            title: "更多弹幕设置",
            subtitle: "来源、屏蔽与较少改动的显示项。",
            footnote: "与播放器菜单共用同一份偏好。"
        ) {
            SettingsPanel {
                SettingsGroup(
                    title: "显示",
                    footer: "关闭彩色后所有弹幕显示为白色，原始颜色数据仍保留。"
                ) {
                    SettingsChoiceLink(
                        title: "速度",
                        valueText: String(format: "%.2fx", model.danmakuPreferences.speedScale),
                        options: [0.5, 0.75, 1.0, 1.25, 1.5, 2.0].map {
                            SettingsChoice(title: String(format: "%.2fx", $0), value: $0)
                        },
                        selection: $model.danmakuPreferences.speedScale,
                        footer: "速度只改变滚动时长，不改变弹幕在时间轴上的位置。"
                    )
                    SettingsChoiceLink(
                        title: "轨道行距",
                        valueText: model.danmakuPreferences.lineSpacing.title,
                        options: DanmakuPreferences.LineSpacing.allCases.map {
                            SettingsChoice(title: $0.title, value: $0)
                        },
                        selection: $model.danmakuPreferences.lineSpacing
                    )
                    SettingsChoiceLink(
                        title: "描边",
                        valueText: model.danmakuPreferences.strokeWidth == 0
                            ? "关闭" : "\(Int(model.danmakuPreferences.strokeWidth)) pt",
                        options: [0.0, 1.0, 2.0, 3.0, 4.0].map {
                            SettingsChoice(title: $0 == 0 ? "关闭" : "\(Int($0)) pt", value: $0)
                        },
                        selection: $model.danmakuPreferences.strokeWidth
                    )
                    SettingsChoiceLink(
                        title: "字重",
                        valueText: model.danmakuPreferences.fontWeight.title,
                        options: DanmakuPreferences.Weight.allCases.map {
                            SettingsChoice(title: $0.title, value: $0)
                        },
                        selection: $model.danmakuPreferences.fontWeight
                    )
                    SettingsToggleRow(title: "彩色弹幕", isOn: $model.danmakuPreferences.showsColor)
                    SettingsToggleRow(title: "防挡底部字幕", isOn: $model.danmakuPreferences.avoidsSubtitleArea)
                    SettingsToggleRow(title: "滚动弹幕", isOn: $model.danmakuPreferences.showsScroll)
                    SettingsToggleRow(title: "顶部固定", isOn: $model.danmakuPreferences.showsTop)
                    SettingsToggleRow(title: "底部固定", isOn: $model.danmakuPreferences.showsBottom)
                    SettingsToggleRow(title: "密集时允许重叠", isOn: $model.danmakuPreferences.allowOverlap)
                }
                SettingsGroup(title: "文本") {
                    SettingsChoiceLink(
                        title: "文本转换",
                        valueText: model.danmakuPreferences.textConversion.title,
                        options: DanmakuTextConversion.allCases.map {
                            SettingsChoice(title: $0.title, value: $0)
                        },
                        selection: $model.danmakuPreferences.textConversion,
                        footer: "由弹弹play 服务端与本地简繁词表共同转换；切换后会重新读取本集弹幕。"
                    )
                    SettingsToggleRow(
                        title: "刷屏重复合并（2.5 秒内保留 5 条）",
                        isOn: $model.danmakuPreferences.deduplicateBurst
                    )
                    SettingsDestinationRow(
                        title: "正则过滤规则",
                        value: "\(model.danmakuPreferences.regexRules.filter(\.enabled).count) 条启用"
                    ) {
                        DanmakuRegexRulesSettingsView(model: model)
                    }
                }
                SettingsGroup(title: "时间轴") {
                    SettingsChoiceLink(
                        title: "默认时间偏移",
                        valueText: Self.offsetTitle(model.danmakuPreferences.offsetSeconds),
                        options: Self.offsetChoices,
                        selection: $model.danmakuPreferences.offsetSeconds,
                        footer: "这里是新线路的默认值。播放器内调整会按当前资源单独保存，互不覆盖。"
                    )
                }
                SettingsGroup(
                    title: "来源",
                    footer: "弹弹play 会同时返回其他站点的弹幕。每个来源可单独关闭或微调；偏移按设备保存。"
                ) {
                    ForEach(DanmakuSource.known) { source in
                        sourceRows(source)
                    }
                }
                SettingsGroup(
                    title: "屏蔽词",
                    footer: model.danmakuPreferences.blockedKeywords.isEmpty
                        ? "还没有屏蔽词。关键词按不区分大小写的子串匹配；命中后不会进入轨道。"
                        : "选择一条可移除；屏蔽词只影响本机显示。"
                ) {
                    SettingsField(
                        title: nil,
                        placeholder: "输入不想看到的词，例如剧透",
                        text: $keywordDraft,
                        identifier: "danmaku-keyword-input",
                        autocapitalization: .none,
                        disableAutocorrection: true,
                        onSubmit: { addKeyword() }
                    )
                    SettingsActionRow(
                        title: "添加屏蔽词",
                        identifier: "danmaku-keyword-add",
                        enabled: !keywordDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        addKeyword()
                    }
                    ForEach(model.danmakuPreferences.blockedKeywords, id: \.self) { keyword in
                        SettingsActionRow(title: keyword, detail: "移除", symbol: "eye.slash") {
                            model.danmakuPreferences.blockedKeywords.removeAll { $0 == keyword }
                        }
                    }
                }
                SettingsGroup(
                    title: "缓存",
                    footer: "缓存只保存可重建的弹幕内容，不包含偏好、映射、凭据或观看记录。"
                ) {
                    SettingsValueRow(title: "本机缓存", value: Self.byteLabel(model.danmakuCacheBytes))
                    SettingsActionRow(
                        title: "清理弹幕缓存",
                        identifier: "danmaku-clear-cache"
                    ) {
                        Task { await model.clearDanmakuCache() }
                    }
                }
                SettingsGroup(title: "匹配") {
                    SettingsValueRow(title: "已确认匹配", value: "\(confirmedMappingCount) 集")
                    SettingsNote("在详情页或播放器的弹幕菜单里搜索、修正或取消当前集的匹配；这里的数量不代表当前集已经匹配成功。")
                }
            }
        }
        .task { await model.refreshDanmakuCacheInfo() }
    }

    @ViewBuilder
    private func sourceRows(_ source: DanmakuSource) -> some View {
        SettingsToggleRow(
            title: source.title,
            isOn: Binding(
                get: { model.danmakuPreferences.isSourceEnabled(source) },
                set: { model.danmakuPreferences.setSourceEnabled(source, $0) }
            )
        )
        SettingsChoiceLink(
            title: "\(source.title)偏移",
            valueText: Self.offsetTitle(model.danmakuPreferences.sourcePreference(for: source).offsetSeconds),
            options: Self.offsetChoices,
            selection: Binding(
                get: { model.danmakuPreferences.sourcePreference(for: source).offsetSeconds },
                set: { model.danmakuPreferences.setSourceOffset(source, $0) }
            )
        )
    }

    private var confirmedMappingCount: Int {
        model.danmakuMappings.values.filter(\.confirmed).count
    }

    private func addKeyword() {
        let value = keywordDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        if !model.danmakuPreferences.blockedKeywords.contains(where: {
            $0.caseInsensitiveCompare(value) == .orderedSame
        }) {
            model.danmakuPreferences.blockedKeywords.append(String(value.prefix(60)))
        }
        keywordDraft = ""
    }

    static let offsetChoices: [SettingsChoice<Double>] = [-30, -10, -5, -2, -1, -0.5, 0, 0.5, 1, 2, 5, 10, 30].map { value in
        SettingsChoice(title: offsetTitle(value), detail: offsetDetail(value), value: value)
    }

    static func offsetTitle(_ value: Double) -> String {
        if abs(value) < 0.001 { return "同步" }
        return String(format: "%+.1f 秒", value)
    }

    static func offsetDetail(_ value: Double) -> String? {
        if abs(value) < 0.001 { return "与原始时间轴一致" }
        return value > 0 ? "延后 \(String(format: "%.1f", value)) 秒出现" : "提前 \(String(format: "%.1f", abs(value))) 秒出现"
    }

    static func byteLabel(_ bytes: Int) -> String {
        guard bytes > 0 else { return "0 MB" }
        return String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }
}

struct DanmakuMappingSheet: View {
    @Bindable var model: AppModel
    let episode: Episode
    var prefersDarkAppearance = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var searchText = ""

    private var candidates: [DanmakuCandidate] {
        let all = model.danmakuCandidates(for: episode)
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !episode.subjectID.hasPrefix("bgm-") else { return all }
        return all.filter {
            $0.title.localizedStandardContains(trimmed) || $0.detail.localizedStandardContains(trimmed)
        }
    }

    private var mapping: DanmakuMapping? { model.mapping(for: episode.id) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("匹配弹幕库")
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(.primary)
                    Text("第 \(episode.number) 话 · \(episode.title)")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 32)
                .padding(.top, 26)
                .padding(.bottom, 6)

                Form {
                    Section {
                        if let mapping {
                            LabeledContent("状态", value: mapping.title)
                            Text("\(mapping.danmakuEpisodeID) · revision \(mapping.revision)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Text(mapping.provenance)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            LabeledContent("状态", value: "未匹配")
                            Text("自动匹配只在唯一确定时采用 Bangumi 条目映射，或标题、季号与正片集号都确定的候选；其余候选只供人工确认。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } header: {
                        sectionHeader("当前匹配")
                    }

                    Section {
                        TextField("按作品、版本或集号搜索", text: $searchText)
                        if episode.subjectID.hasPrefix("bgm-") {
                            Button {
                                Task { await model.searchRealDanmaku(episode, query: searchText) }
                            } label: {
                                Label("搜索作品", systemImage: "magnifyingglass")
                            }
                            .disabled(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    } header: {
                        sectionHeader("搜索")
                    }

                    Section {
                        ForEach(candidates) { candidate in
                            Button {
                                model.confirmDanmaku(candidate, for: episode)
                                dismiss()
                            } label: {
                                candidateLabel(candidate)
                            }
                        }
                        if candidates.isEmpty {
                            Text(episode.subjectID.hasPrefix("bgm-")
                                 ? (model.danmakuErrors[episode.id] ?? "未找到候选，请核对作品与章节。")
                                 : "清空搜索可显示演示候选。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        sectionHeader("候选（\(candidates.count)）")
                    }

                    Section {
                        Text(episode.subjectID.hasPrefix("bgm-")
                             ? "候选来自弹弹play，请确认作品、季度和本集。取消匹配不会改变观看记录。"
                             : "这些候选完全是自造数据。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if mapping != nil {
                        Section {
                            Button(role: .destructive) {
                                model.clearDanmakuMapping(for: episode)
                            } label: {
                                Label("取消弹幕匹配", systemImage: "xmark")
                            }
                        } header: {
                            sectionHeader("管理")
                        }
                    }
                }
                .task {
                    guard episode.subjectID.hasPrefix("bgm-") else { return }
                    // Reopening the sheet should not spend another search
                    // quota when this episode's candidates are already loaded.
                    if model.realDanmakuCandidates[episode.id]?.isEmpty == false { return }
                    await model.searchRealDanmaku(episode)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .frame(width: 1080, height: 820)
        .presentationSizing(.fitted)
        .preferredColorScheme(prefersDarkAppearance ? .dark : nil)
        .presentationBackground(.regularMaterial)
        .modifier(MappingAppearance(dark: prefersDarkAppearance))
        .onExitCommand { dismiss() }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .semibold))
            .foregroundColor(prefersDarkAppearance || colorScheme == .dark
                             ? .white.opacity(0.72) : .black.opacity(0.62))
            .textCase(nil)
    }

    private func candidateLabel(_ candidate: DanmakuCandidate) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: candidate.isRecommended ? "checkmark.seal" : "text.magnifyingglass")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(candidate.isRecommended ? DokiTheme.accent : .secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(candidate.title)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(candidate.detail)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.secondary)
                Text(candidate.danmakuEpisodeID)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 12)
            if candidate.isRecommended {
                DokiBadge("推荐", tone: .available)
            } else if let confidence = candidate.confidence {
                switch confidence {
                case .definite: DokiBadge("标题确定", tone: .available)
                case .probable: DokiBadge("需确认", tone: .scheduled)
                case .conflict: DokiBadge("不匹配", tone: .warning)
                }
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}


private struct MappingAppearance: ViewModifier {
    let dark: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if dark {
            content.environment(\.colorScheme, .dark)
        } else {
            content
        }
    }
}
