import XCTest
import DokiCore
@testable import Doki
@testable import DokiAppCore

/// Opt-in live Bangumi account verification against the Simulator's signed-in
/// Keychain token. Every test copies the live token into an isolated test
/// Keychain namespace + isolated UserDefaults suite and performs strictly
/// read-only requests so the user's real Bangumi collections, watched marks,
/// sync server records, and saved login session are never modified.
@MainActor
final class LiveBangumiAccountTests: XCTestCase {
    private func requireLiveAccountSession() throws -> (token: String, progressSyncToken: String?) {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1",
            "Opt-in live Bangumi account check"
        )
        TVCredentialStore.testingNamespace = nil
        guard let token = TVCredentialStore.bangumiToken, !token.isEmpty else {
            throw XCTSkip("Requires a signed-in Bangumi token in Simulator Keychain")
        }
        let syncToken = TVCredentialStore.read("progressSyncToken")
            .flatMap { String(data: $0, encoding: .utf8) }
        return (token, syncToken)
    }

    private func makeIsolatedModel(token: String) throws -> (AppModel, UserDefaults, String) {
        let suite = "live-acct-qa.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let namespace = "live-acct-qa-\(UUID().uuidString)"
        TVCredentialStore.testingNamespace = namespace
        try TVCredentialStore.save(Data(token.utf8), name: "bangumi")
        let model = AppModel(defaults: defaults)
        return (model, defaults, suite)
    }

    private func cleanupIsolatedSession(_ defaults: UserDefaults, suite: String) {
        TVCredentialStore.clearAll()
        TVCredentialStore.testingNamespace = nil
        defaults.removePersistentDomain(forName: suite)
    }

    func testLiveBangumiProfileAndCollectionsLoadWithoutMutatingAccount() async throws {
        let (token, _) = try requireLiveAccountSession()
        let (model, defaults, suite) = try makeIsolatedModel(token: token)
        defer { cleanupIsolatedSession(defaults, suite: suite) }

        await model.restoreBangumiAccess()
        await model.refreshAccount()

        XCTAssertTrue(model.isBangumiSignedIn, "Real Bangumi token must validate /v0/me")
        XCTAssertFalse(model.accountSessionExpired)
        let accountID = try XCTUnwrap(model.directAccountID)
        XCTAssertGreaterThan(accountID, 0)
        XCTAssertEqual(model.accountScope, "direct:\(accountID)")
        XCTAssertNotNil(model.accountStatus?.bangumi)
        XCTAssertNil(model.accountError)
        XCTAssertTrue(model.syncQueue.items.isEmpty, "Read-only session must not enqueue Bangumi writes")
        print(
            "LIVE_ACCOUNT_CHECK collections=\(model.accountCollectionIDs.count) "
            + "watching=\(model.watchingCount) completed=\(model.completedCount) "
            + "rated=\(model.accountCollectionRates.count) tagged=\(model.accountCollectionTags.count)"
        )
    }

    func testLivePersonalDiscoveryExcludesCollectedShowsAndBuildsShelves() async throws {
        let (token, _) = try requireLiveAccountSession()
        let (model, defaults, suite) = try makeIsolatedModel(token: token)
        defer { cleanupIsolatedSession(defaults, suite: suite) }

        await model.refreshAccount()
        try await model.refreshResource(.calendar, force: true)
        try await model.refreshResource(.popular, force: true)
        await model.refreshPersonalDiscovery(force: true)

        let profile = model.personalInterestProfile()
        let personal = model.discoveryShelves.filter(\.kind.isPersonal)
        XCTAssertFalse(personal.isEmpty, "Signed-in account should produce personal or today-for-you shelves")
        let collected = model.accountCollectionIDs
        for shelf in personal {
            for item in shelf.picks {
                XCTAssertFalse(
                    collected.contains(item.id),
                    "Personal shelf \(shelf.kind.rawValue) must hard-exclude collected show \(item.id)"
                )
            }
        }
        print(
            "LIVE_PERSONAL_DISCOVERY seeds=\(profile.seeds.count) tags=\(profile.tags.count) "
            + "shelves=\(personal.map { "\($0.kind.rawValue):\($0.picks.count)" }.joined(separator: ","))"
        )
    }

    func testLiveEpisodeStatesMergeReadOnlyForCollectedSubject() async throws {
        let (token, _) = try requireLiveAccountSession()
        let (model, defaults, suite) = try makeIsolatedModel(token: token)
        defer { cleanupIsolatedSession(defaults, suite: suite) }

        await model.refreshAccount()
        let candidate = model.accountCollectionIDs
            .sorted()
            .compactMap { model.catalogSubjects[$0] }
            .first { $0.bgmSubjectId > 0 }
        let subject = try XCTUnwrap(candidate, "Expected at least one collected Bangumi subject")
        let episodes = try await model.catalogClient.episodes(subject.bgmSubjectId)
        model.catalogEpisodes[subject.id] = episodes.map { $0.episode(subjectID: subject.id) }

        await model.loadAccountEpisodeStates(subject, force: true)

        XCTAssertNotNil(model.remoteEpisodeStatesFetchedAt[subject.id])
        XCTAssertTrue(model.syncQueue.items.isEmpty, "Episode state merge must stay read-only")
        let watchedCount = model.remoteEpisodeStates.values.filter { $0 }.count
        print(
            "LIVE_EPISODE_STATES subject=\(subject.id) episodes=\(episodes.count) "
            + "mergedStates=\(model.remoteEpisodeStates.count) watched=\(watchedCount)"
        )
    }

    func testLiveLogoutAndRelaunchClearsFollowMarksAndPersonalShelves() async throws {
        let (token, _) = try requireLiveAccountSession()
        let (model, defaults, suite) = try makeIsolatedModel(token: token)
        defer { cleanupIsolatedSession(defaults, suite: suite) }

        await model.restoreBangumiAccess()
        await model.refreshAccount()
        try await model.refreshResource(.calendar, force: true)
        try await model.refreshResource(.popular, force: true)
        await model.refreshPersonalDiscovery(force: true)

        XCTAssertNil(model.accountError, "Account refresh failed: \(model.accountError ?? "")")
        let nonPlannedIDs = model.accountCollectionTypes
            .filter { $0.value != 1 && model.catalogSubjects[$0.key] != nil }
            .map(\.key)
        XCTAssertFalse(
            nonPlannedIDs.isEmpty,
            "Expected watching/completed/paused/dropped Bangumi subjects in catalogSubjects (collections=\(model.accountCollectionIDs.count))"
        )
        XCTAssertTrue(
            nonPlannedIDs.contains { model.catalogSubjects[$0]?.followState != .planned },
            "Signed-in catalog must carry non-planned follow states before logout"
        )
        XCTAssertTrue(
            model.discoveryShelves.contains { $0.kind.isPersonal },
            "Signed-in discovery must contain personal shelves before logout (shelves=\(model.discoveryShelves.map(\.kind.rawValue)))"
        )

        model.logoutBangumi(showNotice: false)
        XCTAssertFalse(model.isBangumiSignedIn)
        XCTAssertNil(TVCredentialStore.bangumiToken)
        XCTAssertTrue(nonPlannedIDs.allSatisfy { model.catalogSubjects[$0]?.followState == .planned })
        XCTAssertTrue(model.discoveryShelves.allSatisfy { !$0.kind.isPersonal })

        let relaunched = AppModel(defaults: defaults)
        XCTAssertFalse(relaunched.isBangumiSignedIn)
        XCTAssertTrue(nonPlannedIDs.allSatisfy { relaunched.catalogSubjects[$0]?.followState == .planned })
        XCTAssertTrue(relaunched.discoveryShelves.allSatisfy { !$0.kind.isPersonal })
        print("LIVE_LOGOUT_RELAUNCH verifiedCount=\(nonPlannedIDs.count) clearedFollows=true clearedPersonalShelves=true")
    }

    func testLiveProgressSyncPullsRealAccountRecordsReadOnly() async throws {
        let (token, syncToken) = try requireLiveAccountSession()
        let (model, defaults, suite) = try makeIsolatedModel(token: token)
        defer { cleanupIsolatedSession(defaults, suite: suite) }

        await model.restoreBangumiAccess()
        let accountID = try XCTUnwrap(model.directAccountID)
        let serverURL = ProcessInfo.processInfo.environment["DOKI_SYNC_TEST_URL"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try XCTSkipIf(serverURL.isEmpty, "Opt-in: set DOKI_SYNC_TEST_URL to test a live SyncServer instance")
        let config = ProgressSyncConfiguration(isEnabled: true, serverURL: serverURL)
        let client = ProgressSyncClient()
        let health: ProgressSyncHealth
        do {
            health = try await client.checkHealth(configuration: config, token: syncToken)
        } catch {
            throw XCTSkip("Live progress sync server unreachable: \(error.localizedDescription)")
        }
        XCTAssertTrue(health.ok)

        let userKey = ProgressSyncMerger.userKey(bangumiAccountID: accountID)
        let pullSnapshot = ProgressSyncMerger.makePushSnapshot(
            userKey: userKey,
            book: ProgressBook(),
            state: ProgressSyncState()
        )
        XCTAssertTrue(pullSnapshot.entries.isEmpty)
        XCTAssertTrue(pullSnapshot.deletions.isEmpty)
        XCTAssertNil(pullSnapshot.clearBefore)

        let response = try await client.sync(
            configuration: config,
            token: syncToken,
            userKey: userKey,
            snapshot: pullSnapshot
        )
        XCTAssertGreaterThanOrEqual(response.serverSeq, 0)
        XCTAssertEqual(response.userKey, userKey)

        var book = ProgressBook()
        var syncState = ProgressSyncState()
        let changed = ProgressSyncMerger.applyResponse(
            userKey: userKey,
            snapshot: pullSnapshot,
            response: response,
            book: &book,
            state: &syncState
        )
        print(
            "LIVE_PROGRESS_SYNC healthUsers=\(health.users) healthRecords=\(health.records) "
            + "pulledEntries=\(response.entries.count) serverSeq=\(response.serverSeq) "
            + "mergedChanged=\(changed) positions=\(book.positions.count)"
        )
    }
}
