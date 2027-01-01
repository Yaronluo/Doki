import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

private actor LogoSearchCounter {
    private(set) var count = 0
    func increment() { count += 1 }
}

private struct LogoSearchError: Error {}

@MainActor
@Suite("Studio logo resolver")
struct StudioLogoResolverTests {
    private func defaults() throws -> (String, UserDefaults) {
        let suite = "com.doki.appcore.studio-logos.\(UUID().uuidString)"
        return (suite, try #require(UserDefaults(suiteName: suite)))
    }

    @Test func resolvesMatchingTMDBCompanyAndCachesIt() async throws {
        let (suite, defaults) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let counter = LogoSearchCounter()
        let resolver = StudioLogoResolver(defaults: defaults, cacheKey: "test.\(UUID().uuidString)") { query in
            await counter.increment()
            if query == "Kyoto Animation" {
                return [TMDBCompany(id: 5438, name: "Kyoto Animation", logoPath: "/leZ8.png")]
            }
            return []
        }

        let url = await resolver.resolve(key: "person-2481", queries: ["京都动画", "Kyoto Animation"])
        #expect(url?.absoluteString == "https://image.tmdb.org/t/p/w780/leZ8.png")
        #expect(await counter.count == 2)
        #expect(resolver.cachedURL(forKey: "person-2481") == url)

        let again = await resolver.resolve(key: "person-2481", queries: ["京都动画", "Kyoto Animation"])
        #expect(again == url)
        #expect(await counter.count == 2)
    }

    @Test func confirmedMissIsCachedButNetworkErrorRetries() async throws {
        let (suite, defaults) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let missCounter = LogoSearchCounter()
        let missResolver = StudioLogoResolver(defaults: defaults, cacheKey: "miss.\(UUID().uuidString)") { _ in
            await missCounter.increment()
            return []
        }
        #expect(await missResolver.resolve(key: "person-1", queries: ["Unknown Studio"]) == nil)
        #expect(await missResolver.resolve(key: "person-1", queries: ["Unknown Studio"]) == nil)
        #expect(await missCounter.count == 1)

        let errorCounter = LogoSearchCounter()
        let errorResolver = StudioLogoResolver(defaults: defaults, cacheKey: "error.\(UUID().uuidString)") { query in
            await errorCounter.increment()
            if await errorCounter.count == 1 { throw LogoSearchError() }
            return [TMDBCompany(id: 2, name: query, logoPath: "/recovered.png")]
        }
        #expect(await errorResolver.resolve(key: "person-2", queries: ["Recovered Studio"]) == nil)
        let recovered = await errorResolver.resolve(key: "person-2", queries: ["Recovered Studio"])
        #expect(recovered?.absoluteString == "https://image.tmdb.org/t/p/w780/recovered.png")
        #expect(await errorCounter.count == 2)
    }

    @Test func appModelAppliesResolvedLogoToTheShelf() async throws {
        let (suite, defaults) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = false
        let subjectID = try #require(model.library.subjects.first?.id)
        model.staffCredits[subjectID] = [
            CatalogCredit(
                id: 645,
                name: "Aniplex",
                type: 2,
                relation: "製作",
                images: .init(large: "https://lain.bgm.tv/pic/crt/l/aniplex.jpg")
            )
        ]
        let resolver = StudioLogoResolver(defaults: defaults, cacheKey: "integration.\(UUID().uuidString)") { _ in
            [TMDBCompany(id: 288, name: "Aniplex", logoPath: "/aniplex.png")]
        }
        model.studioLogoResolver = resolver

        let before = model.subjectStudios(for: subjectID)
        #expect(before.first?.imageURL?.host == "lain.bgm.tv")
        model.resolveStudioLogos(before)
        for _ in 0..<40 where model.studioLogoOverrides[645] == nil {
            try? await Task.sleep(for: .milliseconds(25))
        }
        let after = model.subjectStudios(for: subjectID)
        #expect(after.first?.imageURL?.absoluteString == "https://image.tmdb.org/t/p/w780/aniplex.png")
    }

    @Test func builtInRelayConfigWiresTheStudioLogoResolver() throws {
        let (suite, defaults) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let relay = DokiBuiltInConfig(
            profile: .friends,
            tmdbRelayHost: "tmdb.doki.example",
            tmdbRelayKey: "test-relay-key",
            danmakuRelayHost: "dandan.doki.example",
            danmakuRelayKey: "test-danmaku-key"
        )
        let wired = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore(), builtInConfig: relay)
        )
        // Relay-only builds have no personal TMDB token: the resolver must come
        // from the same client, not from the DEBUG demo-services block.
        #expect(wired.studioLogoResolver != nil)

        let bare = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        #expect(bare.studioLogoResolver == nil)
    }

    /// A CJK-only studio name never matches TMDB's English company names, so the
    /// resolver retries with the latin aliases from Bangumi's infobox before it
    /// records the seven-day miss that used to hide Toho/Dentsu logos.
    @Test func cjkStudioNameResolvesThroughBangumiAliases() async throws {
        let (suite, defaults) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let searchCount = LogoSearchCounter()
        let aliasCount = LogoSearchCounter()
        let resolver = StudioLogoResolver(defaults: defaults, cacheKey: "alias.\(UUID().uuidString)") { query in
            await searchCount.increment()
            if query == "Toho Co." {
                return [TMDBCompany(id: 288, name: "Toho Co., Ltd.", logoPath: "/toho.png")]
            }
            return []
        }

        let url = await resolver.resolve(key: "person-985", queries: ["东宝株式会社"]) {
            await aliasCount.increment()
            return ["東宝株式会社", "Toho Co.", "Toho"]
        }
        #expect(url?.absoluteString == "https://image.tmdb.org/t/p/w780/toho.png")
        #expect(await aliasCount.count == 1)
        #expect(resolver.cachedURL(forKey: "person-985") == url)

        let again = await resolver.resolve(key: "person-985", queries: ["东宝株式会社"])
        #expect(again == url)
        #expect(await aliasCount.count == 1)
        // One CJK query, then 東宝株式会社, then the alias that matches.
        #expect(await searchCount.count == 3)
    }

    @Test func skipsAliasLookupWhenTheFirstRoundMatches() async throws {
        let (suite, defaults) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let aliasCount = LogoSearchCounter()
        let resolver = StudioLogoResolver(defaults: defaults, cacheKey: "skip.\(UUID().uuidString)") { _ in
            [TMDBCompany(id: 7357, name: "MAPPA", logoPath: "/mappa.png")]
        }
        let url = await resolver.resolve(key: "person-7357", queries: ["MAPPA"]) {
            await aliasCount.increment()
            return ["MAPPA"]
        }
        #expect(url?.absoluteString == "https://image.tmdb.org/t/p/w780/mappa.png")
        #expect(await aliasCount.count == 0)
    }

    @Test func onlyAcceptsNamesThatMatchTheQuery() {
        let unrelated = TMDBCompany(id: 1, name: "Unrelated Pictures", logoPath: "/x.png")
        let kyoto = TMDBCompany(id: 5438, name: "Kyoto Animation", logoPath: "/leZ8.png")
        let picked = StudioLogoResolver.pick(
            [unrelated, kyoto],
            matching: [StudioLogoResolver.normalized("Kyoto Animation")]
        )
        #expect(picked?.id == 5438)
        #expect(StudioLogoResolver.normalized(" P.A.WORKS ") == "paworks")
    }

    @Test func stripsCorporateLegalSuffixesCleanly() {
        #expect(StudioLogoResolver.stripCorporateSuffix("Hakuhodo DY Media Partners Inc.") == "Hakuhodo DY Media Partners")
        #expect(StudioLogoResolver.stripCorporateSuffix("STUDIO COLORIDO CO.,LTD.") == "STUDIO COLORIDO")
        #expect(StudioLogoResolver.stripCorporateSuffix("Universal Music LLC") == "Universal Music")
        #expect(StudioLogoResolver.stripCorporateSuffix("株式会社ムービック") == "ムービック")
        #expect(StudioLogoResolver.stripCorporateSuffix("集英社 (Japan)") == "集英社")
    }

    @Test func harvestedLookupReturnsImmediatelyWithoutSearchingTMDB() async throws {
        let (suite, defaults) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let searchCount = LogoSearchCounter()
        let resolver = StudioLogoResolver(
            defaults: defaults,
            cacheKey: "harvest.\(UUID().uuidString)",
            harvestedLookup: { normalized in
                if normalized.contains("tokyomx") {
                    return TMDBCompany(id: 2001, name: "Tokyo MX", logoPath: "/tokyomx.png")
                }
                return nil
            },
            search: { _ in
                await searchCount.increment()
                return []
            }
        )

        let url = await resolver.resolve(key: "person-777", queries: ["Tokyo MX"])
        #expect(url?.absoluteString == "https://image.tmdb.org/t/p/w780/tokyomx.png")
        #expect(await searchCount.count == 0)
    }

    @Test func retriesTMDBWithStrippedCorporateSuffixBeforeWikidata() async throws {
        let (suite, defaults) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let wikidataCount = LogoSearchCounter()
        let resolver = StudioLogoResolver(
            defaults: defaults,
            cacheKey: "strip.\(UUID().uuidString)",
            wikidataFallback: { _ in
                await wikidataCount.increment()
                return (nil, true)
            },
            search: { query in
                if query == "Pony Canyon" {
                    return [TMDBCompany(id: 9149, name: "Pony Canyon", logoPath: "/ponycanyon.png")]
                }
                return []
            }
        )

        let url = await resolver.resolve(key: "person-64", queries: ["Pony Canyon Inc."])
        #expect(url?.absoluteString == "https://image.tmdb.org/t/p/w780/ponycanyon.png")
        #expect(await wikidataCount.count == 0)
    }

    @Test func fallsBackToWikidataWhenTMDBMissesAndDoesNotPoisonCacheOnTransientError() async throws {
        let (suite, defaults) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let wikiCalls = LogoSearchCounter()
        let resolver = StudioLogoResolver(
            defaults: defaults,
            cacheKey: "wiki.\(UUID().uuidString)",
            wikidataFallback: { queries in
                await wikiCalls.increment()
                // Latin query must be ordered ahead of CJK query.
                #expect(queries.first == "Movic")
                if await wikiCalls.count == 1 {
                    return (nil, false) // transient Wikidata network error
                }
                return (URL(string: "https://upload.wikimedia.org/wikipedia/commons/e/e1/Movic_logo.png"), true)
            },
            search: { _ in [] }
        )

        // First call: Wikidata transiently fails -> must NOT cache a 7-day miss.
        let first = await resolver.resolve(key: "person-310", queries: ["ムービック", "Movic"])
        #expect(first == nil)
        #expect(resolver.isCachedMiss(forKey: "person-310") == false)

        // Second call: Wikidata succeeds -> cached as Wikimedia PNG URL.
        let second = await resolver.resolve(key: "person-310", queries: ["ムービック", "Movic"])
        #expect(second?.absoluteString == "https://upload.wikimedia.org/wikipedia/commons/e/e1/Movic_logo.png")
        #expect(await wikiCalls.count == 2)
    }

    @Test func heroLogoQualityGateAcceptsTMDBAndWikimediaAndRejectsBangumi() throws {
        let tmdb = try #require(URL(string: "https://image.tmdb.org/t/p/w780/leZ8.png"))
        let wiki = try #require(URL(string: "https://upload.wikimedia.org/wikipedia/commons/e/e1/Movic_logo.png"))
        let bgm = try #require(URL(string: "https://lain.bgm.tv/r/400/pic/crt/l/06/eb/310_prsn_anidb.jpg"))
        #expect(StudioProfileBrowseModel.isHighQualityHeroLogoURL(tmdb) == true)
        #expect(StudioProfileBrowseModel.isHighQualityHeroLogoURL(wiki) == true)
        #expect(StudioProfileBrowseModel.isHighQualityHeroLogoURL(bgm) == false)
    }
}
