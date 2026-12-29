#if os(tvOS)
import AVKit
import SwiftUI
import UIKit
import DokiCore
import DokiDanmaku
import DokiPlayback
import DokiUI
import DokiAppCore
import DokiVideoEnhance

/// Native AVKit transport-bar menus for the Apple TV player.
///
/// Mirrors the light, shallow structure of tvOS system menus: short titles
/// carrying the current value, native checkmarks and no custom drawer chrome.
@MainActor
enum TVPlayerSettingsMenus {
    static let speedOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    static func speedTitle(_ rate: Double) -> String {
        let formatted = rate.formatted(.number.precision(.fractionLength(0...2)))
        return "\(formatted)×"
    }

    static func speedMenu(current: Double, onSet: @escaping (Double) -> Void) -> UIMenu {
        let actions = speedOptions.map { rate in
            UIAction(
                title: speedTitle(rate),
                identifier: .init("doki.tv.speed.\(rate)"),
                state: abs(current - rate) < 0.01 ? .on : .off
            ) { _ in
                onSet(rate)
            }
        }
        return UIMenu(
            title: "播放速度 · \(speedTitle(current))",
            image: UIImage(systemName: "gauge.with.dots.needle.67percent"),
            identifier: .init("doki.tv.speed"),
            children: actions
        )
    }

    static func nextEpisodeAction(next: Episode?, onNext: @escaping () -> Void) -> UIAction {
        UIAction(
            title: "下一集",
            image: UIImage(systemName: "forward.end.fill"),
            identifier: .init("doki.tv.nextEpisode"),
            attributes: next == nil ? [.disabled] : []
        ) { _ in
            onNext()
        }
    }

    static func episodesMenu(
        episodes: [Episode],
        currentEpisodeID: String,
        titleFor: (Episode) -> String,
        onSelect: @escaping (Episode) -> Void
    ) -> UIMenu {
        guard !episodes.isEmpty else {
            let empty = UIAction(title: "暂无剧集", attributes: .disabled) { _ in }
            return UIMenu(
                title: "选集",
                image: UIImage(systemName: "list.bullet.rectangle"),
                identifier: .init("doki.tv.episodes"),
                children: [empty]
            )
        }
        let actions: [UIAction] = episodes.map { episode in
            UIAction(
                title: titleFor(episode),
                identifier: .init("doki.tv.episode.\(episode.id)"),
                state: episode.id == currentEpisodeID ? .on : .off
            ) { _ in
                if episode.id != currentEpisodeID {
                    onSelect(episode)
                }
            }
        }
        return UIMenu(
            title: "选集",
            image: UIImage(systemName: "list.bullet.rectangle"),
            identifier: .init("doki.tv.episodes"),
            children: actions
        )
    }

    static func moreMenu(
        model: AppModel,
        playerModel: PlayerViewModel,
        skipCoordinator: PlayerSkipCoordinator,
        audioStore: AudioEnhancementStore,
        route: PlaybackRoute,
        hasNextEpisode: Bool,
        showsPlaybackInfo: Bool,
        onTogglePlaybackInfo: @escaping () -> Void,
        onOpenDiagnostics: @escaping () -> Void,
        onAudioChanged: @escaping () -> Void,
        onRefreshAudioPipeline: @escaping () -> Void,
        onRefreshSkipPlan: @escaping () -> Void,
        onSkipIntro: @escaping () -> Void,
        onSkipOutro: @escaping () -> Void,
        onStateChanged: @escaping () -> Void
    ) -> UIMenu {
        UIMenu(
            title: "更多",
            image: UIImage(systemName: "ellipsis.circle"),
            identifier: .init("doki.tv.more"),
            children: [
                audioMenu(
                    playerModel: playerModel,
                    audioStore: audioStore,
                    onAudioChanged: onAudioChanged,
                    onRefreshAudioPipeline: onRefreshAudioPipeline
                ),
                skipMenu(
                    model: model,
                    playerModel: playerModel,
                    skipCoordinator: skipCoordinator,
                    route: route,
                    hasNextEpisode: hasNextEpisode,
                    onRefreshSkipPlan: onRefreshSkipPlan,
                    onSkipIntro: onSkipIntro,
                    onSkipOutro: onSkipOutro
                ),
                frameLoopMenu(playerModel: playerModel, onStateChanged: onStateChanged),
                sleepMenu(playerModel: playerModel, onStateChanged: onStateChanged),
                UIAction(
                    title: "显示播放信息",
                    image: UIImage(systemName: "info.circle"),
                    identifier: .init("doki.tv.more.playbackInfo"),
                    state: showsPlaybackInfo ? .on : .off
                ) { _ in
                    onTogglePlaybackInfo()
                },
                UIAction(
                    title: "播放与音频诊断…",
                    image: UIImage(systemName: "waveform.path.ecg"),
                    identifier: .init("doki.tv.more.diagnostics")
                ) { _ in
                    onOpenDiagnostics()
                },
            ]
        )
    }

    // MARK: - Audio & Sync

    private static func audioMenu(
        playerModel: PlayerViewModel,
        audioStore: AudioEnhancementStore,
        onAudioChanged: @escaping () -> Void,
        onRefreshAudioPipeline: @escaping () -> Void
    ) -> UIMenu {
        let sync = audioStore.syncOffsetMs
        let syncText = "\(sync >= 0 ? "+" : "")\(sync)ms"
        let protectionNote = playerModel.audioTapBypassedForSpatialProtection
            ? " · 杜比/多声道直通保护"
            : (playerModel.isDolbyAtmos ? " · Dolby Atmos" : "")
        let status = UIAction(
            title: "\(audioStore.mode.title) · \(String(format: "%.1f×", audioStore.gain)) · 同步 \(syncText)\(protectionNote)",
            image: UIImage(systemName: playerModel.isDolbyAtmos ? "hifispeaker.2.fill" : "speaker.wave.2"),
            identifier: .init("doki.tv.audio.status"),
            attributes: [.disabled]
        ) { _ in }

        let modes = AudioEnhancementMode.allCases.map { mode in
            UIAction(
                title: mode.title,
                subtitle: mode.subtitle,
                identifier: .init("doki.tv.audio.mode.\(mode.rawValue)"),
                state: audioStore.mode == mode ? .on : .off
            ) { _ in
                audioStore.mode = mode
                onAudioChanged()
            }
        }

        let spatialActions = AudioSpatializationPreference.allCases.map { pref in
            UIAction(
                title: pref.title,
                subtitle: pref.subtitle,
                identifier: .init("doki.tv.audio.spatial.\(pref.rawValue)"),
                state: audioStore.spatialization == pref ? .on : .off
            ) { _ in
                audioStore.spatialization = pref
                onAudioChanged()
            }
        }

        let loudnessAction = UIAction(
            title: "响度均衡（EBU R128）",
            subtitle: audioStore.autoLoudnessNormalization ? "自动平衡不同剧集与片段音量" : "保持片源原始响度",
            image: UIImage(systemName: "waveform.badge.magnifyingglass"),
            identifier: .init("doki.tv.audio.loudness"),
            state: audioStore.autoLoudnessNormalization ? .on : .off
        ) { _ in
            audioStore.autoLoudnessNormalization.toggle()
            onAudioChanged()
        }

        let protectAtmosAction = UIAction(
            title: "杜比全景声 / 多声道原生直通",
            subtitle: audioStore.protectMultichannelPassthrough ? "遇到 Atmos/5.1/7.1 自动绕过软件 DSP 保留全景声" : "允许软件 DSP 介入多声道（可能降混）",
            image: UIImage(systemName: "shield.lefthalf.filled"),
            identifier: .init("doki.tv.audio.protect-multichannel"),
            state: audioStore.protectMultichannelPassthrough ? .on : .off
        ) { _ in
            audioStore.protectMultichannelPassthrough.toggle()
            onAudioChanged()
        }

        let gains = [1.0, 1.3, 1.6, 2.0].map { gain in
            UIAction(
                title: String(format: "%.1f×", gain),
                identifier: .init("doki.tv.audio.gain.\(gain)"),
                state: abs(audioStore.gain - gain) < 0.05 ? .on : .off
            ) { _ in
                audioStore.gain = gain
                onAudioChanged()
            }
        }

        let earlier = UIAction(
            title: "声音提前 50ms",
            identifier: .init("doki.tv.audio.sync.earlier"),
            attributes: sync <= -500 ? [.disabled] : []
        ) { _ in
            audioStore.syncOffsetMs = max(-500, audioStore.syncOffsetMs - 50)
            onAudioChanged()
        }
        let reset = UIAction(
            title: "音画同步归零",
            identifier: .init("doki.tv.audio.sync.reset"),
            attributes: sync == 0 ? [.disabled] : [],
            state: sync == 0 ? .on : .off
        ) { _ in
            audioStore.syncOffsetMs = 0
            onAudioChanged()
        }
        let later = UIAction(
            title: "声音延后 50ms",
            identifier: .init("doki.tv.audio.sync.later"),
            attributes: sync >= 500 ? [.disabled] : []
        ) { _ in
            audioStore.syncOffsetMs = min(500, audioStore.syncOffsetMs + 50)
            onAudioChanged()
        }

        let refresh = UIAction(
            title: "刷新音频管线（无声自救）",
            image: UIImage(systemName: "speaker.wave.2.circle.fill"),
            identifier: .init("doki.tv.audio.refresh")
        ) { _ in
            onRefreshAudioPipeline()
        }

        return UIMenu(
            title: "音频与同步",
            subtitle: "\(audioStore.mode.compactTitle) · \(audioStore.spatialization.compactTitle) · \(syncText)",
            image: UIImage(systemName: "speaker.wave.2"),
            identifier: .init("doki.tv.audio"),
            children: [
                status,
                UIMenu(title: "音频模式", options: .displayInline, children: modes),
                UIMenu(title: "空间音频与杜比保护", options: .displayInline, children: spatialActions + [loudnessAction, protectAtmosAction]),
                UIMenu(title: "额外增益", options: .displayInline, children: gains),
                UIMenu(title: "音画同步偏移 · \(syncText)", options: .displayInline, children: [earlier, reset, later]),
                UIMenu(title: "", options: .displayInline, children: [refresh]),
            ]
        )
    }

    // MARK: - OP / ED Skip

    private static func skipMenu(
        model: AppModel,
        playerModel: PlayerViewModel,
        skipCoordinator: PlayerSkipCoordinator,
        route: PlaybackRoute,
        hasNextEpisode: Bool,
        onRefreshSkipPlan: @escaping () -> Void,
        onSkipIntro: @escaping () -> Void,
        onSkipOutro: @escaping () -> Void
    ) -> UIMenu {
        let currentPolicy = model.effectiveSkipPolicy(for: route.subjectID)
        let skipDuration = model.effectiveSkipDurationSeconds(for: route.subjectID)
        let currentOffset = model.subjectSkipMemory(for: route.subjectID)?.effectiveOffsetSeconds ?? 0
        let currentPos = playerModel.currentTime
        let totalDur = PlayerSkipTiming.effectiveEpisodeDuration(
            playerDuration: playerModel.duration,
            routeDuration: route.durationSeconds
        )

        let status = UIAction(
            title: skipStatusHeadline(
                policy: currentPolicy,
                duration: skipDuration,
                sourceSummary: skipCoordinator.plan.sourceSummary
            ),
            subtitle: skipSegmentsSummary(skipCoordinator.plan),
            image: UIImage(systemName: skipCoordinator.plan.sourceSummary.isEmpty ? "forward.frame" : "sparkles"),
            attributes: [.disabled]
        ) { _ in }

        let intro = UIAction(
            title: skipIntroButtonTitle(skipCoordinator.plan, skipDuration: skipDuration),
            image: UIImage(systemName: "goforward"),
            identifier: .init("doki.tv.skip.intro")
        ) { _ in
            onSkipIntro()
        }
        let outro = UIAction(
            title: skipOutroButtonTitle(
                plan: skipCoordinator.plan,
                currentPos: currentPos,
                totalDur: totalDur,
                skipDuration: skipDuration,
                hasNextEpisode: hasNextEpisode
            ),
            image: UIImage(systemName: "forward.frame"),
            identifier: .init("doki.tv.skip.outro")
        ) { _ in
            onSkipOutro()
        }

        let policyActions = SubjectSkipPolicy.allCases.map { policy in
            let title = policy == .inheritGlobal
                ? "跟随全局（\(model.playbackPreferences.introSkipMode.title)）"
                : policy.title
            return UIAction(
                title: title,
                identifier: .init("doki.tv.skip.policy.\(policy.rawValue)"),
                state: currentPolicy == policy ? .on : .off
            ) { _ in
                model.setSubjectSkipPolicy(policy, for: route.subjectID)
                onRefreshSkipPlan()
                model.showToast("本番策略：\(policy.title)")
            }
        }

        var offsetActions: [UIMenuElement] = []
        if skipCoordinator.canCalibrateOffset || abs(currentOffset) >= 1 {
            let offsetHeader = UIAction(
                title: "识别时间偏移 · \(EpisodeSkipPlan.formatSignedOffset(currentOffset))",
                image: UIImage(systemName: "clock.arrow.2.circlepath"),
                attributes: [.disabled]
            ) { _ in }
            let minusFive = UIAction(title: "提前 5 秒", identifier: .init("doki.tv.skip.offset.minus5")) { _ in
                _ = model.adjustSubjectSkipOffset(by: -5, for: route.subjectID)
                onRefreshSkipPlan()
            }
            let minusOne = UIAction(title: "提前 1 秒", identifier: .init("doki.tv.skip.offset.minus1")) { _ in
                _ = model.adjustSubjectSkipOffset(by: -1, for: route.subjectID)
                onRefreshSkipPlan()
            }
            let resetOffset = UIAction(
                title: "偏移归零",
                identifier: .init("doki.tv.skip.offset.reset"),
                state: abs(currentOffset) < 1 ? .on : .off
            ) { _ in
                model.setSubjectSkipOffset(0, for: route.subjectID)
                onRefreshSkipPlan()
            }
            let plusOne = UIAction(title: "延后 1 秒", identifier: .init("doki.tv.skip.offset.plus1")) { _ in
                _ = model.adjustSubjectSkipOffset(by: 1, for: route.subjectID)
                onRefreshSkipPlan()
            }
            let plusFive = UIAction(title: "延后 5 秒", identifier: .init("doki.tv.skip.offset.plus5")) { _ in
                _ = model.adjustSubjectSkipOffset(by: 5, for: route.subjectID)
                onRefreshSkipPlan()
            }
            offsetActions = [offsetHeader, minusFive, minusOne, resetOffset, plusOne, plusFive]
            if let align = skipCoordinator.suggestedAlignmentDelta(at: currentPos) {
                let targetOffset = min(max(currentOffset + align.delta, -30), 30).rounded()
                offsetActions.append(UIAction(
                    title: align.label,
                    subtitle: "将偏移保存为 \(EpisodeSkipPlan.formatSignedOffset(targetOffset))",
                    image: UIImage(systemName: "scope"),
                    identifier: .init("doki.tv.skip.offset.align")
                ) { _ in
                    let updated = model.adjustSubjectSkipOffset(by: align.delta, for: route.subjectID)
                    onRefreshSkipPlan()
                    model.showToast("已保存本番偏移 \(EpisodeSkipPlan.formatSignedOffset(updated))")
                })
            }
        }

        let customDuration = model.subjectSkipMemory(for: route.subjectID)?.introDurationSeconds
        let globalDuration = model.playbackPreferences.opEdSkipSeconds > 0 ? model.playbackPreferences.opEdSkipSeconds : 90
        let durationHeader = UIAction(
            title: "本番跳过时长 · \(skipDuration) 秒",
            image: UIImage(systemName: "timer"),
            attributes: [.disabled]
        ) { _ in }
        let followGlobal = UIAction(
            title: "跟随全局（\(globalDuration) 秒）",
            identifier: .init("doki.tv.skip.duration.global"),
            state: customDuration == nil ? .on : .off
        ) { _ in
            model.setSubjectSkipDuration(nil, for: route.subjectID)
            onRefreshSkipPlan()
        }
        let durationPresets: [UIAction] = SubjectSkipPreference.presetSkipDurations.map { secs in
            UIAction(
                title: "\(secs) 秒",
                identifier: .init("doki.tv.skip.duration.\(secs)"),
                state: customDuration == secs ? .on : .off
            ) { _ in
                model.setSubjectSkipDuration(secs, for: route.subjectID)
                onRefreshSkipPlan()
            }
        }
        let shorter = UIAction(
            title: "减少 1 秒",
            identifier: .init("doki.tv.skip.duration.minus1"),
            attributes: skipDuration <= 15 ? [.disabled] : []
        ) { _ in
            _ = model.adjustSubjectSkipDuration(by: -1, for: route.subjectID)
            onRefreshSkipPlan()
        }
        let longer = UIAction(
            title: "增加 1 秒",
            identifier: .init("doki.tv.skip.duration.plus1"),
            attributes: skipDuration >= 180 ? [.disabled] : []
        ) { _ in
            _ = model.adjustSubjectSkipDuration(by: 1, for: route.subjectID)
            onRefreshSkipPlan()
        }
        var durationActions: [UIMenuElement] = [durationHeader, followGlobal] + durationPresets + [shorter, longer]
        if model.subjectSkipMemory(for: route.subjectID) != nil {
            durationActions.append(UIAction(
                title: "恢复本番默认跳过设置",
                image: UIImage(systemName: "trash"),
                identifier: .init("doki.tv.skip.reset"),
                attributes: [.destructive]
            ) { _ in
                model.clearSubjectSkipMemory(subjectID: route.subjectID)
                onRefreshSkipPlan()
                model.showToast("已恢复本番默认跳过设置")
            })
        }

        var children: [UIMenuElement] = [status, intro, outro]
        children.append(UIMenu(title: "本番跳过策略", options: .displayInline, children: policyActions))
        if !offsetActions.isEmpty {
            children.append(UIMenu(title: "识别时间偏移", options: .displayInline, children: offsetActions))
        }
        children.append(UIMenu(title: "本番跳过时长", options: .displayInline, children: durationActions))

        return UIMenu(
            title: "片头片尾",
            subtitle: currentPolicy.title,
            image: UIImage(systemName: "forward.frame"),
            identifier: .init("doki.tv.skip"),
            children: children
        )
    }

    // MARK: - Frame Step & A-B Loop

    private static func frameLoopMenu(
        playerModel: PlayerViewModel,
        onStateChanged: @escaping () -> Void
    ) -> UIMenu {
        let badge = playerModel.abLoop.badgeText ?? "未设置 A-B"
        let status = UIAction(
            title: badge,
            image: UIImage(systemName: "film"),
            attributes: [.disabled]
        ) { _ in }
        let stepBack = UIAction(
            title: "后退 1 帧",
            image: UIImage(systemName: "backward.frame.fill"),
            identifier: .init("doki.tv.frame.back")
        ) { _ in
            _ = playerModel.stepFrame(forward: false)
            onStateChanged()
        }
        let stepForward = UIAction(
            title: "前进 1 帧",
            image: UIImage(systemName: "forward.frame.fill"),
            identifier: .init("doki.tv.frame.forward")
        ) { _ in
            _ = playerModel.stepFrame(forward: true)
            onStateChanged()
        }
        let setA = UIAction(
            title: "设 A 点",
            image: UIImage(systemName: "a.circle"),
            identifier: .init("doki.tv.ab.setA"),
            state: playerModel.abLoop.pointA != nil && !playerModel.abLoop.isActive ? .on : .off
        ) { _ in
            playerModel.abLoop.setA(playerModel.currentTime)
            onStateChanged()
        }
        let setB = UIAction(
            title: "设 B 点",
            image: UIImage(systemName: "b.circle"),
            identifier: .init("doki.tv.ab.setB"),
            state: playerModel.abLoop.isActive ? .on : .off
        ) { _ in
            playerModel.abLoop.setB(playerModel.currentTime)
            onStateChanged()
        }
        var children: [UIMenuElement] = [status, stepBack, stepForward, setA, setB]
        if playerModel.abLoop.pointA != nil {
            children.append(UIAction(
                title: "清除 A-B",
                image: UIImage(systemName: "xmark.circle"),
                identifier: .init("doki.tv.ab.clear"),
                attributes: [.destructive]
            ) { _ in
                playerModel.abLoop.clear()
                onStateChanged()
            })
        }
        return UIMenu(
            title: "逐帧与 A-B 循环",
            subtitle: badge,
            image: UIImage(systemName: "film"),
            identifier: .init("doki.tv.frameLoop"),
            children: children
        )
    }

    // MARK: - Sleep Timer

    private static func sleepMenu(
        playerModel: PlayerViewModel,
        onStateChanged: @escaping () -> Void
    ) -> UIMenu {
        let current = playerModel.sleepTimer.option
        let actions = SleepTimerOption.allOptions.map { option in
            UIAction(
                title: option.title,
                identifier: .init("doki.tv.sleep.\(option.id)"),
                state: current == option ? .on : .off
            ) { _ in
                if option == .off {
                    playerModel.sleepTimer.cancel(player: playerModel.player)
                } else {
                    playerModel.sleepTimer.configure(option, player: playerModel.player)
                }
                onStateChanged()
            }
        }
        return UIMenu(
            title: "睡眠定时",
            subtitle: current == .off ? "关闭" : current.title,
            image: UIImage(systemName: "moon.zzz"),
            identifier: .init("doki.tv.sleep"),
            children: actions
        )
    }

    // MARK: - Skip Formatting Helpers

    static func skipStatusHeadline(policy: SubjectSkipPolicy, duration: Int, sourceSummary: String) -> String {
        if policy == .manualDurationOnly {
            return "忽略自动识别（手动 +\(duration)s）"
        }
        if sourceSummary.isEmpty {
            return "未检测到分集区间（手动 +\(duration)s）"
        }
        return "已识别：\(sourceSummary)"
    }

    static func skipSegmentsSummary(_ plan: EpisodeSkipPlan) -> String? {
        var parts: [String] = []
        if let intro = plan.introSegment {
            parts.append("片头 \(formatClock(intro.startTime))–\(formatClock(intro.endTime))")
        }
        if let outro = plan.outroSegment {
            parts.append("片尾 \(formatClock(outro.startTime))–\(formatClock(outro.endTime))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func skipIntroButtonTitle(_ plan: EpisodeSkipPlan, skipDuration: Int) -> String {
        if let intro = plan.introSegment {
            return "跳过片头 (\(formatClock(intro.endTime)))"
        }
        return "跳过片头 (+\(skipDuration)s)"
    }

    static func skipOutroButtonTitle(
        plan: EpisodeSkipPlan,
        currentPos: Double,
        totalDur: Double,
        skipDuration: Int,
        hasNextEpisode: Bool
    ) -> String {
        if let outro = plan.outroSegment,
           currentPos >= max(0, outro.startTime - 15),
           currentPos < outro.endTime - 2 {
            if let target = plan.postCreditsTarget(for: outro, episodeDuration: totalDur) {
                return "跳至彩蛋 (\(formatClock(target)))"
            }
            return hasNextEpisode ? "跳过片尾 · 下一话" : "跳至结尾"
        }
        return "快进片尾 (+\(skipDuration)s)"
    }

    static func formatClock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(max(0, seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Lightweight Corner Playback Info HUD

/// Plain-text corner readout over the video, shown while the transport bar is
/// visible and "显示播放信息" is on. No card, slab or outline: just text with
/// layered text shadows so white scenes stay readable (same approach as 映匣).
struct TVPlayerPlaybackInfoHUD: View {
    let model: AppModel
    let playerModel: PlayerViewModel
    let audioCoordinator: TVAudioSessionCoordinator
    let sourceName: String
    let danmakuStatus: String
    var enhanceStore: VideoEnhancementStore = .shared

    private struct Row {
        let symbol: String
        let text: String
    }

    var body: some View {
        let rows = makeRows()
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 14) {
                    Image(systemName: row.symbol)
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 28)
                    Text(row.text)
                        .lineLimit(1)
                }
            }
        }
        .font(.system(size: 21, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.92))
        .shadow(color: .black, radius: 1.4)
        .shadow(color: .black.opacity(0.8), radius: 3.5, y: 1.4)
        .shadow(color: .black.opacity(0.55), radius: 11)
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tv-player-playback-info")
    }

    private func makeRows() -> [Row] {
        var result: [Row] = []
        let videoSpecs = [
            playerModel.videoResolutionText,
            playerModel.videoCodec,
            playerModel.videoFPS.map { String(format: "%.0f fps", $0) },
            playerModel.videoHDRFormatBadge,
            playerModel.videoColorSpaceLabel,
            playerModel.videoBitrateText,
        ].compactMap { $0 }
        if !videoSpecs.isEmpty {
            result.append(Row(symbol: "film", text: videoSpecs.joined(separator: " · ")))
        }
        let tel = enhanceStore.telemetry
        if enhanceStore.runtimeDecision.isActive {
            var enhanceParts = [tel.activeEngineName, tel.outputPipelineName]
            if tel.isDolbyVisionMetadataActive { enhanceParts.append("DV 8.4") }
            if let gpuMs = tel.gpuMilliseconds {
                enhanceParts.append(String(format: "%.1f ms", gpuMs))
            }
            if tel.activeCropY > 0.02 || tel.activeCropX > 0.02 {
                enhanceParts.append("自动去黑边")
            }
            result.append(Row(symbol: "sparkles", text: enhanceParts.joined(separator: " · ")))
        }
        let audioParts = [
            playerModel.audioCodec ?? (playerModel.hasPresentedVideo ? "HLS 音频流" : "检测中"),
            playerModel.audioChannelLayoutLabel,
            playerModel.audioTrackCount > 0 ? "\(playerModel.audioTrackCount) 轨" : nil,
            playerModel.audioTapBypassedForSpatialProtection ? "杜比直通保护" : nil,
            playerModel.player.isMuted ? "已静音" : nil,
        ].compactMap { $0 }
        result.append(Row(symbol: "waveform", text: audioParts.joined(separator: " · ")))
        result.append(Row(symbol: "hifispeaker", text: audioCoordinator.diagnostics.routeLine))
        result.append(Row(symbol: "network", text: transportSummary))
        result.append(Row(symbol: "text.bubble", text: danmakuStatus))
        if !sourceName.isEmpty {
            result.append(Row(symbol: "antenna.radiowaves.left.and.right", text: sourceName))
        }
        return result
    }

    private var transportSummary: String {
        if playerModel.usingProxy {
            if playerModel.proxyAdsRemoved > 0 {
                return "本地代理 · 已过滤 \(playerModel.proxyAdsRemoved) 段广告"
            }
            return "本地代理 · \(model.playbackPreferences.hlsAdFilteringMode.title)"
        }
        return "原生直连"
    }
}
#endif
