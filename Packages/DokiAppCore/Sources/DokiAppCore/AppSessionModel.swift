import Foundation
import DokiCore

@MainActor
public extension AppModel {
    var permitsAppContent: Bool {
        _ = bangumiCredentialRevision
        #if DEBUG
        // Existing content fixtures never constitute a production login.
        if usesFixtures && !ProcessInfo.processInfo.arguments.contains("--demo-auth-required") { return true }
        #endif
        // App access is local-first. A saved credential opens the device UI
        // immediately; profile validation and account-scoped sync happen in
        // the background rather than behind a blocking launch page.
        return bangumiGuestMode || environment.credentialStore.bangumiToken != nil
    }

    func continueWithoutBangumi() {
        // End any prior authorization attempt before granting local-only
        // access. A delayed profile/401 response cannot restore that account.
        logoutBangumi(showNotice: false)
        bangumiGuestMode = true
    }

    func restoreBangumiAccess() async {
        guard !bangumiGuestMode, environment.credentialStore.bangumiToken != nil else { return }
        await refreshAccount()
    }

    func resetProtectedNavigation() {
        playbackSearchGeneration = UUID()
        sourceSelection = nil
        pendingResolvedRoute = nil
        automaticPlaybackBusy = false
        stopSourceAudit()
        dismissPlayer()
        discoverPath = []; catalogPath = []; libraryPath = []
        calendarPath = []; searchPath = []; profilePath = []; settingsPath = []
        selectedTab = .discover
        navigationExpanded = false
        catalogPreviewID = nil
        posterPreviewIDs = [:]
        discoverShelfPreviewID = nil
        discoverShelfPreviewVisible = false
    }

    #if DEBUG
    var authenticationFixtureEnabled: Bool {
        ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1"
            && ProcessInfo.processInfo.arguments.contains("--demo-auth-required")
            && environment.credentialStore.testingNamespace != nil
    }

    func configureAuthenticationFixture() {
        guard authenticationFixtureEnabled else { return }
        let args = ProcessInfo.processInfo.arguments
        if !args.contains("--demo-auth-preserve") {
            environment.credentialStore.clearAll()
            bangumiCredentialRevision &+= 1
            bangumiGuestMode = false
            demoAccountID = nil
            accountStatus = nil
            cachedAccount = nil
            accountScope = nil
            defaults.removeObject(forKey: "doki.fixture.account.v1")
            if args.contains("--demo-auth-saved-session") {
                try? environment.credentialStore.save(Data("doki-fixture-token-000001".utf8), name: "bangumi")
                bangumiCredentialRevision &+= 1
                cachedAccount = CachedBangumiAccount(id: 900002, username: "auth-fixture", nickname: "登录测试账号", avatar: nil)
                persistCachedAccount()
                activateDirectAccountScope(900002)
            }
        }
        demoAccountID = nil
        let responder = AuthenticationFixtureResponder(scenario: ProcessInfo.processInfo.environment["DOKI_AUTH_TEST_SCENARIO"] ?? "valid")
        directAccount = DirectBangumiClient(http: DirectHTTP { request, _ in
            try await responder.respond(request)
        })
    }
    #else
    var authenticationFixtureEnabled: Bool { false }
    #endif
}

#if DEBUG
private actor AuthenticationFixtureResponder {
    let scenario: String
    private var calls = 0
    init(scenario: String) { self.scenario = scenario }
    func respond(_ request: URLRequest) async throws -> DirectResponse {
        let url = request.url!
        if url.path == "/v0/me" {
            calls += 1
            if scenario == "offline" || (scenario == "recover" && calls == 1) { throw URLError(.notConnectedToInternet) }
            if scenario == "invalid" || (scenario == "retry" && calls == 1) {
                return .init(data: Data("{}".utf8), status: 401, url: url)
            }
            if scenario == "slow" { try await Task.sleep(for: .seconds(5)) }
            return .init(data: Data(#"{"id":900002,"username":"auth-fixture","nickname":"登录测试账号"}"#.utf8), status: 200, url: url)
        }
        return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), status: 200, url: url)
    }
}
#endif
