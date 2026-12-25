import Foundation
import Observation
import DokiCore

public enum SourceSwitchPhase: Equatable, Sendable {
    case resolving(sourceName: String)
    case buffering(sourceName: String, keepsCurrentPlayback: Bool)
    case autoRecovering(attempt: Int, maxAttempts: Int, detail: String)
    case succeeded(sourceName: String)
    case failed(sourceName: String, message: String)
}

/// Tracks the full in-player source-switch lifecycle (resolve -> standby preroll -> result)
/// using generation tokens so superseded or cancelled switches never overwrite newer status.
@MainActor
@Observable
public final class SourceSwitchFeedback {
    public private(set) var phase: SourceSwitchPhase?
    public private(set) var activeTargetRuleID: String?
    public private(set) var activeTargetSourceID: String?
    public private(set) var revision = 0
    private var resumedAt: Double?

    @ObservationIgnored private var currentToken: UUID?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    public init() {}

    public var isInProgress: Bool {
        switch phase {
        case .resolving, .buffering, .autoRecovering:
            return true
        case .succeeded, .failed, .none:
            return false
        }
    }

    public var activeSourceName: String? {
        switch phase {
        case let .resolving(sourceName), let .buffering(sourceName, _):
            return sourceName
        case .autoRecovering, .succeeded, .failed, .none:
            return nil
        }
    }

    public var titleText: String? {
        switch phase {
        case let .resolving(sourceName):
            return "正在解析「\(sourceName)」…"
        case let .buffering(sourceName, keepsCurrentPlayback):
            return keepsCurrentPlayback
                ? "正在切换至「\(sourceName)」，原片继续播放…"
                : "正在切换至「\(sourceName)」…"
        case let .autoRecovering(attempt, maxAttempts, _):
            return "当前线路加载失败，正在自动换源（\(attempt)/\(maxAttempts)）…"
        case let .succeeded(sourceName):
            return "已切换至「\(sourceName)」"
        case let .failed(sourceName, _):
            return "「\(sourceName)」不可用，已保留当前线路"
        case .none:
            return nil
        }
    }

    public var detailText: String? {
        switch phase {
        case let .autoRecovering(_, _, detail):
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let .failed(_, message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  trimmed != "新线路无法准备，已保留原线路。" else { return nil }
            return trimmed
        case .succeeded:
            return resumedAt.map { "从 \(PlaybackProgressPolicy.displayTime($0)) 继续" }
        default:
            return nil
        }
    }

    public var isCurrentTokenValid: (UUID) -> Bool {
        { [weak self] token in self?.currentToken == token }
    }

    @discardableResult
    public func beginResolving(
        sourceName: String,
        ruleID: String? = nil,
        sourceID: String? = nil
    ) -> UUID {
        dismissTask?.cancel()
        dismissTask = nil
        let token = UUID()
        currentToken = token
        activeTargetRuleID = ruleID
        activeTargetSourceID = sourceID
        phase = .resolving(sourceName: displayName(sourceName))
        revision &+= 1
        return token
    }

    @discardableResult
    public func beginBuffering(
        sourceName: String,
        keepsCurrentPlayback: Bool = true,
        ruleID: String? = nil,
        sourceID: String? = nil,
        token: UUID? = nil
    ) -> UUID {
        if let token, token != currentToken {
            return token
        }
        dismissTask?.cancel()
        dismissTask = nil
        let effectiveToken = token ?? UUID()
        currentToken = effectiveToken
        if token == nil {
            activeTargetRuleID = ruleID
            activeTargetSourceID = sourceID
        } else {
            if let ruleID { activeTargetRuleID = ruleID }
            if let sourceID { activeTargetSourceID = sourceID }
        }
        phase = .buffering(sourceName: displayName(sourceName), keepsCurrentPlayback: keepsCurrentPlayback)
        revision &+= 1
        return effectiveToken
    }

    @discardableResult
    public func beginAutoRecovery(
        attempt: Int,
        maxAttempts: Int,
        detail: String = ""
    ) -> UUID {
        dismissTask?.cancel()
        dismissTask = nil
        let token = UUID()
        currentToken = token
        activeTargetRuleID = nil
        activeTargetSourceID = nil
        phase = .autoRecovering(attempt: attempt, maxAttempts: maxAttempts, detail: detail)
        revision &+= 1
        return token
    }

    public func markSucceeded(
        sourceName: String,
        token: UUID? = nil,
        resumeSeconds: Double? = nil,
        autoHideAfter: TimeInterval = 2.5
    ) {
        if let token, token != currentToken { return }
        dismissTask?.cancel()
        activeTargetRuleID = nil
        activeTargetSourceID = nil
        let settledToken = UUID()
        currentToken = settledToken
        resumedAt = resumeSeconds.flatMap { $0.isFinite && $0 >= 3 ? $0 : nil }
        phase = .succeeded(sourceName: displayName(sourceName))
        revision &+= 1
        scheduleDismiss(for: settledToken, after: autoHideAfter)
    }

    public func markFailed(
        sourceName: String,
        message: String,
        token: UUID? = nil,
        autoHideAfter: TimeInterval = 4.5
    ) {
        if let token, token != currentToken { return }
        dismissTask?.cancel()
        activeTargetRuleID = nil
        activeTargetSourceID = nil
        let settledToken = UUID()
        currentToken = settledToken
        phase = .failed(sourceName: displayName(sourceName), message: message)
        revision &+= 1
        scheduleDismiss(for: settledToken, after: autoHideAfter)
    }

    public func cancel(token: UUID? = nil) {
        if let token, token != currentToken { return }
        reset()
    }

    public func reset() {
        dismissTask?.cancel()
        dismissTask = nil
        currentToken = nil
        activeTargetRuleID = nil
        activeTargetSourceID = nil
        if phase != nil {
            phase = nil
            revision &+= 1
        }
    }

    private func displayName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "目标线路" : trimmed
    }

    private func scheduleDismiss(for token: UUID, after delay: TimeInterval) {
        guard delay > 0 else { return }
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.currentToken == token else { return }
            self.currentToken = nil
            self.phase = nil
            self.dismissTask = nil
            self.revision &+= 1
        }
    }
}
