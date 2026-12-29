import SwiftUI
import UIKit
import DokiCore
import DokiDanmaku
import DokiPlayback
import DokiUI
import DokiAppCore
import DokiVideoEnhance

/// Playback, Proxy, Ad-Filtering, Skip, Speed, and Auto-Next settings (#4–#9).
struct PlaybackPreferencesSettingsView: View {
    @Bindable var model: AppModel
    @State private var enhanceStore = VideoEnhancementStore.shared
    @State private var audioStore = AudioEnhancementStore.shared

    private var skipOptions: [SettingsChoice<Int>] {
        [SettingsChoice(title: "关闭", detail: "无区间时禁用手动快进入口", value: 0)]
            + [30, 60, 85, 90, 120].map {
                SettingsChoice(title: "\($0) 秒", detail: $0 == 85 ? "动画常见 OP/ED 时长" : nil, value: $0)
            }
    }

    private var introSkipModeOptions: [SettingsChoice<IntroSkipMode>] {
        IntroSkipMode.allCases.map {
            SettingsChoice(title: $0.title, detail: $0.detail, value: $0)
        }
    }

    private var outroSkipModeOptions: [SettingsChoice<OutroSkipMode>] {
        OutroSkipMode.allCases.map {
            SettingsChoice(title: $0.title, detail: $0.detail, value: $0)
        }
    }

    private var defaultSpeedOptions: [SettingsChoice<Double>] {
        [0.5, 0.75, 1.0, 1.25, 1.5, 2.0].map {
            SettingsChoice(title: String(format: "%.2gx", $0), value: $0)
        }
    }

    private var holdSpeedOptions: [SettingsChoice<Double>] {
        [1.5, 2.0].map {
            SettingsChoice(title: String(format: "%.2gx", $0), value: $0)
        }
    }

    private var adFilterOptions: [SettingsChoice<HLSAdFilteringMode>] {
        HLSAdFilteringMode.allCases.map {
            SettingsChoice(
                title: $0.title,
                detail: $0 == .smart ? "检测时间轴跳变与 PTS 异常片段，最小误杀" : ($0 == .all ? "过滤全部 HLS 切片断层（慎用）" : "原始播放清单直通"),
                value: $0
            )
        }
    }

    private var enhancePresetOptions: [SettingsChoice<VideoEnhancementPreset>] {
        VideoEnhancementPreset.allCases.map {
            SettingsChoice(title: $0.title, detail: $0.subtitle, value: $0)
        }
    }

    private var debandStrengthOptions: [SettingsChoice<DebandStrength>] {
        DebandStrength.allCases.map {
            SettingsChoice(title: $0.title, detail: $0.subtitle, value: $0)
        }
    }

    private var colorStyleOptions: [SettingsChoice<VideoColorStyle>] {
        VideoColorStyle.allCases.map {
            SettingsChoice(title: $0.title, detail: $0.subtitle, value: $0)
        }
    }

    private var hdrStrengthOptions: [SettingsChoice<HDRStrength>] {
        HDRStrength.allCases.map {
            SettingsChoice(title: "\($0.title) · ~\( $0.peakNits ) nits", value: $0)
        }
    }

    private var audioModeOptions: [SettingsChoice<AudioEnhancementMode>] {
        AudioEnhancementMode.allCases.map {
            SettingsChoice(title: $0.title, detail: $0.subtitle, value: $0)
        }
    }

    private var audioSpatializationOptions: [SettingsChoice<AudioSpatializationPreference>] {
        AudioSpatializationPreference.allCases.map {
            SettingsChoice(title: $0.title, detail: $0.subtitle, value: $0)
        }
    }

    private var audioGainOptions: [SettingsChoice<Double>] {
        [1.0, 1.2, 1.4, 1.6, 1.8, 2.0].map {
            SettingsChoice(title: String(format: "%.1fx", $0), value: $0)
        }
    }

    var body: some View {
        SettingsPage(
            title: "播放与代理",
            subtitle: "快进、跳片头、帧率匹配、HLS 去广告与 MP4 并发分片。",
            footnote: "自动连播仅在手动开启后生效；默认尊重本集结束状态。"
        ) {
            SettingsPanel {
                SettingsGroup(title: "跳过片头与片尾") {
                    SettingsChoiceLink(
                        title: "片头跳过模式",
                        valueText: model.playbackPreferences.introSkipMode.title,
                        options: introSkipModeOptions,
                        selection: $model.playbackPreferences.introSkipMode
                    )
                    SettingsChoiceLink(
                        title: "片尾跳过模式",
                        valueText: model.playbackPreferences.outroSkipMode.title,
                        options: outroSkipModeOptions,
                        selection: $model.playbackPreferences.outroSkipMode
                    )
                    SettingsToggleRow(
                        title: "社区时间轴（TheIntroDB / AniSkip）",
                        isOn: $model.playbackPreferences.smartSkipCommunityEnabled
                    )
                    SettingsToggleRow(
                        title: "弹幕规则识别与彩蛋保护",
                        isOn: $model.playbackPreferences.smartSkipDanmakuEnabled
                    )
                    SettingsDestinationRow(
                        title: "无区间时手动快进步长",
                        value: model.playbackPreferences.opEdSkipSeconds == 0
                            ? "关闭" : "\(model.playbackPreferences.opEdSkipSeconds) 秒"
                    ) {
                        TVSkipDurationSettingsPage(
                            seconds: $model.playbackPreferences.opEdSkipSeconds,
                            presets: skipOptions
                        )
                    }
                }

                SettingsGroup(title: "操控与连播") {
                    SettingsToggleRow(
                        title: "记住上次播放速度",
                        isOn: $model.playbackPreferences.rememberPlaybackSpeed
                    )
                    SettingsChoiceLink(
                        title: "默认播放速度",
                        valueText: String(format: "%.2gx", model.playbackPreferences.defaultPlaybackSpeed),
                        options: defaultSpeedOptions,
                        selection: $model.playbackPreferences.defaultPlaybackSpeed
                    )
                    .disabled(!model.playbackPreferences.rememberPlaybackSpeed)
                    SettingsChoiceLink(
                        title: "长按右方向键快进倍速",
                        valueText: String(format: "%.2gx", model.playbackPreferences.holdFastForwardSpeed),
                        options: holdSpeedOptions,
                        selection: $model.playbackPreferences.holdFastForwardSpeed
                    )
                    SettingsToggleRow(
                        title: "匹配内容帧率与动态范围",
                        isOn: $model.playbackPreferences.matchContentFrameRate
                    )
                    SettingsToggleRow(
                        title: "仅匹配 HDR 动态范围（不切刷新率）",
                        isOn: $model.playbackPreferences.matchDynamicRangeHDROnly
                    )
                    SettingsToggleRow(
                        title: "播完 5 秒后自动连播下一集",
                        isOn: $model.playbackPreferences.autoPlayNext
                    )
                }

                SettingsGroup(title: "本机画质增强（清晰度 / 杜比视界 8.4 / 调色）") {
                    SettingsChoiceLink(
                        title: "默认清晰度档位（仅本机生效）",
                        valueText: enhanceStore.preset.title,
                        options: enhancePresetOptions,
                        selection: $enhanceStore.preset
                    )
                    SettingsChoiceLink(
                        title: "动漫去色带（Deband）",
                        valueText: enhanceStore.debandStrength.title,
                        options: debandStrengthOptions,
                        selection: $enhanceStore.debandStrength
                    )
                    SettingsChoiceLink(
                        title: "色彩风格",
                        valueText: enhanceStore.colorStyle.title,
                        options: colorStyleOptions,
                        selection: $enhanceStore.colorStyle
                    )
                    SettingsToggleRow(
                        title: "HDR 高光增强（BT.2020 HLG / DV 8.4）",
                        isOn: $enhanceStore.sdrToHDR
                    )
                    if enhanceStore.sdrToHDR {
                        SettingsChoiceLink(
                            title: "HDR 提亮强度",
                            valueText: "\(enhanceStore.hdrStrength.title) · ~\(enhanceStore.hdrStrength.peakNits) nits",
                            options: hdrStrengthOptions,
                            selection: $enhanceStore.hdrStrength
                        )
                        SettingsToggleRow(
                            title: "杜比视界 8.4 逐帧动态元数据",
                            isOn: $enhanceStore.hdrDynamicMetadataEnabled
                        )
                    }
                    SettingsToggleRow(
                        title: "边缘抗振铃 / 去白边（De-Halo）",
                        isOn: $enhanceStore.antiRingingEnabled
                    )
                    SettingsToggleRow(
                        title: "自动裁切影院黑边",
                        isOn: $enhanceStore.autoCropLetterbox
                    )
                    SettingsToggleRow(
                        title: "原片已为 4K 时自动直出",
                        isOn: $enhanceStore.skipWhenUnneeded
                    )
                    SettingsToggleRow(
                        title: "自动温控与掉帧降档",
                        isOn: $enhanceStore.autoThermalProtection
                    )
                }

                SettingsGroup(title: "本机音频增强（空间音频 / 杜比直通 / 响度均衡）") {
                    SettingsChoiceLink(
                        title: "音频增强模式",
                        valueText: audioStore.mode.title,
                        options: audioModeOptions,
                        selection: $audioStore.mode
                    )
                    SettingsChoiceLink(
                        title: "Apple 空间音频策略",
                        valueText: audioStore.spatialization.compactTitle,
                        options: audioSpatializationOptions,
                        selection: $audioStore.spatialization
                    )
                    SettingsToggleRow(
                        title: "响度均衡（EBU R128）",
                        isOn: $audioStore.autoLoudnessNormalization
                    )
                    SettingsToggleRow(
                        title: "杜比全景声 / 多声道原生直通保护",
                        isOn: $audioStore.protectMultichannelPassthrough
                    )
                    SettingsChoiceLink(
                        title: "额外软件增益（带软限幅防爆音）",
                        valueText: String(format: "%.1fx", audioStore.gain),
                        options: audioGainOptions,
                        selection: $audioStore.gain
                    )
                }

                SettingsGroup(title: "本地媒体代理与加速") {
                    SettingsChoiceLink(
                        title: "HLS 插播广告过滤",
                        valueText: model.playbackPreferences.hlsAdFilteringMode.title,
                        options: adFilterOptions,
                        selection: $model.playbackPreferences.hlsAdFilteringMode
                    )
                    SettingsToggleRow(
                        title: "MP4 多段并发 Range 加速（≥4 MB）",
                        isOn: $model.playbackPreferences.parallelRangeMP4
                    )
                }
            }
        }
    }
}

private struct TVSkipDurationSettingsPage: View {
    @Binding var seconds: Int
    let presets: [SettingsChoice<Int>]

    var body: some View {
        SettingsPage(
            title: "无区间时手动快进步长",
            subtitle: seconds == 0 ? "当前：已关闭（可按 1 秒微调或选择预设）" : "当前：\(seconds) 秒（支持 1 秒精确调节）"
        ) {
            SettingsPanel {
                SettingsGroup(title: "精确微调（步长 1 秒）") {
                    SettingsActionRow(title: "增加 1 秒 (+1s)", symbol: "plus") {
                        seconds = min(180, seconds + 1)
                    }
                    SettingsActionRow(title: "减少 1 秒 (-1s)", symbol: "minus", enabled: seconds > 0) {
                        seconds = max(0, seconds - 1)
                    }
                    SettingsActionRow(title: "增加 5 秒 (+5s)", symbol: "goforward.5") {
                        seconds = min(180, seconds + 5)
                    }
                    SettingsActionRow(title: "减少 5 秒 (-5s)", symbol: "gobackward.5", enabled: seconds > 0) {
                        seconds = max(0, seconds - 5)
                    }
                }

                SettingsGroup(title: "常用预设") {
                    ForEach(presets) { option in
                        SettingsChoiceRowButton(
                            title: option.title,
                            detail: option.detail,
                            selected: seconds == option.value
                        ) {
                            seconds = option.value
                        }
                    }
                }
            }
        }
    }
}

/// LAN Web Remote & Phone QR input (#32, #23) + Full JSON Backup v2 (#33).
struct LANWebRemoteSettingsView: View {
    @Bindable var model: AppModel
    @State private var importText = ""
    @State private var exportPreview = ""
    @State private var error: String?

    var body: some View {
        SettingsPage(
            title: "手机助手与备份",
            subtitle: "同一 Wi-Fi 下用手机扫码打开网页，即可推送搜索、输入令牌、导入规则与下载完整备份。",
            footnote: "服务只监听当前局域网且带有本次随机配对令牌。"
        ) {
            SettingsPanel {
                SettingsGroup(title: "局域网网页遥控 / 扫码输入") {
                    if let urlString = model.webRemoteURLString, model.webRemoteServerRunning {
                        VStack(alignment: .leading, spacing: 18) {
                            HStack(spacing: 24) {
                                if let qr = LocalWebRemoteServer.qrCodeImage(for: urlString) {
                                    Image(uiImage: qr)
                                        .interpolation(.none)
                                        .resizable()
                                        .frame(width: 180, height: 180)
                                        .padding(10)
                                        .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
                                }
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("手机浏览器打开：")
                                        .font(.headline)
                                    Text(urlString)
                                        .font(.system(size: 18, design: .monospaced))
                                        .foregroundStyle(DokiTheme.accent)
                                    Text("可直接在手机上发送搜索词、粘贴 Bangumi / TMDB / 弹弹play 密钥、上传片源规则与弹幕正则，或下载完整备份与诊断日志。")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 8)
                        }
                        SettingsActionRow(title: "停止局域网助手") {
                            LocalWebRemoteServer.shared.stop(model: model)
                        }
                    } else {
                        SettingsActionRow(title: "启动手机网页助手并生成二维码") {
                            LocalWebRemoteServer.shared.start(model: model)
                        }
                    }
                }

                SettingsGroup(title: "本机完整备份 / 恢复（v2）") {
                    SettingsActionRow(title: "生成最新配置与进度备份摘要") {
                        do {
                            let data = try model.exportFullBackupData()
                            exportPreview = "已生成 \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)) 备份（可通过上方手机助手网页下载 doki-backup.json）"
                            error = nil
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                    if !exportPreview.isEmpty {
                        SettingsNote(exportPreview)
                    }
                    SettingsField(
                        title: "粘贴备份 JSON",
                        placeholder: "{ \"version\": 2, ... }",
                        text: $importText,
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    SettingsActionRow(
                        title: "从粘贴的 JSON 恢复设置与进度",
                        enabled: !importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        do {
                            try model.importFullBackupData(Data(importText.utf8))
                            importText = ""
                            error = nil
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                    if let error {
                        SettingsNote(error, isWarning: true)
                    }
                }
            }
        }
        .onAppear {
            if !model.webRemoteServerRunning {
                LocalWebRemoteServer.shared.start(model: model)
            }
        }
    }
}

/// Danmaku Regex Rules Editor + Test Preview (#16).
struct DanmakuRegexRulesSettingsView: View {
    @Bindable var model: AppModel
    @State private var pattern = ""
    @State private var note = ""
    @State private var sampleText = ""
    @State private var error: String?

    var body: some View {
        SettingsPage(
            title: "正则过滤规则",
            subtitle: "匹配命中的弹幕会被直接隐藏；也可通过「手机助手」批量导入 JSON 规则。"
        ) {
            SettingsPanel {
                SettingsGroup(title: "新增规则") {
                    SettingsField(
                        title: "正则表达式",
                        placeholder: "例如：(?i)剧透|广告|http",
                        text: $pattern,
                        autocapitalization: .none,
                        disableAutocorrection: true
                    )
                    SettingsField(
                        title: "备注（可选）",
                        placeholder: "规则说明",
                        text: $note
                    )
                    SettingsField(
                        title: "测试文本（可选）",
                        placeholder: "输入一条样例弹幕验证是否命中",
                        text: $sampleText
                    )
                    if let testMatchStatus {
                        SettingsNote(testMatchStatus)
                    }
                    if let error {
                        SettingsNote(error, isWarning: true)
                    }
                    SettingsActionRow(
                        title: "添加正则规则",
                        enabled: !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        addRule()
                    }
                }

                SettingsGroup(title: "已有规则（\(model.danmakuPreferences.regexRules.count)）") {
                    if model.danmakuPreferences.regexRules.isEmpty {
                        SettingsNote("暂无正则屏蔽规则。")
                    } else {
                        ForEach(model.danmakuPreferences.regexRules) { rule in
                            SettingsActionRow(
                                title: rule.pattern,
                                detail: (rule.name.isEmpty ? "正则规则" : rule.name) + " · " + (rule.enabled ? "已启用（点按停用）" : "已停用（点按启用）")
                            ) {
                                toggleRule(id: rule.id)
                            }
                            SettingsActionRow(
                                title: "删除规则：\(rule.pattern)",
                                destructive: true
                            ) {
                                model.danmakuPreferences.regexRules.removeAll { $0.id == rule.id }
                            }
                        }
                    }
                }
            }
        }
    }

    private var testMatchStatus: String? {
        let p = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !sampleText.isEmpty else { return nil }
        guard let regex = try? NSRegularExpression(pattern: p) else {
            return "正则语法无效"
        }
        let hit = regex.firstMatch(in: sampleText, range: NSRange(sampleText.startIndex..., in: sampleText)) != nil
        return hit ? "测试结果：命中（将被隐藏）" : "测试结果：未命中"
    }

    private func addRule() {
        let p = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule = DanmakuRegexRule(name: note.trimmingCharacters(in: .whitespacesAndNewlines), pattern: p)
        guard rule.isValidRegex else {
            error = "正则表达式语法无效，请检查括号或转义。"
            return
        }
        model.danmakuPreferences.regexRules.append(rule)
        pattern = ""
        note = ""
        error = nil
        model.showToast("已添加弹幕正则规则")
    }

    private func toggleRule(id: String) {
        guard let idx = model.danmakuPreferences.regexRules.firstIndex(where: { $0.id == id }) else { return }
        model.danmakuPreferences.regexRules[idx].enabled.toggle()
    }
}

/// Playback & Source Diagnostics Timeline Viewer (#35).
struct PlaybackDiagnosticsSettingsView: View {
    @Bindable var model: AppModel
    @State private var filterErrorsOnly = false

    private var visibleEvents: [PlaybackDiagnosticEvent] {
        let reversed = Array(model.playbackDiagnostics.reversed())
        return filterErrorsOnly ? reversed.filter { $0.stage.hasSuffix(":error") || $0.stalls > 0 } : reversed
    }

    var body: some View {
        SettingsPage(
            title: "播放诊断时间线",
            subtitle: "记录找源、探针采样、403 自动恢复、短片重选与媒体过滤状态。"
        ) {
            SettingsPanel {
                SettingsGroup {
                    SettingsToggleRow(title: "仅显示异常与重试事件", isOn: $filterErrorsOnly)
                    SettingsActionRow(title: "清空诊断记录") {
                        model.clearDiagnostics()
                        model.showToast("已清空诊断时间线")
                    }
                }

                SettingsGroup(title: "最近事件（\(visibleEvents.count)）") {
                    if visibleEvents.isEmpty {
                        SettingsNote("暂无记录；开始播放视频或切换片源后会自动采集事件。")
                    } else {
                        ForEach(visibleEvents.prefix(40)) { event in
                            let cleanStage = event.stage.replacingOccurrences(of: ":error", with: "")
                            let src = event.sourceName.isEmpty ? "" : "[\(event.sourceName)] "
                            SettingsValueRow(
                                title: "\(cleanStage) · \(src)\(event.detail)",
                                value: event.timestamp.formatted(date: .omitted, time: .shortened),
                                isWarning: event.stage.hasSuffix(":error") || event.stalls > 0
                            )
                        }
                    }
                }
            }
        }
    }
}
