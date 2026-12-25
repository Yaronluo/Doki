import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

@MainActor
struct StudioProfileModelTests {
    private static var sharedResourcesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/SharedResources", isDirectory: true)
    }

    private func makeModel(fixtures: Bool = true) -> (suiteName: String, defaults: UserDefaults, model: AppModel) {
        let suiteName = "com.doki.appcore.studio.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)
        model.usesFixtures = fixtures
        if fixtures {
            model.installDiscoveryFixtures()
            model.installDiscoveryCurationFixtures()
        }
        return (suiteName, defaults, model)
    }

    @Test func appModelSeparatesStudiosAndBuildsRoutes() {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let subjectID = model.library.subjects[0].id
        model.staffCredits[subjectID] = [
            CatalogCredit(
                id: 2481,
                name: "京都アニメーション",
                type: 2,
                relation: "动画制作",
                images: .init(
                    large: "https://lain.bgm.tv/pic/crt/l/c3/e4/large-kyoani.jpg",
                    medium: "https://lain.bgm.tv/r/400/pic/crt/l/c3/e4/medium-kyoani.jpg"
                )
            ),
            CatalogCredit(
                id: 35711,
                name: "スタジオKAI",
                type: 2,
                relation: "动画制作",
                images: .init(
                    large: "https://lain.bgm.tv/pic/crt/l/studio-kai-large.jpg",
                    medium: "https://lain.bgm.tv/r/400/pic/crt/l/studio-kai-medium.jpg"
                )
            ),
            CatalogCredit(
                id: 985,
                name: "東宝",
                type: 2,
                relation: "製作",
                images: .init(large: "https://lain.bgm.tv/pic/crt/l/ec/11/985_prsn_UJiBF.jpg")
            ),
            CatalogCredit(id: 1001, name: "山田尚子", type: 1, relation: "监督")
        ]

        let studios = model.subjectStudios(for: subjectID)
        let people = model.subjectPersonalStaff(for: subjectID)

        #expect(studios.count == 3)
        #expect(studios[0].curatedStudioID == "kyoani")
        #expect(model.studioRoute(for: studios[0]) == .discoveryStudio("kyoani"))
        #expect(model.studioRoute(for: studios[1]) == .studioPerson(personID: 35711, fallbackName: "スタジオKAI"))
        #expect(people.map(\.name) == ["山田尚子"])

        // Curated flagship studios use the verified high-resolution TMDB
        // wordmark instead of Bangumi's 220px person raster.
        #expect(studios[0].imageURL?.absoluteString == "https://image.tmdb.org/t/p/w780/leZ8GPCL0GneHHayPVnXtB3p0We.png")
        // Non-curated companies keep large-first and ask the proxy for the
        // larger 600px rendition instead of accepting the API's 400px default.
        #expect(studios[1].imageURL?.absoluteString == "https://lain.bgm.tv/r/600/pic/crt/l/studio-kai-large.jpg")
        #expect(studios[2].imageURL?.absoluteString == "https://lain.bgm.tv/r/600/pic/crt/l/ec/11/985_prsn_UJiBF.jpg")
    }

    @Test func studioProfileModelAutoUpgradesKnownPersonIDToCuratedStudio() {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let browser = StudioProfileBrowseModel(
            app: model,
            target: .person(id: 2481, fallbackName: "京都アニメーション")
        )
        #expect(browser.curatedStudio?.id == "kyoani")
        #expect(browser.usesCuratedSearch)
        #expect(browser.facts.displayName == "京都动画")
    }

    @Test func studioProfileModelSupportsFilteringMasterpiecesAndChronology() async {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let browser = StudioProfileBrowseModel(app: model, target: .curated("kyoani"))
        await browser.loadInitial()

        #expect(browser.rawSubjects.count >= 9)
        #expect(browser.authoritativeTotalCount == browser.rawSubjects.count)
        #expect(browser.catalogCountLabel == "共 \(browser.rawSubjects.count) 部")
        #expect(!browser.facts.cleanedSummary.isEmpty)
        #expect(browser.facts.founded != nil)
        #expect(!browser.featuredMasterpieces.isEmpty)
        #expect(!browser.topGenreTags.isEmpty)
        #expect(!browser.decadeGroups.isEmpty)

        if let firstTag = browser.topGenreTags.first?.tag {
            browser.toggleTag(firstTag)
            #expect(browser.selectedTag == firstTag)
            #expect(browser.displayedSubjects.allSatisfy { $0.genres.contains(firstTag) })
            browser.toggleTag(firstTag)
            #expect(browser.selectedTag == nil)
        }

        browser.hideFollowed = true
        #expect(browser.pilgrimageFilter == .unwatchedOnly)
        browser.pilgrimageFilter = .watchedOnly
        #expect(!browser.hideFollowed)
        browser.pilgrimageFilter = .all

        await browser.updateSortMode(.latest)
        #expect(browser.sortMode == .latest)
        let years = browser.timelineYearGroups.map(\.year).filter { $0 > 0 }
        #expect(years == years.sorted(by: >))
        #expect(!browser.timelineEntries.isEmpty)
        #expect(browser.timelineEntries.first?.showYearLabel == true)
    }

    @Test func timelineStaysChronologicalAndIgnoresSortModeChanges() async {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let browser = StudioProfileBrowseModel(app: model, target: .curated("kyoani"))
        await browser.loadInitial()
        #expect(!browser.timelineEntries.isEmpty)

        func timelineIDs() -> [String] {
            browser.timelineEntries.map(\.subject.id)
        }

        func isStrictlyChronological() -> Bool {
            let entries = browser.timelineEntries
            for (lhs, rhs) in zip(entries, entries.dropFirst()) {
                let lYear = (1950...2100).contains(lhs.year) ? lhs.year : 0
                let rYear = (1950...2100).contains(rhs.year) ? rhs.year : 0
                if lYear != rYear {
                    if lYear < rYear { return false }
                    continue
                }
                let lScore = lhs.subject.rating ?? 0
                let rScore = rhs.subject.rating ?? 0
                if abs(lScore - rScore) > 0.01 {
                    if lScore < rScore { return false }
                } else if lhs.subject.title > rhs.subject.title {
                    return false
                }
            }
            return true
        }

        #expect(isStrictlyChronological())
        let baseline = timelineIDs()

        await browser.updateSortMode(.heat)
        #expect(browser.sortMode == .heat)
        #expect(isStrictlyChronological())
        #expect(timelineIDs() == baseline)

        await browser.updateSortMode(.latest)
        #expect(browser.sortMode == .latest)
        #expect(isStrictlyChronological())
        #expect(timelineIDs() == baseline)

        // Filtering via pilgrimage also re-buckets chronologically regardless of sort mode.
        browser.pilgrimageFilter = .unwatchedOnly
        #expect(isStrictlyChronological())
        let filteredBaseline = timelineIDs()
        await browser.updateSortMode(.score)
        #expect(isStrictlyChronological())
        #expect(timelineIDs() == filteredBaseline)
    }

    @Test func loadInitialIfNeededIsIdempotentAndPreservesFiltersAndSort() async {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let browser = StudioProfileBrowseModel(
            app: model,
            target: .person(id: 7, fallbackName: "京都动画")
        )
        await browser.loadInitialIfNeeded()
        #expect(browser.hasCompletedInitialLoad)
        #expect(!browser.rawSubjects.isEmpty)

        let rawIDs = browser.rawSubjects.map(\.id)
        let tag = browser.topGenreTags.first?.tag
        browser.selectedTag = tag
        browser.pilgrimageFilter = .unwatchedOnly
        browser.roleFilter = .animationProduction
        browser.sortMode = .latest
        let filteredIDs = browser.displayedSubjects.map(\.id)

        await browser.loadInitialIfNeeded()

        #expect(browser.rawSubjects.map(\.id) == rawIDs)
        #expect(browser.selectedTag == tag)
        #expect(browser.pilgrimageFilter == .unwatchedOnly)
        #expect(browser.roleFilter == .animationProduction)
        #expect(browser.sortMode == .latest)
        #expect(browser.displayedSubjects.map(\.id) == filteredIDs)
        #expect(browser.hasCompletedInitialLoad)
    }

    @Test func nonCuratedPersonKeepsLockedOrderAfterMetadataEnrichmentUntilSortChanges() async throws {
        let suiteName = "com.doki.appcore.studio.person.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = makeNonFixtureModel(defaults: defaults)
        defer { model.contentStore.clear() }

        func seed(_ id: Int, rating: Double, year: Int) -> Subject {
            Subject(
                id: "bgm-\(id)",
                bgmSubjectId: id,
                title: "作品 \(id)",
                originalTitle: "Work \(id)",
                tagline: "",
                synopsis: "",
                year: year,
                season: "TV",
                genres: [],
                posterAsset: nil,
                backdropAsset: nil,
                accentHex: "000000",
                rating: rating,
                totalEpisodes: 12,
                weekday: 0,
                broadcastTime: "",
                followState: .planned,
                updateState: .available,
                isSeasonPick: false
            )
        }
        model.catalogSubjects["bgm-101"] = seed(101, rating: 9.0, year: 2020)
        model.catalogSubjects["bgm-102"] = seed(102, rating: 8.0, year: 2021)

        let transport = StudioPersonMetadataTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )

        let browser = StudioProfileBrowseModel(
            app: model,
            target: .person(id: 9999, fallbackName: "独立制作社")
        )
        #expect(!browser.usesCuratedSearch)
        await browser.loadInitial()
        #expect(browser.hasCompletedInitialLoad)

        let initialOrder = browser.displayedSubjects.map(\.id)
        #expect(initialOrder == ["bgm-101", "bgm-102", "bgm-103"])

        var enriched = false
        for _ in 0..<100 {
            if browser.rawSubjects.first(where: { $0.id == "bgm-103" })?.rating == 9.5 {
                enriched = true
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(enriched)
        #expect(browser.displayedSubjects.first(where: { $0.id == "bgm-103" })?.year == 2024)
        // Background enrichment updates rating/year in place without shuffling.
        #expect(browser.displayedSubjects.map(\.id) == initialOrder)

        let worksRequestsBefore = await transport.worksRequests
        await browser.loadInitialIfNeeded()
        let worksRequestsAfter = await transport.worksRequests
        #expect(worksRequestsAfter == worksRequestsBefore)
        #expect(browser.displayedSubjects.map(\.id) == initialOrder)

        await browser.updateSortMode(.latest)
        #expect(browser.sortMode == .latest)
        #expect(browser.displayedSubjects.map(\.id) == ["bgm-103", "bgm-102", "bgm-101"])
    }

    @Test func curatedStudioPreviewWorksLoadFirstPageOnceAndSkipOnSecondCall() async throws {
        let suiteName = "com.doki.appcore.studio.curated.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = makeNonFixtureModel(defaults: defaults)
        defer { model.contentStore.clear() }

        var previewIDs: [String] = []
        for index in 1...6 {
            let id = "bgm-\(100 + index)"
            let subject = Subject(
                id: id,
                bgmSubjectId: 100 + index,
                title: "预览作品 \(index)",
                originalTitle: "Preview \(index)",
                tagline: "",
                synopsis: "",
                year: 2024,
                season: "TV",
                genres: ["治愈"],
                posterAsset: nil,
                backdropAsset: nil,
                accentHex: "000000",
                rating: 8.0,
                totalEpisodes: 12,
                weekday: 0,
                broadcastTime: "",
                followState: .planned,
                updateState: .available,
                isSeasonPick: false
            )
            model.catalogSubjects[id] = subject
            previewIDs.append(id)
        }
        model.curatedStudioItems["kyoani"] = previewIDs

        let transport = CuratedStudioPaginationTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )

        let browser = StudioProfileBrowseModel(app: model, target: .curated("kyoani"))
        #expect(browser.rawSubjects.map(\.id) == previewIDs)
        #expect(!browser.hasCompletedInitialLoad)
        #expect(browser.hasMore)

        await browser.loadInitialIfNeeded()

        let expectedIDs = previewIDs + ["bgm-201", "bgm-202", "bgm-203"]
        #expect(await transport.searchRequests == 1)
        #expect(browser.hasCompletedInitialLoad)
        #expect(!browser.hasMore)
        #expect(browser.rawSubjects.map(\.id) == expectedIDs)

        await browser.loadInitialIfNeeded()

        #expect(await transport.searchRequests == 1)
        #expect(browser.rawSubjects.map(\.id) == expectedIDs)
        #expect(browser.hasCompletedInitialLoad)
        #expect(browser.showcaseSubjects.count == 5)
        #expect(browser.showcaseSubjects.allSatisfy { expectedIDs.contains($0.id) })

        // Switching a curated studio to .latest must use a Bangumi-supported
        // search sort ("heat") and order results newest-first for both grid and timeline.
        await browser.updateSortMode(.latest)
        #expect(browser.error == nil)
        #expect(!browser.displayedSubjects.isEmpty)
        let years = browser.displayedSubjects.map(\.year)
        #expect(years == years.sorted(by: >))
        #expect(!browser.timelineYearGroups.isEmpty)
        #expect(browser.timelineEntries.count == browser.displayedSubjects.count)
    }

    @Test func studioProfileLogoURLsChainTMDBOverrideThenBangumi() async throws {
        let suiteName = "com.doki.appcore.studio.logochain.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = makeNonFixtureModel(defaults: defaults)
        defer { model.contentStore.clear() }

        let bangumiURL = try #require(URL(string: "https://lain.bgm.tv/pic/crt/l/b1/b1/645_prsn_jYa4W.jpg"))
        let tmdbURL = try #require(URL(string: "https://image.tmdb.org/t/p/w780/aniplex.png"))
        let transport = LogoChainTransport(bangumiImage: bangumiURL.absoluteString)
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )

        let browser = StudioProfileBrowseModel(app: model, target: .person(id: 645, fallbackName: "Aniplex"))
        await browser.loadInitial()
        let fallbackURL = BangumiImageRendition.url(bangumiURL, width: .hero)
        #expect(browser.logoURLs == [fallbackURL])

        model.studioLogoOverrides[645] = tmdbURL
        #expect(browser.logoURLs == [tmdbURL, fallbackURL])
        #expect(browser.logoURL == tmdbURL)

        let subjectID = model.library.subjects[0].id
        model.staffCredits[subjectID] = [
            CatalogCredit(
                id: 645,
                name: "Aniplex",
                type: 2,
                relation: "製作",
                images: .init(large: bangumiURL.absoluteString)
            )
        ]
        let studio = try #require(model.subjectStudios(for: subjectID).first)
        #expect(studio.imageURL == tmdbURL)
        #expect(studio.fallbackImageURL?.absoluteString == BangumiImageRendition.url(bangumiURL, width: .card).absoluteString)
        #expect(studio.logoURLs.first == tmdbURL)
        #expect(studio.logoURLs.count == 2)
    }

    @Test func studioRetryAfterPersonWorksFailureBypassesNegativeCache() async {
        let suiteName = "com.doki.appcore.studio.retry.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = makeNonFixtureModel(defaults: defaults)
        defer { model.contentStore.clear() }

        let transport = FlakyPersonWorksTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )

        let browser = StudioProfileBrowseModel(app: model, target: .person(id: 6006, fallbackName: "芳文社"))
        await browser.loadInitial()
        #expect(browser.error != nil)
        #expect(browser.rawSubjects.isEmpty)

        // Immediate retry must bypass ResourceCache's 30s failure backoff.
        await browser.loadMore()
        #expect(browser.error == nil)
        #expect(browser.rawSubjects.count == 1)
        #expect(browser.rawSubjects.first?.id == "bgm-88001")
    }

    @Test func studioReloadWorksBypassesOpenCircuitAndRecovers() async {
        let suiteName = "com.doki.appcore.studio.reload.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = makeNonFixtureModel(defaults: defaults)
        defer { model.contentStore.clear() }

        let transport = FlakyPersonWorksTransport()
        let policy = BangumiRoutePolicy(
            configuration: .init(mode: .official, circuitFailureThreshold: 1, circuitInitialOpenDuration: 120),
            transport: transport
        )
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(routePolicy: policy, cacheIdentity: UUID().uuidString)
        )

        let browser = StudioProfileBrowseModel(app: model, target: .person(id: 6006, fallbackName: "芳文社"))
        await browser.loadInitial()
        #expect(browser.error != nil)
        #expect(policy.circuitSnapshot.state == .open)

        // reloadWorks clears error first and must still pass force: true to bypass the open circuit.
        await browser.reloadWorks()
        #expect(browser.error == nil)
        #expect(browser.rawSubjects.count == 1)
        #expect(browser.rawSubjects.first?.id == "bgm-88001")
        #expect(policy.circuitSnapshot.state == .closed)
    }

    private func makeNonFixtureModel(defaults: UserDefaults) -> AppModel {
        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)
        model.usesFixtures = false
        model.hubURLString = ""
        model.bangumiRouteMode = .official
        return model
    }

}

private actor FlakyPersonWorksTransport: BangumiTransport {
    private var worksAttempts = 0

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path == "/v0/persons/6006/subjects" {
            worksAttempts += 1
            if worksAttempts == 1 {
                return BangumiHTTPResult(data: Data("rate limited".utf8), statusCode: 429)
            }
            return BangumiHTTPResult(
                data: Data(#"[{"id":88001,"type":2,"name":"K-ON!","name_cn":"轻音少女","staff":"原作"}]"#.utf8),
                statusCode: 200,
                headers: ["content-type": "application/json"]
            )
        }
        if path == "/v0/persons/6006" {
            return BangumiHTTPResult(
                data: Data(#"{"id":6006,"name":"芳文社","summary":"日本出版社","type":2}"#.utf8),
                statusCode: 200,
                headers: ["content-type": "application/json"]
            )
        }
        return BangumiHTTPResult(data: Data("{}".utf8), statusCode: 404)
    }
}

private actor CuratedStudioPaginationTransport: BangumiTransport {
    private(set) var searchRequests = 0

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path == "/v0/search/subjects" {
            searchRequests += 1
            let items = (201...203).map { id in
                #"{"id":\#(id),"type":2,"nsfw":false,"name":"Work \#(id)","name_cn":"作品 \#(id)","date":"2024-01-01","platform":"TV","rating":{"score":8.0,"total":120}}"#
            }.joined(separator: ",")
            return BangumiHTTPResult(
                data: Data(#"{"total":3,"data":[\#(items)]}"#.utf8),
                statusCode: 200
            )
        }
        if path.hasPrefix("/v0/persons/") {
            return BangumiHTTPResult(
                data: Data(#"{"id":2481,"name":"京都动画","summary":"测试厂牌","type":2}"#.utf8),
                statusCode: 200
            )
        }
        return BangumiHTTPResult(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200)
    }
}

private actor StudioPersonMetadataTransport: BangumiTransport {
    private(set) var worksRequests = 0

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        let payload: Any
        switch path {
        case "/v0/persons/9999":
            payload = ["id": 9999, "name": "独立制作社", "summary": "测试厂牌"]
        case "/v0/persons/9999/subjects":
            worksRequests += 1
            payload = (101...103).map { id in
                [
                    "id": id,
                    "type": 2,
                    "name": "Work \(id)",
                    "name_cn": "作品 \(id)",
                    "staff": "动画制作"
                ] as [String: Any]
            }
        case "/v0/subjects/103":
            try await Task.sleep(for: .milliseconds(90))
            payload = [
                "id": 103,
                "type": 2,
                "name": "Work 103",
                "name_cn": "作品 103",
                "date": "2024-04-01",
                "platform": "TV",
                "rating": ["score": 9.5, "total": 800]
            ] as [String: Any]
        default:
            return BangumiHTTPResult(data: Data("{}".utf8), statusCode: 404)
        }
        return BangumiHTTPResult(
            data: try JSONSerialization.data(withJSONObject: payload),
            statusCode: 200
        )
    }
}

private actor LogoChainTransport: BangumiTransport {
    let bangumiImage: String

    init(bangumiImage: String) {
        self.bangumiImage = bangumiImage
    }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        switch path {
        case "/v0/persons/645":
            let payload: [String: Any] = [
                "id": 645,
                "name": "Aniplex",
                "type": 2,
                "summary": "索尼音乐旗下动画公司",
                "images": ["large": bangumiImage],
                "infobox": [["key": "简体中文名", "value": "安尼普"]]
            ]
            return BangumiHTTPResult(
                data: try JSONSerialization.data(withJSONObject: payload),
                statusCode: 200
            )
        case "/v0/persons/645/subjects":
            return BangumiHTTPResult(data: Data("[]".utf8), statusCode: 200)
        default:
            return BangumiHTTPResult(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200)
        }
    }
}
