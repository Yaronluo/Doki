import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

@Suite("TagBrowseModel")
@MainActor
struct TagBrowseModelTests {
    private func makeModel(fixtures: Bool = true) -> (String, UserDefaults, AppModel) {
        let suite = "doki.tag-browse.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = AppModel(defaults: defaults)
        model.usesFixtures = fixtures
        return (suite, defaults, model)
    }

    @Test func openTagSearchPushesOntoActiveTabWithoutHijackingCatalog() {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        model.selectedTab = .discover
        model.discoverPath = [.subject("demo-subject-01")]
        model.catalogBrowser.apply(CatalogLibraryQuery(tag: "日常", sort: .score))

        model.openTagSearch("  奇幻  ")

        #expect(model.selectedTab == .discover)
        #expect(model.discoverPath == [.subject("demo-subject-01"), .tagBrowse("奇幻")])
        #expect(model.catalogBrowser.query.tag == "日常")
        #expect(model.catalogBrowser.query.sort == .score)
    }

    @Test func openTagSearchRespectsNonDiscoverActiveTab() {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        model.selectedTab = .search
        model.searchPath = [.subject("demo-subject-02")]

        model.openTagSearch("科幻")

        #expect(model.selectedTab == .search)
        #expect(model.searchPath == [.subject("demo-subject-02"), .tagBrowse("科幻")])
    }

    @Test func makeQueryBuildsSortFormAndSecondaryTagIntersection() async {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let browser = TagBrowseModel(app: model, tag: "奇幻")
        let initial = browser.makeQuery()
        #expect(initial.sort == "heat")
        #expect(initial.filter.tag == ["奇幻"])
        #expect(initial.filter.meta_tags == nil)
        #expect(initial.filter.rating_count == nil)
        #expect(initial.filter.air_date == nil)

        await browser.setSort(.score)
        await browser.setForm(.movie)
        await browser.toggleSecondaryTag("治愈")

        let refined = browser.makeQuery()
        #expect(refined.sort == "rank")
        #expect(refined.filter.tag == ["奇幻", "治愈"])
        #expect(refined.filter.meta_tags == ["剧场版"])
        #expect(refined.filter.rating_count == [">=50"])

        await browser.setSort(.latest)
        let latest = browser.makeQuery()
        #expect(latest.sort == "date")
        #expect(latest.filter.air_date?.count == 1)
        #expect(latest.filter.rating_count == nil)
    }

    @Test func relatedTagsAndHideFollowedWorkInFixtureMode() async {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let primaryTag = model.library.subjects.first?.genres.first ?? "奇幻"
        let browser = TagBrowseModel(app: model, tag: primaryTag)
        await browser.loadMore()

        #expect(!browser.displayedSubjects.isEmpty)
        #expect(!browser.relatedTags.contains(primaryTag))
        #expect(browser.countBadgeText != nil)

        if let first = browser.displayedSubjects.first {
            model.followOverrides[first.id] = .watching
            let before = browser.displayedSubjects.count
            browser.hideFollowed = true
            #expect(browser.displayedSubjects.count == before - 1)
            #expect(!browser.displayedSubjects.contains(where: { $0.id == first.id }))
        }
    }

    @Test func toggleSecondaryTagKeepsBaseRelatedTagsStableAndResetClearsState() async {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let browser = TagBrowseModel(app: model, tag: "奇幻")
        await browser.loadMore()
        let baseSuggestions = browser.relatedTags
        if let firstRelated = baseSuggestions.first {
            await browser.toggleSecondaryTag(firstRelated)
            #expect(browser.secondaryTags == [firstRelated])
            #expect(browser.relatedTags.first == firstRelated)
            #expect(browser.hasActiveRefinements)

            await browser.resetRefinements()
            #expect(browser.secondaryTags.isEmpty)
            #expect(browser.form == nil)
            #expect(browser.sort == .heat)
            #expect(!browser.hideFollowed)
            #expect(!browser.hasActiveRefinements)
        }
    }

    @Test func openInCatalogHandsOffPrimaryTagAndForm() async {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        model.selectedTab = .discover
        let browser = TagBrowseModel(app: model, tag: "奇幻")
        await browser.setForm(.tv)
        await browser.setSort(.score)

        browser.openInCatalog()

        #expect(model.selectedTab == .catalog)
        #expect(model.catalogPath.isEmpty)
        #expect(model.catalogBrowser.query.tag == "奇幻")
        #expect(model.catalogBrowser.query.form == .tv)
        #expect(model.catalogBrowser.query.sort == .score)
    }

    @Test func loadInitialIfNeededIsIdempotentAndPreservesRefinements() async {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let browser = TagBrowseModel(app: model, tag: "奇幻")
        #expect(browser.readIdentity == model.catalogReadIdentity)
        await browser.loadInitialIfNeeded()
        #expect(browser.hasLoadedPage)

        await browser.setSort(.score)
        await browser.setForm(.movie)
        let secondary = browser.relatedTags.first ?? "治愈"
        await browser.toggleSecondaryTag(secondary)
        browser.hideFollowed = true
        let rawIDs = browser.rawSubjects.map(\.id)
        let displayedIDs = browser.displayedSubjects.map(\.id)
        let secondaryTags = browser.secondaryTags

        await browser.loadInitialIfNeeded()

        #expect(browser.hasLoadedPage)
        #expect(browser.sort == .score)
        #expect(browser.form == .movie)
        #expect(browser.secondaryTags == secondaryTags)
        #expect(browser.secondaryTags.contains(secondary))
        #expect(browser.hideFollowed)
        #expect(browser.rawSubjects.map(\.id) == rawIDs)
        #expect(browser.displayedSubjects.map(\.id) == displayedIDs)
    }

    @Test func extractRelatedTagsRanksByFrequencyAndExcludesPrimary() {
        let s1 = Subject(
            id: "s1", bgmSubjectId: 1, title: "A", originalTitle: "A", tagline: "", synopsis: "",
            year: 2024, season: "", genres: ["奇幻", "治愈", "冒险"], posterAsset: nil, backdropAsset: nil,
            accentHex: "000000", rating: 8.5, totalEpisodes: 12, weekday: 1, broadcastTime: "",
            followState: .watching, updateState: .available, isSeasonPick: false
        )
        let s2 = Subject(
            id: "s2", bgmSubjectId: 2, title: "B", originalTitle: "B", tagline: "", synopsis: "",
            year: 2024, season: "", genres: ["奇幻", "治愈", "魔法"], posterAsset: nil, backdropAsset: nil,
            accentHex: "000000", rating: 8.1, totalEpisodes: 12, weekday: 1, broadcastTime: "",
            followState: .watching, updateState: .available, isSeasonPick: false
        )
        let s3 = Subject(
            id: "s3", bgmSubjectId: 3, title: "C", originalTitle: "C", tagline: "", synopsis: "",
            year: 2024, season: "", genres: ["奇幻", "冒险", "治愈"], posterAsset: nil, backdropAsset: nil,
            accentHex: "000000", rating: 8.3, totalEpisodes: 12, weekday: 1, broadcastTime: "",
            followState: .watching, updateState: .available, isSeasonPick: false
        )

        let tags = TagBrowseModel.extractRelatedTags(from: [s1, s2, s3], excluding: ["奇幻"], limit: 4)
        #expect(tags == ["治愈", "冒险", "魔法"])
    }
}
