#if os(tvOS)
import AVFAudio
import Foundation
import Observation

/// Manages tvOS `AVAudioSession` lifecycle for long-form video playback and
/// recovers automatically from audio interruptions, HDMI/AirPlay/HomePod route
/// renegotiations, and `mediaserverd` resets so playback does not silently lose
/// sound mid-episode.
@MainActor
@Observable
final class TVAudioSessionCoordinator {
    struct DiagnosticsSnapshot: Equatable, Sendable {
        var sessionActive: Bool = false
        var outputRouteName: String = "未检测到输出设备"
        var outputPortSummary: String = "默认"
        var sampleRateHz: Double = 0
        var outputChannels: Int = 0
        var supportsMultichannel: Bool = false
        var isSpatialAudioActive: Bool = false
        var lastEvent: String?
        var recoveryCount: Int = 0

        var routeLine: String {
            var parts = [outputRouteName]
            if sampleRateHz > 0 {
                let khz = sampleRateHz / 1000.0
                let formatted = abs(khz.rounded() - khz) < 0.05
                    ? String(format: "%.0f kHz", khz)
                    : String(format: "%.1f kHz", khz)
                parts.append(formatted)
            }
            if outputChannels > 0 {
                parts.append("\(outputChannels) 声道")
            }
            if isSpatialAudioActive {
                parts.append("空间音频")
            }
            return parts.joined(separator: " · ")
        }
    }

    private(set) var diagnostics = DiagnosticsSnapshot()

    private static let sessionQueue = DispatchQueue(label: "com.doki.tv.audioSession", qos: .userInitiated)

    @ObservationIgnored private var isStarted = false
    @ObservationIgnored nonisolated(unsafe) private var interruptionObserver: (any NSObjectProtocol)?
    @ObservationIgnored nonisolated(unsafe) private var routeChangeObserver: (any NSObjectProtocol)?
    @ObservationIgnored nonisolated(unsafe) private var mediaResetObserver: (any NSObjectProtocol)?
    @ObservationIgnored nonisolated(unsafe) private var secondaryAudioObserver: (any NSObjectProtocol)?

    /// Invoked when an interruption ends and playback should resume.
    @ObservationIgnored var onShouldResumeAfterInterruption: (() -> Void)?
    /// Invoked after an external audio route change (HDMI handshake / HomePod / AirPods)
    /// once the session has been re-asserted active, allowing the player to verify
    /// unmuted state or gently nudge the audio pipeline.
    @ObservationIgnored var onRouteChangeRecovered: ((String, Bool) -> Void)?
    /// Invoked when tvOS `mediaserverd` resets; requires a gentle pipeline refresh.
    @ObservationIgnored var onMediaServicesReset: (() -> Void)?
    /// Optional structured diagnostic log sink.
    @ObservationIgnored var onDiagnostic: ((String, Bool) -> Void)?

    deinit {
        removeObserversSync()
    }

    func start() {
        guard !isStarted else {
            requestActivateSession(reason: "reuse")
            return
        }
        isStarted = true
        installObservers()
        requestActivateSession(reason: "player-open")
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        removeObserversSync()
        diagnostics.sessionActive = false
        // Deactivate off the main thread when leaving the player so tvOS UI/other apps
        // regain audio priority cleanly without blocking main-thread rendering.
        Self.sessionQueue.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func requestActivateSession(reason: String) {
        Task { @MainActor [weak self] in
            _ = await self?.activateSession(reason: reason)
        }
    }

    @discardableResult
    func activateSession(reason: String) async -> Bool {
        struct ActivationOutcome: Sendable {
            let active: Bool
            let errorMessage: String?
            let routeName: String
            let portSummary: String
            let sampleRateHz: Double
            let outputChannels: Int
            let supportsMultichannel: Bool
            let isSpatialAudioActive: Bool
        }

        let outcome: ActivationOutcome = await withCheckedContinuation { continuation in
            Self.sessionQueue.async {
                let session = AVAudioSession.sharedInstance()
                var active = false
                var errorMessage: String?
                do {
                    try session.setCategory(.playback, mode: .moviePlayback, policy: .longFormAudio, options: [])
                    // Unlock full 5.1 / 7.1 / Dolby Atmos & Apple Spatial Audio delivery on Apple TV
                    try? session.setSupportsMultichannelContent(true)
                    try session.setActive(true)
                    active = true
                } catch {
                    errorMessage = error.localizedDescription
                }
                let routeInfo = Self.readRouteSnapshot(from: session)
                continuation.resume(returning: ActivationOutcome(
                    active: active,
                    errorMessage: errorMessage,
                    routeName: routeInfo.routeName,
                    portSummary: routeInfo.portSummary,
                    sampleRateHz: routeInfo.sampleRateHz,
                    outputChannels: routeInfo.outputChannels,
                    supportsMultichannel: routeInfo.supportsMultichannel,
                    isSpatialAudioActive: routeInfo.isSpatialAudioActive
                ))
            }
        }

        diagnostics.outputRouteName = outcome.routeName
        diagnostics.outputPortSummary = outcome.portSummary
        diagnostics.sampleRateHz = outcome.sampleRateHz
        diagnostics.outputChannels = outcome.outputChannels
        diagnostics.supportsMultichannel = outcome.supportsMultichannel
        diagnostics.isSpatialAudioActive = outcome.isSpatialAudioActive

        if outcome.active {
            diagnostics.sessionActive = isStarted
            if reason != "player-open" && reason != "reuse" {
                diagnostics.recoveryCount += 1
                diagnostics.lastEvent = "已重新激活音频会话（\(reason)）"
                onDiagnostic?("音频会话恢复：\(reason) · \(diagnostics.routeLine)", false)
            }
            return true
        } else {
            diagnostics.sessionActive = false
            let desc = outcome.errorMessage ?? "未知错误"
            diagnostics.lastEvent = "音频会话激活失败：\(desc)"
            onDiagnostic?("音频会话激活失败（\(reason)）：\(desc)", true)
            return false
        }
    }

    func refreshDiagnostics() {
        let info = Self.readRouteSnapshot(from: AVAudioSession.sharedInstance())
        diagnostics.outputRouteName = info.routeName
        diagnostics.outputPortSummary = info.portSummary
        diagnostics.sampleRateHz = info.sampleRateHz
        diagnostics.outputChannels = info.outputChannels
        diagnostics.supportsMultichannel = info.supportsMultichannel
        diagnostics.isSpatialAudioActive = info.isSpatialAudioActive
    }

    private nonisolated static func readRouteSnapshot(from session: AVAudioSession) -> (
        routeName: String,
        portSummary: String,
        sampleRateHz: Double,
        outputChannels: Int,
        supportsMultichannel: Bool,
        isSpatialAudioActive: Bool
    ) {
        let outputs = session.currentRoute.outputs
        let routeName: String
        let portSummary: String
        let isSpatial = outputs.contains(where: \.isSpatialAudioEnabled)
        if let primary = outputs.first {
            portSummary = Self.portTypeLabel(primary.portType)
            routeName = primary.portName.isEmpty ? portSummary : primary.portName
        } else {
            routeName = "系统默认输出"
            portSummary = "默认"
        }
        return (
            routeName,
            portSummary,
            session.sampleRate,
            session.outputNumberOfChannels,
            session.supportsMultichannelContent,
            isSpatial
        )
    }

    private func installObservers() {
        let center = NotificationCenter.default
        interruptionObserver = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor [weak self] in
                self?.handleInterruption(typeRaw: typeRaw, optionsRaw: optionsRaw)
            }
        }
        routeChangeObserver = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let reasonRaw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                self?.handleRouteChange(reasonRaw: reasonRaw)
            }
        }
        mediaResetObserver = center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleMediaServicesReset()
            }
        }
        secondaryAudioObserver = center.addObserver(
            forName: AVAudioSession.silenceSecondaryAudioHintNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, let typeRaw,
                      let hint = AVAudioSession.SilenceSecondaryAudioHintType(rawValue: typeRaw) else { return }
                self.diagnostics.lastEvent = hint == .begin ? "系统提示静音次要音频" : "次要音频恢复"
                self.refreshDiagnostics()
            }
        }
    }

    private nonisolated func removeObserversSync() {
        let center = NotificationCenter.default
        if let o = interruptionObserver { center.removeObserver(o) }
        if let o = routeChangeObserver { center.removeObserver(o) }
        if let o = mediaResetObserver { center.removeObserver(o) }
        if let o = secondaryAudioObserver { center.removeObserver(o) }
        interruptionObserver = nil
        routeChangeObserver = nil
        mediaResetObserver = nil
        secondaryAudioObserver = nil
    }

    private func handleInterruption(typeRaw: UInt?, optionsRaw: UInt?) {
        guard isStarted, let typeRaw,
              let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        switch type {
        case .began:
            diagnostics.lastEvent = "音频会话被系统中断"
            onDiagnostic?("音频会话中断开始", false)
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw ?? 0)
            Task { @MainActor [weak self] in
                guard let self, self.isStarted else { return }
                _ = await self.activateSession(reason: "interruption-ended")
                if options.contains(.shouldResume) {
                    self.onShouldResumeAfterInterruption?()
                } else {
                    // Even without `.shouldResume`, re-assert route health when playback stays active.
                    self.onRouteChangeRecovered?("中断结束", false)
                }
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reasonRaw: UInt?) {
        guard isStarted else { return }
        let reason = reasonRaw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:)) ?? .unknown
        refreshDiagnostics()
        let label = Self.routeChangeLabel(reason)
        diagnostics.lastEvent = "音频路由变化：\(label)（\(diagnostics.outputRouteName)）"
        onDiagnostic?("音频路由变化：\(label) → \(diagnostics.routeLine)", false)

        // Category/override/device/configuration transitions on Apple TV (HDMI eARC
        // frame-rate switch, HomePod/AirPlay renegotiation, Bluetooth reconnect)
        // can leave the audio session deactivated or audio renderer detached.
        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable, .categoryChange,
             .override, .wakeFromSleep, .routeConfigurationChange:
            let needsPipelineNudge = (reason == .routeConfigurationChange || reason == .wakeFromSleep || reason == .oldDeviceUnavailable)
            Task { @MainActor [weak self] in
                guard let self, self.isStarted else { return }
                _ = await self.activateSession(reason: "route-\(label)")
                self.onRouteChangeRecovered?(label, needsPipelineNudge)
            }
        case .noSuitableRouteForCategory:
            Task { @MainActor [weak self] in
                guard let self, self.isStarted else { return }
                _ = await self.activateSession(reason: "route-fallback")
                self.onRouteChangeRecovered?(label, true)
            }
        case .unknown:
            break
        @unknown default:
            break
        }
    }

    private func handleMediaServicesReset() {
        guard isStarted else { return }
        diagnostics.lastEvent = "系统媒体服务重置，正在恢复音频"
        onDiagnostic?("检测到 mediaserverd 重置，重建音频会话并刷新管线", true)
        Task { @MainActor [weak self] in
            guard let self, self.isStarted else { return }
            _ = await self.activateSession(reason: "media-services-reset")
            self.onMediaServicesReset?()
        }
    }

    private nonisolated static func portTypeLabel(_ port: AVAudioSession.Port) -> String {
        switch port {
        case .HDMI: return "HDMI"
        case .airPlay: return "AirPlay / HomePod"
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return "蓝牙音频"
        case .builtInSpeaker: return "内置扬声器"
        case .headphones: return "有线耳机"
        case .lineOut: return "线路输出"
        default: return port.rawValue
        }
    }

    private static func routeChangeLabel(_ reason: AVAudioSession.RouteChangeReason) -> String {
        switch reason {
        case .newDeviceAvailable: return "新设备接入"
        case .oldDeviceUnavailable: return "旧设备断开"
        case .categoryChange: return "会话类别变化"
        case .override: return "输出覆盖"
        case .wakeFromSleep: return "唤醒恢复"
        case .noSuitableRouteForCategory: return "无匹配输出"
        case .routeConfigurationChange: return "路由配置变更"
        case .unknown: return "未知变化"
        @unknown default: return "系统变化"
        }
    }
}
#endif
