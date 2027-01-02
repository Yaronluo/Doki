import AppKit
import SwiftUI
import XCTest
@testable import DokiMac
import DokiCore
import DokiUI
@testable import DokiAppCore


final class BrowseModelTests: XCTestCase {
    @MainActor
    func testBrowseTabsIncludeProfileAndMacIdentity() {
        let model = AppModel()
        model.selectedTab = .profile
        XCTAssertEqual(model.selectedTab, .profile)
        XCTAssertEqual(AppTab.library.title, "追番")
        XCTAssertEqual(DokiClientIdentity.defaultTokenName, "Doki Mac")
    }

    @MainActor
    func testDiscoverSplitsHeroAndPopularShelfWithoutOverlap() throws {
        let suiteName = "com.doki.mac.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = false
        model.catalogSubjects = [:]
        model.catalogPicks = []
        model.discoveryShelves = []
        model.curatedDarkHorseIDs = []
        model.personalShelfPeekIDs = [:]
        for rank in 1...16 {
            let payload = Data(#"{"id":\#(rank),"type":2,"name":"Trending \#(rank)"}"#.utf8)
            let subject = try JSONDecoder().decode(CatalogSubject.self, from: payload).subject()
            model.catalogSubjects[subject.id] = subject
        }
        model.popularIsProvisional = false
        model.catalogPopular = (1...16).map { "bgm-\($0)" }
        let heroIDs = model.discoverHeroSubjects.map(\.id)
        let shelfIDs = model.discoverPopularShelfSubjects.map(\.id)
        XCTAssertEqual(heroIDs, (1...6).map { "bgm-\($0)" })
        XCTAssertEqual(model.discoverHeroBadge(for: "bgm-1"), "全站热播 #1")
        XCTAssertEqual(shelfIDs, (1...10).map { "bgm-\($0)" })
        XCTAssertEqual(Set(heroIDs).count, 6)
    }

    @MainActor
    func testSubjectPosterColorExtractorReturnsThemedLightDarkAndPureBlackPalettes() throws {
        let model = AppModel()
        let subject = try XCTUnwrap(model.library.subjects.first)

        let light = SubjectPosterColorExtractor.shared.themePalette(for: subject, scheme: .light, pureBlack: false)
        let dark = SubjectPosterColorExtractor.shared.themePalette(for: subject, scheme: .dark, pureBlack: false)
        let pure = SubjectPosterColorExtractor.shared.themePalette(for: subject, scheme: .dark, pureBlack: true)

        XCTAssertNotEqual(light.heroMeltHSB, dark.heroMeltHSB)
        XCTAssertGreaterThanOrEqual(light.heroMeltHSB.b, 0.85)
        XCTAssertLessThanOrEqual(dark.heroMeltHSB.b, 0.50)
        XCTAssertEqual(pure.pageDeep, Color.black)
        XCTAssertNotEqual(dark.pageDeep, Color.black)
    }

    @MainActor
    func testMacHeroStageStateDirectSwitchWrapAroundAndTransitionDirection() throws {
        let model = AppModel()
        model.usesFixtures = true
        let subjects = model.discoverHeroSubjects
        XCTAssertGreaterThanOrEqual(subjects.count, 4)

        let stage = MacHeroStageState()
        stage.reconcile(with: subjects)
        XCTAssertEqual(stage.activeHeroID, subjects[0].id)
        XCTAssertNil(stage.outgoingHeroID)
        XCTAssertEqual(stage.transitionSequence, 0)

        // Direct jump 0 -> 3 skips intermediate slides 1 and 2
        let jumpedForward = stage.select(targetIndex: 3, in: subjects)
        XCTAssertTrue(jumpedForward)
        XCTAssertEqual(stage.outgoingHeroID, subjects[0].id)
        XCTAssertEqual(stage.activeHeroID, subjects[3].id)
        XCTAssertEqual(stage.transitionDirection, 1)
        XCTAssertEqual(stage.transitionSequence, 1)

        // Direct backward jump 3 -> 1
        let jumpedBack = stage.select(targetIndex: 1, in: subjects)
        XCTAssertTrue(jumpedBack)
        XCTAssertEqual(stage.outgoingHeroID, subjects[3].id)
        XCTAssertEqual(stage.activeHeroID, subjects[1].id)
        XCTAssertEqual(stage.transitionDirection, -1)
        XCTAssertEqual(stage.transitionSequence, 2)

        // Selecting active index is a no-op
        let sameSelection = stage.select(targetIndex: 1, in: subjects)
        XCTAssertFalse(sameSelection)
        XCTAssertEqual(stage.transitionSequence, 2)

        // Wrap forward from last slide to index 0
        XCTAssertTrue(stage.select(targetIndex: subjects.count - 1, in: subjects))
        let seqBeforeWrapForward = stage.transitionSequence
        XCTAssertTrue(stage.step(by: 1, in: subjects))
        XCTAssertEqual(stage.activeHeroID, subjects[0].id)
        XCTAssertEqual(stage.transitionDirection, 1)
        XCTAssertEqual(stage.transitionSequence, seqBeforeWrapForward + 1)

        // Wrap backward from index 0 to last slide
        let seqBeforeWrapBack = stage.transitionSequence
        XCTAssertTrue(stage.step(by: -1, in: subjects))
        XCTAssertEqual(stage.activeHeroID, subjects[subjects.count - 1].id)
        XCTAssertEqual(stage.transitionDirection, -1)
        XCTAssertEqual(stage.transitionSequence, seqBeforeWrapBack + 1)

        // Stale finishTransition must not clear active outgoingHeroID
        let currentSeq = stage.transitionSequence
        stage.finishTransition(sequence: currentSeq - 1)
        XCTAssertEqual(stage.outgoingHeroID, subjects[0].id)

        // Matching finishTransition clears outgoingHeroID
        stage.finishTransition(sequence: currentSeq)
        XCTAssertNil(stage.outgoingHeroID)
    }

    @MainActor
    func testMacDiscoverMetricsHeroHeightAndMetadataLine() {
        XCTAssertEqual(MacDiscoverMetrics.heroHeight(for: 620), 480)
        XCTAssertEqual(MacDiscoverMetrics.heroHeight(for: 780), 562)
        XCTAssertEqual(MacDiscoverMetrics.heroHeight(for: 900), 648)
        XCTAssertEqual(MacDiscoverMetrics.heroHeight(for: 1080), 760)

        XCTAssertEqual(MacDiscoverMetrics.posterCardWidth(for: 960), 142)
        XCTAssertEqual(MacDiscoverMetrics.posterCardWidth(for: 1200), 154)
        XCTAssertEqual(MacDiscoverMetrics.posterCardWidth(for: 1500), 164)

        XCTAssertEqual(MacDiscoverMetrics.continueCardWidth(for: 1200), 272)
        XCTAssertEqual(MacDiscoverMetrics.continueCardWidth(for: 1400), 292)

        let subject = Subject(
            id: "bgm-test-metrics",
            bgmSubjectId: 999999,
            title: "测试番剧",
            originalTitle: "Test Anime",
            tagline: "",
            synopsis: "测试简介",
            year: 2026,
            season: "TV",
            genres: ["校园", "漫画改", "日常", "恋爱"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "FB7299",
            rating: 8.4,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "23:00",
            followState: .watching,
            updateState: .available,
            isSeasonPick: true
        )
        XCTAssertEqual(
            MacDiscoverMetrics.heroMetadataLine(for: subject),
            "校园 / 漫画改 / 日常 · 2026 · 全 12 话"
        )
    }

    func testMacHeroBackdropRendererSoftensAndExtractsColor() async throws {
        let width = 64
        let height = 36
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return XCTFail("Failed to create CGContext")
        }
        ctx.setFillColor(CGColor(red: 0.88, green: 0.24, blue: 0.36, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let source = try XCTUnwrap(ctx.makeImage())

        let softResult = await MacHeroBackdropRenderer.shared.render(source, soften: true)
        let soft = try XCTUnwrap(softResult)
        XCTAssertTrue(soft.soften)
        XCTAssertEqual(soft.image.width, width)
        XCTAssertEqual(soft.image.height, height)
        XCTAssertNotNil(soft.color)

        let rawResult = await MacHeroBackdropRenderer.shared.render(source, soften: false)
        let raw = try XCTUnwrap(rawResult)
        XCTAssertFalse(raw.soften)
        XCTAssertEqual(raw.image.width, width)
        XCTAssertEqual(raw.image.height, height)
    }

    @MainActor
    func testMacCatalogLogicColumnsFiltersAndFormatting() {
        XCTAssertEqual(MacCatalogLogic.columns(for: 500), 2)
        XCTAssertEqual(MacCatalogLogic.columns(for: 620), 3)
        XCTAssertEqual(MacCatalogLogic.columns(for: 760), 4)
        XCTAssertEqual(MacCatalogLogic.columns(for: 1000), 5)
        XCTAssertEqual(MacCatalogLogic.columns(for: 1270), 6)

        XCTAssertEqual(MacCatalogLogic.listColumns(for: 760), 1)
        XCTAssertEqual(MacCatalogLogic.listColumns(for: 1000), 2)

        let narrow = MacCatalogLogic.cardSize(for: 600)
        XCTAssertEqual(narrow.columns, 3)
        XCTAssertGreaterThanOrEqual(narrow.width, 128)

        let compact = MacCatalogLogic.cardSize(for: 760)
        XCTAssertEqual(compact.columns, 4)
        XCTAssertGreaterThanOrEqual(compact.width, 136)
        XCTAssertEqual(compact.height, (compact.width * 1.5).rounded())

        let wide = MacCatalogLogic.cardSize(for: 1270)
        XCTAssertEqual(wide.columns, 6)
        XCTAssertLessThanOrEqual(wide.width, 220)

        var query = CatalogLibraryQuery.initial
        XCTAssertEqual(MacCatalogLogic.sortChip(for: query.sort).title, "排序：热度")
        XCTAssertFalse(MacCatalogLogic.sortChip(for: query.sort).active)
        XCTAssertEqual(MacCatalogLogic.timeChip(year: query.year, season: query.season).title, "时间")

        query = MacCatalogLogic.applyingSeason(.spring, to: query, defaultYear: 2026)
        XCTAssertEqual(query.year, 2026)
        XCTAssertEqual(query.season, .spring)
        XCTAssertEqual(MacCatalogLogic.timeChip(year: query.year, season: query.season).title, "2026 春")

        query = MacCatalogLogic.applyingYear(nil, to: query)
        XCTAssertNil(query.year)
        XCTAssertNil(query.season)

        XCTAssertEqual(MacCatalogLogic.qualityChip(minimumRating: 8.0, minimumVotes: nil, excludeFollowed: false).title, "8.0 分+")
        XCTAssertEqual(MacCatalogLogic.qualityChip(minimumRating: 8.0, minimumVotes: 500, excludeFollowed: true).title, "口碑 · 3")

        XCTAssertEqual(MacCatalogLogic.starSymbol(forRating: 9.0, at: 4), "star.leadinghalf.filled")
        XCTAssertEqual(MacCatalogLogic.starSymbol(forRating: 9.0, at: 0), "star.fill")
        XCTAssertEqual(MacCatalogLogic.starSymbol(forRating: 6.0, at: 4), "star")

        XCTAssertNil(MacCatalogLogic.normalizedSynopsis("暂无简介"))
        XCTAssertNil(MacCatalogLogic.normalizedSynopsis("   "))
        XCTAssertEqual(MacCatalogLogic.normalizedSynopsis("  星海邮差故事  "), "星海邮差故事")
    }

    @MainActor
    func testMacCalendarLogicSectionsAndAiringPhases() {
        XCTAssertEqual(MacRootView.macSidebarTitle(for: .calendar), "放送")
        XCTAssertEqual(MacRootView.macSidebarTitle(for: .discover), "发现")
        XCTAssertEqual(AppTab.calendar.title, "日历")

        XCTAssertEqual(MacCalendarLogic.airingPhase(shortLabel: "已播 10:00"), .aired)
        XCTAssertEqual(MacCalendarLogic.airingPhase(shortLabel: "稍后 21:30"), .upcoming)
        XCTAssertEqual(MacCalendarLogic.airingPhase(shortLabel: "18:00"), .scheduled)
        XCTAssertEqual(MacCalendarLogic.airingPhase(shortLabel: nil), .unknown)

        XCTAssertEqual(MacCalendarLogic.clockText(shortLabel: "已播 10:00"), "10:00")
        XCTAssertEqual(MacCalendarLogic.clockText(shortLabel: "稍后 21:30"), "21:30")
        XCTAssertEqual(MacCalendarLogic.clockText(shortLabel: "18:00"), "18:00")
        XCTAssertNil(MacCalendarLogic.clockText(shortLabel: nil))

        XCTAssertEqual(MacCalendarLogic.statusTag(shortLabel: "已播 10:00")?.text, "已播")
        XCTAssertEqual(MacCalendarLogic.statusTag(shortLabel: "已播 10:00")?.isAired, true)
        XCTAssertEqual(MacCalendarLogic.statusTag(shortLabel: "稍后 21:30")?.text, "稍后")
        XCTAssertEqual(MacCalendarLogic.statusTag(shortLabel: "稍后 21:30")?.isAired, false)
        XCTAssertNil(MacCalendarLogic.statusTag(shortLabel: "18:00"))

        XCTAssertEqual(MacCalendarLogic.spotlightColumns(for: 1200, itemCount: 1), 1)
        XCTAssertEqual(MacCalendarLogic.spotlightColumns(for: 1200, itemCount: 2), 2)
        XCTAssertEqual(MacCalendarLogic.spotlightColumns(for: 780, itemCount: 2), 1)

        let library = DemoLibrary()
        let subjects = Array(library.subjects.prefix(3))
        XCTAssertEqual(subjects.count, 3)

        let labels: [String: String] = [
            subjects[0].id: "已播 10:00",
            subjects[1].id: "稍后 21:30"
        ]
        let todaySections = MacCalendarLogic.sections(for: subjects, isToday: true) { labels[$0.id] }
        XCTAssertEqual(todaySections.map(\.title), ["即将播出", "今日已播", "时间未定"])
        XCTAssertEqual(todaySections[0].subjects.map(\.id), [subjects[1].id])
        XCTAssertEqual(todaySections[1].subjects.map(\.id), [subjects[0].id])
        XCTAssertEqual(todaySections[2].subjects.map(\.id), [subjects[2].id])

        let otherDayLabels: [String: String] = [
            subjects[0].id: "18:00"
        ]
        let otherSections = MacCalendarLogic.sections(for: subjects, isToday: false) { otherDayLabels[$0.id] }
        XCTAssertEqual(otherSections.map(\.title), ["当日时刻", "时间未定"])
    }

    @MainActor
    func testMacBroadcastDeskLogicDaypartsHorizonCountdownCueStackAndMatrix() {
        // Daypart classification including late-night wrap (00:00-05:59)
        XCTAssertEqual(MacBroadcastDeskLogic.daypart(forSortMinutes: 10 * 60), .afternoon)
        XCTAssertEqual(MacBroadcastDeskLogic.daypart(forSortMinutes: 18 * 60 + 30), .evening)
        XCTAssertEqual(MacBroadcastDeskLogic.daypart(forSortMinutes: 21 * 60 + 30), .primeTime)
        XCTAssertEqual(MacBroadcastDeskLogic.daypart(forSortMinutes: 23 * 60 + 30), .lateNight)
        XCTAssertEqual(MacBroadcastDeskLogic.daypart(forSortMinutes: 0 * 60 + 30), .lateNight)
        XCTAssertEqual(MacBroadcastDeskLogic.daypart(forSortMinutes: nil), .unknown)

        // 24h broadcast horizon wraps 06:00 -> left, 01:00 -> right after 23:30
        let morningFrac = MacBroadcastDeskLogic.horizonFraction(forSortMinutes: 9 * 60)
        let primeFrac = MacBroadcastDeskLogic.horizonFraction(forSortMinutes: 21 * 60)
        let lateFrac = MacBroadcastDeskLogic.horizonFraction(forSortMinutes: 1 * 60)
        XCTAssertLessThan(morningFrac, primeFrac)
        XCTAssertLessThan(primeFrac, lateFrac)

        // Countdown states
        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: .now)!
        let liveDisplay = CalendarAiringDisplay(shortLabel: "已播 20:50", label: "已播 20:50 播出", sortMinutes: 20 * 60 + 50)
        let imminentDisplay = CalendarAiringDisplay(shortLabel: "稍后 21:25", label: "稍后 21:25 播出", sortMinutes: 21 * 60 + 25)
        let upcomingDisplay = CalendarAiringDisplay(shortLabel: "稍后 23:30", label: "稍后 23:30 播出", sortMinutes: 23 * 60 + 30)
        let justAiredDisplay = CalendarAiringDisplay(shortLabel: "已播 20:00", label: "已播 20:00 播出", sortMinutes: 20 * 60)
        let oldAiredDisplay = CalendarAiringDisplay(shortLabel: "已播 10:00", label: "已播 10:00 播出", sortMinutes: 10 * 60)

        XCTAssertEqual(MacBroadcastDeskLogic.countdown(for: liveDisplay, isToday: true, now: now), .airingNow)
        XCTAssertEqual(MacBroadcastDeskLogic.countdown(for: imminentDisplay, isToday: true, now: now), .imminent(minutes: 25, seconds: 0))
        XCTAssertEqual(MacBroadcastDeskLogic.countdown(for: upcomingDisplay, isToday: true, now: now), .upcoming(hours: 2, minutes: 30))
        XCTAssertEqual(MacBroadcastDeskLogic.countdown(for: justAiredDisplay, isToday: true, now: now), .justAired(minutesAgo: 60))
        XCTAssertEqual(MacBroadcastDeskLogic.countdown(for: oldAiredDisplay, isToday: true, now: now), .aired)
        XCTAssertEqual(MacBroadcastDeskLogic.countdown(for: imminentDisplay, isToday: false, now: now), .scheduled(clock: "21:25"))
        XCTAssertEqual(MacBroadcastDeskLogic.countdown(for: nil, isToday: true, now: now), .unknown)

        // Cue stack prioritizes followed + imminent over unfollowed + aired
        let library = DemoLibrary()
        let subjects = Array(library.subjects.prefix(4))
        let displays: [String: CalendarAiringDisplay] = [
            subjects[0].id: oldAiredDisplay,
            subjects[1].id: imminentDisplay,
            subjects[2].id: upcomingDisplay,
            subjects[3].id: liveDisplay
        ]
        let cues = MacBroadcastDeskLogic.cueStackCandidates(
            subjects: subjects,
            isToday: true,
            now: now,
            limit: 3,
            isFollowed: { $0.id == subjects[2].id },
            airingDisplay: { displays[$0.id] }
        )
        XCTAssertEqual(cues.count, 3)
        XCTAssertEqual(cues.first?.id, subjects[2].id, "Followed upcoming show should lead the cue stack")

        // Stage & compact control strip responsiveness thresholds
        XCTAssertTrue(MacBroadcastDeskLogic.usesSideBySideStage(for: 1200))
        XCTAssertFalse(MacBroadcastDeskLogic.usesSideBySideStage(for: 800))
        XCTAssertFalse(MacBroadcastDeskLogic.usesCompactDayPill(for: 840))
        XCTAssertTrue(MacBroadcastDeskLogic.usesCompactDayPill(for: 760))
        XCTAssertTrue(MacBroadcastDeskLogic.usesCompactDayPill(for: 600))
        XCTAssertFalse(MacBroadcastDeskLogic.usesScrollableDayStrip(for: 600, dayCount: 7))
        XCTAssertTrue(MacBroadcastDeskLogic.usesScrollableDayStrip(for: 520, dayCount: 7))
        XCTAssertTrue(MacBroadcastDeskLogic.usesScrollableDayStrip(for: 1200, dayCount: 14))
        XCTAssertFalse(MacBroadcastDeskLogic.usesStackedHeader(for: 820))
        XCTAssertTrue(MacBroadcastDeskLogic.usesStackedHeader(for: 620))

        // Daypart grouping & Horizon markers
        let grouped = MacBroadcastDeskLogic.daypartSections(for: subjects) { displays[$0.id] }
        XCTAssertEqual(grouped.map(\.daypart), [.afternoon, .primeTime, .lateNight])
        let markers = MacBroadcastDeskLogic.horizonMarkers(
            subjects: subjects,
            isFollowed: { $0.id == subjects[2].id },
            airingDisplay: { displays[$0.id] }
        )
        XCTAssertEqual(markers.count, 4)
        XCTAssertEqual(markers.first(where: { $0.id == subjects[2].id })?.isFollowed, true)
    }

    func testMacSearchLogicFilteringSortingAndSeasonRail() {
        let library = DemoLibrary()
        let followed = library.subjects[0]
        let popular = Array(library.subjects.prefix(4))
        let season = Array(library.subjects.dropFirst(2).prefix(5))

        XCTAssertEqual(
            MacSearchLogic.ambientSpotlightSubject(
                query: " ",
                results: [],
                popular: popular,
                seasonPicks: season
            )?.id,
            popular.first?.id
        )
        XCTAssertEqual(
            MacSearchLogic.ambientSpotlightSubject(
                query: "星海",
                results: [season[0]],
                popular: popular,
                seasonPicks: season
            )?.id,
            season[0].id
        )

        let matches = MacSearchLogic.matchingFollowedSubjects(
            query: "科幻",
            followed: library.subjects,
            limit: 6
        )
        XCTAssertFalse(matches.isEmpty)
        XCTAssertTrue(matches.contains { $0.id == followed.id })

        let kOn = Subject(
            id: "bgm-1424",
            bgmSubjectId: 1424,
            title: "轻音少女",
            originalTitle: "けいおん！",
            tagline: "",
            synopsis: "",
            year: 2009,
            season: "TV",
            genres: ["校园", "音乐"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "8BB8C8",
            rating: 8.3,
            totalEpisodes: 13,
            weekday: 4,
            broadcastTime: "01:30",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            aliases: ["K-ON!"]
        )
        XCTAssertEqual(
            MacSearchLogic.matchingFollowedSubjects(query: "KON", followed: [kOn]).map(\.id),
            [kOn.id]
        )
        XCTAssertEqual(
            MacSearchLogic.matchingFollowedSubjects(query: "ＫＯＮ", followed: [kOn]).map(\.id),
            [kOn.id]
        )
        XCTAssertEqual(
            MacSearchLogic.secondaryTitle(for: kOn, query: "KON"),
            "别名 · K-ON!"
        )

        let followedIDs: Set<String> = [popular[0].id, popular[2].id]
        let onlyFollowed = MacSearchLogic.filteredAndSortedResults(
            popular,
            sort: .relevance,
            followFilter: .followedOnly,
            followedIDs: followedIDs
        )
        XCTAssertEqual(Set(onlyFollowed.map(\.id)), followedIDs)

        let byRating = MacSearchLogic.filteredAndSortedResults(
            popular,
            sort: .rating,
            followFilter: .all,
            followedIDs: followedIDs
        )
        for index in 1..<byRating.count {
            XCTAssertGreaterThanOrEqual(byRating[index - 1].rating ?? -1, byRating[index].rating ?? -1)
        }

        let byLatest = MacSearchLogic.filteredAndSortedResults(
            popular,
            sort: .latest,
            followFilter: .all,
            followedIDs: followedIDs
        )
        for index in 1..<byLatest.count {
            XCTAssertGreaterThanOrEqual(byLatest[index - 1].year, byLatest[index].year)
        }

        let rail = MacSearchLogic.seasonRailSubjects(
            seasonPicks: season,
            fallbackPools: [library.subjects],
            excludingPopularIDs: Set(popular.map(\.id)),
            limit: 6
        )
        XCTAssertFalse(rail.isEmpty)
        XCTAssertTrue(rail.allSatisfy { item in !popular.contains(where: { $0.id == item.id }) })

        let sameTitle = Subject(
            id: "same",
            bgmSubjectId: 1,
            title: "Test",
            originalTitle: "Test",
            tagline: "",
            synopsis: "",
            year: 2026,
            season: "2026 春",
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FB7299",
            rating: nil,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "22:00",
            followState: .planned,
            updateState: .available,
            isSeasonPick: true
        )
        XCTAssertNil(MacSearchLogic.secondaryTitle(for: sameTitle))

        // Direct source results section stays hidden at rest (parity with iPhone),
        // rendering only once triggered (loading, matching results, or error).
        XCTAssertFalse(
            MacSearchLogic.shouldShowDirectSourceResultsSection(
                usesFixtures: false,
                trimmedQuery: "高桥李依",
                isSearchingDirectSources: false,
                directSourceSearchQuery: "",
                directSourceSearchResultsCount: 0,
                directSourceSearchError: nil
            )
        )
        XCTAssertFalse(
            MacSearchLogic.shouldShowDirectSourceResultsSection(
                usesFixtures: true,
                trimmedQuery: "高桥李依",
                isSearchingDirectSources: true,
                directSourceSearchQuery: "高桥李依",
                directSourceSearchResultsCount: 2,
                directSourceSearchError: nil
            )
        )
        XCTAssertTrue(
            MacSearchLogic.shouldShowDirectSourceResultsSection(
                usesFixtures: false,
                trimmedQuery: "冷门番",
                isSearchingDirectSources: true,
                directSourceSearchQuery: "冷门番",
                directSourceSearchResultsCount: 0,
                directSourceSearchError: nil
            )
        )
        XCTAssertTrue(
            MacSearchLogic.shouldShowDirectSourceResultsSection(
                usesFixtures: false,
                trimmedQuery: "冷门番",
                isSearchingDirectSources: false,
                directSourceSearchQuery: "冷门番",
                directSourceSearchResultsCount: 3,
                directSourceSearchError: nil
            )
        )
        XCTAssertFalse(
            MacSearchLogic.shouldShowDirectSourceResultsSection(
                usesFixtures: false,
                trimmedQuery: "新关键词",
                isSearchingDirectSources: false,
                directSourceSearchQuery: "冷门番",
                directSourceSearchResultsCount: 3,
                directSourceSearchError: "尚未启用任何在线片源订阅"
            )
        )
        XCTAssertTrue(
            MacSearchLogic.shouldShowDirectSourceResultsSection(
                usesFixtures: false,
                trimmedQuery: "冷门番",
                isSearchingDirectSources: false,
                directSourceSearchQuery: "冷门番",
                directSourceSearchResultsCount: 0,
                directSourceSearchError: "尚未启用任何在线片源订阅"
            )
        )

        let diffTitle = Subject(
            id: "diff",
            bgmSubjectId: 2,
            title: "星海邮差",
            originalTitle: "Starlight Postman",
            tagline: "",
            synopsis: "",
            year: 2026,
            season: "2026 春",
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FB7299",
            rating: nil,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "22:00",
            followState: .planned,
            updateState: .available,
            isSeasonPick: true
        )
        XCTAssertEqual(MacSearchLogic.secondaryTitle(for: diffTitle), "Starlight Postman")

        let quickItems = MacSearchLogic.quickExploreItems(currentYear: 2026)
        XCTAssertEqual(quickItems.first, SearchQuickExploreItem(title: "2026新番", action: .year(2026)))
        XCTAssertTrue(quickItems.contains(SearchQuickExploreItem(title: "奇幻", action: .tag("奇幻"))))
    }

    @MainActor
    func testMacQuickExploreRouting() {
        let model = AppModel()
        model.usesFixtures = true
        model.selectedTab = .search
        model.openQuickExplore(SearchQuickExploreItem(title: "奇幻", action: .tag("奇幻")))
        XCTAssertEqual(model.selectedTab, .search)
        XCTAssertEqual(model.searchPath, [.tagBrowse("奇幻")])

        model.openQuickExplore(SearchQuickExploreItem(title: "2026新番", action: .year(2026)))
        XCTAssertEqual(model.selectedTab, .catalog)
        XCTAssertEqual(model.catalogBrowser.query.year, 2026)
        XCTAssertEqual(model.catalogBrowser.query.sort, .heat)
    }

    @MainActor
    func testMacProfileLogicAndSidebarRemovesLibrary() throws {
        XCTAssertEqual(MacRootView.macBrowseTabs, [.discover, .catalog, .calendar, .search])
        XCTAssertFalse(MacRootView.macBrowseTabs.contains(.library))

        XCTAssertEqual(
            MacProfileLogic.orderedFilters,
            [.watching, .all, .today, .planned, .completed, .paused, .dropped]
        )
        XCTAssertEqual(
            MacProfileLogic.initialFilter(current: .all, counts: [.watching: 3, .all: 10]),
            .watching
        )
        XCTAssertEqual(
            MacProfileLogic.initialFilter(current: .all, counts: [.watching: 0, .all: 10]),
            .all
        )
        XCTAssertEqual(
            MacProfileLogic.initialFilter(current: .completed, counts: [.watching: 3, .all: 10]),
            .completed
        )

        let suiteName = "com.doki.mac.profile.logic.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true

        let entries = model.libraryEntries(filter: .watching)
        let firstEntry = try XCTUnwrap(entries.first)
        XCTAssertNotNil(
            MacProfileLogic.ambientSpotlightSubject(
                continueItems: [],
                entries: entries,
                allFollowed: []
            )
        )

        if let todayEntry = entries.first(where: { $0.isToday }) {
            XCTAssertEqual(MacProfileLogic.badgeTitle(for: todayEntry, filter: .watching), "今日")
            XCTAssertNil(MacProfileLogic.badgeTitle(for: todayEntry, filter: .today))
        }
        if let completedEntry = model.libraryEntries(filter: .completed).first {
            XCTAssertEqual(MacProfileLogic.badgeTitle(for: completedEntry, filter: .completed), "已看完")
            XCTAssertNil(MacProfileLogic.badgeTitle(for: completedEntry, filter: .all))
        }

        if let ep = model.episodes(for: firstEntry.subject).first {
            model.progress.record(
                subjectID: firstEntry.subject.id,
                episodeID: ep.id,
                positionSeconds: 600,
                durationSeconds: 1200,
                sourceID: nil
            )
            let updatedEntry = try XCTUnwrap(
                model.libraryEntries(filter: .watching).first(where: { $0.id == firstEntry.id })
            )
            XCTAssertEqual(MacProfileLogic.progressFraction(for: updatedEntry) ?? -1, 0.5, accuracy: 0.001)
        }
    }

    @MainActor
    func testMacSubjectDetailLogicLayoutSegmentsAndProgress() throws {
        XCTAssertTrue(MacSubjectDetailLogic.usesInlineHeroActions(for: 1000))
        XCTAssertTrue(MacSubjectDetailLogic.usesInlineHeroActions(for: 880))
        XCTAssertFalse(MacSubjectDetailLogic.usesInlineHeroActions(for: 840))
        XCTAssertTrue(MacSubjectDetailLogic.usesSideBySideBento(for: 960))
        XCTAssertTrue(MacSubjectDetailLogic.usesSideBySideBento(for: 760))
        XCTAssertFalse(MacSubjectDetailLogic.usesSideBySideBento(for: 680))

        XCTAssertEqual(MacSubjectDetailLogic.heroHeight(for: CGSize(width: 1200, height: 900)), 504)
        XCTAssertEqual(MacSubjectDetailLogic.heroHeight(for: CGSize(width: 1200, height: 780)), 437)
        XCTAssertEqual(MacSubjectDetailLogic.heroHeight(for: CGSize(width: 1200, height: 1200)), 560)
        XCTAssertEqual(MacSubjectDetailLogic.heroHeight(for: CGSize(width: 760, height: 680)), 340)
        XCTAssertEqual(MacSubjectDetailLogic.detailPreviewCommentLimit, 10)

        XCTAssertEqual(MacSubjectDetailLogic.episodeRailCardWidth(for: 1280), 280)
        XCTAssertEqual(MacSubjectDetailLogic.episodeRailCardWidth(for: 1040), 260)
        XCTAssertEqual(MacSubjectDetailLogic.episodeRailCardWidth(for: 800), 236)

        XCTAssertEqual(MacSubjectDetailLogic.episodeGridColumns(for: 1040), 4)
        XCTAssertEqual(MacSubjectDetailLogic.episodeGridColumns(for: 760), 3)
        XCTAssertEqual(MacSubjectDetailLogic.episodeGridColumns(for: 520), 2)
        XCTAssertEqual(MacSubjectDetailLogic.episodeGridColumns(for: 380), 1)

        XCTAssertEqual(MacSubjectDetailLogic.commentColumns(for: 1000), 2)
        XCTAssertEqual(MacSubjectDetailLogic.commentColumns(for: 760), 1)

        XCTAssertTrue(MacSubjectDetailLogic.episodeSegments(totalCount: 24).isEmpty)
        XCTAssertEqual(MacSubjectDetailLogic.episodeSegments(totalCount: 50), [0..<24, 24..<48, 48..<50])

        XCTAssertNil(MacSubjectDetailLogic.episodeProgressFraction(positionSeconds: 300, durationSeconds: 1440, watched: true))
        XCTAssertNil(MacSubjectDetailLogic.episodeProgressFraction(positionSeconds: 0.5, durationSeconds: 1440, watched: false))
        XCTAssertEqual(
            MacSubjectDetailLogic.episodeProgressFraction(positionSeconds: 720, durationSeconds: 1440, watched: false) ?? -1,
            0.5,
            accuracy: 0.001
        )
        XCTAssertEqual(
            MacSubjectDetailLogic.episodeProgressFraction(positionSeconds: 10, durationSeconds: 0, watched: false) ?? -1,
            0.05,
            accuracy: 0.001
        )
        XCTAssertEqual(MacSubjectDetailLogic.scoreSharePercentage(count: 250, total: 1000), 25.0, accuracy: 0.001)
        XCTAssertEqual(MacSubjectDetailLogic.scoreSharePercentage(count: 10, total: 0), 0.0, accuracy: 0.001)
        XCTAssertEqual(
            MacSubjectDetailLogic.compactSynopsisPreview("第一段。\n\n   \n第二段。\n\n第三段。"),
            "第一段。\n第二段。\n第三段。"
        )

        let suiteName = "com.doki.mac.detail.logic.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        let episodes = model.episodes(for: subject)

        let forward = MacSubjectDetailLogic.sortedEpisodes(episodes, reversed: false)
        let reverse = MacSubjectDetailLogic.sortedEpisodes(episodes, reversed: true)
        XCTAssertEqual(forward.map(\.id), reverse.reversed().map(\.id))

        let facts = MacSubjectDetailLogic.metadataFacts(for: subject, danmakuTitle: "星海邮差")
        XCTAssertTrue(facts.contains { $0.label == "原名" && $0.value == subject.originalTitle })
        XCTAssertTrue(facts.contains { $0.label == "弹幕库" && $0.value == "星海邮差" && $0.interactiveDanmaku })
    }

    @MainActor
    func testContextMenuFollowStatusCheckedStateOnlyMarksCollectedSubjects() throws {
        let suiteName = "com.doki.mac.follow-menu.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        let realSubject = Subject(
            id: "bgm-515759",
            bgmSubjectId: 515759,
            title: "青之芦苇 第二季",
            originalTitle: "アオアシ 第2期",
            tagline: "",
            synopsis: "",
            year: 2026,
            season: "春",
            genres: ["运动"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "3B82F6",
            rating: 7.4,
            totalEpisodes: 24,
            weekday: 6,
            broadcastTime: "18:25",
            followState: .planned,
            updateState: .scheduled,
            isSeasonPick: true
        )
        let fixtureUnfollowed = Subject(
            id: "demo-unfollowed",
            bgmSubjectId: 900011,
            title: "未收藏演示番",
            originalTitle: "Demo Unfollowed",
            tagline: "",
            synopsis: "",
            year: 2027,
            season: "春",
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "B7C46B",
            rating: nil,
            totalEpisodes: 12,
            weekday: 3,
            broadcastTime: "20:00",
            followState: .planned,
            updateState: .scheduled,
            isSeasonPick: false
        )
        let fixtureWatching = Subject(
            id: "demo-watching",
            bgmSubjectId: 900001,
            title: "在看演示番",
            originalTitle: "Demo Watching",
            tagline: "",
            synopsis: "",
            year: 2026,
            season: "秋",
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "FB7299",
            rating: 8.5,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "21:00",
            followState: .watching,
            updateState: .scheduled,
            isSeasonPick: true
        )

        XCTAssertNil(FollowStatusChoices.checkedState(for: realSubject, in: model))
        XCTAssertNil(FollowStatusChoices.checkedState(for: fixtureUnfollowed, in: model))
        XCTAssertEqual(FollowStatusChoices.checkedState(for: fixtureWatching, in: model), .watching)

        model.accountCollectionIDs.insert(realSubject.id)
        model.accountCollectionTypes[realSubject.id] = 1
        XCTAssertEqual(FollowStatusChoices.checkedState(for: realSubject, in: model), .planned)

        model.accountCollectionTypes[realSubject.id] = 3
        XCTAssertEqual(FollowStatusChoices.checkedState(for: realSubject, in: model), .watching)

        model.setFollowState(realSubject, state: .completed)
        XCTAssertEqual(FollowStatusChoices.checkedState(for: realSubject, in: model), .completed)
    }

    @MainActor
    func testMacSeriesShelfIncludesSpinOffsChronologicallyWhileSeasonMenuStaysMainline() throws {
        let suiteName = "com.doki.mac.series-relations.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = false

        func decodeSubject(_ id: Int, _ name: String, _ date: String, platform: String = "TV") throws -> Subject {
            let dateJSON = date.isEmpty ? "" : "\"date\":\"\(date)\","
            let json = #"{"id":\#(id),"type":2,"name":"\#(name)","name_cn":"\#(name)",\#(dateJSON)"platform":"\#(platform)"}"#
            return try JSONDecoder().decode(CatalogSubject.self, from: Data(json.utf8)).subject()
        }

        let s1 = try decodeSubject(135275, "为美好的世界献上祝福！", "2016-01-13")
        let oad = try decodeSubject(162771, "为美好的世界献上祝福！ OAD", "2016-06-24", platform: "OVA")
        let s2 = try decodeSubject(174043, "为美好的世界献上祝福！ 第二季", "2017-01-11")
        let bakuen = try decodeSubject(385209, "为美好的世界献上爆焰！", "2023-04-05")
        let s4 = try decodeSubject(544024, "为美好的世界献上祝福！ 第四季", "")
        for item in [s1, oad, s2, bakuen, s4] {
            model.catalogSubjects[item.id] = item
        }

        var cursor = CatalogSeriesCursor(rootID: 135275)
        cursor.accept(135275, safe: true, isFilm: false, relations: try JSONDecoder().decode(
            [CatalogRelation].self,
            from: Data(#"[{"id":174043,"type":2,"name":"S2","relation":"续集"},{"id":385209,"type":2,"name":"Bakuen","relation":"衍生"},{"id":162771,"type":2,"name":"OAD","relation":"衍生"}]"#.utf8)
        ))
        cursor.accept(174043, safe: true, isFilm: false, relations: try JSONDecoder().decode(
            [CatalogRelation].self,
            from: Data(#"[{"id":544024,"type":2,"name":"S4","relation":"续集"}]"#.utf8)
        ))
        cursor.accept(544024, safe: true, isFilm: false, relations: [])
        cursor.acceptRelated(385209, safe: true, relations: [])
        cursor.acceptRelated(162771, safe: true, relations: [])
        model.subjectSeries[s1.id] = cursor
        model.relatedSources[s1.id] = model.catalogReadIdentity

        let full = model.series(for: s1.id)
        let seasons = model.seasonSeries(for: s1.id)
        XCTAssertEqual(full.map(\.bgmSubjectId), [135275, 162771, 174043, 385209, 544024])
        XCTAssertEqual(seasons.map(\.bgmSubjectId), [135275, 174043, 544024])
        let presentation = SubjectSeriesPresentation(subject: s1, seasonSeries: seasons, allSeries: full)
        XCTAssertEqual(presentation.menuSections.map(\.title), ["正传", "衍生 · OVA · 其他"])
        XCTAssertEqual(presentation.menuSections[1].items.map(\.bgmSubjectId), [162771, 385209])
    }

    @MainActor
    func testMacSubjectDetailChineseFirstSynopsisOverJapaneseBangumi() throws {
        let suiteName = "com.doki.mac.synopsis.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true

        let movie = Subject(
            id: "bgm-269090", bgmSubjectId: 269090,
            title: "你好世界", originalTitle: "HELLO WORLD",
            tagline: "2019-09-20 · 剧场版",
            synopsis: "「お前は今日から三か月後、一行瑠璃と恋人同士になる」",
            year: 2019, season: "剧场版", genres: ["恋爱", "科幻"],
            posterAsset: nil, backdropAsset: nil, accentHex: "#4D88FF", rating: 6.8,
            totalEpisodes: 1, weekday: 0, broadcastTime: "00:00",
            followState: .planned, updateState: .available, isSeasonPick: false
        )
        let chineseOverview = "在京都居住的内向男高中生直实面前，突然出现从10年后穿越而来26岁的自己。"
        model.publishTMDBOverview(
            from: EpisodeStillRecord(
                language: "zh-CN",
                images: [:],
                showOverview: chineseOverview,
                subjectOverview: chineseOverview,
                tagline: "即使世界毁灭，我也想再见你一面"
            ),
            subjectID: movie.id
        )
        XCTAssertEqual(model.displaySynopsis(for: movie), chineseOverview)
    }

    @MainActor
    func testMacSidebarDestinationResolutionNormalizesLibrarySettingsAndAIChat() {
        XCTAssertEqual(MacSidebarDestination.resolve(selectedTab: .discover, isShowingMainChat: false), .discover)
        XCTAssertEqual(MacSidebarDestination.resolve(selectedTab: .catalog, isShowingMainChat: false), .catalog)
        XCTAssertEqual(MacSidebarDestination.resolve(selectedTab: .calendar, isShowingMainChat: false), .calendar)
        XCTAssertEqual(MacSidebarDestination.resolve(selectedTab: .search, isShowingMainChat: false), .search)
        XCTAssertEqual(MacSidebarDestination.resolve(selectedTab: .profile, isShowingMainChat: false), .profile)
        XCTAssertEqual(MacSidebarDestination.resolve(selectedTab: .library, isShowingMainChat: false), .profile)
        XCTAssertEqual(MacSidebarDestination.resolve(selectedTab: .settings, isShowingMainChat: false), .discover)
        XCTAssertEqual(MacSidebarDestination.resolve(selectedTab: .discover, isShowingMainChat: true), .aiChat)
        XCTAssertEqual(MacSidebarDestination.resolve(selectedTab: .profile, isShowingMainChat: true), .aiChat)
    }

    @MainActor
    func testMacTabCrossfadeStateTriggersGPUFadeBeforeSwapHandlesInterruptAndReduceMotion() async throws {
        let state = MacTabCrossfadeState(
            initial: .discover,
            fadeDurationSeconds: 0.06
        )
        XCTAssertEqual(state.visitedDestinations, [.discover])

        var beganWhileOn: [MacSidebarDestination] = []
        var clearedCount = 0

        // 1. Same-destination switch is a strict no-op.
        state.transition(
            to: .discover,
            reduceMotion: false,
            beginGPUCrossfade: { _ in
                beganWhileOn.append(state.displayedDestination)
                return true
            },
            clearTransition: { clearedCount += 1 }
        )
        XCTAssertEqual(state.transitionSequence, 0)
        XCTAssertTrue(beganWhileOn.isEmpty)
        XCTAssertFalse(state.isCrossfading)

        // 2. Discover -> Catalog attaches GPU CATransition while displayedDestination is still .discover.
        state.transition(
            to: .catalog,
            reduceMotion: false,
            beginGPUCrossfade: { _ in
                beganWhileOn.append(state.displayedDestination)
                return true
            },
            clearTransition: { clearedCount += 1 }
        )
        XCTAssertEqual(beganWhileOn, [.discover])
        XCTAssertEqual(state.displayedDestination, .catalog)
        XCTAssertEqual(state.visitedDestinations, [.discover, .catalog])
        XCTAssertTrue(state.isCrossfading)
        XCTAssertEqual(state.incomingOpacity, 1.0)
        let firstSeq = state.transitionSequence

        // 3. Rapid interrupt Catalog -> Calendar before seq 1 completes.
        state.transition(
            to: .calendar,
            reduceMotion: false,
            beginGPUCrossfade: { _ in
                beganWhileOn.append(state.displayedDestination)
                return true
            },
            clearTransition: { clearedCount += 1 }
        )
        XCTAssertEqual(beganWhileOn, [.discover, .catalog])
        XCTAssertEqual(state.displayedDestination, .calendar)
        XCTAssertEqual(state.visitedDestinations, [.discover, .catalog, .calendar])
        let secondSeq = state.transitionSequence
        XCTAssertEqual(secondSeq, firstSeq + 1)

        // Stale finishTransition for seq 1 must be ignored.
        state.finishTransition(sequence: firstSeq) { clearedCount += 1 }
        XCTAssertTrue(state.isCrossfading)
        XCTAssertEqual(clearedCount, 0)

        // Wait for seq 2 cleanup to complete.
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertFalse(state.isCrossfading)
        XCTAssertGreaterThanOrEqual(clearedCount, 1)

        // 4. Headless fallback when GPU layer is unavailable fades incomingOpacity 0 -> 1.
        state.transition(
            to: .search,
            reduceMotion: false,
            beginGPUCrossfade: { _ in false },
            clearTransition: { clearedCount += 1 }
        )
        XCTAssertEqual(state.displayedDestination, .search)
        XCTAssertEqual(state.incomingOpacity, 0.0)
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertEqual(state.incomingOpacity, 1.0)
        XCTAssertFalse(state.isCrossfading)

        // 5. Reduce Motion bypasses GPU transition and swaps instantaneously.
        let clearedBeforeRM = clearedCount
        state.transition(
            to: .aiChat,
            reduceMotion: true,
            beginGPUCrossfade: { _ in
                XCTFail("Reduce Motion must not start GPU crossfade")
                return true
            },
            clearTransition: { clearedCount += 1 }
        )
        XCTAssertEqual(state.displayedDestination, .aiChat)
        XCTAssertFalse(state.isCrossfading)
        XCTAssertEqual(state.incomingOpacity, 1.0)
        XCTAssertEqual(clearedCount, clearedBeforeRM + 1)
    }

    @MainActor
    func testMacTabCrossfadeHostViewPassesThroughHitTestsAndAttachesGPUTransition() throws {
        let size = NSSize(width: 320, height: 220)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.systemIndigo.cgColor

        let overlay = MacTabCrossfadeHostNSView(frame: container.bounds)
        overlay.autoresizingMask = [.width, .height]
        let controller = MacTabCrossfadeOverlayController()
        overlay.controller = controller
        container.addSubview(overlay)
        window.contentView = container
        window.orderBack(nil)
        defer { window.close() }
        container.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        // An unattached measurement clone must never clobber the live window-attached host view.
        let unattachedClone = MacTabCrossfadeHostNSView(frame: .zero)
        controller.register(unattachedClone)
        XCTAssertTrue(controller.hostView === overlay)

        XCTAssertNil(overlay.hitTest(NSPoint(x: 160, y: 110)))

        XCTAssertTrue(controller.beginGPUCrossfade(duration: 0.18))
        XCTAssertTrue(controller.hasActiveTransition)

        // Detaching the inner anchor view mid-transition must NOT cancel the GPU animation.
        overlay.removeFromSuperview()
        XCTAssertTrue(controller.hasActiveTransition)

        controller.clearTransition()
        XCTAssertFalse(controller.hasActiveTransition)
    }
}
