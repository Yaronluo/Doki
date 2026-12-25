import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

@MainActor
struct CollectionReviewTests {
    @Test func validatesLengthAndDeduplicatesTagsInsteadOfTruncating() {
        let original = CollectionEditorDraft(rate: 7, tags: ["奇幻"], comment: "", isPrivate: true)
        var draft = original
        draft.comment = "  " + String(repeating: "👩🏻‍🚀", count: 380) + "\n"
        draft.tagsText = "旅途, 奇幻，旅途 治愈"
        #expect(draft.commentCount == 380)
        #expect(draft.validationError(comparedTo: original) == nil)
        #expect(draft.edits(comparedTo: original).comment == String(repeating: "👩🏻‍🚀", count: 380))
        #expect(draft.edits(comparedTo: original).tags == ["旅途", "奇幻", "治愈"])

        draft.comment = String(repeating: "字", count: 381)
        #expect(draft.validationError(comparedTo: original) == "短评超出 1 字")
        var legacy = original
        legacy.comment = String(repeating: "字", count: 400)
        draft = legacy
        draft.rate = 0
        #expect(draft.validationError(comparedTo: legacy) == nil)
        #expect(draft.edits(comparedTo: legacy) == CollectionEdits(rate: 0))
    }

    @Test func uncollectedReviewRequiresExplicitTrackingAndThenPersistsLocally() throws {
        let suite = "com.doki.review.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let environment = PlatformEnvironment.testing(credentials: InMemoryCredentialStore())
        let model = AppModel(defaults: defaults, environment: environment)
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":147,"type":2,"name":"测试作品"}"#.utf8)).subject()
        let original = model.collectionEditorDraft(for: subject)
        var draft = original
        draft.rate = 9
        draft.comment = "离线短评"
        draft.tagsText = "奇幻，奇幻，旅行"
        draft.isPrivate = true
        #expect(!model.saveCollectionEditorDraft(draft, original: original, subject: subject))
        #expect(!model.hasCollection(for: subject))
        #expect(model.collectionEditorDraft(for: subject) == original)

        model.setFollowState(subject, state: .completed)
        #expect(model.saveCollectionEditorDraft(draft, original: original, subject: subject))
        #expect(model.resolvedFollowState(for: subject.id) == .completed)
        #expect(model.collectionReviewSync(for: subject) == .local)

        let reopened = AppModel(defaults: defaults, environment: environment)
        let saved = reopened.collectionEditorDraft(for: subject)
        #expect(saved.rate == 9)
        #expect(saved.comment == "离线短评")
        #expect(saved.tags == ["奇幻", "旅行"])
        #expect(saved.isPrivate)
        #expect(reopened.resolvedFollowState(for: subject.id) == .completed)
    }

    @Test func refreshingPreservesFieldsTheUserAlreadyChanged() {
        let original = CollectionEditorDraft(rate: 0, tags: [], comment: "", isPrivate: false)
        let remote = CollectionEditorDraft(rate: 5, tags: ["既有标签"], comment: "既有短评", isPrivate: true)
        var draft = original
        draft.rate = 8
        draft.comment = "还在编辑"
        draft.refreshUneditedFields(from: remote, original: original)
        #expect(draft.rate == 8)
        #expect(draft.comment == "还在编辑")
        #expect(draft.tags == ["既有标签"])
        #expect(draft.isPrivate)
        #expect(draft.edits(comparedTo: remote) == CollectionEdits(rate: 8, comment: "还在编辑"))
    }

    @Test func refreshCollectionEditorDraftFetchesByUsernameAndListSyncCachesComment() async throws {
        let suite = "com.doki.review.remote.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let creds = InMemoryCredentialStore()
        try creds.save(Data("synthetic-token".utf8), name: "bangumi")
        let environment = PlatformEnvironment.testing(credentials: creds)
        let model = AppModel(defaults: defaults, environment: environment)
        model.usesFixtures = false
        model.demoAccountID = nil

        actor StubBangumi {
            var requestedPaths: [String] = []
            func handle(_ req: URLRequest) -> DirectResponse {
                let url = req.url!
                requestedPaths.append("\(req.httpMethod ?? "GET") \(url.path)")
                if url.path == "/v0/me" {
                    let body = #"{"id":42,"username":"frieren_fan","nickname":"芙莉莲"}"#
                    return .init(data: Data(body.utf8), status: 200, url: url)
                }
                if url.path == "/v0/users/frieren_fan/collections" {
                    let body = #"{"total":1,"data":[{"subject_id":400602,"type":2,"ep_status":28,"rate":10,"comment":"列表同步的短评","private":true,"tags":["奇幻","治愈"],"updated_at":"2026-12-06T10:00:00Z","subject":{"id":400602,"type":2,"name":"葬送のフリーレン","name_cn":"葬送的芙莉莲","eps":28}}]}"#
                    return .init(data: Data(body.utf8), status: 200, url: url)
                }
                if url.path == "/v0/users/frieren_fan/collections/400602" {
                    let body = #"{"type":2,"rate":10,"ep_status":28,"comment":"Bangumi 最新短评","private":false,"tags":["奇幻","史诗"]}"#
                    return .init(data: Data(body.utf8), status: 200, url: url)
                }
                return .init(data: Data("{}".utf8), status: 404, url: url)
            }
        }

        let stub = StubBangumi()
        model.directAccount = DirectBangumiClient(http: DirectHTTP { req, _ in await stub.handle(req) })

        await model.refreshAccount()
        let subject = try #require(model.subject(id: "bgm-400602"))

        // 1. Account list sync immediately caches comment & private so editor opens with 0ms comment
        let initialDraft = model.collectionEditorDraft(for: subject)
        #expect(initialDraft.rate == 10)
        #expect(initialDraft.comment == "列表同步的短评")
        #expect(initialDraft.tags == ["奇幻", "治愈"])
        #expect(initialDraft.isPrivate == true)

        // 2. Opening editor silently refreshes via GET /v0/users/{username}/collections/{subjectID} (never /-/)
        let refreshed = try #require(await model.refreshCollectionEditorDraft(for: subject))
        #expect(refreshed.rate == 10)
        #expect(refreshed.comment == "Bangumi 最新短评")
        #expect(refreshed.tags == ["奇幻", "史诗"])
        #expect(refreshed.isPrivate == false)

        let paths = await stub.requestedPaths
        #expect(paths.contains("GET /v0/users/frieren_fan/collections/400602"))
        #expect(!paths.contains("GET /v0/users/-/collections/400602"))
    }
}
