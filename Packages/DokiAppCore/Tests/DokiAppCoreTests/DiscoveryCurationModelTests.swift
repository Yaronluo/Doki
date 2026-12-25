import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

@MainActor
@Suite("Discovery curation model")
struct DiscoveryCurationModelTests {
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
        let suiteName = "com.doki.appcore.curation.\(UUID().uuidString)"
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

    @Test func planAHeroAndHonestTopTenLineup() throws {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer { defaults.removePersistentDomain(forName: suite) }

        for rank in 1...16 {
            let payload = Data(#"{"id":\#(rank),"type":2,"name":"Trending \#(rank)","rating":{"score":8.0,"total":500}}"#.utf8)
            let subject = try JSONDecoder().decode(CatalogSubject.self, from: payload).subject()
            model.catalogSubjects[subject.id] = subject
        }

        model.popularIsProvisional = true
        model.catalogPopular = ["bgm-1"]
        #expect(model.discoverHeroSubjects.map(\.id) == ["bgm-1"])
        #expect(model.discoverHeroBadge(for: "bgm-1") == "全站热播 #1")
        #expect(model.discoverPopularShelfSubjects.isEmpty)

        model.popularIsProvisional = false
        model.catalogPopular = (1...16).map { "bgm-\($0)" }
        #expect(model.discoverPopularShelfSubjects.map(\.id) == (1...10).map { "bgm-\($0)" })
        #expect(model.discoverHeroSubjects.count == 6)
        #expect(model.discoverHeroSubjects.first?.id == "bgm-1")
        #expect(Set(model.discoverHeroSubjects.map(\.id)).count == 6)
    }

    @Test func curationFixturesPopulateAllSections() {
        let (suite, defaults, model) = makeModel(fixtures: true)
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(!model.discoverDarkHorses.isEmpty)
        #expect(model.discoverEditorialCollections.count == 6)
        #expect(model.discoverStudios.count == 20)
        #expect(model.discoverRankings.count == 8)
        #expect(model.discoverGenres.count == 20)
        #expect(model.discoverCreators.count == 12)
        #expect(!model.discoverSchedule.items.isEmpty)
    }

    @Test func foregroundActivationRotatesPersonalDiscoveryEvenWithinRecommendationsTTL() async throws {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        model.selectedTab = .discover
        model.hubURLString = ""
        model.bangumiRouteMode = .official

        let seed1 = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":101,"type":2,"name":"Seed One","tags":[{"name":"奇幻","count":50},{"name":"冒险","count":40}]}"#.utf8)).subject()
        let seed2 = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":102,"type":2,"name":"Seed Two","tags":[{"name":"科幻","count":50},{"name":"悬疑","count":40}]}"#.utf8)).subject()
        model.catalogSubjects[seed1.id] = seed1
        model.catalogSubjects[seed2.id] = seed2
        model.accountCollectionIDs = [seed1.id, seed2.id]
        model.accountCollectionTypes = [seed1.id: 2, seed2.id: 2]
        model.accountCollectionRates = [seed1.id: 9, seed2.id: 9]
        model.accountCollectionTags = [seed1.id: ["奇幻", "冒险"], seed2.id: ["科幻", "悬疑"]]

        let transport = CurationRefreshTestTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        )
        model.cachedBgmlistClient = DirectBgmlistClient(http: DirectHTTP { request, _ in
            .init(data: Data(#"{"items":[]}"#.utf8), status: 200, url: request.url!)
        })
        model.catalogPopular = (1...16).map { "bgm-\($0)" }
        model.catalogDays = [DiscoveryPolicy.calendar.component(.weekday, from: .now): ["bgm-101"]]
        model.discoveryShelves = [DiscoveryShelf(kind: .season, title: "本季值得追", day: DiscoveryPolicy.day(.now), picks: [DiscoveryPick(subjectID: "bgm-201", reason: "r", family: 201)])]
        model.discoveryCurationUpdatedAt = .now
        model.discoveryCurationStudiosAt = .now
        model.discoveryCurationCreatorsAt = .now
        model.discoveryCurationLoadedSource = model.catalogReadIdentity
        model.curatedDarkHorseIDs = ["bgm-101"]
        model.curatedCollectionItems = ["weekend-binge-12": ["bgm-101"]]
        model.curatedRankingItems = ["bgm-all-time": ["bgm-101"]]
        model.curatedStudioItems = Dictionary(uniqueKeysWithValues: DiscoveryCuration.studios.map { ($0.id, ["bgm-101"]) })
        model.curatedCreatorAvatars = Dictionary(uniqueKeysWithValues: DiscoveryCuration.creators.map { ($0.personID, URL(string: "https://lain.bgm.tv/pic/crt/l/00.jpg")!) })

        model.defaults.set(Date(), forKey: model.refreshKey(.popular))
        model.defaults.set(Date(), forKey: model.refreshKey(.calendar))
        model.defaults.set(Date(), forKey: model.refreshKey(.recommendations))
        model.defaults.set(Date(), forKey: model.refreshKey(.account))
        model.lifecycleRefreshSource = model.catalogReadIdentity

        await model.refreshAfterActivation(entering: true)
        let firstSalt = model.personalRowSalt
        let firstSeeds = model.personalDisplayedSeedIDs
        let firstTitles = model.discoverPersonalShelves.map(\.title)
        #expect(!model.personalSeedNeedsRotate)
        #expect(!firstTitles.isEmpty)
        #expect(!firstSeeds.isEmpty)

        // Immediate foreground re-entry stays inside the six-hour cooldown.
        await model.refreshAfterActivation(entering: true)
        #expect(model.personalRowSalt == firstSalt)
        #expect(model.personalDisplayedSeedIDs == firstSeeds)
        #expect(model.discoverPersonalShelves.map(\.title) == firstTitles)

        // A tab switch or periodic refresh is not a foreground entry, even
        // after the cooldown has elapsed.
        model.defaults.set(Date().addingTimeInterval(-(personalRotationInterval + 60)),
                           forKey: model.personalRotationDefaultsKey)
        await model.refreshAfterActivation(entering: false)
        #expect(model.personalRowSalt == firstSalt)
        #expect(model.personalDisplayedSeedIDs == firstSeeds)

        // The next genuine foreground rotates once and keeps the new rows.
        await model.refreshAfterActivation(entering: true)
        #expect(model.personalRowSalt == firstSalt + 1)
        #expect(!model.personalSeedNeedsRotate)
        let rotatedSeeds = model.personalDisplayedSeedIDs
        #expect(!rotatedSeeds.isEmpty)

        // Forced rebuilds (account collection landing, 12h TTL) may refetch
        // candidates but must not rotate seeds again.
        await model.refreshPersonalDiscovery(force: true)
        #expect(model.personalRowSalt == firstSalt + 1)
        #expect(model.personalDisplayedSeedIDs == rotatedSeeds)
    }

    @Test func curationFailureDoesNotStampFreshAndSetsRetryBackoff() async {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        model.selectedTab = .discover
        model.hubURLString = ""
        model.bangumiRouteMode = .official

        let transport = CurationRefreshTestTransport()
        await transport.setOffline(true)
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        )

        await model.refreshDiscoveryCuration()
        #expect(model.discoveryCurationUpdatedAt == nil)
        #expect(model.discoveryCurationFailures == 1)
        #expect(model.discoveryCurationRetryAfter != nil)
        #expect(!model.needsDiscoveryCurationRefresh(), "Should respect retry backoff before retry window expires")
        #expect(model.nextAutomaticRefreshDelay() <= 10)

        await transport.setOffline(false)
        model.discoveryCurationRetryAfter = nil
        await model.refreshDiscoveryCuration()
        #expect(model.discoveryCurationUpdatedAt != nil)
        #expect(model.discoveryCurationFailures == 0)
        #expect(model.discoveryCurationRetryAfter == nil)
        #expect(!model.curatedDarkHorseIDs.isEmpty)
    }

    @Test func curationRefreshesIndependentlyAfterSixHoursWithoutWaitingTwelveHours() async {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        model.selectedTab = .discover
        model.hubURLString = ""
        model.bangumiRouteMode = .official

        let transport = CurationRefreshTestTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        )
        model.cachedBgmlistClient = DirectBgmlistClient(http: DirectHTTP { request, _ in
            .init(data: Data(#"{"items":[]}"#.utf8), status: 200, url: request.url!)
        })
        model.catalogPopular = (1...16).map { "bgm-\($0)" }
        model.catalogDays = [DiscoveryPolicy.calendar.component(.weekday, from: .now): ["bgm-101"]]
        model.discoveryShelves = [DiscoveryShelf(kind: .season, title: "本季值得追", day: DiscoveryPolicy.day(.now), picks: Array(repeating: DiscoveryPick(subjectID: "bgm-201", reason: "r", family: 201), count: 12))]
        model.defaults.set(Date(), forKey: model.refreshKey(.popular))
        model.defaults.set(Date(), forKey: model.refreshKey(.calendar))
        model.defaults.set(Date(), forKey: model.refreshKey(.recommendations))
        model.defaults.set(Date(), forKey: model.refreshKey(.account))
        model.lifecycleRefreshSource = model.catalogReadIdentity

        let sevenHoursAgo = Date().addingTimeInterval(-7 * 3600)
        model.discoveryCurationUpdatedAt = sevenHoursAgo
        model.discoveryCurationStudiosAt = .now
        model.discoveryCurationCreatorsAt = .now
        model.discoveryCurationLoadedSource = model.catalogReadIdentity
        model.curatedDarkHorseIDs = ["bgm-999"]
        model.curatedCollectionItems = ["weekend-binge-12": ["bgm-999"]]
        model.curatedRankingItems = ["bgm-all-time": ["bgm-999"]]
        model.curatedStudioItems = Dictionary(uniqueKeysWithValues: DiscoveryCuration.studios.map { ($0.id, ["bgm-999"]) })
        model.curatedCreatorAvatars = Dictionary(uniqueKeysWithValues: DiscoveryCuration.creators.map { ($0.personID, URL(string: "https://lain.bgm.tv/pic/crt/l/00.jpg")!) })

        #expect(model.needsDiscoveryCurationRefresh())
        await model.refreshAfterActivation(entering: false)
        #expect(await transport.searchCount > 0)
        #expect(model.discoveryCurationUpdatedAt != sevenHoursAgo)
        #expect(!model.curatedDarkHorseIDs.contains("bgm-999"))
    }

    private func installCollectionPreviewTransport(
        _ transport: CollectionPreviewTestTransport,
        on model: AppModel
    ) {
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )
    }

    @Test func allCollectionCardsFillTheirPreviewsOnFirstBrowse() async throws {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        model.hubURLString = ""
        model.bangumiRouteMode = .official
        let transport = CollectionPreviewTestTransport()
        installCollectionPreviewTransport(transport, on: model)

        let collections = DiscoveryCuration.allCollections(at: .now)
        #expect(collections.count >= 22)
        #expect(model.curatedCollectionItems.isEmpty)

        await model.loadCollectionPreviewsIfNeeded()
        #expect(collections.allSatisfy { (model.curatedCollectionItems[$0.id] ?? []).count == 6 })
        let lead = try #require(model.curatedCollectionItems[collections[0].id]?.first)
        #expect(model.catalogSubjects[lead] != nil)
        #expect(model.discoverEditorialCollections.count == 6)
        #expect(model.discoverEditorialCollections.allSatisfy { !$0.subjects.isEmpty })
        let searches = await transport.searchCount
        #expect(searches == collections.count)

        // Cards that already have a preview do not re-request on re-entry.
        await model.loadCollectionPreviewsIfNeeded()
        #expect(await transport.searchCount == searches)
    }

    @Test func collectionPreviewTransportFailuresRetryOnTheNextVisit() async throws {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        model.hubURLString = ""
        model.bangumiRouteMode = .official
        let transport = CollectionPreviewTestTransport()
        installCollectionPreviewTransport(transport, on: model)

        await transport.setOffline(true)
        await model.loadCollectionPreviewsIfNeeded()
        #expect(model.curatedCollectionItems.isEmpty)

        // The failed pass must not throttle: once online, the next visit fills
        // every card. A fresh cache identity avoids the client's error backoff.
        await transport.setOffline(false)
        installCollectionPreviewTransport(transport, on: model)
        await model.loadCollectionPreviewsIfNeeded()
        #expect(DiscoveryCuration.allCollections(at: .now).allSatisfy {
            (model.curatedCollectionItems[$0.id] ?? []).count == 6
        })
    }

    @Test func emptyCollectionAnswersThrottleUntilTheAttemptLifetime() async throws {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        model.hubURLString = ""
        model.bangumiRouteMode = .official
        let transport = CollectionPreviewTestTransport()
        await transport.setEmptyAnswers(true)
        installCollectionPreviewTransport(transport, on: model)

        let collections = DiscoveryCuration.allCollections(at: .now)
        await model.loadCollectionPreviewsIfNeeded()
        #expect(model.curatedCollectionItems.isEmpty)
        let answered = await transport.searchCount
        #expect(answered == collections.count)

        // Answered-but-empty searches are throttled for the session window.
        await model.loadCollectionPreviewsIfNeeded()
        #expect(await transport.searchCount == answered)

        // After the window the page retries and fills the cards.
        let stale = Date.now.addingTimeInterval(-AppModel.collectionPreviewAttemptLifetime - 1)
        model.collectionPreviewAttempts = model.collectionPreviewAttempts.mapValues { _ in stale }
        await transport.setEmptyAnswers(false)
        installCollectionPreviewTransport(transport, on: model)
        await model.loadCollectionPreviewsIfNeeded()
        #expect(await transport.searchCount == answered + collections.count)
        #expect(collections.allSatisfy { (model.curatedCollectionItems[$0.id] ?? []).count == 6 })
    }

    @Test func layoutVisibilityPersistsAndResets() {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(model.discoverySectionLayout.isVisible(.studios))
        model.setDiscoverySectionVisible(.studios, false)
        #expect(!model.discoverySectionLayout.isVisible(.studios))

        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let reloaded = AppModel(defaults: defaults, environment: env)
        #expect(!reloaded.discoverySectionLayout.isVisible(.studios))

        reloaded.resetDiscoveryLayout()
        #expect(reloaded.discoverySectionLayout.isVisible(.studios))
    }

    @Test func openCatalogWithGenreAppliesQueryAndSwitchesTab() {
        let (suite, defaults, model) = makeModel(fixtures: true)
        defer { defaults.removePersistentDomain(forName: suite) }

        model.catalogPath = [.subject("demo-subject-01")]
        model.openCatalogWithGenre("悬疑")
        #expect(model.selectedTab == .catalog)
        #expect(model.catalogPath.isEmpty)
        #expect(model.catalogBrowser.query.tag == "悬疑")
        #expect(model.catalogBrowser.query.sort == .heat)
    }

    @Test func destinationBrowseModelHandlesRankingStudioSortAndHideFollowed() async {
        let (suite, defaults, model) = makeModel(fixtures: true)
        defer { defaults.removePersistentDomain(forName: suite) }

        let rankingModel = DiscoveryDestinationBrowseModel(app: model, destination: .ranking("bgm-all-time"))
        #expect(rankingModel.showsRankBadges)
        #expect(!rankingModel.showsSortMenu)
        await rankingModel.loadMore()
        let initialCount = rankingModel.displayedSubjects.count
        #expect(initialCount > 0)

        if let first = rankingModel.displayedSubjects.first {
            model.followOverrides[first.id] = .watching
            rankingModel.hideFollowed = true
            #expect(!rankingModel.displayedSubjects.contains(where: { $0.id == first.id }))
        }

        let studioModel = DiscoveryDestinationBrowseModel(app: model, destination: .studio("kyoani"))
        #expect(studioModel.showsSortMenu)
        await studioModel.updateStudioSort(.latest)
        #expect(studioModel.studioSort == .latest)
        #expect(!studioModel.displayedSubjects.isEmpty)
    }

    @Test func destinationBrowseLoadInitialIfNeededIsIdempotentAndPreservesFilters() async {
        let (suite, defaults, model) = makeModel(fixtures: true)
        defer { defaults.removePersistentDomain(forName: suite) }

        let studioModel = DiscoveryDestinationBrowseModel(app: model, destination: .studio("kyoani"))
        await studioModel.loadInitialIfNeeded()
        #expect(studioModel.hasLoadedPage)
        #expect(!studioModel.displayedSubjects.isEmpty)

        await studioModel.updateStudioSort(.latest)
        if let first = studioModel.displayedSubjects.first {
            model.followOverrides[first.id] = .watching
        }
        studioModel.hideFollowed = true
        let rawIDs = studioModel.rawSubjects.map(\.id)
        let displayedIDs = studioModel.displayedSubjects.map(\.id)

        await studioModel.loadInitialIfNeeded()

        #expect(studioModel.studioSort == .latest)
        #expect(studioModel.hideFollowed)
        #expect(studioModel.rawSubjects.map(\.id) == rawIDs)
        #expect(studioModel.displayedSubjects.map(\.id) == displayedIDs)
        #expect(studioModel.hasLoadedPage)

        let personal = DiscoveryDestinationBrowseModel(app: model, destination: .personalShelf("seedForYou"))
        #expect(personal.hasLoadedPage)
        #expect(!personal.hasMore)
    }

    @Test func emptyUserCollectionTagsDoNotShadowSubjectTags() throws {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer { defaults.removePersistentDomain(forName: suite) }

        let slim = try JSONDecoder().decode(
            CatalogSubject.self,
            from: Data(#"{"id":400602,"type":2,"name":"Frieren","name_cn":"葬送的芙莉莲","score":8.5,"collection_total":25000,"tags":[{"name":"治愈","count":8000},{"name":"奇幻","count":6500},{"name":"恶搞","count":10}]}"#.utf8)
        )
        model.mergeCatalog(slim)
        model.accountCollectionIDs = ["bgm-400602"]
        model.accountCollectionTypes = ["bgm-400602": 2]
        model.accountCollectionRates = ["bgm-400602": 9]
        model.accountCollectionTags = ["bgm-400602": []] // Real Bangumi users often leave entry.tags empty
        model.accountSubjectTags = ["bgm-400602": slim.tags ?? []]

        let profile = model.personalInterestProfile()
        let liked = profile.likedTags.map(\.name)
        #expect(liked.contains("治愈"))
        #expect(liked.contains("奇幻"))
        #expect(!liked.contains("恶搞"))
        #expect(profile.seeds.map(\.subjectID) == ["bgm-400602"])
    }

    @Test func personalShelfHasMoreAndBrowseModelExposeFullQualifiedPool() {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer { defaults.removePersistentDomain(forName: suite) }

        for id in 1...30 {
            let sub = Subject(
                id: "bgm-\(id)", bgmSubjectId: id, title: "番剧 \(id)", originalTitle: "Show \(id)",
                tagline: "", synopsis: "", year: 2024, season: "TV", genres: ["日常"],
                posterAsset: nil, backdropAsset: nil, accentHex: "8BB8C8",
                rating: 8.0, totalEpisodes: 12, weekday: 1, broadcastTime: "",
                followState: .planned, updateState: .scheduled, isSeasonPick: false
            )
            model.catalogSubjects[sub.id] = sub
        }
        model.accountCollectionTypes = ["bgm-99": 2]
        model.accountCollectionRates = ["bgm-99": 9]
        model.accountSubjectTags = ["bgm-99": [CatalogSubject.Tag(name: "日常", count: 100)]]

        let largePicks = (1...14).map { DiscoveryPick(subjectID: "bgm-\($0)", reason: "r", family: $0) }
        let smallPicks = (21...26).map { DiscoveryPick(subjectID: "bgm-\($0)", reason: "r", family: $0) }
        model.discoveryShelves = [
            DiscoveryShelf(kind: .seedForYou, title: "因为你喜欢《X》", day: DiscoveryPolicy.day(.now), picks: largePicks),
            DiscoveryShelf(kind: .forYouHighRated, title: "一口气刷完 · 你的菜", day: DiscoveryPolicy.day(.now), picks: smallPicks)
        ]

        // Homepage shows max 10 for seedForYou; browse model sees all 14.
        #expect(model.discoverPersonalShelves.first { $0.kind == .seedForYou }?.picks.count == 10)
        #expect(model.personalShelfHasMore(.seedForYou))
        let largeBrowse = DiscoveryBrowseModel(app: model, shelfID: DiscoveryKind.seedForYou.rawValue)
        #expect(largeBrowse.subjects.count == 14)

        // When full count <= homepage count, personalShelfHasMore is false (no empty See All).
        #expect(!model.personalShelfHasMore(.forYouHighRated))
    }

    @Test func seedWithEmptyRecallNeverStealsAnotherSeedsHits() async throws {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        model.hubURLString = ""
        model.bangumiRouteMode = .official

        let seed1 = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":400602,"type":2,"name":"Frieren","name_cn":"葬送的芙莉莲","score":8.5,"collection_total":25000,"tags":[{"name":"旅行","count":4000},{"name":"奇幻","count":3500}]}"#.utf8)).subject()
        let seed2 = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":160209,"type":2,"name":"Kimi no Na wa.","name_cn":"你的名字。","score":8.4,"collection_total":30000,"tags":[{"name":"恋爱","count":6000},{"name":"新海诚","count":5000}]}"#.utf8)).subject()
        model.catalogSubjects[seed1.id] = seed1
        model.catalogSubjects[seed2.id] = seed2
        model.accountCollectionIDs = [seed1.id, seed2.id]
        model.accountCollectionTypes = [seed1.id: 2, seed2.id: 2]
        model.accountCollectionRates = [seed1.id: 10, seed2.id: 9]
        model.accountSubjectTags = [
            seed1.id: [CatalogSubject.Tag(name: "旅行", count: 4000), CatalogSubject.Tag(name: "奇幻", count: 3500)],
            seed2.id: [CatalogSubject.Tag(name: "恋爱", count: 6000), CatalogSubject.Tag(name: "新海诚", count: 5000)]
        ]
        model.accountSubjectMetaTags = [
            seed1.id: ["TV", "奇幻"],
            seed2.id: ["剧场版", "恋爱"]
        ]

        let transport = IsolatedSeedTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        )

        await model.refreshPersonalDiscovery(force: true)
        let seedShelves = model.discoverPersonalShelves.filter { $0.kind == .seedForYou || $0.kind == .seedForYouB }
        // Seed 1 (Frieren) returned 0 hits; Seed 2 (Your Name) succeeded. Seed 1 must be omitted, NOT populated with Seed 2's recs!
        #expect(seedShelves.count == 1)
        #expect(seedShelves.first?.title == "因为你喜欢《你的名字。》")
        let pickedIDs = Set(seedShelves.first?.picks.map(\.subjectID) ?? [])
        #expect(pickedIDs.isSubset(of: Set((5001...5006).map { "bgm-\($0)" })))
    }

    @Test func bingeYourDishFiltersCompletedShortAndTasteMatchedWithoutTopRatedPad() async throws {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        model.hubURLString = ""
        model.bangumiRouteMode = .official

        let seed = try JSONDecoder().decode(
            CatalogSubject.self,
            from: Data(#"{"id":101,"type":2,"name":"Aria","name_cn":"水星领航员","score":8.7,"collection_total":15000,"tags":[{"name":"治愈","count":6000},{"name":"日常","count":5000}]}"#.utf8)
        ).subject()
        model.catalogSubjects[seed.id] = seed
        model.accountCollectionIDs = [seed.id]
        model.accountCollectionTypes = [seed.id: 2]
        model.accountCollectionRates = [seed.id: 9]
        model.accountSubjectTags = [seed.id: [CatalogSubject.Tag(name: "治愈", count: 6000), CatalogSubject.Tag(name: "日常", count: 5000)]]

        let transport = BingeTasteTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(routePolicy: .init(configuration: .init(mode: .official), transport: transport), cacheIdentity: UUID().uuidString)
        )

        await model.refreshPersonalDiscovery(force: true)
        let bingeShelf = model.discoverPersonalShelves.first { $0.kind == .forYouHighRated }
        #expect(bingeShelf?.title == "一口气刷完 · 你的菜")
        let pickedIDs = Set(bingeShelf?.picks.map(\.subjectID) ?? [])
        // Only the 5 completed 12-ep healing/slice-of-life works qualify (ongoing, 148-ep, sequel, and off-taste action are rejected).
        #expect(pickedIDs == Set((6011...6015).map { "bgm-\($0)" }))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DOKI_LIVE_DISCOVERY"] == "1"))
    func liveFrierenAndYourNameProduceDistinctRelevantShelves() async throws {
        let (suite, defaults, model) = makeModel(fixtures: false)
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        model.hubURLString = ""
        model.bangumiRouteMode = .official

        let client = model.catalogClient
        let frieren = try await client.subject(400602)
        let yourName = try await client.subject(160209)
        let fSub = frieren.subject()
        let ySub = yourName.subject()
        model.mergeCatalog(frieren)
        model.mergeCatalog(yourName)
        model.accountCollectionIDs = [fSub.id, ySub.id]
        model.accountCollectionTypes = [fSub.id: 2, ySub.id: 2]
        model.accountCollectionRates = [fSub.id: 10, ySub.id: 9]
        model.accountCollectionTags = [fSub.id: [], ySub.id: []]
        if let fTags = frieren.tags { model.accountSubjectTags[fSub.id] = fTags }
        if let yTags = yourName.tags { model.accountSubjectTags[ySub.id] = yTags }
        if let fMeta = frieren.meta_tags { model.accountSubjectMetaTags[fSub.id] = fMeta }
        if let yMeta = yourName.meta_tags { model.accountSubjectMetaTags[ySub.id] = yMeta }

        await model.refreshPersonalDiscovery(force: true)

        let seed1 = model.discoverPersonalShelves.first { $0.kind == .seedForYou }
        let seed2 = model.discoverPersonalShelves.first { $0.kind == .seedForYouB }
        let binge = model.discoverPersonalShelves.first { $0.kind == .forYouHighRated }
        #expect(seed1 != nil)
        #expect(seed2 != nil)
        #expect(binge != nil)

        let s1IDs = Set(seed1?.picks.map(\.subjectID) ?? [])
        let s2IDs = Set(seed2?.picks.map(\.subjectID) ?? [])
        #expect(s1IDs.isDisjoint(with: s2IDs))

        func titles(_ shelf: DiscoveryShelf?) -> [String] {
            (shelf?.picks ?? []).compactMap { model.subject(id: $0.subjectID)?.title }
        }
        print("LIVE_SEED1 title=\(seed1?.title ?? "") hasMore=\(model.personalShelfHasMore(.seedForYou)) items=\(titles(seed1))")
        print("LIVE_SEED2 title=\(seed2?.title ?? "") hasMore=\(model.personalShelfHasMore(.seedForYouB)) items=\(titles(seed2))")
        print("LIVE_BINGE title=\(binge?.title ?? "") hasMore=\(model.personalShelfHasMore(.forYouHighRated)) items=\(titles(binge))")
    }
}

private actor BingeTasteTransport: BangumiTransport {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path.contains("/v0/search/subjects"), let body = request.httpBody,
           let text = String(data: body, encoding: .utf8),
           text.contains("治愈") || text.contains("日常") {
            if text.contains("air_date") {
                let valid = (6011...6015).map { id in
                    #"{"id":\#(id),"type":2,"nsfw":false,"name":"Cozy \#(id)","name_cn":"治愈短番 \#(id)","date":"2023-04-01","platform":"TV","eps":12,"total_episodes":12,"rating":{"score":8.1,"total":2000},"tags":[{"name":"治愈","count":900},{"name":"日常","count":800}]}"#
                }
                let invalid = [
                    // Long-runner (>26 eps)
                    #"{"id":6101,"type":2,"nsfw":false,"name":"Long","name_cn":"超长治愈","date":"2018-04-01","platform":"TV","eps":148,"total_episodes":148,"rating":{"score":8.8,"total":5000},"tags":[{"name":"治愈","count":900}]}"#,
                    // Sequel title
                    #"{"id":6102,"type":2,"nsfw":false,"name":"Sequel","name_cn":"治愈日常 第二季","date":"2024-04-01","platform":"TV","eps":12,"total_episodes":12,"rating":{"score":8.6,"total":3000},"tags":[{"name":"治愈","count":900}]}"#,
                    // Off-taste show (no 治愈/日常)
                    #"{"id":6103,"type":2,"nsfw":false,"name":"Action","name_cn":"纯热血机战","date":"2024-01-01","platform":"TV","eps":12,"total_episodes":12,"rating":{"score":8.7,"total":4000},"tags":[{"name":"机战","count":900}]}"#,
                    // Ongoing / just aired
                    #"{"id":6104,"type":2,"nsfw":false,"name":"New","name_cn":"刚开播新番","date":"2026-11-10","platform":"TV","eps":12,"total_episodes":12,"rating":{"score":8.5,"total":1000},"tags":[{"name":"治愈","count":900}]}"#
                ]
                let all = (valid + invalid).joined(separator: ",")
                return .init(data: Data(#"{"total":9,"data":[\#(all)]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
            } else {
                let seedItems = (6001...6006).map { id in
                    #"{"id":\#(id),"type":2,"nsfw":false,"name":"SeedSim \#(id)","name_cn":"类似水星 \#(id)","date":"2021-04-01","platform":"TV","eps":12,"total_episodes":12,"rating":{"score":8.2,"total":2200},"tags":[{"name":"治愈","count":900},{"name":"日常","count":800}]}"#
                }.joined(separator: ",")
                return .init(data: Data(#"{"total":6,"data":[\#(seedItems)]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
            }
        }
        if path.contains("/v0/subjects/") && path.hasSuffix("/subjects") {
            return .init(data: Data(#"[]"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
    }
}

private actor IsolatedSeedTransport: BangumiTransport {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path.contains("/p1/subjects/400602/recs") {
            return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.contains("/p1/subjects/160209/recs") {
            let items = (5001...5006).map { id in
                #"{"subject":{"id":\#(id),"name":"Romance \#(id)","nameCN":"恋爱剧场 \#(id)","type":2,"nsfw":false,"metaTags":["剧场版","恋爱"],"platform":{"id":3,"type":"movie","typeCN":"剧场版"},"rating":{"score":7.8,"total":1500}},"sim":7}"#
            }.joined(separator: ",")
            return .init(data: Data(#"{"total":6,"data":[\#(items)]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.contains("/v0/subjects/") && path.hasSuffix("/subjects") {
            return .init(data: Data(#"[]"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.contains("/v0/search/subjects"), let body = request.httpBody,
           let text = String(data: body, encoding: .utf8), text.contains("恋爱") {
            let items = (5001...5006).map { id in
                #"{"id":\#(id),"type":2,"nsfw":false,"name":"Romance \#(id)","name_cn":"恋爱剧场 \#(id)","date":"2020-01-01","platform":"剧场版","eps":1,"total_episodes":1,"rating":{"score":7.8,"total":1500},"tags":[{"name":"恋爱","count":500},{"name":"新海诚","count":400}]}"#
            }.joined(separator: ",")
            return .init(data: Data(#"{"total":6,"data":[\#(items)]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
    }
}

private actor CurationRefreshTestTransport: BangumiTransport {
    private var offline = false
    private(set) var searchCount = 0

    func setOffline(_ value: Bool) { offline = value }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        if offline { throw URLError(.notConnectedToInternet) }
        let path = request.url?.path ?? ""
        if path.contains("/v0/search/subjects") {
            searchCount += 1
            let items = (1...12).map { index -> String in
                let id = 800 + index
                return #"{"id":\#(id),"type":2,"nsfw":false,"name":"Curation \#(id)","name_cn":"策展番 \#(id)","date":"2026-10-01","platform":"TV","rating":{"score":8.3,"total":600},"tags":[{"name":"奇幻","count":50},{"name":"科幻","count":40}]}"#
            }.joined(separator: ",")
            return .init(data: Data(#"{"total":12,"data":[\#(items)]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.contains("/v0/persons/") {
            return .init(data: Data(#"{"id":1040,"name":"Creator","images":{"large":"https://lain.bgm.tv/pic/crt/l/01.jpg"}}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.contains("/v0/subjects/") && path.hasSuffix("/subjects") {
            return .init(data: Data(#"[]"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
    }
}

/// Serves short, finished TV entries for collection previews so the lazy
///「全部策展特辑」fill can be exercised without Bangumi.
private actor CollectionPreviewTestTransport: BangumiTransport {
    private var offline = false
    private var emptyAnswers = false
    private(set) var searchCount = 0

    func setOffline(_ value: Bool) { offline = value }
    func setEmptyAnswers(_ value: Bool) { emptyAnswers = value }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        if offline { throw URLError(.notConnectedToInternet) }
        let path = request.url?.path ?? ""
        if path.contains("/v0/search/subjects") {
            searchCount += 1
            if emptyAnswers {
                return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
            }
            let items = (1...12).map { index -> String in
                let id = 700 + index
                return #"{"id":\#(id),"type":2,"nsfw":false,"name":"Preview \#(id)","name_cn":"预览番 \#(id)","date":"2026-10-01","platform":"OVA","eps":4,"total_episodes":4,"rating":{"score":8.1,"total":600},"tags":[{"name":"奇幻","count":800},{"name":"致郁","count":500},{"name":"恐怖","count":200}]}"#
            }.joined(separator: ",")
            return .init(data: Data(#"{"total":12,"data":[\#(items)]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.contains("/v0/persons/") {
            return .init(data: Data(#"{"id":1040,"name":"Creator","images":{"large":"https://lain.bgm.tv/pic/crt/l/01.jpg"}}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
    }
}
