import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

@MainActor
@Suite("Account Episode States Concurrency", .serialized)
struct AccountEpisodeStatesRaceTests {
    private func makeModel() throws -> (suite: String, defaults: UserDefaults, model: AppModel) {
        let suite = "com.doki.account.epstates.race.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let creds = InMemoryCredentialStore()
        try creds.save(Data("synthetic-token".utf8), name: "bangumi")
        let env = PlatformEnvironment.testing(credentials: creds)
        let model = AppModel(defaults: defaults, environment: env)
        model.usesFixtures = false
        model.demoAccountID = nil
        return (suite, defaults, model)
    }

    private func makeSubject(id: Int) -> Subject {
        Subject(
            id: "bgm-\(id)",
            bgmSubjectId: id,
            title: "测试作品 \(id)",
            originalTitle: "Test \(id)",
            tagline: "",
            synopsis: "",
            year: 2026,
            season: "TV",
            genres: ["动画"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FB7299",
            rating: 8.5,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            posterURL: nil,
            airDate: "2026-01-01"
        )
    }

    @Test("Concurrent force reload joins in-flight task, runs follow-up once, and never recurses infinitely")
    func concurrentForceReloadDoesNotRecurseInfinitely() async throws {
        let (suite, defaults, model) = try makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }

        actor GatedBangumiStub {
            var episodeRequestsBySubject: [Int: Int] = [:]
            private var firstRequestStarted: CheckedContinuation<Void, Never>?
            private var releaseFirstRequest: CheckedContinuation<Void, Never>?
            private var activeGatedSubject: Int?
            private var gatedRequestEntered = false

            func armGate(for subjectID: Int) {
                activeGatedSubject = subjectID
                gatedRequestEntered = false
                firstRequestStarted = nil
                releaseFirstRequest = nil
            }

            func waitUntilFirstRequestEntered() async {
                if gatedRequestEntered { return }
                await withCheckedContinuation { cont in
                    firstRequestStarted = cont
                }
            }

            func releaseFirst() {
                releaseFirstRequest?.resume()
                releaseFirstRequest = nil
            }

            func handle(_ req: URLRequest) async -> DirectResponse {
                let url = req.url!
                if url.path == "/v0/me" {
                    let body = #"{"id":42,"username":"race_tester","nickname":"测试员"}"#
                    return .init(data: Data(body.utf8), status: 200, url: url)
                }
                if url.path == "/v0/users/race_tester/collections" {
                    let body = #"{"total":0,"data":[]}"#
                    return .init(data: Data(body.utf8), status: 200, url: url)
                }
                // Match /v0/users/-/collections/{subjectID}/episodes
                let parts = url.path.split(separator: "/")
                if parts.count == 6, parts[3] == "collections", parts[5] == "episodes", let subjectID = Int(parts[4]) {
                    let callNumber = (episodeRequestsBySubject[subjectID] ?? 0) + 1
                    episodeRequestsBySubject[subjectID] = callNumber
                    if subjectID == activeGatedSubject, callNumber == 1 {
                        await withCheckedContinuation { cont in
                            releaseFirstRequest = cont
                            gatedRequestEntered = true
                            firstRequestStarted?.resume()
                            firstRequestStarted = nil
                        }
                        let body = #"{"total":1,"data":[{"episode":{"id":\#(subjectID * 100 + 1)},"type":0}]}"#
                        return .init(data: Data(body.utf8), status: 200, url: url)
                    }
                    let body = #"{"total":1,"data":[{"episode":{"id":\#(subjectID * 100 + 1)},"type":2}]}"#
                    return .init(data: Data(body.utf8), status: 200, url: url)
                }
                return .init(data: Data("{}".utf8), status: 404, url: url)
            }
        }

        let stub = GatedBangumiStub()
        model.directAccount = DirectBangumiClient(http: DirectHTTP { req, _ in await stub.handle(req) })
        await model.refreshAccount()
        #expect(model.isBangumiSignedIn)

        // Run multiple rounds with multiple concurrent force waiters to exercise
        // both wake-up orders (initiator-first and waiter-first).
        for round in 0..<25 {
            let subjectID = 950_000 + round
            let episodeKey = "bgm-ep-\(subjectID * 100 + 1)"
            let subject = makeSubject(id: subjectID)

            await stub.armGate(for: subjectID)

            let initiator = Task { @MainActor in
                await model.loadAccountEpisodeStates(subject, force: false)
            }
            await stub.waitUntilFirstRequestEntered()

            let forceWaiter1 = Task { @MainActor in
                await model.loadAccountEpisodeStates(subject, force: true)
                return model.remoteEpisodeStates[episodeKey]
            }
            let forceWaiter2 = Task { @MainActor in
                await model.loadAccountEpisodeStates(subject, force: true)
                return model.remoteEpisodeStates[episodeKey]
            }

            // Let both force callers register on `episodeStateTasks[subject.id]`.
            await Task.yield()
            await Task.yield()
            #expect(model.episodeStateTasks[subject.id] != nil)
            #expect(model.episodeStateForcePending.contains(subject.id))

            await stub.releaseFirst()

            await initiator.value
            let seenByWaiter1 = await forceWaiter1.value
            let seenByWaiter2 = await forceWaiter2.value

            let count = await stub.episodeRequestsBySubject[subjectID] ?? 0
            #expect(count == 2)
            #expect(model.remoteEpisodeStates[episodeKey] == true)
            #expect(seenByWaiter1 == true)
            #expect(seenByWaiter2 == true)
            #expect(model.episodeStateTasks[subject.id] == nil)
            #expect(model.episodeStateTaskTokens[subject.id] == nil)
            #expect(!model.episodeStateForcePending.contains(subject.id))
        }
    }
}
