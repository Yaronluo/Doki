import Foundation
import Testing
@testable import DokiAppCore

@MainActor
@Suite("Source Switch Feedback", .serialized)
struct SourceSwitchFeedbackTests {
    @Test("Resolving -> buffering -> succeeded lifecycle and auto-dismiss")
    func resolvingBufferingSucceededLifecycle() async throws {
        let feedback = SourceSwitchFeedback()
        #expect(feedback.phase == nil)
        #expect(!feedback.isInProgress)

        let token = feedback.beginResolving(sourceName: "次元番", ruleID: "rule-b", sourceID: "ep-1")
        #expect(feedback.isInProgress)
        #expect(feedback.activeSourceName == "次元番")
        #expect(feedback.activeTargetRuleID == "rule-b")
        #expect(feedback.activeTargetSourceID == "ep-1")
        #expect(feedback.titleText == "正在解析「次元番」…")

        let bufferingToken = feedback.beginBuffering(
            sourceName: "次元番",
            keepsCurrentPlayback: true,
            ruleID: "rule-b",
            sourceID: "ep-1",
            token: token
        )
        #expect(bufferingToken == token)
        #expect(feedback.isInProgress)
        #expect(feedback.titleText == "正在切换至「次元番」，原片继续播放…")

        feedback.markSucceeded(sourceName: "次元番", token: token, resumeSeconds: 754, autoHideAfter: 0.05)
        #expect(!feedback.isInProgress)
        #expect(feedback.activeTargetRuleID == nil)
        #expect(feedback.activeTargetSourceID == nil)
        #expect(feedback.titleText == "已切换至「次元番」")
        #expect(feedback.detailText == "从 12:34 继续")

        for _ in 0..<40 where feedback.phase != nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(feedback.phase == nil)
        #expect(feedback.titleText == nil)
    }

    @Test("Stale superseded token cannot overwrite newer source switch")
    func staleTokenIgnored() async throws {
        let feedback = SourceSwitchFeedback()
        let oldToken = feedback.beginResolving(sourceName: "旧站", ruleID: "old", sourceID: "1")
        let newToken = feedback.beginResolving(sourceName: "新站", ruleID: "new", sourceID: "2")

        feedback.markFailed(sourceName: "旧站", message: "旧站超时", token: oldToken, autoHideAfter: 0.05)
        #expect(feedback.isInProgress)
        #expect(feedback.activeTargetRuleID == "new")
        #expect(feedback.titleText == "正在解析「新站」…")

        feedback.cancel(token: oldToken)
        #expect(feedback.isInProgress)
        #expect(feedback.activeTargetRuleID == "new")

        feedback.beginBuffering(sourceName: "新站", keepsCurrentPlayback: false, token: newToken)
        #expect(feedback.titleText == "正在切换至「新站」…")

        feedback.markFailed(sourceName: "新站", message: "请求超时", token: newToken, autoHideAfter: 0.05)
        #expect(!feedback.isInProgress)
        #expect(feedback.titleText == "「新站」不可用，已保留当前线路")
        #expect(feedback.detailText == "请求超时")

        for _ in 0..<40 where feedback.phase != nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(feedback.phase == nil)
    }

    @Test("PlayerViewModel tracks replacingSourceName and clears on cancel")
    func playerViewModelReplacementState() {
        let player = PlayerViewModel()
        #expect(player.replacingSourceName == nil)
        #expect(!player.isReplacingSource)

        var failureCalled = false
        player.load(
            url: URL(string: "https://media.example/video.mp4")!,
            startAt: 0,
            durationHint: 1200,
            sourceReplacement: .init(
                sourceName: "备用线",
                start: .resume,
                onCannotResume: {},
                onInstall: {},
                onFailure: { _ in failureCalled = true }
            ),
            onCheckpoint: { _, _, _ in }
        )
        #expect(player.replacingSourceName == "备用线")
        #expect(player.isReplacingSource)

        player.cancelSourceReplacement()
        #expect(player.replacingSourceName == nil)
        #expect(!player.isReplacingSource)
        #expect(!failureCalled)
    }
}
