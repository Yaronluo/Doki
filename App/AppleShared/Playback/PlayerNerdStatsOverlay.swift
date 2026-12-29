#if os(macOS) || os(iOS)
import SwiftUI
import DokiAppCore
import DokiPlayback
import DokiVideoEnhance

/// Compact, zero-hit-test professional audio/video diagnostics HUD ("Nerd Stats")
/// for macOS (`⌘I` / More menu) and iOS (More menu).
/// Renders real detected dynamic range (Dolby Vision / HDR10 / HLG / 10-bit SDR),
/// Dolby Atmos & Spatial Audio status, active Metal/AppleML/MetalFX engine, GPU ms,
/// EDR headroom, and transport/drop-frame counters.
struct PlayerNerdStatsOverlay: View {
    let playerModel: PlayerViewModel
    let enhanceStore: VideoEnhancementStore
    let audioStore: AudioEnhancementStore
    let sourceName: String
    var reduceTransparency: Bool = false

    private struct StatRow: Identifiable {
        let id: String
        let label: String
        let value: String
        let highlight: Color?
    }

    var body: some View {
        let rows = buildRows()
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.cyan)
                Text("专业影音仪表盘")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer(minLength: 8)
                if let gpuMs = enhanceStore.telemetry.gpuMilliseconds, enhanceStore.runtimeDecision.isActive {
                    Text(String(format: "%.1f ms", gpuMs))
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(gpuMs <= 16.0 ? .green : (gpuMs <= 32.0 ? .yellow : .orange))
                }
            }
            .padding(.bottom, 2)

            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.label)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.58))
                        .frame(width: 52, alignment: .leading)
                    Text(row.value)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(row.highlight ?? .white.opacity(0.94))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: 360, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(reduceTransparency ? Color.black.opacity(0.86) : Color.black.opacity(0.68))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                )
        }
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player-nerd-stats-overlay")
    }

    private func buildRows() -> [StatRow] {
        let tel = enhanceStore.telemetry
        let decision = enhanceStore.runtimeDecision

        // 1. Video stream spec
        let hdrLabel = playerModel.videoHDRFormatBadge ?? tel.sourceFormat.badgeTitle
        let videoParts = [
            playerModel.videoResolutionText ?? (tel.sourceSize.width > 0 ? "\(Int(tel.sourceSize.width))×\(Int(tel.sourceSize.height))" : nil),
            playerModel.videoCodec,
            playerModel.videoFPS.map { String(format: "%.2g fps", $0) },
            hdrLabel,
            playerModel.videoColorSpaceLabel,
            playerModel.videoBitrateText,
        ].compactMap { $0 }.filter { !$0.isEmpty }
        let videoHighlight: Color? = (hdrLabel.contains("Dolby") || hdrLabel.contains("HDR"))
            ? Color.yellow
            : nil

        // 2. Enhancement engine & output pipeline
        var enhanceParts: [String] = []
        if decision.isActive {
            enhanceParts.append(tel.activeEngineName)
            enhanceParts.append(tel.outputPipelineName)
            if tel.edrHeadroom > 1.05 {
                enhanceParts.append(String(format: "EDR %.2g×", tel.edrHeadroom))
            }
            if tel.isDolbyVisionMetadataActive {
                enhanceParts.append("DV 8.4")
            }
            if tel.isTemporalDenoiseActive {
                enhanceParts.append("时域降噪")
            }
            if tel.activeCropY > 0.02 || tel.activeCropX > 0.02 {
                enhanceParts.append("自动裁边")
            }
            if tel.isPrecompiledLibrary {
                enhanceParts.append("AOT")
            }
        } else {
            enhanceParts.append(decision.statusSummary)
        }

        // 3. Audio stream & Dolby Atmos / Spatial Audio status
        var audioParts: [String] = []
        audioParts.append(playerModel.audioCodec ?? (playerModel.hasPresentedVideo ? "HLS 音频流" : "检测中"))
        if let layout = playerModel.audioChannelLayoutLabel {
            audioParts.append(layout)
        }
        if playerModel.audioTapBypassedForSpatialProtection {
            audioParts.append("原生空间音频直通保护")
        } else if playerModel.audioTapActive {
            var dsp = audioStore.mode.compactTitle
            if audioStore.autoLoudnessNormalization { dsp += "+R128" }
            if audioStore.gain > 1.05 { dsp += String(format: " %.1f×", audioStore.gain) }
            audioParts.append("DSP \(dsp)")
        } else {
            audioParts.append("空间音频 \(audioStore.spatialization.compactTitle)")
        }
        let audioHighlight: Color? = playerModel.isDolbyAtmos ? Color.cyan : nil

        // 4. Transport & Buffer
        var netParts: [String] = []
        if !sourceName.isEmpty { netParts.append(sourceName) }
        netParts.append(playerModel.usingProxy ? (playerModel.proxyAdsRemoved > 0 ? "代理·去广告\(playerModel.proxyAdsRemoved)" : "本地代理") : "原生直连")
        netParts.append(String(format: "缓冲 %.1fs", playerModel.bufferedSecondsAhead))
        if playerModel.droppedVideoFrames > 0 {
            netParts.append("丢帧 \(playerModel.droppedVideoFrames)")
        }

        return [
            StatRow(id: "video", label: "VIDEO", value: videoParts.isEmpty ? "准备中…" : videoParts.joined(separator: " · "), highlight: videoHighlight),
            StatRow(id: "gpu", label: "ENHANCE", value: enhanceParts.joined(separator: " · "), highlight: decision.isActive ? .mint : nil),
            StatRow(id: "audio", label: "AUDIO", value: audioParts.joined(separator: " · "), highlight: audioHighlight),
            StatRow(id: "net", label: "STREAM", value: netParts.joined(separator: " · "), highlight: playerModel.droppedVideoFrames > 5 ? .orange : nil),
        ]
    }
}

/// Lightweight native SwiftUI manual color/sharpness fine-tuning panel (zero extra GPU pass).
/// Hosted inside `.popover` on macOS and `.sheet(.presentationDetents([.medium]))` on iOS.
struct VideoFineTunePanelView: View {
    @Bindable var store: VideoEnhancementStore
    var subjectID: String? = nil
    var onChanged: () -> Void = {}
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("画质与色彩微调", systemImage: "slider.horizontal.3")
                    .font(.headline)
                Spacer()
                Button("还原默认") {
                    store.resetFineTune()
                    onChanged()
                }
                .disabled(store.fineTune.isNeutral)
                .controlSize(.small)
                if let onDismiss {
                    Button("完成") { onDismiss() }
                        .controlSize(.small)
                }
            }

            fineTuneRow(
                title: "亮度",
                valueText: String(format: "%+.0f%%", store.fineTune.brightness * 100),
                value: Binding(
                    get: { store.fineTune.brightness },
                    set: { store.fineTune.brightness = $0; onChanged() }
                ),
                range: -0.20...0.20,
                step: 0.01
            )

            fineTuneRow(
                title: "对比度",
                valueText: String(format: "%.2f×", store.fineTune.contrast),
                value: Binding(
                    get: { store.fineTune.contrast },
                    set: { store.fineTune.contrast = $0; onChanged() }
                ),
                range: 0.80...1.25,
                step: 0.01
            )

            fineTuneRow(
                title: "饱和度",
                valueText: String(format: "%.2f×", store.fineTune.saturation),
                value: Binding(
                    get: { store.fineTune.saturation },
                    set: { store.fineTune.saturation = $0; onChanged() }
                ),
                range: 0.70...1.35,
                step: 0.01
            )

            fineTuneRow(
                title: "色温",
                valueText: store.fineTune.warmth > 0.005
                    ? String(format: "暖 %+.0f", store.fineTune.warmth * 100)
                    : (store.fineTune.warmth < -0.005 ? String(format: "冷 %.0f", store.fineTune.warmth * 100) : "标准"),
                value: Binding(
                    get: { store.fineTune.warmth },
                    set: { store.fineTune.warmth = $0; onChanged() }
                ),
                range: -0.20...0.20,
                step: 0.01
            )

            fineTuneRow(
                title: "锐度倍率",
                valueText: String(format: "%.2f×", store.fineTune.sharpness),
                value: Binding(
                    get: { store.fineTune.sharpness },
                    set: { store.fineTune.sharpness = $0; onChanged() }
                ),
                range: 0.50...1.40,
                step: 0.05
            )

            Divider()

            Toggle("边缘抗振铃 / 去白边（De-Halo）", isOn: Binding(
                get: { store.antiRingingEnabled },
                set: { store.antiRingingEnabled = $0; onChanged() }
            ))
            Toggle("自动检测并裁切影院黑边", isOn: Binding(
                get: { store.autoCropLetterbox },
                set: { store.autoCropLetterbox = $0; onChanged() }
            ))

            if let subjectID, !subjectID.isEmpty {
                Divider()
                HStack(spacing: 10) {
                    let saved = store.hasSavedProfile(for: subjectID)
                    Button {
                        store.saveCurrentProfile(for: subjectID)
                        onChanged()
                    } label: {
                        Label(saved ? "更新本作品记忆画质" : "为本作品记住当前画质", systemImage: "bookmark.fill")
                    }
                    .controlSize(.small)

                    if saved {
                        Button("清除记忆", role: .destructive) {
                            store.clearSavedProfile(for: subjectID)
                            onChanged()
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(16)
        #if os(macOS)
        .frame(width: 340)
        #endif
        .accessibilityIdentifier("video-fine-tune-panel")
    }

    private func fineTuneRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.subheadline)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
        }
    }
}
#endif
