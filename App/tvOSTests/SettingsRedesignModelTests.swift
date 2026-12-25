import XCTest
import UIKit
import DokiCore
import DokiDanmaku
@testable import Doki
@testable import DokiAppCore

/// Model/state coverage for SETTINGS-IMPL-001. These are domain and lifecycle
/// tests, not screenshots of the views: history action targets, focus choice,
/// per-service credential writes, bounded/cancellable connection checks and the
/// login form's cancellation generation.
@MainActor
final class SettingsRedesignModelTests: XCTestCase {
    // MARK: - History actions

    private func historyModel() -> AppModel {
        let model = makeModel()
        model.progress = ProgressBook()
        return model
    }

    func testFinishedHistoryRowPlaysItsOwnChapterNotTheNextOne() async throws {
        let app = historyModel()
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episodes = app.episodes(for: subject)
        try XCTSkipIf(episodes.count < 2, "fixture subject needs two chapters")
        // The finished chapter is old; a later chapter is newer and still
        // half-watched. The old implementation preferred "next episode" here.
        app.progress.record(subjectID: subject.id, episodeID: episodes[0].id,
                            positionSeconds: 1_440, durationSeconds: 1_440,
                            at: .now.addingTimeInterval(-7_200))
        app.progress.record(subjectID: subject.id, episodeID: episodes[1].id,
                            positionSeconds: 300, durationSeconds: 1_440,
                            at: .now.addingTimeInterval(-60))
        let finished = try XCTUnwrap(app.playbackHistoryItems.first { $0.entry.episodeID == episodes[0].id })
        XCTAssertFalse(finished.isResumable)
        XCTAssertEqual(finished.primaryAction, .rewatch)

        await app.playHistory(finished)
        let route = try XCTUnwrap(app.playerRoute)
        XCTAssertEqual(route.episodeID, episodes[0].id,
                       "A history row must play the chapter it shows")
        XCTAssertEqual(route.startAtSeconds, 0)
        app.dismissPlayer()
    }

    func testResumableHistoryRowStartsAtItsOwnPosition() async throws {
        let app = historyModel()
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episodes = app.episodes(for: subject)
        let episode = try XCTUnwrap(episodes.first)
        app.progress.record(subjectID: subject.id, episodeID: episode.id,
                            positionSeconds: 522, durationSeconds: 1_440)
        let item = try XCTUnwrap(app.playbackHistoryItems.first)
        XCTAssertEqual(item.primaryAction, .resume(522))

        await app.playHistory(item)
        let route = try XCTUnwrap(app.playerRoute)
        XCTAssertEqual(route.episodeID, episode.id)
        XCTAssertEqual(try XCTUnwrap(app.playerRoute?.startAtSeconds), 522, accuracy: 0.5)
        app.dismissPlayer()
    }

    func testExplicitNextChapterIsASeparateAction() async throws {
        let app = historyModel()
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episodes = app.episodes(for: subject)
        try XCTSkipIf(episodes.count < 2, "fixture subject needs two chapters")
        let first = episodes[0]
        app.progress.record(subjectID: subject.id, episodeID: first.id,
                            positionSeconds: 1_440, durationSeconds: 1_440)
        let item = try XCTUnwrap(app.playbackHistoryItems.first { $0.entry.episodeID == first.id })
        let next = try XCTUnwrap(app.historyNextEpisode(for: item))
        XCTAssertEqual(next.id, episodes[1].id)

        // The default action still plays this row's chapter.
        await app.playHistory(item)
        XCTAssertEqual(app.playerRoute?.episodeID, first.id)
        app.dismissPlayer()

        // The explicit action plays the next chapter from its start.
        await app.playHistory(item, next: true)
        XCTAssertEqual(app.playerRoute?.episodeID, next.id)
        XCTAssertEqual(app.playerRoute?.startAtSeconds, 0)
        app.dismissPlayer()
    }

    func testHistoryDefaultFocusPrefersRecentResumableRow() throws {
        let app = historyModel()
        let subjects = Array(app.library.subjects.prefix(2))
        try XCTSkipIf(subjects.count < 2, "fixture catalog needs two subjects")
        let s0Episodes = app.episodes(for: subjects[0])
        let s1Episodes = app.episodes(for: subjects[1])
        try XCTSkipIf(s0Episodes.count < 2 || s1Episodes.isEmpty, "fixture subjects need chapters")

        // Show 0 has an older resumable episode; Show 1 has a newer finished episode.
        // Because history is merged globally by subject, Show 0 is resumable and wins initial focus.
        app.progress.record(subjectID: subjects[0].id, episodeID: s0Episodes[0].id,
                            positionSeconds: 300, durationSeconds: 1_440,
                            at: .now.addingTimeInterval(-7_200))
        app.progress.record(subjectID: subjects[1].id, episodeID: s1Episodes[0].id,
                            positionSeconds: 1_440, durationSeconds: 1_440,
                            at: .now.addingTimeInterval(-60))
        let resumableGroup = try XCTUnwrap(app.playbackHistoryGroups.first { $0.subjectID == subjects[0].id })
        XCTAssertEqual(app.historyDefaultFocusID, AppModel.historyRowID(resumableGroup),
                       "The newest finished show must not win over a resumable one")

        // Adding a newer finished episode to Show 0 folds both episodes into one finished group.
        app.progress.record(subjectID: subjects[0].id, episodeID: s0Episodes[1].id,
                            positionSeconds: 1_440, durationSeconds: 1_440,
                            at: .now)
        let mergedShow0 = try XCTUnwrap(app.playbackHistoryGroups.first { $0.subjectID == subjects[0].id })
        XCTAssertEqual(mergedShow0.episodeCount, 2)
        XCTAssertEqual(mergedShow0.latest.entry.episodeID, s0Episodes[1].id)
        XCTAssertFalse(mergedShow0.isResumable)

        // All finished: the newest show is the entry point.
        let newest = try XCTUnwrap(app.playbackHistoryGroups.first)
        XCTAssertEqual(app.historyDefaultFocusID, AppModel.historyRowID(newest))

        // A stale focus id that no row owns falls back to the computed default.
        app.historyFocusID = "history-day-missing"
        XCTAssertEqual(app.historyDefaultFocusID, AppModel.historyRowID(newest))
        app.historyFocusID = AppModel.historyRowID(newest)
        XCTAssertEqual(app.historyDefaultFocusID, AppModel.historyRowID(newest))

        app.progress = ProgressBook()
        app.historyFocusID = nil
        XCTAssertEqual(app.historyDefaultFocusID, "history-go-discover")
    }

    func testDeletingHistoryKeepsManualWatchedStateAndServiceCredentials() throws {
        let app = makeModel()
        defer { TVCredentialStore.clearAll() }
        try app.saveDanmakuCredentials(appID: "app-1", secret: "secret-1")
        let subject = try XCTUnwrap(app.library.subjects.first)
        let episode = try XCTUnwrap(app.episodes(for: subject).first)
        app.progress.record(subjectID: subject.id, episodeID: episode.id,
                            positionSeconds: 300, durationSeconds: 1_440)
        app.manualWatchOverrides[episode.id] = true
        app.deletePlaybackHistory(episodeID: episode.id)
        XCTAssertNil(app.progress.position(for: episode.id))
        XCTAssertEqual(app.manualWatchOverrides[episode.id], true)
        XCTAssertEqual(app.serviceCredentials.dandanID, "app-1",
                       "Clearing a local history row must not touch service credentials")
    }

    // MARK: - Services

    func testSavingOneServiceNeverClearsTheOther() throws {
        let app = makeModel()
        defer { TVCredentialStore.clearAll() }
        try app.saveDanmakuCredentials(appID: "app-1", secret: "secret-1")
        XCTAssertEqual(app.danmakuConfigurationState, .saved)
        let revision = app.serviceConfigurationRevision

        try app.saveTMDBToken("tmdb-token-1")
        XCTAssertEqual(app.serviceCredentials.tmdb, "tmdb-token-1")
        XCTAssertEqual(app.serviceCredentials.dandanID, "app-1")
        XCTAssertEqual(app.serviceCredentials.dandanSecret, "secret-1")
        XCTAssertGreaterThan(app.serviceConfigurationRevision, revision)
        XCTAssertEqual(app.tmdbConfigurationState, .saved)

        // Empty drafts keep stored values. A half-filled update reuses the
        // other stored half instead of clearing it.
        try app.saveDanmakuCredentials(appID: "", secret: "")
        XCTAssertEqual(app.serviceCredentials.dandanID, "app-1")
        XCTAssertEqual(app.serviceCredentials.dandanSecret, "secret-1")
        try app.saveDanmakuCredentials(appID: "app-2", secret: "")
        XCTAssertEqual(app.serviceCredentials.dandanID, "app-2")
        XCTAssertEqual(app.serviceCredentials.dandanSecret, "secret-1",
                       "Updating one field must keep the stored secret")
        try app.saveTMDBToken("   ")
        XCTAssertEqual(app.serviceCredentials.tmdb, "tmdb-token-1")

        // A first-time configuration still needs both halves, and a missing
        // token cannot be "kept" when there is nothing saved yet.
        let fresh = makeModel()
        XCTAssertThrowsError(try fresh.saveDanmakuCredentials(appID: "only-app", secret: ""))
        XCTAssertEqual(fresh.danmakuConfigurationState, .notConfigured)
        XCTAssertThrowsError(try fresh.saveTMDBToken("  "))
        XCTAssertEqual(fresh.tmdbConfigurationState, .notConfigured)
    }

    func testServiceCheckRequiresConfigurationAndPublishesCategories() async {
        let app = makeModel()
        defer { TVCredentialStore.clearAll() }
        app.startServiceCheck(.tmdb)
        XCTAssertEqual(app.serviceChecks.state(.tmdb), .idle,
                       "An unconfigured service must not show a fake connection state")
    }

    func testServiceCheckResultForOlderRevisionIsDiscarded() async {
        let checks = ServiceConnectionCheckModel(timeout: 2)
        var revision = 0
        checks.check(.tmdb, revision: 0, currentRevision: { revision }) {
            .passed("old token")
        }
        // The user saves new credentials while the check is in flight.
        revision = 1
        await waitUntil { !checks.isChecking(.tmdb) }
        XCTAssertEqual(checks.state(.tmdb), .idle,
                       "A result for the previous credential revision must not be published")
    }

    func testServiceCheckPublishesFailureAndSupportsCancelAndTimeout() async {
        let checks = ServiceConnectionCheckModel(timeout: 2)
        checks.check(.danmaku, revision: 0, currentRevision: { 0 }) {
            throw DirectServiceError("服务拒绝了这组凭据。", status: 401, kind: .http)
        }
        await waitUntil { !checks.isChecking(.danmaku) }
        if case .result(let result) = checks.state(.danmaku) {
            XCTAssertEqual(result.category, .auth)
        } else {
            XCTFail("Authentication failure must be published as a result")
        }

        // Cancellation drops the wait instead of leaving "checking" forever.
        let slow = ServiceConnectionCheckModel(timeout: 30)
        slow.check(.tmdb, revision: 0, currentRevision: { 0 }) {
            try await Task.sleep(for: .seconds(20))
            return .passed("late")
        }
        XCTAssertTrue(slow.isChecking(.tmdb))
        slow.cancel(.tmdb)
        XCTAssertEqual(slow.state(.tmdb), .idle)
        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(slow.state(.tmdb), .idle)

        // A hanging request becomes a bounded timeout.
        let bounded = ServiceConnectionCheckModel(timeout: 0.15)
        bounded.check(.tmdb, revision: 0, currentRevision: { 0 }) {
            try await Task.sleep(for: .seconds(20))
            return .passed("too late")
        }
        await waitUntil { !bounded.isChecking(.tmdb) }
        if case .result(let result) = bounded.state(.tmdb) {
            XCTAssertEqual(result.category, .timeout)
        } else {
            XCTFail("A hanging check must end in a timeout result")
        }
    }

    // MARK: - Email sign-in form

    func testCaptchaFailureDoesNotTouchTheSubmitStateOrEmail() async {
        let flow = BangumiEmailLoginModel(
            fetchCaptcha: { throw DirectServiceError("验证码服务不可用。", kind: .network) },
            login: { _, _, _ in "token-abcdefghijklmnop" },
            complete: { _ in }
        )
        flow.email = "user@example.com"
        flow.loadCaptchaIfNeeded()
        await waitUntil { flow.captchaError != nil }
        XCTAssertEqual(flow.captchaError, "验证码服务不可用。")
        XCTAssertEqual(flow.email, "user@example.com")
        XCTAssertEqual(flow.submitState, .idle, "Captcha loading is not a sign-in attempt")
    }

    func testRefreshClearsCaptchaInputButKeepsCredentialsDraft() async {
        let flow = BangumiEmailLoginModel(
            fetchCaptcha: { Data([1, 2, 3]) },
            login: { _, _, _ in "token-abcdefghijklmnop" },
            complete: { _ in }
        )
        flow.email = "user@example.com"
        flow.password = "secret-password"
        flow.captcha = "7392"
        flow.loadCaptchaIfNeeded()
        await waitUntil { flow.captchaData != nil }
        flow.refreshCaptcha()
        XCTAssertEqual(flow.captcha, "")
        XCTAssertEqual(flow.email, "user@example.com")
        XCTAssertEqual(flow.password, "secret-password")
    }

    func testFailedSubmitClearsSecretsAndKeepsTheFormInPlace() async {
        let completeCalled = expectation(description: "complete must not run")
        completeCalled.isInverted = true
        let flow = BangumiEmailLoginModel(
            fetchCaptcha: { Data([1, 2, 3]) },
            login: { _, _, _ in throw DirectServiceError("邮箱或密码不正确。", status: 401, kind: .http) },
            complete: { _ in completeCalled.fulfill() }
        )
        flow.email = "user@example.com"
        flow.password = "secret-password"
        flow.captcha = "7392"
        flow.submit()
        await waitUntil { flow.submitError != nil }
        XCTAssertEqual(flow.submitState, .failed("邮箱或密码不正确。"))
        XCTAssertEqual(flow.password, "", "A failed attempt must not keep the password")
        XCTAssertFalse(flow.submitError?.contains("secret-password") ?? true)
        await fulfillment(of: [completeCalled], timeout: 0.2)
    }

    func testCancellingWhileSigningInPreventsCompletion() async {
        let signal = AsyncSignal()
        let completed = expectation(description: "complete must not run after cancel")
        completed.isInverted = true
        let flow = BangumiEmailLoginModel(
            fetchCaptcha: { Data([1, 2, 3]) },
            login: { _, _, _ in
                await signal.hit()
                try await Task.sleep(for: .seconds(5))
                return "token-abcdefghijklmnop"
            },
            complete: { _ in completed.fulfill() }
        )
        flow.email = "user@example.com"
        flow.password = "secret-password"
        flow.captcha = "7392"
        flow.submit()
        await waitUntil { await signal.count > 0 }
        flow.cancel()
        XCTAssertEqual(flow.submitState, .idle)
        XCTAssertEqual(flow.password, "")
        await fulfillment(of: [completed], timeout: 0.3)
    }

    func testTokenFormCompletesAndClearsTheSecret() async {
        let token = "personal-token-1234567890"
        let received = AsyncSignal()
        let flow = BangumiTokenLoginModel(complete: { value in await received.store(value) })
        flow.token = token
        flow.submit()
        await waitUntil { flow.submitState == .succeeded }
        XCTAssertEqual(flow.token, "")
        let stored = await received.storedText
        XCTAssertEqual(stored, token)
    }

    func testTokenFormFailureLeavesAnErrorAndNoSecret() async {
        let flow = BangumiTokenLoginModel(complete: { _ in
            throw DirectServiceError("个人令牌格式无效。")
        })
        flow.token = "short"
        flow.submit()
        await waitUntil { flow.submitError != nil }
        XCTAssertEqual(flow.submitState, .failed("个人令牌格式无效。"))
        XCTAssertEqual(flow.token, "")
    }

    // MARK: - Helpers

    private func makeModel() -> AppModel {
        // Never touch the user's real Keychain items from a test run.
        TVCredentialStore.testingNamespace = "settings-unit-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: "doki.settings.\(UUID().uuidString)")!
        let model = AppModel(defaults: defaults)
        model.progress = ProgressBook()
        model.manualWatchOverrides = [:]
        return model
    }

    private func waitUntil(timeout: TimeInterval = 3, _ condition: @MainActor () async -> Bool) async {
        let deadline = Date.now.addingTimeInterval(timeout)
        while Date.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// Small actor used instead of capturing non-Sendable test state in the flow's
/// `@Sendable` closures.
actor AsyncSignal {
    private(set) var count = 0
    private(set) var storedText: String?

    func hit() { count += 1 }

    func store(_ text: String) { storedText = text }
}
