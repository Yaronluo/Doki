import XCTest
import DokiCore
@testable import Doki
@testable import DokiAppCore

@MainActor
final class BangumiAccessTests: XCTestCase {
    private var namespace = ""
    override func setUp() async throws {
        namespace = "auth-unit-" + UUID().uuidString
        TVCredentialStore.testingNamespace = namespace
    }
    override func tearDown() async throws {
        TVCredentialStore.clearAll()
        TVCredentialStore.testingNamespace = nil
        UserDefaults.standard.removePersistentDomain(forName: namespace)
    }
    private func model() -> AppModel {
        let app = AppModel(defaults: UserDefaults(suiteName: namespace)!)
        app.usesFixtures = false
        app.demoAccountID = nil
        return app
    }
    private func client(status: Int = 200, collections: Int = 200, delay: Duration = .zero) -> DirectBangumiClient {
        DirectBangumiClient(http: DirectHTTP { request, _ in
            if delay != .zero { try await Task.sleep(for: delay) }
            let me = request.url!.path == "/v0/me"
            return .init(data: Data((me ? #"{"id":73,"username":"gate-test","nickname":"测试用户"}"# : #"{"total":0,"data":[]}"#).utf8),
                         status: me ? status : collections, url: request.url!)
        })
    }
    private func seed(_ app: AppModel) throws {
        try TVCredentialStore.save(Data("fixture-token-1234567890".utf8), name: "bangumi")
        app.cachedAccount = .init(id: 73, username: "gate-test", nickname: "测试用户", avatar: nil)
        app.activateDirectAccountScope(73)
    }
    func testSavedSessionUnlocksBeforeValidationAndValidatesInBackground() async throws {
        let app = model(); try seed(app)
        XCTAssertTrue(app.isBangumiSignedIn)
        XCTAssertTrue(app.permitsAppContent)
        app.directAccount = client()
        await app.restoreBangumiAccess()
        XCTAssertTrue(app.permitsAppContent)
        XCTAssertTrue(app.isBangumiSignedIn)
        XCTAssertNotNil(app.accountStatus)
    }
    func testAnonymousAndMissingTokenStayLocked() async {
        let app = model()
        await app.restoreBangumiAccess()
        XCTAssertFalse(app.permitsAppContent)
    }
    func testOfflineSavedSessionKeepsLocalAccessAndCachedIdentity() async throws {
        let app = model(); try seed(app)
        XCTAssertTrue(app.permitsAppContent)
        app.directAccount = DirectBangumiClient(http: DirectHTTP { _, _ in throw URLError(.notConnectedToInternet) })
        await app.restoreBangumiAccess()
        XCTAssertTrue(app.permitsAppContent)
        XCTAssertFalse(app.accountSessionExpired)
        XCTAssertTrue(app.isBangumiSignedIn)
        XCTAssertNotNil(app.accountStatus)
        XCTAssertNotNil(app.accountError)
    }
    func testExpiredTokenKeepsLocalContentAndStopsAccountUse() async throws {
        let app = model(); try seed(app)
        app.catalogPath = [.subject("bgm-1")]
        app.navigationExpanded = true
        app.directAccount = client(status: 401)
        await app.refreshAccount()
        XCTAssertTrue(app.permitsAppContent)
        XCTAssertFalse(app.isBangumiSignedIn)
        XCTAssertTrue(app.accountSessionExpired)
        XCTAssertEqual(app.catalogPath, [.subject("bgm-1")])
        XCTAssertTrue(app.navigationExpanded)
        XCTAssertNil(app.accountStatus)
        XCTAssertEqual(app.profileDisplayName, "登录已失效")
        XCTAssertEqual(app.profileHandle, "请重新登录 Bangumi")
        XCTAssertEqual(app.settingsAccountValue, "授权已过期")
    }
    func testCollectionFailureDoesNotUndoSuccessfulIdentityValidation() async throws {
        let app = model(); try seed(app)
        app.directAccount = client(collections: 503)
        await app.restoreBangumiAccess()
        XCTAssertTrue(app.permitsAppContent)
        XCTAssertNotNil(app.accountError)
    }

    func testRejectedUnwatchStaysPendingWithoutCreatingParentCollection() async throws {
        let app = model()
        try seed(app)
        app.syncQueue.enqueue(scope: "direct:73", entity: "episode:2", value: 0, parent: "subject:1")
        app.directAccount = DirectBangumiClient(http: DirectHTTP { request, _ in
            XCTAssertEqual(request.httpMethod, "PATCH")
            XCTAssertEqual(request.url?.path, "/v0/users/-/collections/1/episodes")
            return .init(data: Data("{}".utf8), status: 404, url: request.url!)
        })
        await app.flushSyncIntents()
        XCTAssertEqual(app.syncQueue.items.first?.blockedHTTPStatus, 404)
        XCTAssertEqual(app.bangumiFailedSyncCount, 1)
        XCTAssertTrue(app.syncStatus.contains("操作仍保留"))
    }
    func testLoginSuccessAndLogoutRelaunchRequireLoginAgain() async throws {
        let app = model(); app.directAccount = client()
        try await app.importBangumiToken("fixture-token-1234567890")
        XCTAssertTrue(app.permitsAppContent)
        app.searchPath = [.subject("bgm-1")]
        app.logoutBangumi()
        XCTAssertFalse(app.permitsAppContent)
        XCTAssertNil(TVCredentialStore.bangumiToken)
        XCTAssertTrue(app.searchPath.isEmpty)
        XCTAssertFalse(AppModel(defaults: app.defaults).permitsAppContent)
    }
    func testLogoutWinsAgainstLateLoginProfileResponse() async throws {
        let app = model(); app.directAccount = client(delay: .milliseconds(80))
        let login = Task { try await app.importBangumiToken("fixture-token-1234567890") }
        try await Task.sleep(for: .milliseconds(15))
        app.logoutBangumi()
        do { try await login.value; XCTFail("A revoked login request must not commit") }
        catch is CancellationError { }
        XCTAssertFalse(app.permitsAppContent)
        XCTAssertNil(TVCredentialStore.bangumiToken)
        XCTAssertNil(app.cachedAccount)
    }
    func test401DuringSyncEndsAccountUseButKeepsLocalAccess() async throws {
        let app = model(); app.directAccount = client()
        try await app.importBangumiToken("fixture-token-1234567890")
        app.directAccount = client(status: 401, collections: 401)
        app.syncQueue.enqueue(scope: "direct:73", entity: "subject:1", value: 3, parent: nil)
        await app.flushSyncIntents()
        XCTAssertTrue(app.accountSessionExpired)
        XCTAssertFalse(app.isBangumiSignedIn)
        XCTAssertTrue(app.permitsAppContent)
    }
    func testOldAuthorization401CannotLockAReplacementSession() async throws {
        let app = model(); app.directAccount = client()
        // This is a previously used account: no automatic first-login backfill
        // task may race the explicitly awaited old-authorization flush.
        app.defaults.set(true, forKey: "doki.backfill.v2.direct:73")
        try await app.importBangumiToken("fixture-token-old-1234567890")
        app.directAccount = client(status: 401, collections: 401, delay: .milliseconds(100))
        app.syncQueue.enqueue(scope: "direct:73", entity: "subject:1", value: 3, parent: nil)
        let oldSync = Task { await app.flushSyncIntents() }
        try await Task.sleep(for: .milliseconds(20))
        app.directAccount = client()
        try await app.importBangumiToken("fixture-token-new-1234567890")
        await oldSync.value
        XCTAssertTrue(app.permitsAppContent)
        XCTAssertTrue(app.isBangumiSignedIn)
        XCTAssertFalse(app.accountSessionExpired)
    }
    func testExplicitSkipPersistsGuestAccessWithoutAnAccount() async {
        let app = model()
        app.continueWithoutBangumi()
        XCTAssertTrue(app.permitsAppContent)
        XCTAssertFalse(app.isBangumiSignedIn)
        XCTAssertTrue(AppModel(defaults: app.defaults).permitsAppContent)
        app.enqueueWatch(episodeID: "bgm-ep-1", bgmEpisodeID: 1, subjectBGMID: 2, watched: true)
        XCTAssertTrue(app.syncQueue.items.isEmpty, "Guest activity must not produce account writes")
    }
    func testSkipCancelsSavedAuthorizationWithoutLateAccountRestore() async throws {
        let app = model(); try seed(app)
        app.directAccount = client(delay: .milliseconds(80))
        let restore = Task { await app.restoreBangumiAccess() }
        try await Task.sleep(for: .milliseconds(15))
        app.continueWithoutBangumi()
        await restore.value
        XCTAssertTrue(app.permitsAppContent)
        XCTAssertTrue(app.bangumiGuestMode)
        XCTAssertFalse(app.isBangumiSignedIn)
        XCTAssertNil(app.cachedAccount)
        XCTAssertNil(TVCredentialStore.bangumiToken)
    }
    func testLoginAfterSkippingLeavesGuestModeAndValidatesNormally() async throws {
        let app = model(); app.continueWithoutBangumi()
        app.directAccount = client()
        try await app.importBangumiToken("fixture-token-1234567890")
        XCTAssertFalse(app.bangumiGuestMode)
        XCTAssertTrue(app.isBangumiSignedIn)
        XCTAssertTrue(app.permitsAppContent)
        XCTAssertTrue(AppModel(defaults: app.defaults).permitsAppContent,
                      "A saved real login opens local content immediately; validation runs in the background")
    }
    func testTransientFailureKeepsAnAlreadyValidatedSession() async throws {
        let app = model(); app.directAccount = client()
        try await app.importBangumiToken("fixture-token-1234567890")
        app.directAccount = DirectBangumiClient(http: DirectHTTP { _, _ in throw URLError(.notConnectedToInternet) })
        await app.refreshAccount()
        XCTAssertTrue(app.permitsAppContent)
    }
}
