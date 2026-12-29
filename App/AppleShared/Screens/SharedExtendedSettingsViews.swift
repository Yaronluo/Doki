import SwiftUI
import DokiCore
import DokiDanmaku
import DokiPlayback
import DokiAppCore
import DokiVideoEnhance
#if canImport(UserNotifications)
import UserNotifications
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Source & Playback Settings

struct SharedSourceSettingsView: View {
    @Bindable var model: AppModel
    var showsNavigationTitle: Bool = true
    @State private var customRuleJSON = ""
    @State private var statusNote: String?
    @State private var pendingDeleteRuleID: String?
    @State private var pendingDeleteSubscription: SourceSubscription?
    @State private var refreshingSubscriptionID: String?
    @State private var showAddSubscriptionSheet = false
    @State private var showCustomJSONImporter = false
    @State private var enhanceStore = VideoEnhancementStore.shared

    private var skipIntroTitle: String {
        let seconds = model.playbackPreferences.opEdSkipSeconds
        return seconds == 0 ? "关闭" : "\(seconds) 秒"
    }

    var body: some View {
        Form {
            Section {
                if model.sourceSubscriptions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("尚未添加片源订阅", systemImage: "link.badge.plus")
                            .font(.subheadline.weight(.semibold))
                        Text("Doki 不内置片源站点。粘贴聚合订阅链接即可一键添加在线番剧源，兼容 Doki、Kazumi（含 index.json 规则仓）、Animeko（含 MajoSissi）及苹果 CMS（TVBox / LibreTV）聚合包，自动跳过 BT/RSS 与不支持项。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("source-subscriptions-empty")
                } else {
                    ForEach(model.sourceSubscriptions) { sub in
                        subscriptionRow(sub)
                    }
                }

                #if os(macOS)
                HStack(spacing: 10) {
                    if model.hasDismissedBuiltInDefaultSubscription {
                        Button {
                            if model.restoreBuiltInDefaultSubscriptionIfAvailable() {
                                Task {
                                    _ = await model.refreshAllSourceSubscriptions()
                                    report("已恢复默认聚合订阅（\(model.onlineRules.count) 条可用）")
                                }
                            }
                        } label: {
                            Label("恢复默认订阅", systemImage: "arrow.uturn.backward")
                        }
                        .accessibilityIdentifier("source-restore-builtin-subscription")
                    }
                    Spacer()
                    if !model.sourceSubscriptions.isEmpty {
                        Button {
                            Task { await refreshAllSubscriptions() }
                        } label: {
                            HStack(spacing: 6) {
                                if model.isRefreshingSourceSubscriptions {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                                Text(model.isRefreshingSourceSubscriptions ? "正在刷新…" : "全部刷新")
                            }
                        }
                        .disabled(model.isRefreshingSourceSubscriptions)
                        .accessibilityIdentifier("source-update-subscription")
                    }
                    Button {
                        showAddSubscriptionSheet = true
                    } label: {
                        Label("添加聚合订阅链接", systemImage: "plus.circle.fill")
                    }
                    .accessibilityIdentifier("source-add-subscription")
                }
                #else
                Button {
                    showAddSubscriptionSheet = true
                } label: {
                    Label("添加聚合订阅链接", systemImage: "plus.circle.fill")
                }
                .accessibilityIdentifier("source-add-subscription")

                if !model.sourceSubscriptions.isEmpty {
                    Button {
                        Task { await refreshAllSubscriptions() }
                    } label: {
                        HStack(spacing: 8) {
                            if model.isRefreshingSourceSubscriptions {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text(model.isRefreshingSourceSubscriptions ? "正在刷新订阅…" : "全部刷新")
                        }
                    }
                    .disabled(model.isRefreshingSourceSubscriptions)
                    .accessibilityIdentifier("source-update-subscription")
                }

                if model.hasDismissedBuiltInDefaultSubscription {
                    Button {
                        if model.restoreBuiltInDefaultSubscriptionIfAvailable() {
                            Task {
                                _ = await model.refreshAllSourceSubscriptions()
                                report("已恢复默认聚合订阅（\(model.onlineRules.count) 条可用）")
                            }
                        }
                    } label: {
                        Label("恢复默认聚合订阅", systemImage: "arrow.uturn.backward")
                    }
                    .accessibilityIdentifier("source-restore-builtin-subscription")
                }
                #endif
            } header: {
                Text("片源订阅（\(model.sourceSubscriptions.count)）")
            } footer: {
                Text("仅接受公开 HTTPS 链接，规则离线缓存在本机；支持通过 doki://subscribe 链接一键唤起添加，开启同步后可跨设备同步订阅列表。")
            }

            if let statusNote {
                Section {
                    Text(statusNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Picker("画质偏好", selection: $model.sourceSelectionPreferences.resolution) {
                    ForEach(SourceResolutionPreference.allCases, id: \.self) { pref in
                        Text(pref.title).tag(pref)
                    }
                }
                Picker("音字/配音", selection: $model.sourceSelectionPreferences.channel) {
                    ForEach(SourceChannelPreference.allCases, id: \.self) { pref in
                        Text(pref.title).tag(pref)
                    }
                }
                Toggle("记住上次播放速度", isOn: $model.playbackPreferences.rememberPlaybackSpeed)
                    .accessibilityIdentifier("remember-playback-speed")
                Picker("默认倍速", selection: $model.playbackPreferences.defaultPlaybackSpeed) {
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { speed in
                        Text(String(format: "%.2g×", speed)).tag(speed)
                    }
                }
                .disabled(!model.playbackPreferences.rememberPlaybackSpeed)
                .accessibilityIdentifier("default-playback-speed")
                #if os(iOS)
                Picker("长按快进倍速", selection: $model.playbackPreferences.holdFastForwardSpeed) {
                    ForEach([1.5, 2.0], id: \.self) { speed in
                        Text(String(format: "%.2g×", speed)).tag(speed)
                    }
                }
                Picker("双击快进/退秒数", selection: $model.playbackPreferences.doubleTapSeekSeconds) {
                    Text("5 秒").tag(5)
                    Text("10 秒").tag(10)
                    Text("15 秒").tag(15)
                }
                .accessibilityIdentifier("double-tap-seek-seconds")
                #endif
                Toggle("进度条显示弹幕高能波形", isOn: $model.playbackPreferences.showDanmakuEnergyCurve)
                    .accessibilityIdentifier("danmaku-energy-curve-toggle")
                Toggle("记住手动选源线路", isOn: $model.rememberManualSelection)
                Toggle("自动连播下一集", isOn: $model.playbackPreferences.autoPlayNext)
                Picker("HLS 广告过滤", selection: $model.playbackPreferences.hlsAdFilteringMode) {
                    ForEach(HLSAdFilteringMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Toggle("MP4 并发分段加速", isOn: $model.playbackPreferences.parallelRangeMP4)
            } header: {
                Text("自动选源策略")
            } footer: {
                Text("关闭「记住上次播放速度」后，播放器每次从 1× 开始且不再覆盖默认倍速。")
            }

            Section {
                Picker("片头跳过", selection: $model.playbackPreferences.introSkipMode) {
                    ForEach(IntroSkipMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .accessibilityIdentifier("intro-skip-mode-picker")

                Picker("片尾跳过", selection: $model.playbackPreferences.outroSkipMode) {
                    ForEach(OutroSkipMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .accessibilityIdentifier("outro-skip-mode-picker")

                Toggle("社区时间轴（TheIntroDB / AniSkip）", isOn: $model.playbackPreferences.smartSkipCommunityEnabled)
                    .accessibilityIdentifier("smart-skip-community-toggle")

                Toggle("弹幕规则识别与彩蛋保护", isOn: $model.playbackPreferences.smartSkipDanmakuEnabled)
                    .accessibilityIdentifier("smart-skip-danmaku-toggle")

                Stepper(
                    "无区间时手动快进：\(skipIntroTitle)",
                    value: $model.playbackPreferences.opEdSkipSeconds,
                    in: 0...180,
                    step: 1
                )
                .accessibilityIdentifier("fallback-skip-intro-stepper")
            } header: {
                Text("跳过片头与片尾")
            } footer: {
                Text("按「视频章节 → 社区时间轴 → 弹幕识别」自动检测分集 OP/ED，支持在播放器中按 1 秒步进微调本番偏移与时长或单独关闭；检测到片尾彩蛋/预告时会跳至彩蛋，每次跳过后 5 秒内可撤销。")
            }

            Section {
                Picker("默认清晰度增强", selection: $enhanceStore.preset) {
                    ForEach(VideoEnhancementPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .accessibilityIdentifier("video-enhance-preset-picker")

                Text(enhanceStore.preset.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("4K 原片或小窗自动直出", isOn: $enhanceStore.skipWhenUnneeded)
                    .accessibilityIdentifier("video-enhance-skip-unneeded")

                Picker("动漫去色带（Deband）", selection: $enhanceStore.debandStrength) {
                    ForEach(DebandStrength.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
                .accessibilityIdentifier("video-enhance-deband-toggle")

                Picker("色彩风格", selection: $enhanceStore.colorStyle) {
                    ForEach(VideoColorStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .accessibilityIdentifier("video-enhance-color-style-picker")

                Toggle("HDR 高光增强（原生 EDR）", isOn: $enhanceStore.sdrToHDR)
                    .accessibilityIdentifier("video-enhance-hdr-toggle")

                if enhanceStore.sdrToHDR {
                    Picker("HDR 高光强度", selection: $enhanceStore.hdrStrength) {
                        ForEach(HDRStrength.allCases) { level in
                            Text("\(level.title) · \(level.menuSubtitle())").tag(level)
                        }
                    }
                    .accessibilityIdentifier("video-enhance-hdr-strength-picker")
                }

                Toggle("SDR 屏幕播放 HDR 片源时动态色调映射（BT.2390）", isOn: $enhanceStore.hdrToneMappingForSDRDisplay)
                Toggle("边缘抗振铃 / 去白边（De-Halo）", isOn: $enhanceStore.antiRingingEnabled)
                Picker("色度重建质量（4:2:0）", selection: $enhanceStore.chromaMode) {
                    ForEach(ChromaUpscaleMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Toggle("自动裁切影院黑边", isOn: $enhanceStore.autoCropLetterbox)

                SharedAudioEnhancementSettingsRows()

                Toggle("自动温控与掉帧降档", isOn: $enhanceStore.autoThermalProtection)
                    .accessibilityIdentifier("video-enhance-thermal-protection")
            } header: {
                Text("本机画质增强")
            } footer: {
                Text("仅保存在本机，不会跨端同步。智能自动按源分辨率路由 ArtCNN Winograd / Apple 神经超分 / MetalFX / 单 Pass 融合；内封软字幕已解耦渲染不再中断画质增强；无 HDR 余量的屏幕会自动对原生 HDR 片源启用动态 BT.2390 色调映射，画中画、隔空播放与低电量时自动回落原画。")
            }

            Section("高级导入") {
                DisclosureGroup("导入单条 / 多条规则 JSON", isExpanded: $showCustomJSONImporter) {
                    TextField("", text: $customRuleJSON, prompt: Text("粘贴规则 JSON（支持 Doki 或 Animeko 格式）"), axis: .vertical)
                        .labelsHidden()
                        #if os(macOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                        .lineLimit(2...5)
                    HStack {
                        Spacer()
                        Button("导入规则") {
                            importCustomRules()
                        }
                        .disabled(customRuleJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }

            Section("站点与优先级（共 \(model.onlineRules.count) 条）") {
                if model.onlineRules.isEmpty {
                    Text("尚未加载在线片源规则，请先在上方添加聚合订阅链接。")
                        .foregroundStyle(.secondary)
                } else {
                    let orderedRules = model.orderedOnlineRules
                    ForEach(Array(orderedRules.enumerated()), id: \.element.id) { index, rule in
                        HStack(spacing: 10) {
                            #if os(macOS)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.name)
                                    .foregroundStyle(rule.supported ? .primary : .secondary)
                                if let health = model.sourceHealth[rule.id] {
                                    Text(health.qualitySummary)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                } else if !rule.supported {
                                    Text("当前平台不受支持")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                            Spacer(minLength: 8)
                            #else
                            Toggle(isOn: Binding(
                                get: { model.isOnlineRuleEnabled(rule.id) },
                                set: { model.setOnlineRule(rule.id, enabled: $0) }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rule.name)
                                    if let health = model.sourceHealth[rule.id] {
                                        Text(health.qualitySummary)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    } else if !rule.supported {
                                        Text("当前平台不受支持")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    }
                                }
                            }
                            .disabled(!rule.supported)
                            #endif

                            Button {
                                model.moveOnlineRule(id: rule.id, offset: -1)
                            } label: {
                                Image(systemName: "arrow.up")
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == 0)

                            Button {
                                model.moveOnlineRule(id: rule.id, offset: 1)
                            } label: {
                                Image(systemName: "arrow.down")
                            }
                            .buttonStyle(.borderless)
                            .disabled(index >= orderedRules.count - 1)

                            if model.customOnlineRules.contains(where: { $0.id == rule.id }) {
                                Button(role: .destructive) {
                                    pendingDeleteRuleID = rule.id
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("source-delete-\(rule.id)")
                            }

                            #if os(macOS)
                            Toggle("", isOn: Binding(
                                get: { model.isOnlineRuleEnabled(rule.id) },
                                set: { model.setOnlineRule(rule.id, enabled: $0) }
                            ))
                            .labelsHidden()
                            .disabled(!rule.supported)
                            .accessibilityLabel("启用站点 \(rule.name)")
                            #endif
                        }
                    }
                }
            }

            Section {
                Button("恢复默认站点排序") {
                    model.restoreDefaultOnlineRuleOrder()
                    report("已恢复默认排序（不改变启用状态）")
                }
                .accessibilityIdentifier("source-restore-default-order")
            } footer: {
                Text("只清除手动拖动顺序与置顶，不改变各站点的启用状态。")
            }
        }
        .formStyle(.grouped)
        .modifier(OptionalNavigationTitle(title: showsNavigationTitle ? "片源与播放策略" : nil))
        .accessibilityIdentifier("source-settings-root")
        .task {
            await model.loadOnlineRules()
        }
        .sheet(isPresented: $showAddSubscriptionSheet) {
            SourceSubscriptionImportSheet(model: model) { sub in
                report("已添加订阅「\(sub.name)」（\(model.rules(forSubscription: sub.id).count) 条可用）")
            }
        }
        .confirmationDialog(
            "删除片源订阅？",
            isPresented: Binding(
                get: { pendingDeleteSubscription != nil },
                set: { if !$0 { pendingDeleteSubscription = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除订阅", role: .destructive) {
                if let sub = pendingDeleteSubscription {
                    model.removeSourceSubscription(id: sub.id)
                    report("已移除订阅：\(sub.name)")
                }
                pendingDeleteSubscription = nil
            }
            Button("取消", role: .cancel) { pendingDeleteSubscription = nil }
        } message: {
            Text("将移除此订阅链接及其本地缓存规则；其他订阅、手动规则与离线包不受影响。")
        }
        .confirmationDialog(
            "删除自定义规则？",
            isPresented: Binding(
                get: { pendingDeleteRuleID != nil },
                set: { if !$0 { pendingDeleteRuleID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除规则", role: .destructive) {
                if let id = pendingDeleteRuleID { model.removeCustomOnlineRule(id: id) }
                pendingDeleteRuleID = nil
            }
            Button("取消", role: .cancel) { pendingDeleteRuleID = nil }
        } message: {
            Text("只删除手动导入的自定义规则；订阅源和离线包不受影响。")
        }
    }

    @ViewBuilder
    private func subscriptionRow(_ sub: SourceSubscription) -> some View {
        let activeCount = model.rules(forSubscription: sub.id).count
        let infoBlock = VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(sub.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if sub.isBuiltInDefault {
                    Text("默认")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.secondary.opacity(0.16), in: Capsule())
                }
            }
            Text(sub.url)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            let displayCount = activeCount > 0 ? activeCount : sub.ruleCount
            Text("\(displayCount) 条可用")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let skipped = sub.skippedSummary {
                Text(skipped)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let error = sub.lastError, !error.isEmpty {
                Text("上次更新失败：\(error)")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            } else if let updated = sub.lastUpdatedAt {
                Text("更新于 \(updated.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                Text("等待首次拉取")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }

        HStack(spacing: 10) {
            #if os(macOS)
            infoBlock
            Spacer(minLength: 8)
            #else
            Toggle(isOn: Binding(
                get: { sub.enabled },
                set: { model.setSourceSubscription(id: sub.id, enabled: $0) }
            )) {
                infoBlock
            }
            #endif

            Button {
                Task { await refreshSingleSubscription(sub) }
            } label: {
                if refreshingSubscriptionID == sub.id {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .disabled(refreshingSubscriptionID != nil)
            .accessibilityLabel("刷新订阅 \(sub.name)")

            Button(role: .destructive) {
                pendingDeleteSubscription = sub
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("source-subscription-delete-\(sub.id)")
            .accessibilityLabel("删除订阅 \(sub.name)")

            #if os(macOS)
            Toggle("", isOn: Binding(
                get: { sub.enabled },
                set: { model.setSourceSubscription(id: sub.id, enabled: $0) }
            ))
            .labelsHidden()
            .accessibilityLabel("启用订阅 \(sub.name)")
            #endif
        }
        .accessibilityIdentifier("source-subscription-row-\(sub.id)")
    }

    private func refreshSingleSubscription(_ sub: SourceSubscription) async {
        guard refreshingSubscriptionID == nil else { return }
        refreshingSubscriptionID = sub.id
        defer { refreshingSubscriptionID = nil }
        do {
            let updated = try await model.refreshSourceSubscription(id: sub.id)
            report("已刷新「\(updated.name)」（\(model.rules(forSubscription: updated.id).count) 条可用）")
        } catch {
            report((error as? any LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func refreshAllSubscriptions() async {
        let result = await model.refreshAllSourceSubscriptions()
        if result.failed == 0 {
            report("已刷新 \(result.updated) 个订阅（共 \(model.onlineRules.count) 条可用）")
        } else {
            report("刷新完成：成功 \(result.updated) 个，失败 \(result.failed) 个（失败项已保留旧缓存）")
        }
    }

    private func importCustomRules() {
        do {
            let result = try model.importCustomOnlineRules(from: Data(customRuleJSON.utf8))
            customRuleJSON = ""
            report("已导入自定义规则：新增 \(result.added) 条、更新 \(result.updated) 条")
        } catch {
            report((error as? any LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func report(_ message: String) {
        statusNote = message
        model.showToast(message)
    }
}

/// Native preview-and-confirm sheet for adding an external source subscription link
/// (supports Doki catalogs, Animeko `mediaSources`, and MacCMS bundles; auto-detects clipboard HTTPS links).
struct SourceSubscriptionImportSheet: View {
    @Bindable var model: AppModel
    var initialURL: String? = nil
    var initialName: String? = nil
    var onCommitted: ((SourceSubscription) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var urlDraft = ""
    @State private var nameDraft = ""
    @State private var clipboardCandidate: String? = nil
    @State private var isLoading = false
    @State private var errorMessage: String? = nil
    @State private var preview: SourceSubscriptionPreview? = nil
    @State private var fetchTask: Task<Void, Never>? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        "",
                        text: $urlDraft,
                        prompt: Text("https://example.com/sources.json")
                    )
                    .labelsHidden()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    #else
                    .textFieldStyle(.roundedBorder)
                    #endif
                    .accessibilityIdentifier("source-subscription-address")

                    if let clipboardCandidate, clipboardCandidate != urlDraft.trimmingCharacters(in: .whitespacesAndNewlines) {
                        Button {
                            urlDraft = clipboardCandidate
                            preview = nil
                            errorMessage = nil
                        } label: {
                            Label("粘贴剪贴板中的链接", systemImage: "doc.on.clipboard")
                        }
                        .accessibilityIdentifier("source-subscription-paste-clipboard")
                    }

                    Button {
                        startPreview()
                    } label: {
                        HStack(spacing: 8) {
                            if isLoading {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "magnifyingglass")
                            }
                            Text(isLoading ? "正在解析订阅内容…" : (preview == nil ? "获取并预览" : "重新解析"))
                        }
                    }
                    .disabled(isLoading || urlDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("source-subscription-preview-button")
                } header: {
                    Text("聚合订阅链接")
                } footer: {
                    Text("支持公开 HTTPS 链接，兼容 Doki、Kazumi（含 index.json 规则仓）、Animeko / MajoSissi 与苹果 CMS（TVBox / LibreTV），自动跳过 BT/RSS 与爬虫项；不会静默添加，请先预览再确认。")
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.footnote)
                            .accessibilityIdentifier("source-subscription-error")
                    }
                }

                if let preview {
                    Section("预览结果") {
                        TextField("订阅名称", text: $nameDraft)
                            .accessibilityIdentifier("source-subscription-name-field")

                        LabeledContent("可用在线源", value: "\(preview.platformSupportedCount) 条")
                        if preview.report.rules.count != preview.platformSupportedCount {
                            LabeledContent("全部在线源（含其他平台）", value: "\(preview.report.rules.count) 条")
                        }
                        if let skipped = preview.report.skippedSummary {
                            Label(skipped, systemImage: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if preview.alreadySubscribed {
                            Label("已存在同链接订阅，确认后将覆盖刷新其缓存规则。", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Section("包含站点（预览前 \(min(12, preview.report.rules.count)) 个）") {
                        ForEach(Array(preview.report.rules.prefix(12)), id: \.id) { rule in
                            HStack {
                                Text(rule.name)
                                Spacer()
                                Text(rule.factoryId)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if preview.report.rules.count > 12 {
                            Text("以及其余 \(preview.report.rules.count - 12) 个站点…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(initialURL == nil ? "添加片源订阅" : "确认添加片源订阅")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        fetchTask?.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(preview?.alreadySubscribed == true ? "更新订阅" : "确认添加") {
                        guard let preview else { return }
                        let sub = model.commitSourceSubscription(preview, customName: nameDraft)
                        onCommitted?(sub)
                        dismiss()
                    }
                    .disabled(preview == nil || isLoading)
                    .accessibilityIdentifier("source-subscription-save")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 420, idealHeight: 540)
        #endif
        .onAppear {
            if let initialURL, !initialURL.isEmpty {
                urlDraft = initialURL
                if let initialName, !initialName.isEmpty {
                    nameDraft = initialName
                }
                startPreview()
            } else {
                clipboardCandidate = detectClipboardSubscriptionURL()
            }
        }
        .onDisappear {
            fetchTask?.cancel()
            fetchTask = nil
        }
    }

    private func startPreview() {
        errorMessage = nil
        preview = nil
        isLoading = true
        fetchTask?.cancel()
        let raw = urlDraft
        let preferred = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        fetchTask = Task {
            do {
                let result = try await model.previewSourceSubscription(
                    raw,
                    preferredName: preferred.isEmpty ? initialName : preferred
                )
                try Task.checkCancellation()
                preview = result
                if nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    nameDraft = result.suggestedName
                }
                isLoading = false
            } catch is CancellationError {
                isLoading = false
            } catch {
                errorMessage = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
                isLoading = false
            }
        }
    }

    private func detectClipboardSubscriptionURL() -> String? {
        #if canImport(UIKit)
        let raw = UIPasteboard.general.string
        #elseif canImport(AppKit)
        let raw = NSPasteboard.general.string(forType: .string)
        #else
        let raw: String? = nil
        #endif
        guard let raw, let valid = SourceSubscriptionURL.canonicalString(raw) else { return nil }
        return valid
    }
}

// MARK: - Danmaku Settings

struct SharedDanmakuSettingsView: View {
    @Bindable var model: AppModel
    var showsNavigationTitle: Bool = true
    @State private var blockedKeywordDraft = ""
    @State private var regexPatternDraft = ""

    var body: some View {
        Form {
            Section("默认显示") {
                Toggle("启用弹幕", isOn: $model.danmakuPreferences.enabled)
                Picker("一键预设", selection: Binding<DanmakuPreferences.Preset?>(
                    get: { model.danmakuPreferences.matchingPreset },
                    set: { preset in
                        if let preset { model.danmakuPreferences.apply(preset: preset) }
                    }
                )) {
                    Text("自定义").tag(DanmakuPreferences.Preset?.none)
                    ForEach(DanmakuPreferences.Preset.allCases) { preset in
                        Text(preset.title).tag(Optional(preset))
                    }
                }
                Picker("弹幕密度", selection: $model.danmakuPreferences.density) {
                    ForEach(DanmakuPreferences.Density.allCases, id: \.self) { density in
                        Text(density.title).tag(density)
                    }
                }
                Picker("显示区域", selection: $model.danmakuPreferences.area) {
                    ForEach(DanmakuPreferences.Area.allCases, id: \.self) { area in
                        Text(area.title).tag(area)
                    }
                }
                Picker("轨道行距", selection: $model.danmakuPreferences.lineSpacing) {
                    ForEach(DanmakuPreferences.LineSpacing.allCases, id: \.self) { spacing in
                        Text(spacing.title).tag(spacing)
                    }
                }
                Picker("字体粗细", selection: $model.danmakuPreferences.fontWeight) {
                    ForEach(DanmakuPreferences.Weight.allCases, id: \.self) { w in
                        Text(w.title).tag(w)
                    }
                }
                Picker("繁简转换", selection: $model.danmakuPreferences.textConversion) {
                    ForEach(DanmakuTextConversion.allCases, id: \.self) { conv in
                        Text(conv.title).tag(conv)
                    }
                }
            }

            Section("尺寸、透明、速度与描边") {
                #if os(macOS)
                LabeledContent("字号缩放") {
                    HStack(spacing: 10) {
                        Slider(value: $model.danmakuPreferences.fontScale, in: 0.7...1.6, step: 0.05)
                            .labelsHidden()
                            .frame(width: 220)
                        Text("\(Int((model.danmakuPreferences.fontScale * 100).rounded()))%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 46, alignment: .trailing)
                    }
                }
                LabeledContent("不透明度") {
                    HStack(spacing: 10) {
                        Slider(value: $model.danmakuPreferences.opacity, in: 0.25...1.0, step: 0.05)
                            .labelsHidden()
                            .frame(width: 220)
                        Text("\(Int((model.danmakuPreferences.opacity * 100).rounded()))%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 46, alignment: .trailing)
                    }
                }
                LabeledContent("飞行速度") {
                    HStack(spacing: 10) {
                        Slider(value: $model.danmakuPreferences.speedScale, in: 0.5...2.0, step: 0.1)
                            .labelsHidden()
                            .frame(width: 220)
                        Text(String(format: "%.2g×", model.danmakuPreferences.speedScale))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 46, alignment: .trailing)
                    }
                }
                LabeledContent("描边宽度") {
                    HStack(spacing: 10) {
                        Slider(value: $model.danmakuPreferences.strokeWidth, in: 0...4, step: 1)
                            .labelsHidden()
                            .frame(width: 220)
                        Text(model.danmakuPreferences.strokeWidth <= 0.01 ? "关闭" : "\(Int(model.danmakuPreferences.strokeWidth)) pt")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 46, alignment: .trailing)
                    }
                }
                #else
                VStack(alignment: .leading) {
                    Text("字号缩放：\(Int((model.danmakuPreferences.fontScale * 100).rounded()))%")
                    Slider(value: $model.danmakuPreferences.fontScale, in: 0.7...1.6, step: 0.05)
                }
                VStack(alignment: .leading) {
                    Text("不透明度：\(Int((model.danmakuPreferences.opacity * 100).rounded()))%")
                    Slider(value: $model.danmakuPreferences.opacity, in: 0.25...1.0, step: 0.05)
                }
                VStack(alignment: .leading) {
                    Text("飞行速度：\(String(format: "%.2gx", model.danmakuPreferences.speedScale))")
                    Slider(value: $model.danmakuPreferences.speedScale, in: 0.5...2.0, step: 0.1)
                }
                VStack(alignment: .leading) {
                    Text("描边宽度：\(model.danmakuPreferences.strokeWidth <= 0.01 ? "关闭" : "\(Int(model.danmakuPreferences.strokeWidth)) pt")")
                    Slider(value: $model.danmakuPreferences.strokeWidth, in: 0...4, step: 1)
                }
                #endif
            }

            Section("轨道过滤与防挡") {
                Toggle("滚动弹幕", isOn: $model.danmakuPreferences.showsScroll)
                Toggle("顶部固定弹幕", isOn: $model.danmakuPreferences.showsTop)
                Toggle("底部固定弹幕", isOn: $model.danmakuPreferences.showsBottom)
                Toggle("彩色弹幕", isOn: $model.danmakuPreferences.showsColor)
                Toggle("防挡底部字幕", isOn: $model.danmakuPreferences.avoidsSubtitleArea)
                Toggle("密集时允许重叠", isOn: $model.danmakuPreferences.allowOverlap)
                Toggle("短时重复刷屏去重", isOn: $model.danmakuPreferences.deduplicateBurst)
            }

            Section {
                Stepper(
                    value: $model.danmakuPreferences.offsetSeconds,
                    in: DanmakuPreferences.offsetRange,
                    step: 0.5
                ) {
                    let offset = model.danmakuPreferences.offsetSeconds
                    Text("默认时间偏移：\(abs(offset) < 0.05 ? "同步" : String(format: "%+.1f 秒", offset))")
                }
                if abs(model.danmakuPreferences.offsetSeconds) >= 0.05 {
                    Button("恢复默认偏移为 0 秒") {
                        model.danmakuPreferences.offsetSeconds = 0
                    }
                }
            } header: {
                Text("时间轴")
            } footer: {
                Text("作用于新播放线路的默认值（支持 -300 至 +300 秒）；在播放器内调节会按片源线路单独保存。")
            }

            Section {
                ForEach(DanmakuSource.known) { source in
                    let pref = model.danmakuPreferences.sourcePreference(for: source)
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(source.title, isOn: Binding(
                            get: { pref.enabled },
                            set: { model.danmakuPreferences.setSourceEnabled(source, $0) }
                        ))
                        Stepper(
                            value: Binding(
                                get: { pref.offsetSeconds },
                                set: { model.danmakuPreferences.setSourceOffset(source, $0) }
                            ),
                            in: DanmakuPreferences.offsetRange,
                            step: 0.5
                        ) {
                            Text("独立偏移：\(abs(pref.offsetSeconds) < 0.05 ? "同步" : String(format: "%+.1f 秒", pref.offsetSeconds))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("弹弹play 聚合来源")
            } footer: {
                Text("弹弹play 会聚合返回关联站点弹幕，可按来源单独开关或微调时间偏移。")
            }

            Section("屏蔽关键词（\(model.danmakuPreferences.blockedKeywords.count)）") {
                HStack {
                    TextField("", text: $blockedKeywordDraft, prompt: Text("添加屏蔽词"))
                        .labelsHidden()
                        #if os(macOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                        .accessibilityIdentifier("danmaku-blocked-keyword-field")
                    Button("添加") {
                        let word = blockedKeywordDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !word.isEmpty else { return }
                        let exists = model.danmakuPreferences.blockedKeywords.contains {
                            $0.compare(word, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                        }
                        if exists {
                            model.showToast("该词已在屏蔽列表中")
                        } else {
                            model.danmakuPreferences.blockedKeywords.append(word)
                            model.showToast("已添加屏蔽词")
                        }
                        blockedKeywordDraft = ""
                    }
                    .accessibilityIdentifier("danmaku-add-blocked-keyword")
                }
                ForEach(model.danmakuPreferences.blockedKeywords, id: \.self) { kw in
                    #if os(macOS)
                    HStack {
                        Text(kw)
                        Spacer()
                        Button(role: .destructive) {
                            model.danmakuPreferences.blockedKeywords.removeAll { $0 == kw }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("删除屏蔽词")
                        .accessibilityLabel("删除屏蔽词 \(kw)")
                        .accessibilityIdentifier("danmaku-delete-keyword-\(kw)")
                    }
                    .contextMenu {
                        Button("删除", role: .destructive) {
                            model.danmakuPreferences.blockedKeywords.removeAll { $0 == kw }
                        }
                    }
                    #else
                    Text(kw)
                    #endif
                }
                .onDelete { offsets in
                    model.danmakuPreferences.blockedKeywords.remove(atOffsets: offsets)
                }
            }

            Section("正则屏蔽规则（\(model.danmakuPreferences.regexRules.count)）") {
                HStack {
                    TextField("", text: $regexPatternDraft, prompt: Text("输入正则表达式"))
                        .labelsHidden()
                        #if os(macOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                        .accessibilityIdentifier("danmaku-regex-field")
                    Button("添加") {
                        let pat = regexPatternDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !pat.isEmpty else { return }
                        let rule = DanmakuRegexRule(name: pat, pattern: pat)
                        if rule.isValidRegex {
                            model.danmakuPreferences.regexRules.append(rule)
                            regexPatternDraft = ""
                        } else {
                            model.showToast("正则表达式语法无效")
                        }
                    }
                    .accessibilityIdentifier("danmaku-add-regex")
                }
                ForEach(model.danmakuPreferences.regexRules) { rule in
                    #if os(macOS)
                    HStack(spacing: 10) {
                        Text(rule.pattern)
                            .font(.body.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { rule.enabled },
                            set: { enabled in
                                if let idx = model.danmakuPreferences.regexRules.firstIndex(where: { $0.id == rule.id }) {
                                    model.danmakuPreferences.regexRules[idx].enabled = enabled
                                }
                            }
                        ))
                        .labelsHidden()
                        .accessibilityLabel("启用正则规则 \(rule.pattern)")
                        Button(role: .destructive) {
                            model.danmakuPreferences.regexRules.removeAll { $0.id == rule.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("删除正则规则")
                        .accessibilityLabel("删除正则规则 \(rule.pattern)")
                        .accessibilityIdentifier("danmaku-delete-regex-\(rule.id)")
                    }
                    .contextMenu {
                        Button("删除", role: .destructive) {
                            model.danmakuPreferences.regexRules.removeAll { $0.id == rule.id }
                        }
                    }
                    #else
                    Toggle(rule.pattern, isOn: Binding(
                        get: { rule.enabled },
                        set: { enabled in
                            if let idx = model.danmakuPreferences.regexRules.firstIndex(where: { $0.id == rule.id }) {
                                model.danmakuPreferences.regexRules[idx].enabled = enabled
                            }
                        }
                    ))
                    #endif
                }
                .onDelete { offsets in
                    model.danmakuPreferences.regexRules.remove(atOffsets: offsets)
                }
            }

            Section("弹幕缓存") {
                LabeledContent("本地已占用") {
                    HStack(spacing: 10) {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(model.danmakuCacheBytes), countStyle: .file))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        #if os(macOS)
                        Button("清空缓存", role: .destructive) {
                            Task { await model.clearDanmakuCache() }
                        }
                        .controlSize(.small)
                        .disabled(model.danmakuCacheBytes == 0)
                        #endif
                    }
                }
                #if !os(macOS)
                Button("清空弹幕缓存", role: .destructive) {
                    Task { await model.clearDanmakuCache() }
                }
                #endif
            }
        }
        .formStyle(.grouped)
        .modifier(OptionalNavigationTitle(title: showsNavigationTitle ? "弹幕设置" : nil))
        .accessibilityIdentifier("danmaku-settings-root")
        .task {
            await model.refreshDanmakuCacheInfo()
        }
    }
}

// MARK: - Integration & Service Credentials

private struct SettingsFormInputRow: View {
    let title: String
    let prompt: String
    @Binding var text: String
    var isSecure: Bool = false
    var isURL: Bool = false
    var accessibilityID: String? = nil

    var body: some View {
        LabeledContent(title) {
            fieldView
                .labelsHidden()
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(isURL ? .URL : .default)
                .multilineTextAlignment(.trailing)
                #else
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: 320)
                #endif
                .modifier(OptionalAccessibilityID(id: accessibilityID))
        }
    }

    @ViewBuilder
    private var fieldView: some View {
        if isSecure {
            SecureField("", text: $text, prompt: Text(prompt))
        } else {
            TextField("", text: $text, prompt: Text(prompt))
        }
    }
}

private struct OptionalAccessibilityID: ViewModifier {
    let id: String?
    func body(content: Content) -> some View {
        if let id {
            content.accessibilityIdentifier(id)
        } else {
            content
        }
    }
}

struct OptionalNavigationTitle: ViewModifier {
    let title: String?
    func body(content: Content) -> some View {
        if let title {
            content.navigationTitle(title)
        } else {
            content
        }
    }
}

struct SettingsAdvancedDisclosure<Content: View>: View {
    let title: String
    var badge: String? = nil
    @Binding var isExpanded: Bool
    var accessibilityID: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        #if os(macOS)
        Group {
            Button {
                withAnimation(.snappy(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Text(title)
                        .foregroundStyle(.primary)
                    Spacer()
                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(OptionalAccessibilityID(id: accessibilityID))

            if isExpanded {
                content()
            }
        }
        #else
        DisclosureGroup(isExpanded: $isExpanded) {
            content()
        } label: {
            HStack {
                Text(title)
                if let badge, !badge.isEmpty {
                    Spacer()
                    Text(badge)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        #endif
    }
}

struct SharedIntegrationSettingsView: View {
    @Bindable var model: AppModel
    var showsNavigationTitle: Bool = true
    private let initialExpandAdvanced: Bool
    @State private var tmdbDraft = ""
    @State private var tmdbRelayHostDraft = ""
    @State private var tmdbRelayKeyDraft = ""
    @State private var dandanID = ""
    @State private var dandanSecret = ""
    @State private var bangumiNotice: String?
    @State private var tmdbNotice: String?
    @State private var tmdbNoticeIsError = false
    @State private var danmakuNotice: String?
    @State private var danmakuNoticeIsError = false
    @State private var bangumiRootDraft = ""
    @State private var bangumiAdvancedExpanded: Bool
    @State private var tmdbAdvancedExpanded: Bool
    @State private var danmakuAdvancedExpanded: Bool
    @State private var routeTestError: String?
    @State private var isTestingRoute = false
    @State private var routeTestTask: Task<Void, Never>?

    init(model: AppModel, initialExpandAdvanced: Bool = false, showsNavigationTitle: Bool = true) {
        self.model = model
        self.showsNavigationTitle = showsNavigationTitle
        self.initialExpandAdvanced = initialExpandAdvanced
        _bangumiAdvancedExpanded = State(initialValue: initialExpandAdvanced)
        _tmdbAdvancedExpanded = State(initialValue: initialExpandAdvanced)
        _danmakuAdvancedExpanded = State(initialValue: initialExpandAdvanced)
    }

    private var normalizedBangumiRoot: String? {
        BangumiRoute.custom(bangumiRootDraft)?.root
    }

    private var isBangumiRootDraftValid: Bool {
        bangumiRootDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || normalizedBangumiRoot != nil
    }

    private var normalizedTMDBRelayHost: String? {
        TMDBImageRoute.normalizedRelayHost(tmdbRelayHostDraft)
    }

    private var isTMDBRelayHostValid: Bool {
        tmdbRelayHostDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || normalizedTMDBRelayHost != nil
    }

    private var primaryRouteSelection: Binding<BangumiRouteMode> {
        Binding(
            get: { model.bangumiRouteMode },
            set: { newMode in
                cancelRouteTest()
                model.bangumiRouteMode = newMode
                routeTestError = nil
                bangumiNotice = nil
            }
        )
    }

    private var bangumiRouteFooterText: String {
        switch model.bangumiRouteMode {
        case .cloud:
            if model.hasBuiltInBangumiRoot && model.bangumiCustomRoot.isEmpty {
                return "优先通过内置云端加速访问 Bangumi，仅在云端加速异常时自动回退官方直连。"
            }
            if model.effectiveBangumiCustomRoot != nil {
                return "优先通过自建加速根域访问 Bangumi，异常时自动回退官方直连。"
            }
            return "尚未配置云端加速根域，当前直连 bgm.tv 官方地址；可在下方展开填写自建加速根域。"
        case .official:
            return "所有请求均直连 bgm.tv 官方地址，不使用云端加速。"
        }
    }

    private func serviceCheckColor(_ service: ServiceConnectionCheckModel.Service) -> Color {
        switch model.serviceCheckState(service) {
        case .idle, .checking:
            return .secondary
        case .result(let result):
            switch result.category {
            case .passed: return .green
            case .empty: return .orange
            default: return .red
            }
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("路由策略", selection: primaryRouteSelection) {
                    Text("云端加速").tag(BangumiRouteMode.cloud)
                    Text("官方直连").tag(BangumiRouteMode.official)
                }
                .accessibilityIdentifier("bangumi-route-picker")

                LabeledContent("当前线路") {
                    HStack(spacing: 10) {
                        Text(routeLatencyLabel)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .accessibilityIdentifier("bangumi-current-route")

                        Button {
                            startRouteTest()
                        } label: {
                            HStack(spacing: 5) {
                                if isTestingRoute {
                                    ProgressView().controlSize(.small)
                                }
                                Text(isTestingRoute ? "测试中…" : "测试线路")
                            }
                        }
                        #if os(macOS)
                        .controlSize(.small)
                        #endif
                        .disabled(isTestingRoute)
                        .layoutPriority(1)
                        .accessibilityIdentifier("bangumi-route-test")
                    }
                }

                if let routeTestError {
                    Text(routeTestError)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("bangumi-route-error")
                }

                if let bangumiNotice {
                    Text(bangumiNotice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                SettingsAdvancedDisclosure(
                    title: "自定义加速根域",
                    badge: model.bangumiCustomRoot.isEmpty ? nil : "已自定义",
                    isExpanded: $bangumiAdvancedExpanded,
                    accessibilityID: "bangumi-advanced-disclosure"
                ) {
                    SettingsFormInputRow(
                        title: "自建加速根域",
                        prompt: "例如 bgm.example.com",
                        text: $bangumiRootDraft,
                        isURL: true,
                        accessibilityID: "bangumi-root-field"
                    )
                    if !isBangumiRootDraftValid {
                        Text("请输入不含协议、端口和路径的有效域名根，例如 bgm.example.com。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(
                            model.hasBuiltInBangumiRoot
                                ? "需通配映射 api. / next. / lain.；留空恢复内置云端加速。"
                                : "需通配映射 api. / next. / lain.；留空直连官方。"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack {
                        if !model.bangumiCustomRoot.isEmpty {
                            Button(model.hasBuiltInBangumiRoot ? "恢复内置加速" : "清除自建根域") {
                                cancelRouteTest()
                                model.bangumiCustomRoot = ""
                                bangumiRootDraft = ""
                                routeTestError = nil
                                bangumiNotice = model.hasBuiltInBangumiRoot
                                    ? "Bangumi 已恢复内置云端加速"
                                    : "Bangumi 自建加速根域已清除，当前将直连官方"
                                model.showToast(bangumiNotice ?? "")
                            }
                            .accessibilityIdentifier("bangumi-root-reset")
                        }
                        Spacer()
                        Button("保存加速根域") {
                            guard isBangumiRootDraftValid else { return }
                            cancelRouteTest()
                            let trimmed = bangumiRootDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed.isEmpty {
                                model.bangumiCustomRoot = ""
                                bangumiRootDraft = ""
                                bangumiNotice = model.hasBuiltInBangumiRoot
                                    ? "Bangumi 已恢复内置云端加速"
                                    : "Bangumi 自建加速根域已清除，当前将直连官方"
                            } else if let root = normalizedBangumiRoot {
                                model.bangumiCustomRoot = root
                                bangumiRootDraft = root
                                model.bangumiRouteMode = .cloud
                                bangumiNotice = "Bangumi 自建加速根域已保存"
                            }
                            routeTestError = nil
                            model.showToast(bangumiNotice ?? "")
                        }
                        .disabled(!isBangumiRootDraftValid)
                        .accessibilityIdentifier("bangumi-root-save")
                    }
                }
            } header: {
                Text("Bangumi 网络路线")
            } footer: {
                Text(bangumiRouteFooterText)
            }

            Section {
                LabeledContent("配置状态", value: model.serviceConfigurationState(.tmdb).title)
                    .accessibilityIdentifier("tmdb-config-state")
                LabeledContent("图片/接口路线", value: model.tmdbRelaySummary)
                    .accessibilityIdentifier("tmdb-relay-summary")
                Picker("资料语言", selection: Binding(
                    get: { model.tmdbLanguageFollowsSystem ? "system" : model.tmdbLanguage },
                    set: { model.tmdbLanguage = $0 }
                )) {
                    Text("跟随系统（\(TMDBLanguage.fromLocale())）").tag("system")
                    ForEach(TMDBLanguage.options, id: \.code) { opt in
                        Text(opt.title).tag(opt.code)
                    }
                }
                LabeledContent("连接检查") {
                    HStack(spacing: 10) {
                        Text(model.serviceCheckSummary(.tmdb))
                            .foregroundStyle(serviceCheckColor(.tmdb))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Button {
                            tmdbNotice = nil
                            model.startServiceCheck(.tmdb)
                        } label: {
                            HStack(spacing: 5) {
                                if model.serviceChecks.isChecking(.tmdb) {
                                    ProgressView().controlSize(.small)
                                }
                                Text(model.serviceChecks.isChecking(.tmdb) ? "检查中…" : "测试连接")
                            }
                        }
                        #if os(macOS)
                        .controlSize(.small)
                        #endif
                        .disabled(!model.serviceConfigurationState(.tmdb).isConfigured || model.serviceChecks.isChecking(.tmdb))
                        .layoutPriority(1)
                        .accessibilityIdentifier("tmdb-check-button")
                    }
                }
                if let detail = model.serviceCheckDetail(.tmdb) {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let tmdbNotice {
                    Text(tmdbNotice)
                        .font(.footnote)
                        .foregroundStyle(tmdbNoticeIsError ? .orange : .secondary)
                }

                if model.serviceConfigurationState(.tmdb) == .builtIn {
                    SettingsAdvancedDisclosure(
                        title: "高级：自定义凭据与线路覆盖",
                        badge: model.tmdbRelayHost.isEmpty ? nil : "已覆盖线路",
                        isExpanded: $tmdbAdvancedExpanded,
                        accessibilityID: "tmdb-advanced-disclosure"
                    ) {
                        tmdbManualFields
                    }
                } else {
                    tmdbManualFields
                    if model.serviceConfigurationState(.tmdb) == .saved {
                        HStack {
                            Spacer()
                            Button(model.hasBuiltInTMDB ? "清除自定义凭据，恢复内置" : "清除已保存的 TMDB 凭据", role: .destructive) {
                                do {
                                    try model.clearTMDBCredentials()
                                    tmdbDraft = ""
                                    tmdbRelayHostDraft = ""
                                    tmdbRelayKeyDraft = ""
                                    tmdbNoticeIsError = false
                                    tmdbNotice = model.hasBuiltInTMDB ? "TMDB 已恢复内置云端服务" : "TMDB 凭据已清除"
                                    model.showToast(tmdbNotice ?? "")
                                } catch {
                                    tmdbNoticeIsError = true
                                    tmdbNotice = error.localizedDescription
                                    model.showToast(error.localizedDescription)
                                }
                            }
                            .accessibilityIdentifier("tmdb-clear-override-button")
                        }
                    }
                }
            } header: {
                Text("TMDB 图片增强")
            } footer: {
                Text("用于补全高清剧照、厂牌 Logo 与中文简介；不配置仍可正常浏览 Bangumi 条目。")
            }

            Section {
                LabeledContent("配置状态", value: model.serviceConfigurationState(.danmaku).title)
                LabeledContent("连接检查") {
                    HStack(spacing: 10) {
                        Text(model.serviceCheckSummary(.danmaku))
                            .foregroundStyle(serviceCheckColor(.danmaku))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Button {
                            danmakuNotice = nil
                            model.startServiceCheck(.danmaku)
                        } label: {
                            HStack(spacing: 5) {
                                if model.serviceChecks.isChecking(.danmaku) {
                                    ProgressView().controlSize(.small)
                                }
                                Text(model.serviceChecks.isChecking(.danmaku) ? "检查中…" : "测试连接")
                            }
                        }
                        #if os(macOS)
                        .controlSize(.small)
                        #endif
                        .disabled(!model.serviceConfigurationState(.danmaku).isConfigured || model.serviceChecks.isChecking(.danmaku))
                        .layoutPriority(1)
                        .accessibilityIdentifier("danmaku-check-button")
                    }
                }
                if let detail = model.serviceCheckDetail(.danmaku) {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let danmakuNotice {
                    Text(danmakuNotice)
                        .font(.footnote)
                        .foregroundStyle(danmakuNoticeIsError ? .orange : .secondary)
                }

                if model.serviceConfigurationState(.danmaku) == .builtIn {
                    SettingsAdvancedDisclosure(
                        title: "高级：自定义凭据覆盖",
                        isExpanded: $danmakuAdvancedExpanded,
                        accessibilityID: "danmaku-advanced-disclosure"
                    ) {
                        danmakuManualFields
                    }
                } else {
                    danmakuManualFields
                    if model.serviceConfigurationState(.danmaku) == .saved {
                        HStack {
                            Spacer()
                            Button(model.hasBuiltInDanmaku ? "清除自定义凭据，恢复内置" : "清除已保存的弹弹play 凭据", role: .destructive) {
                                do {
                                    try model.clearDanmakuCredentials()
                                    dandanID = ""
                                    dandanSecret = ""
                                    danmakuNoticeIsError = false
                                    danmakuNotice = model.hasBuiltInDanmaku ? "弹弹play 已恢复内置云端服务" : "弹弹play 凭据已清除"
                                    model.showToast(danmakuNotice ?? "")
                                } catch {
                                    danmakuNoticeIsError = true
                                    danmakuNotice = error.localizedDescription
                                    model.showToast(error.localizedDescription)
                                }
                            }
                            .accessibilityIdentifier("danmaku-clear-override-button")
                        }
                    }
                }
            } header: {
                Text("弹弹play 开放弹幕")
            } footer: {
                Text("仅用于拉取与匹配开放弹幕网络，不包含发送弹幕功能。")
            }
        }
        .formStyle(.grouped)
        .modifier(OptionalNavigationTitle(title: showsNavigationTitle ? "服务与凭据" : nil))
        .accessibilityIdentifier("integration-settings-root")
        .onAppear {
            tmdbRelayHostDraft = model.tmdbRelayHost
            bangumiRootDraft = model.bangumiCustomRoot
            if dandanID.isEmpty, !model.serviceCredentials.dandanID.isEmpty {
                dandanID = model.serviceCredentials.dandanID
            }
            if !initialExpandAdvanced {
                bangumiAdvancedExpanded = !model.bangumiCustomRoot.isEmpty
                tmdbAdvancedExpanded = !model.tmdbRelayHost.isEmpty
            }
        }
        .onDisappear {
            cancelRouteTest()
        }
    }

    private func startRouteTest() {
        cancelRouteTest()
        isTestingRoute = true
        routeTestError = nil
        bangumiNotice = nil
        routeTestTask = Task {
            let result = await model.testBangumiRoute()
            guard !Task.isCancelled, !result.stale else { return }
            if !result.succeeded {
                routeTestError = result.summary
            }
            isTestingRoute = false
            routeTestTask = nil
        }
    }

    private func cancelRouteTest() {
        routeTestTask?.cancel()
        routeTestTask = nil
        isTestingRoute = false
    }

    @ViewBuilder
    private var tmdbManualFields: some View {
        SettingsFormInputRow(
            title: "Access Token",
            prompt: "粘贴 TMDB Read Access Token",
            text: $tmdbDraft,
            isSecure: true,
            accessibilityID: "tmdb-token-field"
        )
        HStack {
            Spacer()
            Button("保存 TMDB Token") {
                do {
                    try model.saveTMDBToken(tmdbDraft)
                    tmdbDraft = ""
                    tmdbNoticeIsError = false
                    tmdbNotice = "TMDB Token 已保存"
                    model.showToast(tmdbNotice ?? "")
                } catch {
                    tmdbNoticeIsError = true
                    tmdbNotice = error.localizedDescription
                    model.showToast(error.localizedDescription)
                }
            }
            .disabled(tmdbDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("tmdb-token-save-button")
        }

        SettingsFormInputRow(
            title: "加速域名",
            prompt: "例如 tmdb.example.com",
            text: $tmdbRelayHostDraft,
            isURL: true,
            accessibilityID: "tmdb-relay-host-field"
        )
        if !isTMDBRelayHostValid {
            Text("请输入不含协议和路径的有效域名；留空表示使用默认路线。")
                .font(.caption)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(
                model.hasBuiltInTMDB
                    ? "例如 tmdb.example.com；留空恢复内置云端加速。"
                    : "例如 tmdb.example.com；留空恢复默认路线。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        SettingsFormInputRow(
            title: "加速口令",
            prompt: "可选，留空保持已存",
            text: $tmdbRelayKeyDraft,
            isSecure: true,
            accessibilityID: "tmdb-relay-key-field"
        )
        HStack {
            if !model.tmdbRelayHost.isEmpty {
                Button(model.hasBuiltInTMDB ? "恢复内置加速" : "恢复默认路线") {
                    do {
                        try model.saveTMDBRelay(host: "", accessKey: "")
                        tmdbRelayHostDraft = ""
                        tmdbRelayKeyDraft = ""
                        tmdbNoticeIsError = false
                        tmdbNotice = model.hasBuiltInTMDB ? "TMDB 已恢复内置云端加速" : "TMDB 已恢复默认路线"
                        model.showToast(tmdbNotice ?? "")
                    } catch {
                        tmdbNoticeIsError = true
                        tmdbNotice = error.localizedDescription
                        model.showToast(error.localizedDescription)
                    }
                }
                .accessibilityIdentifier("tmdb-relay-reset-button")
            }
            Spacer()
            Button("保存加速设置") {
                guard isTMDBRelayHostValid else { return }
                do {
                    try model.saveTMDBRelay(host: tmdbRelayHostDraft, accessKey: tmdbRelayKeyDraft)
                    tmdbRelayHostDraft = model.tmdbRelayHost
                    tmdbRelayKeyDraft = ""
                    tmdbNoticeIsError = false
                    tmdbNotice = model.tmdbRelayHost.isEmpty
                        ? (model.hasBuiltInTMDB ? "TMDB 已恢复内置云端加速" : "TMDB 已切换为默认路线")
                        : "TMDB 自建加速已保存"
                    model.showToast(tmdbNotice ?? "")
                } catch {
                    tmdbNoticeIsError = true
                    tmdbNotice = error.localizedDescription
                    model.showToast(error.localizedDescription)
                }
            }
            .accessibilityIdentifier("tmdb-relay-save-button")
            .disabled(!isTMDBRelayHostValid)
        }
    }

    @ViewBuilder
    private var danmakuManualFields: some View {
        SettingsFormInputRow(
            title: "AppId",
            prompt: "输入弹弹play AppId",
            text: $dandanID,
            accessibilityID: "danmaku-appid-field"
        )
        SettingsFormInputRow(
            title: "AppSecret",
            prompt: model.serviceCredentials.hasDanmaku ? "已保存，留空保留" : "输入弹弹play AppSecret",
            text: $dandanSecret,
            isSecure: true,
            accessibilityID: "danmaku-secret-field"
        )
        HStack {
            Spacer()
            Button("保存弹弹play 凭据") {
                do {
                    try model.saveDanmakuCredentials(appID: dandanID, secret: dandanSecret)
                    dandanSecret = ""
                    danmakuNoticeIsError = false
                    danmakuNotice = "弹弹play 凭据已保存"
                    model.showToast(danmakuNotice ?? "")
                } catch {
                    danmakuNoticeIsError = true
                    danmakuNotice = error.localizedDescription
                    model.showToast(error.localizedDescription)
                }
            }
            .disabled(dandanID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                      dandanSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("danmaku-save-button")
        }
    }

    private var routeLatencyLabel: String {
        guard let ms = model.bangumiRouteLatencyMilliseconds else { return model.bangumiRouteLabel }
        return "\(model.bangumiRouteLabel) · \(ms) ms"
    }
}

// MARK: - Storage, Backup & Diagnostics

struct SharedBackupDiagnosticsView: View {
    @Bindable var model: AppModel
    var showsNavigationTitle: Bool = true
    var onOpenPlaybackHistory: (() -> Void)? = nil
    var onOpenOfflinePacks: (() -> Void)? = nil
    @State private var backupJSON = ""
    @State private var diagnosticsText = ""
    @State private var statusNote: String?
    @State private var pendingAction: PendingStorageAction?
    @State private var isWorking = false

    private var offlinePacksSummary: String {
        _ = model.offlinePackRevision
        let count = model.listedOfflinePacks().count
        return count == 0 ? "未安装" : "\(count) 个"
    }

    private enum PendingStorageAction: String, Identifiable {
        case importBackup, clearArtwork, clearCatalog, clearDanmaku
        var id: String { rawValue }
        var title: String {
            switch self {
            case .importBackup: "导入并覆盖本机设置？"
            case .clearArtwork: "清理图片缓存？"
            case .clearCatalog: "清理条目缓存？"
            case .clearDanmaku: "清理弹幕缓存？"
            }
        }
        var message: String {
            switch self {
            case .importBackup:
                "会用备份内容覆盖本机设置与播放历史；建议先导出当前备份。账号凭据、密钥与离线视频不包含在备份中。"
            case .clearArtwork:
                "只删除本机图片缓存，下次浏览会重新下载；不影响播放记录和离线包。"
            case .clearCatalog:
                "只删除本机目录快照，下一次进入会重新请求；不影响收藏和播放记录。"
            case .clearDanmaku:
                "只删除本机弹幕缓存，播放时会重新请求；不影响播放记录。"
            }
        }
        var confirmTitle: String {
            switch self {
            case .importBackup: "导入还原"
            case .clearArtwork, .clearCatalog, .clearDanmaku: "清理"
            }
        }
    }

    var body: some View {
        Form {
            if onOpenPlaybackHistory != nil || onOpenOfflinePacks != nil {
                Section("本机记录") {
                    if let onOpenPlaybackHistory {
                        LabeledContent("播放历史") {
                            HStack(spacing: 10) {
                                Text(model.settingsHistoryValue)
                                    .foregroundStyle(.secondary)
                                Button("在主窗口打开") {
                                    onOpenPlaybackHistory()
                                }
                                .controlSize(.small)
                                .accessibilityIdentifier("settings-history")
                            }
                        }
                    }
                    if let onOpenOfflinePacks {
                        LabeledContent("离线缓存") {
                            HStack(spacing: 10) {
                                Text(offlinePacksSummary)
                                    .foregroundStyle(.secondary)
                                Button("在主窗口打开") {
                                    onOpenOfflinePacks()
                                }
                                .controlSize(.small)
                                .accessibilityIdentifier("settings-offline")
                            }
                        }
                    }
                }
            }

            Section("缓存占用") {
                #if os(macOS)
                LabeledContent("图片缓存") {
                    HStack(spacing: 10) {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(model.artworkCacheBytes), countStyle: .file))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Button("清理") { pendingAction = .clearArtwork }
                            .controlSize(.small)
                            .disabled(isWorking)
                    }
                }
                LabeledContent("目录快照") {
                    HStack(spacing: 10) {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(model.catalogCacheBytes), countStyle: .file))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Button("清理") { pendingAction = .clearCatalog }
                            .controlSize(.small)
                            .disabled(isWorking)
                    }
                }
                LabeledContent("弹幕缓存") {
                    HStack(spacing: 10) {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(model.danmakuCacheBytes), countStyle: .file))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Button("清理") { pendingAction = .clearDanmaku }
                            .controlSize(.small)
                            .disabled(isWorking)
                    }
                }
                #else
                LabeledContent(
                    "图片缓存",
                    value: ByteCountFormatter.string(fromByteCount: Int64(model.artworkCacheBytes), countStyle: .file)
                )
                LabeledContent(
                    "目录快照",
                    value: ByteCountFormatter.string(fromByteCount: Int64(model.catalogCacheBytes), countStyle: .file)
                )
                LabeledContent(
                    "弹幕缓存",
                    value: ByteCountFormatter.string(fromByteCount: Int64(model.danmakuCacheBytes), countStyle: .file)
                )
                #endif
                Picker("图片缓存上限", selection: $model.artworkBudgetMB) {
                    ForEach(ArtworkCacheBudget.allowedMegabytes, id: \.self) { mb in
                        Text("\(mb) MB").tag(mb)
                    }
                }
                .onChange(of: model.artworkBudgetMB) { _, val in
                    Task { await model.setArtworkBudget(val) }
                }
                #if !os(macOS)
                Button("清理图片缓存") { pendingAction = .clearArtwork }
                    .disabled(isWorking)
                Button("清理条目缓存") { pendingAction = .clearCatalog }
                    .disabled(isWorking)
                Button("清理弹幕缓存") { pendingAction = .clearDanmaku }
                    .disabled(isWorking)
                #endif
            }

            Section {
                HStack {
                    Button("生成并复制备份") {
                        do {
                            let data = try model.exportFullBackupData()
                            let text = String(decoding: data, as: UTF8.self)
                            backupJSON = text
                            copyToClipboard(text)
                            statusNote = "已生成完整备份并复制到剪贴板"
                        } catch {
                            statusNote = error.localizedDescription
                        }
                    }
                    Spacer()
                    Button("导入还原") {
                        pendingAction = .importBackup
                    }
                    .disabled(isWorking || backupJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                TextField("", text: $backupJSON, prompt: Text("粘贴备份 JSON 用于还原"), axis: .vertical)
                    .labelsHidden()
                    #if os(macOS)
                    .textFieldStyle(.roundedBorder)
                    #endif
                    .lineLimit(3...6)
            } header: {
                Text("设置与数据备份（v2 JSON）")
            } footer: {
                Text("备份包含设置与播放历史；不包含 Bangumi 登录凭据、TMDB/弹弹play 密钥、同步口令或离线视频文件。")
            }

            Section("诊断日志（已脱敏）") {
                HStack {
                    Button("复制日志") {
                        diagnosticsText = model.exportDiagnosticsText()
                        copyToClipboard(diagnosticsText)
                        statusNote = "已复制诊断日志"
                    }
                    Spacer()
                    Button("清空", role: .destructive) {
                        model.clearDiagnostics()
                        diagnosticsText = model.exportDiagnosticsText()
                    }
                }
                if !diagnosticsText.isEmpty {
                    Text(diagnosticsText)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(12)
                }
            }

            if let statusNote {
                Section {
                    Text(statusNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .modifier(OptionalNavigationTitle(title: showsNavigationTitle ? "备份、缓存与诊断" : nil))
        .accessibilityIdentifier("storage-settings-root")
        .task {
            await model.inspectCache()
            await model.refreshDanmakuCacheInfo()
            diagnosticsText = model.exportDiagnosticsText()
        }
        .confirmationDialog(
            pendingAction?.title ?? "",
            isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let action = pendingAction {
                Button(action.confirmTitle, role: .destructive) {
                    let action = action
                    pendingAction = nil
                    Task { await perform(action) }
                }
            }
            Button("取消", role: .cancel) { pendingAction = nil }
        } message: {
            Text(pendingAction?.message ?? "")
        }
    }

    private func perform(_ action: PendingStorageAction) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        switch action {
        case .importBackup:
            do {
                try model.importFullBackupData(Data(backupJSON.utf8))
                await model.setArtworkBudget(model.artworkBudgetMB)
                statusNote = "已成功导入备份"
                model.showToast("已成功导入备份")
            } catch {
                statusNote = error.localizedDescription
                model.showToast(error.localizedDescription)
            }
        case .clearArtwork:
            await model.clearArtworkCache()
            statusNote = "已清理图片缓存"
        case .clearCatalog:
            await model.clearCatalogCache()
            statusNote = "已清理条目缓存"
        case .clearDanmaku:
            await model.clearDanmakuCache()
            statusNote = "已清理弹幕缓存"
        }
        await model.inspectCache()
    }

    private func copyToClipboard(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

// MARK: - Licenses

struct SharedLicensesView: View {
    private struct LicenseEntry: Identifiable {
        let id = UUID()
        let name: String
        let license: String
        let url: String
        let note: String
    }

    private let entries: [LicenseEntry] = [
        .init(name: "SwiftSoup", license: "MIT", url: "https://github.com/scinfu/SwiftSoup",
              note: "HTML/CSS 解析，用于网页片源规则。"),
        .init(name: "bangumi-data", license: "CC BY 4.0", url: "https://github.com/bangumi-data/bangumi-data",
              note: "放送时刻、作品元数据与目录搜索别名。"),
        .init(name: "bgmlist", license: "CC BY 4.0", url: "https://bgmlist.com",
              note: "每季放送时刻表。"),
        .init(name: "Bangumi", license: "条目数据按站点条款", url: "https://bgm.tv",
              note: "条目、章节与收藏基准。"),
        .init(name: "TMDB", license: "TMDB API Terms", url: "https://www.themoviedb.org",
              note: "可选图片增强；This product uses the TMDB API but is not endorsed or certified by TMDB."),
        .init(name: "弹弹play", license: "开放弹幕网络条款", url: "https://www.dandanplay.com",
              note: "弹幕拉取与匹配。"),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.name).font(.body.weight(.medium))
                            Spacer()
                            Text(entry.license).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(entry.note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let url = URL(string: entry.url) {
                            Link(entry.url, destination: url)
                                .font(.caption)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("第三方组件与数据")
            } footer: {
                Text("完整许可见仓库根目录 NOTICE.md。这里不包含任何账号凭据或密钥。")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("开源许可")
        .accessibilityIdentifier("licenses-root")
    }
}

// MARK: - Notifications (iOS only)

#if os(iOS)
struct SharedNotificationSettingsView: View {
    @Bindable var model: AppModel
    @State private var authorization = UNAuthorizationStatus.notDetermined
    @State private var isRequesting = false
    @State private var note: String?

    private var statusText: String {
        switch authorization {
        case .authorized, .provisional, .ephemeral: "已允许"
        case .denied: "已拒绝"
        case .notDetermined: "未决定"
        @unknown default: "未知"
        }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("通知权限", value: statusText)
                    .accessibilityIdentifier("notification-status")
                switch authorization {
                case .denied:
                    Text("系统已拒绝通知。开播提醒不会送达，按钮也不会显示为已开启。")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    Button("打开系统设置") { openSystemSettings() }
                        .accessibilityIdentifier("notification-open-settings")
                case .notDetermined:
                    Button(isRequesting ? "正在请求…" : "请求通知权限") {
                        Task { await requestPermission() }
                    }
                    .disabled(isRequesting)
                    .accessibilityIdentifier("notification-request")
                default:
                    Text("开播提醒会在放送前按北京时间每周自动送达。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("通知权限")
            } footer: {
                Text("开播提醒只影响本机通知，不写入 Bangumi 收藏。")
            }

            Section("开播提醒") {
                LabeledContent("已开启提醒", value: model.settingsReminderValue)
                Text("在「放送」页或条目详情点击铃铛开启/关闭。开关提醒不会改变 Bangumi 追番状态。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if model.airingRemindersAuthorized && model.activeAiringReminderCount > 0 {
                    Button("关闭全部开播提醒", role: .destructive) {
                        model.disableAllAiringReminders()
                        note = "已关闭全部开播提醒"
                        Task { await AiringReminderScheduler.shared.cancelAllAiringReminders() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("提醒与通知")
        .accessibilityIdentifier("notification-settings-root")
        .task { await refresh() }
    }

    private func refresh() async {
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        switch authorization {
        case .authorized, .provisional, .ephemeral: model.airingRemindersAuthorized = true
        case .denied, .notDetermined: model.airingRemindersAuthorized = false
        @unknown default: break
        }
    }

    private func requestPermission() async {
        isRequesting = true
        defer { isRequesting = false }
        let granted = await AiringReminderScheduler.shared.requestAuthorizationIfNeeded()
        note = granted ? "通知权限已开启" : "通知权限未开启，请到系统设置允许 Doki 通知"
        await refresh()
        if granted {
            await AiringReminderScheduler.shared.refresh(from: model)
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}
#endif

@MainActor
struct SharedAudioEnhancementSettingsRows: View {
    @Bindable private var audioStore = AudioEnhancementStore.shared

    var body: some View {
        Picker("音频增强模式", selection: $audioStore.mode) {
            ForEach(AudioEnhancementMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .accessibilityIdentifier("audio-enhance-mode-picker")

        Text(audioStore.mode.subtitle)
            .font(.caption)
            .foregroundStyle(.secondary)

        Picker("Apple 空间音频", selection: $audioStore.spatialization) {
            ForEach(AudioSpatializationPreference.allCases) { pref in
                Text(pref.title).tag(pref)
            }
        }
        .accessibilityIdentifier("audio-spatialization-picker")

        Toggle("响度均衡（EBU R128）", isOn: $audioStore.autoLoudnessNormalization)
            .accessibilityIdentifier("audio-loudness-toggle")

        Toggle("杜比全景声 / 多声道原生直通保护", isOn: $audioStore.protectMultichannelPassthrough)
            .accessibilityIdentifier("audio-protect-multichannel-toggle")

        #if os(macOS)
        LabeledContent("音量额外增益") {
            HStack(spacing: 10) {
                Slider(value: $audioStore.gain, in: 1.0...2.0, step: 0.1)
                    .labelsHidden()
                    .frame(width: 220)
                    .accessibilityIdentifier("audio-enhance-gain-slider")
                Text(String(format: "%.2g×", audioStore.gain))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 46, alignment: .trailing)
            }
        }
        #else
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("音量额外增益")
                Spacer()
                Text(String(format: "%.2g×", audioStore.gain))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $audioStore.gain, in: 1.0...2.0, step: 0.1)
                .accessibilityIdentifier("audio-enhance-gain-slider")
        }
        #endif
    }
}
