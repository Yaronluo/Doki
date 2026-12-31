import XCTest
import SwiftUI
import CoreGraphics
@testable import DokiiOS
import DokiCore
import DokiUI
import DokiAppCore

final class IOSDesignSystemTests: XCTestCase {
    func testPosterColorExtractorClampsCinemaEnvelopes() {
        let darkExtreme = IOSPosterColorExtractor.clampedColor(h: 1.25, s: 0.95, b: 0.95, scheme: .dark)
        XCTAssertGreaterThanOrEqual(darkExtreme.s, 0.38)
        XCTAssertLessThanOrEqual(darkExtreme.s, 0.64)
        XCTAssertGreaterThanOrEqual(darkExtreme.b, 0.24)
        XCTAssertLessThanOrEqual(darkExtreme.b, 0.38)
        XCTAssertEqual(darkExtreme.h, 0.25, accuracy: 0.001)

        let lightExtreme = IOSPosterColorExtractor.clampedColor(h: -0.2, s: 0.05, b: 0.2, scheme: .light)
        XCTAssertGreaterThanOrEqual(lightExtreme.s, 0.18)
        XCTAssertLessThanOrEqual(lightExtreme.s, 0.36)
        XCTAssertGreaterThanOrEqual(lightExtreme.b, 0.90)
        XCTAssertLessThanOrEqual(lightExtreme.b, 0.96)
        XCTAssertEqual(lightExtreme.h, 0.8, accuracy: 0.001)
    }

    func testFallbackHSBDiversifiesBangumiDefaultAccentHex() {
        let a = Subject(
            id: "bgm-400602",
            bgmSubjectId: 400602,
            title: "葬送的芙莉莲",
            originalTitle: "葬送のフリーレン",
            tagline: "",
            synopsis: "",
            year: 2023,
            season: "秋季",
            genres: ["奇幻"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "8BB8C8",
            rating: 9.0,
            totalEpisodes: 28,
            weekday: 5,
            broadcastTime: "23:00",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false
        )
        let b = Subject(
            id: "bgm-328609",
            bgmSubjectId: 328609,
            title: "孤独摇滚！",
            originalTitle: "ぼっち・ざ・ろっく！",
            tagline: "",
            synopsis: "",
            year: 2022,
            season: "秋季",
            genres: ["音乐"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "8BB8C8",
            rating: 8.8,
            totalEpisodes: 12,
            weekday: 7,
            broadcastTime: "24:00",
            followState: .completed,
            updateState: .available,
            isSeasonPick: false
        )
        let hsbA = IOSPosterColorExtractor.fallbackHSB(for: a)
        let hsbB = IOSPosterColorExtractor.fallbackHSB(for: b)
        XCTAssertNotEqual(hsbA.h, hsbB.h, "Real Bangumi items with default 8BB8C8 accent should derive distinct hues")
    }

    @MainActor
    func testNormalizedIOSTabRedirectsLegacyLibraryAndSettings() {
        XCTAssertEqual(IOSRootView.normalizedIOSTab(.library), .profile)
        XCTAssertEqual(IOSRootView.normalizedIOSTab(.settings), .profile)
        XCTAssertEqual(IOSRootView.normalizedIOSTab(.discover), .discover)
        XCTAssertEqual(IOSRootView.normalizedIOSTab(.calendar), .calendar)
        XCTAssertEqual(IOSRootView.normalizedIOSTab(.catalog), .catalog)
        XCTAssertEqual(IOSRootView.normalizedIOSTab(.search), .search)
    }

    func testExtractHSBPicksDominantClusterInsteadOfMuddyAverage() throws {
        let width = 32
        let height = 32
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let total = width * height
        let dominantCount = Int(Double(total) * 0.70)

        for index in 0..<total {
            let offset = index * 4
            if index < dominantCount {
                // Ocean blue (~211 deg -> h ~ 0.586)
                pixels[offset] = 25
                pixels[offset + 1] = 120
                pixels[offset + 2] = 220
                pixels[offset + 3] = 255
            } else {
                // Coral orange-pink (~13 deg -> h ~ 0.036)
                pixels[offset] = 245
                pixels[offset + 1] = 115
                pixels[offset + 2] = 80
                pixels[offset + 3] = 255
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let cgImage = try XCTUnwrap(pixels.withUnsafeMutableBytes { rawBuffer -> CGImage? in
            guard let context = CGContext(
                data: rawBuffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return nil }
            return context.makeImage()
        })

        let extracted = try XCTUnwrap(IOSPosterColorExtractor.extractHSB(from: cgImage))
        XCTAssertGreaterThanOrEqual(extracted.h, 0.50)
        XCTAssertLessThanOrEqual(extracted.h, 0.66)
    }

    func testThemePaletteKeepsReadableLuminanceAcrossHues() {
        let hues = [1.0 / 6.0, 0.50, 0.00, 0.65]
        for hue in hues {
            let raw = IOSHSVColor(h: hue, s: 0.90, b: 0.95)
            let darkPalette = IOSPosterColorExtractor.themePalette(from: raw, scheme: .dark, pureBlack: false)
            let darkLum = IOSPosterColorExtractor.relativeLuminance(
                h: darkPalette.heroMeltHSB.h,
                s: darkPalette.heroMeltHSB.s,
                b: darkPalette.heroMeltHSB.b
            )
            XCTAssertGreaterThanOrEqual(darkLum, 0.045, "Dark luminance too low for hue \(hue)")
            XCTAssertLessThanOrEqual(darkLum, 0.13, "Dark luminance too high for hue \(hue)")

            let lightPalette = IOSPosterColorExtractor.themePalette(from: raw, scheme: .light, pureBlack: false)
            XCTAssertGreaterThanOrEqual(lightPalette.heroMeltHSB.b, 0.86, "Light heroMelt should stay airy for hue \(hue)")
            XCTAssertNotEqual(lightPalette.heroMelt, lightPalette.pageDeep)
        }

        // Vivid indigo/blue posters should produce a saturated jewel-tone
        // dark canvas rather than a muted grey wash.
        let indigo = IOSPosterColorExtractor.themePalette(
            from: IOSHSVColor(h: 0.65, s: 0.85, b: 0.90),
            scheme: .dark,
            pureBlack: false
        )
        XCTAssertGreaterThanOrEqual(indigo.heroMeltHSB.s, 0.65)
        XCTAssertGreaterThanOrEqual(indigo.heroMeltHSB.b, 0.48)
    }

    func testFullPageThemeBackgroundExtendsGradientEndPointWithPullDown() {
        let rest = IOSFullPageThemeBackground.gradientEndPoint(pullDown: 0, viewportHeight: 874)
        XCTAssertEqual(rest.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(rest.y, 1.0, accuracy: 0.0001)

        let negative = IOSFullPageThemeBackground.gradientEndPoint(pullDown: -40, viewportHeight: 874)
        XCTAssertEqual(negative.y, 1.0, accuracy: 0.0001)

        let pulled = IOSFullPageThemeBackground.gradientEndPoint(pullDown: 135, viewportHeight: 874)
        XCTAssertEqual(pulled.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(pulled.y, 1.0 + 135.0 / 874.0, accuracy: 0.0001)
    }

    func testHeroArtworkMetricsKeepDiscoverAndDetailProportionsAligned() {
        let width: CGFloat = 402
        XCTAssertEqual(IOSHeroArtworkMetrics.heroHeight(forWidth: width), width * 1.58, accuracy: 0.01)
        XCTAssertEqual(IOSHeroArtworkMetrics.discoverHeroStageHeight(forWidth: width), width * 1.68, accuracy: 0.01)
        XCTAssertEqual(IOSHeroArtworkMetrics.detailTitleTopClearance(forWidth: width), width * 0.94, accuracy: 0.01)
    }

    func testTitleArtworkGraceMillisecondsAvoidsWhiteTextFlashWhenLogoURLIsKnown() {
        // Real catalog subject with a known TMDB logo URL gets a brief decode
        // grace even when the caller asks for 0ms, avoiding a white-text flash.
        XCTAssertEqual(
            DokiTitleArtwork.effectiveResolutionGraceMilliseconds(
                configured: 0,
                hasLogoURL: true,
                isRealCatalog: true
            ),
            180
        )
        // Without a logo URL or on fixture entries, 0ms stays immediate.
        XCTAssertEqual(
            DokiTitleArtwork.effectiveResolutionGraceMilliseconds(
                configured: 0,
                hasLogoURL: false,
                isRealCatalog: true
            ),
            0
        )
        XCTAssertEqual(
            DokiTitleArtwork.effectiveResolutionGraceMilliseconds(
                configured: 0,
                hasLogoURL: true,
                isRealCatalog: false
            ),
            0
        )
        // Explicit positive grace values are preserved verbatim.
        XCTAssertEqual(
            DokiTitleArtwork.effectiveResolutionGraceMilliseconds(
                configured: 200,
                hasLogoURL: false,
                isRealCatalog: true
            ),
            200
        )
    }

    @MainActor
    func testDetailNormalizedSynopsisFiltersPlaceholders() {
        XCTAssertNil(IOSSubjectDetailView.normalizedSynopsis(""))
        XCTAssertNil(IOSSubjectDetailView.normalizedSynopsis("   \n "))
        XCTAssertNil(IOSSubjectDetailView.normalizedSynopsis("暂无简介"))
        XCTAssertNil(IOSSubjectDetailView.normalizedSynopsis("  暂无简介 "))
        XCTAssertEqual(
            IOSSubjectDetailView.normalizedSynopsis("  故事围绕冰之城墙展开。 \n"),
            "故事围绕冰之城墙展开。"
        )
    }

    @MainActor
    func testDetailBackdropParallaxAndOpacityBehavior() {
        let coverHeight: CGFloat = 603
        XCTAssertEqual(IOSSubjectDetailView.backdropParallaxOffset(scrollOffset: 0, reduceMotion: false), 0, accuracy: 0.001)
        XCTAssertEqual(IOSSubjectDetailView.backdropParallaxOffset(scrollOffset: -90, reduceMotion: false), 0, accuracy: 0.001)
        XCTAssertEqual(IOSSubjectDetailView.backdropOpacity(scrollOffset: 0, coverHeight: coverHeight), 1.0, accuracy: 0.001)
        XCTAssertEqual(IOSSubjectDetailView.backdropOpacity(scrollOffset: -90, coverHeight: coverHeight), 1.0, accuracy: 0.001)

        XCTAssertEqual(IOSSubjectDetailView.backdropParallaxOffset(scrollOffset: 100, reduceMotion: false), -78, accuracy: 0.001)
        XCTAssertEqual(IOSSubjectDetailView.backdropParallaxOffset(scrollOffset: 100, reduceMotion: true), -100, accuracy: 0.001)

        let midOpacity = IOSSubjectDetailView.backdropOpacity(scrollOffset: coverHeight * 0.60, coverHeight: coverHeight)
        XCTAssertGreaterThan(midOpacity, 0.0)
        XCTAssertLessThan(midOpacity, 1.0)
        XCTAssertEqual(IOSSubjectDetailView.backdropOpacity(scrollOffset: coverHeight, coverHeight: coverHeight), 0.0, accuracy: 0.001)
    }

    @MainActor
    func testCinemaSeekBarFineScrubbingAndDurationFormatting() {
        typealias SeekBar = IOSCinemaSeekBar<EmptyView, EmptyView>
        XCTAssertEqual(SeekBar.fineMultiplier(verticalDistance: 10), 1.0, accuracy: 0.001)
        XCTAssertEqual(SeekBar.fineMultiplier(verticalDistance: 50), 0.5, accuracy: 0.001)
        XCTAssertEqual(SeekBar.fineMultiplier(verticalDistance: 110), 0.25, accuracy: 0.001)
        XCTAssertEqual(SeekBar.fineMultiplier(verticalDistance: 180), 0.1, accuracy: 0.001)

        XCTAssertNil(SeekBar.fineLabel(for: 1.0))
        XCTAssertEqual(SeekBar.fineLabel(for: 0.5), "半速精调")
        XCTAssertEqual(SeekBar.fineLabel(for: 0.25), "四分之一速")
        XCTAssertEqual(SeekBar.fineLabel(for: 0.1), "精细微调")

        XCTAssertEqual(SeekBar.formatDuration(.nan), "0:00")
        XCTAssertEqual(SeekBar.formatDuration(9), "0:09")
        XCTAssertEqual(SeekBar.formatDuration(1440), "24:00")
        XCTAssertEqual(SeekBar.formatDuration(3725), "1:02:05")
    }

    func testPlayerVideoFillAndResolutionBadge() {
        XCTAssertEqual(IOSPlayerVideoFill.fit.gravity, .resizeAspect)
        XCTAssertEqual(IOSPlayerVideoFill.fill.gravity, .resizeAspectFill)
        XCTAssertEqual(IOSPlayerVideoFill.stretch.gravity, .resize)

        XCTAssertNil(IOSPlayerVideoFill.resolutionBadge(for: .zero))
        XCTAssertNil(IOSPlayerVideoFill.resolutionBadge(for: CGSize(width: 80, height: 80)))
        XCTAssertEqual(IOSPlayerVideoFill.resolutionBadge(for: CGSize(width: 1280, height: 720)), "720P")
        XCTAssertEqual(IOSPlayerVideoFill.resolutionBadge(for: CGSize(width: 1920, height: 1080)), "1080P")
        XCTAssertEqual(IOSPlayerVideoFill.resolutionBadge(for: CGSize(width: 3840, height: 2160)), "4K")
    }

    @MainActor
    func testBroadcastSlotGroupingAndNowDivider() {
        XCTAssertEqual(IOSBroadcastLogic.parseClockAndState(nil).clock, "时刻待定")
        XCTAssertEqual(IOSBroadcastLogic.parseClockAndState(nil).state, .unknown)
        XCTAssertEqual(IOSBroadcastLogic.parseClockAndState("已播 08:30").clock, "08:30")
        XCTAssertEqual(IOSBroadcastLogic.parseClockAndState("已播 08:30").state, .aired)
        XCTAssertEqual(IOSBroadcastLogic.parseClockAndState("稍后 23:30").clock, "23:30")
        XCTAssertEqual(IOSBroadcastLogic.parseClockAndState("稍后 23:30").state, .upcoming)
        XCTAssertEqual(IOSBroadcastLogic.parseClockAndState("周一 00:30").state, .scheduled)

        XCTAssertEqual(IOSBroadcastLogic.gridBadgeText(forShortLabel: "已播 08:30"), "08:30")
        XCTAssertEqual(IOSBroadcastLogic.gridBadgeText(forShortLabel: "稍后 周一 00:30"), "周一 00:30")
        XCTAssertNil(IOSBroadcastLogic.gridBadgeText(forShortLabel: nil))

        let s1 = makeSubject(id: "bgm-1", title: "Alpha", rating: 7.5)
        let s2 = makeSubject(id: "bgm-2", title: "Beta", rating: 8.1)
        let s3 = makeSubject(id: "bgm-3", title: "Gamma", rating: 8.8)
        let s4 = makeSubject(id: "bgm-4", title: "Delta", rating: nil)
        let shortLabels: [String: String] = [
            "bgm-1": "已播 08:30",
            "bgm-2": "已播 08:30",
            "bgm-3": "稍后 23:30"
        ]

        let groups = IOSBroadcastLogic.groupByTimeSlot(subjects: [s1, s2, s3, s4]) { shortLabels[$0.id] }
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0].clockText, "08:30")
        XCTAssertEqual(groups[0].state, .aired)
        XCTAssertEqual(groups[0].subjects.map(\.id), ["bgm-1", "bgm-2"])
        XCTAssertEqual(groups[1].clockText, "23:30")
        XCTAssertEqual(groups[1].state, .upcoming)
        XCTAssertEqual(groups[2].clockText, "时刻待定")
        XCTAssertEqual(groups[2].state, .unknown)

        XCTAssertFalse(IOSBroadcastLogic.shouldInsertNowDivider(before: 0, in: groups, isToday: true))
        XCTAssertTrue(IOSBroadcastLogic.shouldInsertNowDivider(before: 1, in: groups, isToday: true))
        XCTAssertFalse(IOSBroadcastLogic.shouldInsertNowDivider(before: 1, in: groups, isToday: false))
        XCTAssertFalse(IOSBroadcastLogic.shouldInsertNowDivider(before: 2, in: groups, isToday: true))
    }

    @MainActor
    func testBroadcastSpotlightPriorityAndDayFormatting() {
        let aired = makeSubject(id: "bgm-10", title: "Aired High", rating: 9.2)
        let followedAired = makeSubject(id: "bgm-11", title: "Followed Aired", rating: 8.9)
        let upcomingUnfollowed = makeSubject(id: "bgm-12", title: "Upcoming Unfollowed", rating: 8.6)
        let followedUpcoming = makeSubject(id: "bgm-13", title: "Followed Upcoming", rating: 7.4)

        let shortLabels: [String: String] = [
            "bgm-10": "已播 08:00",
            "bgm-11": "已播 10:00",
            "bgm-12": "稍后 22:00",
            "bgm-13": "稍后 23:30"
        ]

        // 1. Followed + upcoming wins over higher-rated aired/unfollowed.
        let pick1 = IOSBroadcastLogic.spotlightSubject(
            in: [aired, followedAired, upcomingUnfollowed, followedUpcoming],
            followedIDs: ["bgm-11", "bgm-13"]
        ) { shortLabels[$0.id] }
        XCTAssertEqual(pick1?.id, "bgm-13")

        // 2. Followed highest rating wins when no upcoming followed exists.
        let pick2 = IOSBroadcastLogic.spotlightSubject(
            in: [aired, followedAired, upcomingUnfollowed],
            followedIDs: ["bgm-11"]
        ) { shortLabels[$0.id] }
        XCTAssertEqual(pick2?.id, "bgm-11")

        // 3. Upcoming highest rating wins when nothing is followed.
        let pick3 = IOSBroadcastLogic.spotlightSubject(
            in: [aired, upcomingUnfollowed],
            followedIDs: []
        ) { shortLabels[$0.id] }
        XCTAssertEqual(pick3?.id, "bgm-12")

        // Compact day number omits trailing "日".
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let sampleDate = calendar.date(from: DateComponents(year: 2026, month: 11, day: 21))!
        XCTAssertEqual(IOSBroadcastLogic.compactDayNumber(from: sampleDate, calendar: calendar), "21")
        XCTAssertNil(IOSBroadcastLogic.normalizedSynopsis("暂无简介"))
    }

    @MainActor
    func testBroadcastConsoleDaypartsCountdownHorizonAndSpectrum() {
        // Daypart classification (including post-midnight shifted > 24h late-night slots).
        XCTAssertEqual(IOSBroadcastLogic.daypart(forSortMinutes: 14 * 60, state: .aired), .afternoon)
        XCTAssertEqual(IOSBroadcastLogic.daypart(forSortMinutes: 18 * 60 + 30, state: .aired), .evening)
        XCTAssertEqual(IOSBroadcastLogic.daypart(forSortMinutes: 21 * 60, state: .upcoming), .primeTime)
        XCTAssertEqual(IOSBroadcastLogic.daypart(forSortMinutes: 23 * 60 + 30, state: .upcoming), .lateNight)
        XCTAssertEqual(IOSBroadcastLogic.daypart(forSortMinutes: 25 * 60, state: .upcoming), .lateNight)
        XCTAssertEqual(IOSBroadcastLogic.daypart(forSortMinutes: 1 * 60 + 30, state: .aired), .lateNight)
        XCTAssertEqual(IOSBroadcastLogic.daypart(forSortMinutes: nil, state: .unknown), .unknown)

        // Countdown states across imminent, upcoming, airingNow, justAired, aired, and non-today.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 22, minute: 15, second: 0))!

        XCTAssertEqual(
            IOSBroadcastLogic.countdownState(sortMinutes: 22 * 60 + 30, now: now, isToday: true, fallbackClock: "22:30", calendar: calendar),
            .imminent(minutes: 15, seconds: 0)
        )
        XCTAssertEqual(
            IOSBroadcastLogic.countdownState(sortMinutes: 23 * 60 + 45, now: now, isToday: true, fallbackClock: "23:45", calendar: calendar),
            .upcoming(hours: 1, minutes: 30)
        )
        XCTAssertEqual(
            IOSBroadcastLogic.countdownState(sortMinutes: 22 * 60, now: now, isToday: true, fallbackClock: "22:00", calendar: calendar),
            .airingNow
        )
        XCTAssertEqual(
            IOSBroadcastLogic.countdownState(sortMinutes: 21 * 60, now: now, isToday: true, fallbackClock: "21:00", calendar: calendar),
            .justAired(minutesAgo: 75)
        )
        XCTAssertEqual(
            IOSBroadcastLogic.countdownState(sortMinutes: 18 * 60, now: now, isToday: true, fallbackClock: "18:00", calendar: calendar),
            .aired
        )
        XCTAssertEqual(
            IOSBroadcastLogic.countdownState(sortMinutes: 23 * 60, now: now, isToday: false, fallbackClock: "23:00", calendar: calendar),
            .scheduled(clock: "23:00")
        )

        // Daypart sectioning preserves global slot index for NOW divider placement.
        let s1 = makeSubject(id: "bgm-20", title: "Evening Show", rating: 8.0)
        let s2 = makeSubject(id: "bgm-21", title: "Prime Show", rating: 8.7)
        let s3 = makeSubject(id: "bgm-22", title: "Late Night Show", rating: 9.1)
        let s4 = makeSubject(id: "bgm-23", title: "TBD Show", rating: 7.0)
        let slotInfo: [String: (String?, Int?)] = [
            "bgm-20": ("已播 18:00", 18 * 60),
            "bgm-21": ("稍后 22:30", 22 * 60 + 30),
            "bgm-22": ("稍后 23:30", 23 * 60 + 30),
            "bgm-23": (nil, nil),
        ]
        let groups = IOSBroadcastLogic.groupByTimeSlot(subjects: [s1, s2, s3, s4]) { slotInfo[$0.id] ?? (nil, nil) }
        let sections = IOSBroadcastLogic.sectionsByDaypart(from: groups)
        XCTAssertEqual(sections.map(\.daypart), [.evening, .primeTime, .lateNight, .unknown])
        XCTAssertEqual(sections.map(\.startGlobalIndex), [0, 1, 2, 3])
        XCTAssertTrue(IOSBroadcastLogic.shouldInsertNowDivider(before: sections[1].startGlobalIndex, in: groups, isToday: true))

        // Horizon nodes exclude unknown slots and preserve relative ordering + filter matching.
        let horizon = IOSBroadcastLogic.horizonNodes(
            from: groups,
            followedIDs: ["bgm-22"],
            visibleIDs: ["bgm-21", "bgm-22"]
        )
        XCTAssertEqual(horizon.nodes.count, 3)
        XCTAssertLessThan(horizon.nodes[0].position, horizon.nodes[1].position)
        XCTAssertLessThan(horizon.nodes[1].position, horizon.nodes[2].position)
        XCTAssertFalse(horizon.nodes[0].isMatchedByFilter)
        XCTAssertTrue(horizon.nodes[2].isFollowed)

        // Spotlight candidates preserve primary spotlight first and cap at limit.
        let candidates = IOSBroadcastLogic.spotlightCandidates(
            in: [s1, s2, s3, s4],
            followedIDs: ["bgm-22"],
            shortLabelProvider: { slotInfo[$0.id]?.0 },
            limit: 3
        )
        XCTAssertEqual(candidates.count, 3)
        XCTAssertEqual(candidates.first?.id, "bgm-22")

        // Spectrum bar height stays bounded and monotonic.
        XCTAssertLessThan(
            IOSBroadcastLogic.spectrumBarFraction(count: 0, maxCount: 10),
            IOSBroadcastLogic.spectrumBarFraction(count: 4, maxCount: 10)
        )
        XCTAssertEqual(IOSBroadcastLogic.spectrumBarFraction(count: 10, maxCount: 10), 1.0)

        // Radial fan date dial layout and velocity-projected index snapping.
        let centerBlade = IOSBroadcastLogic.fanBladeLayout(index: 2, activeOffset: 2.0)
        let upperBlade = IOSBroadcastLogic.fanBladeLayout(index: 1, activeOffset: 2.0)
        let lowerBlade = IOSBroadcastLogic.fanBladeLayout(index: 3, activeOffset: 2.0)
        XCTAssertEqual(centerBlade.angleDegrees, 0.0, accuracy: 0.001)
        XCTAssertLessThan(upperBlade.angleDegrees, 0.0)
        XCTAssertGreaterThan(lowerBlade.angleDegrees, 0.0)
        XCTAssertGreaterThan(centerBlade.scale, upperBlade.scale)
        XCTAssertGreaterThan(centerBlade.zIndex, lowerBlade.zIndex)
        XCTAssertEqual(IOSBroadcastLogic.snappedFanIndex(from: 2.4, predictedDeltaIndices: 0.3, count: 7), 3)
        XCTAssertEqual(IOSBroadcastLogic.snappedFanIndex(from: -0.8, count: 7), 0)
        XCTAssertEqual(IOSBroadcastLogic.snappedFanIndex(from: 9.2, count: 7), 6)
    }

    @MainActor
    func testCatalogChipTitlesTimeCouplingAndListHelpers() {
        XCTAssertEqual(IOSCatalogLogic.sortChip(for: .heat).title, "热度")
        XCTAssertFalse(IOSCatalogLogic.sortChip(for: .heat).active)
        XCTAssertEqual(IOSCatalogLogic.sortChip(for: .score).title, "评分")
        XCTAssertTrue(IOSCatalogLogic.sortChip(for: .score).active)

        XCTAssertEqual(IOSCatalogLogic.formChip(for: nil).title, "形式")
        XCTAssertFalse(IOSCatalogLogic.formChip(for: nil).active)
        XCTAssertEqual(IOSCatalogLogic.formChip(for: .movie).title, "剧场版")
        XCTAssertTrue(IOSCatalogLogic.formChip(for: .movie).active)

        XCTAssertEqual(IOSCatalogLogic.genreChip(for: nil).title, "题材")
        XCTAssertFalse(IOSCatalogLogic.genreChip(for: nil).active)
        XCTAssertEqual(IOSCatalogLogic.genreChip(for: "科幻").title, "科幻")
        XCTAssertTrue(IOSCatalogLogic.genreChip(for: "科幻").active)

        XCTAssertEqual(IOSCatalogLogic.timeChip(year: nil, season: nil).title, "时间")
        XCTAssertFalse(IOSCatalogLogic.timeChip(year: nil, season: nil).active)
        XCTAssertEqual(IOSCatalogLogic.timeChip(year: 2026, season: nil).title, "2026")
        XCTAssertTrue(IOSCatalogLogic.timeChip(year: 2026, season: nil).active)
        XCTAssertEqual(IOSCatalogLogic.timeChip(year: 2026, season: .spring).title, "2026 春")
        XCTAssertTrue(IOSCatalogLogic.timeChip(year: 2026, season: .spring).active)

        XCTAssertEqual(
            IOSCatalogLogic.qualityChip(minimumRating: nil, minimumVotes: nil, excludeFollowed: false).title,
            "口碑"
        )
        XCTAssertFalse(
            IOSCatalogLogic.qualityChip(minimumRating: nil, minimumVotes: nil, excludeFollowed: false).active
        )
        XCTAssertEqual(
            IOSCatalogLogic.qualityChip(minimumRating: 8.0, minimumVotes: nil, excludeFollowed: false).title,
            "8.0+"
        )
        XCTAssertEqual(
            IOSCatalogLogic.qualityChip(minimumRating: nil, minimumVotes: 500, excludeFollowed: false).title,
            "500评+"
        )
        XCTAssertEqual(
            IOSCatalogLogic.qualityChip(minimumRating: nil, minimumVotes: nil, excludeFollowed: true).title,
            "隐藏已追"
        )
        XCTAssertEqual(
            IOSCatalogLogic.qualityChip(minimumRating: 8.5, minimumVotes: 1000, excludeFollowed: false).title,
            "口碑·2"
        )

        let withSeason = IOSCatalogLogic.applyingSeason(.fall, to: .initial, defaultYear: 2026)
        XCTAssertEqual(withSeason.year, 2026)
        XCTAssertEqual(withSeason.season, .fall)
        let toggledSeason = IOSCatalogLogic.applyingSeason(.fall, to: withSeason, defaultYear: 2026)
        XCTAssertEqual(toggledSeason.year, 2026)
        XCTAssertNil(toggledSeason.season)
        let clearedYear = IOSCatalogLogic.applyingYear(nil, to: withSeason)
        XCTAssertNil(clearedYear.year)
        XCTAssertNil(clearedYear.season)

        let groups = IOSCatalogLogic.yearGroups(from: CatalogLibraryYears.options(currentYear: 2026))
        XCTAssertEqual(groups.map(\.decade), [2020, 2010, 2000, 1990, 1980, 1970, 1960, 1950])
        XCTAssertEqual(groups.first?.title, "2020 年代")
        XCTAssertEqual(groups.first?.years, [2028, 2027, 2026, 2025, 2024, 2023, 2022, 2021, 2020])
        XCTAssertEqual(groups.last?.years, [1959, 1958, 1957, 1956, 1955, 1954, 1953, 1952, 1951, 1950])
        XCTAssertEqual(groups.reduce(0) { $0 + $1.years.count }, 79)

        XCTAssertEqual(IOSCatalogLogic.starSymbol(forRating: 9.0, at: 3), "star.fill")
        XCTAssertEqual(IOSCatalogLogic.starSymbol(forRating: 9.0, at: 4), "star.leadinghalf.filled")
        XCTAssertEqual(IOSCatalogLogic.starSymbol(forRating: 8.8, at: 4), "star")

        let subject = makeSubject(id: "bgm-55", title: "Test", rating: 8.8)
        XCTAssertEqual(IOSCatalogLogic.listMetadataLine(for: subject), "2026 · 12 话 · 奇幻")
        XCTAssertNil(IOSCatalogLogic.normalizedSynopsis("暂无简介"))
        XCTAssertEqual(IOSCatalogLogic.normalizedSynopsis(" 故事开始。 "), "故事开始。")
    }

    @MainActor
    func testMyDokiLogicBadgesRowsAndFilterChips() {
        let s1 = makeSubject(id: "bgm-1", title: "Alpha", rating: 8.2)
        let s2 = makeSubject(id: "bgm-2", title: "Beta", rating: 7.9)
        let s3 = makeSubject(id: "bgm-3", title: "Gamma", rating: 7.5)
        let ep1 = Episode(
            id: "bgm-ep-1", bgmEpisodeId: 1, subjectID: s1.id, number: 2, sort: 2,
            title: "EP2", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .available
        )
        let cw1 = ContinueWatchingItem(
            subject: s1, episode: ep1, positionSeconds: 420, durationSeconds: 1440, updatedAt: .now
        )

        XCTAssertEqual(
            IOSMyDokiLogic.ambientSpotlightSubject(continueItems: [cw1], watchingSubjects: [s2], fallbackSubjects: [s3])?.id,
            "bgm-1"
        )
        XCTAssertEqual(
            IOSMyDokiLogic.ambientSpotlightSubject(continueItems: [], watchingSubjects: [s2], fallbackSubjects: [s3])?.id,
            "bgm-2"
        )
        XCTAssertEqual(
            IOSMyDokiLogic.ambientSpotlightSubject(continueItems: [], watchingSubjects: [], fallbackSubjects: [s3])?.id,
            "bgm-3"
        )
        XCTAssertNil(IOSMyDokiLogic.ambientSpotlightSubject(continueItems: [], watchingSubjects: [], fallbackSubjects: []))

        XCTAssertEqual(IOSMyDokiLogic.syncStatusBadge(isSignedIn: true, isSessionExpired: false, pendingCount: 0).text, "已同步")
        XCTAssertFalse(IOSMyDokiLogic.syncStatusBadge(isSignedIn: true, isSessionExpired: false, pendingCount: 0).isWarning)
        XCTAssertEqual(IOSMyDokiLogic.syncStatusBadge(isSignedIn: true, isSessionExpired: false, pendingCount: 3).text, "3 项待同步")
        XCTAssertTrue(IOSMyDokiLogic.syncStatusBadge(isSignedIn: true, isSessionExpired: false, pendingCount: 3).isWarning)
        XCTAssertEqual(IOSMyDokiLogic.syncStatusBadge(isSignedIn: false, isSessionExpired: true, pendingCount: 0).text, "重新授权")
        XCTAssertEqual(IOSMyDokiLogic.syncStatusBadge(isSignedIn: false, isSessionExpired: false, pendingCount: 0).text, "登录")

        XCTAssertEqual(IOSMyDokiLogic.guestSubtitle(localFollowedCount: 0, isSessionExpired: false), "跨 Apple TV / Mac 同步收藏与进度")
        XCTAssertEqual(IOSMyDokiLogic.guestSubtitle(localFollowedCount: 4, isSessionExpired: false), "本机已收藏 4 部 · 登录同步三端")
        XCTAssertEqual(IOSMyDokiLogic.guestSubtitle(localFollowedCount: 4, isSessionExpired: true), "登录已失效，点击重新授权 Bangumi")

        XCTAssertEqual(IOSMyDokiLogic.offlineRowSummary(packCount: 0, totalBytes: 0, activeDownloadCount: 0), "通勤无网看弹幕")
        XCTAssertEqual(IOSMyDokiLogic.offlineRowSummary(packCount: 1, totalBytes: 11_100_000, activeDownloadCount: 2), "正在缓存 2 集")
        let offlineFilled = IOSMyDokiLogic.offlineRowSummary(packCount: 1, totalBytes: 11_100_000, activeDownloadCount: 0)
        XCTAssertTrue(offlineFilled.contains("1 集") && offlineFilled.contains("含弹幕"))

        XCTAssertEqual(IOSMyDokiLogic.historyRowSummary(count: 0, latestTitle: nil, latestEpisodeLine: nil), "暂无观看记录")
        XCTAssertEqual(IOSMyDokiLogic.historyRowSummary(count: 8, latestTitle: "辉夜大小姐", latestEpisodeLine: "第 3 话"), "共 8 条 · 辉夜大小姐 第 3 话")
        XCTAssertEqual(IOSMyDokiLogic.historyRowSummary(count: 8, latestTitle: "辉夜大小姐", latestEpisodeLine: nil), "共 8 条 · 辉夜大小姐")

        XCTAssertEqual(IOSMyDokiLogic.filterChipLabel(for: .all, count: 0), "全部")
        XCTAssertEqual(IOSMyDokiLogic.filterChipLabel(for: .watching, count: 5), "在看 5")
        XCTAssertEqual(IOSMyDokiLogic.filterChipLabel(for: .paused, count: 3), "搁置 3")
        XCTAssertEqual(IOSMyDokiLogic.filterChipLabel(for: .dropped, count: 2), "抛弃 2")
        XCTAssertEqual(IOSMyDokiLogic.filterChipLabel(for: .dropped, count: 0), "抛弃")
        XCTAssertEqual(LibraryFilter.allCases.map(\.title), ["全部", "在看", "今日放送", "想看", "已看", "搁置", "抛弃"])
    }

    @MainActor
    func testContinueWatchingEpisodeLineAndRemainingLabel() {
        XCTAssertEqual(
            ContinueWatchingItem.episodeLine(number: 2, title: "  学生会也有洞！ "),
            "第 2 话 · 学生会也有洞！"
        )
        XCTAssertEqual(ContinueWatchingItem.episodeLine(number: 3, title: "   "), "第 3 话")

        func item(position: Double, duration: Double) -> ContinueWatchingItem {
            let subject = makeSubject(id: "bgm-101", title: "测试", rating: nil)
            let episode = Episode(
                id: "bgm-ep-101", bgmEpisodeId: 101, subjectID: subject.id, number: 1, sort: 1,
                title: "测试", synopsis: "", durationSeconds: duration, airDate: nil, availability: .available
            )
            return ContinueWatchingItem(
                subject: subject,
                episode: episode,
                positionSeconds: position,
                durationSeconds: duration,
                updatedAt: .now
            )
        }

        XCTAssertEqual(item(position: 600, duration: 1440).remainingText, "剩 14 分钟")
        XCTAssertEqual(item(position: 1400, duration: 1440).remainingText, "剩不到 1 分钟")
        XCTAssertEqual(item(position: 120, duration: 0).remainingText, "已看 2 分钟")
        XCTAssertEqual(item(position: 1500, duration: 1440).remainingText, "剩不到 1 分钟")
        XCTAssertEqual(item(position: 120, duration: 0).accessibilityProgressValue, "已看 2 分钟")
    }

    @MainActor
    func testSearchLogicSpotlightQuickTermsAndSeasonDeduplication() {
        let pop1 = makeSubject(id: "bgm-201", title: "Popular One", rating: 8.5)
        let pop2 = makeSubject(id: "bgm-202", title: "Popular Two", rating: 8.1)
        let seasonOnly = makeSubject(id: "bgm-203", title: "Season Three", rating: 7.9)
        let result1 = makeSubject(id: "bgm-204", title: "Result Four", rating: 9.0)

        XCTAssertEqual(
            IOSSearchLogic.ambientSpotlightSubject(
                query: "   ",
                results: [result1],
                popular: [pop1, pop2],
                seasonPicks: [seasonOnly]
            )?.id,
            "bgm-201"
        )
        XCTAssertEqual(
            IOSSearchLogic.ambientSpotlightSubject(
                query: "Result",
                results: [result1],
                popular: [pop1],
                seasonPicks: [seasonOnly]
            )?.id,
            "bgm-204"
        )
        XCTAssertEqual(
            IOSSearchLogic.ambientSpotlightSubject(
                query: "Missing",
                results: [],
                popular: [],
                seasonPicks: [seasonOnly]
            )?.id,
            "bgm-203"
        )

        let items = IOSSearchLogic.quickExploreItems(currentYear: 2026)
        XCTAssertEqual(items.first, SearchQuickExploreItem(title: "2026新番", action: .year(2026)))
        XCTAssertTrue(items.contains(SearchQuickExploreItem(title: "奇幻", action: .tag("奇幻"))))
        XCTAssertTrue(items.contains(SearchQuickExploreItem(title: "科幻", action: .tag("科幻"))))

        let terms = IOSSearchLogic.quickExploreTerms(currentYear: 2026)
        XCTAssertEqual(terms.first, "2026新番")
        XCTAssertTrue(terms.contains("奇幻"))
        XCTAssertTrue(terms.contains("科幻"))
        XCTAssertTrue(terms.allSatisfy { !$0.isEmpty })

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

        let deduped = IOSSearchLogic.seasonRailSubjects(
            seasonPicks: [pop1, seasonOnly],
            excludingPopularIDs: ["bgm-201", "bgm-202"]
        )
        XCTAssertEqual(deduped.map(\.id), ["bgm-203"])

        let fallback = IOSSearchLogic.seasonRailSubjects(
            seasonPicks: [pop1, pop2],
            excludingPopularIDs: ["bgm-201", "bgm-202"]
        )
        XCTAssertEqual(fallback.map(\.id), ["bgm-201", "bgm-202"])

        let poolFilled = IOSSearchLogic.seasonRailSubjects(
            seasonPicks: [],
            fallbackPools: [[pop1, seasonOnly], [seasonOnly, result1]],
            excludingPopularIDs: ["bgm-201", "bgm-202"]
        )
        XCTAssertEqual(poolFilled.map(\.id), ["bgm-203", "bgm-204"])
    }

    @MainActor
    func testSearchLogicFollowedMatchingAndResultRefinements() {
        let exact = makeSubject(id: "bgm-301", title: "星海", originalTitle: "Hoshiumi", genres: ["科幻"], year: 2024, rating: 7.8)
        let prefix = makeSubject(id: "bgm-302", title: "星海邮差", originalTitle: "Starlight", genres: ["治愈"], year: 2026, rating: 8.6)
        let genreHit = makeSubject(id: "bgm-303", title: "银河铁道", originalTitle: "Ginga", genres: ["星海幻想"], year: 2025, rating: 9.1)
        let unfollowed = makeSubject(id: "bgm-304", title: "深海回声", originalTitle: "Fukai", genres: ["悬疑"], year: 2027, rating: 8.9)

        let matched = IOSSearchLogic.matchingFollowedSubjects(
            query: "星海",
            followed: [genreHit, prefix, exact, unfollowed]
        )
        XCTAssertEqual(matched.map(\.id), ["bgm-301", "bgm-302", "bgm-303"])
        XCTAssertTrue(IOSSearchLogic.matchingFollowedSubjects(query: "  ", followed: [exact]).isEmpty)

        let kOn = makeSubject(
            id: "bgm-305",
            title: "轻音少女",
            originalTitle: "けいおん！",
            year: 2009,
            rating: 8.3,
            aliases: ["K-ON!"]
        )
        XCTAssertEqual(
            IOSSearchLogic.matchingFollowedSubjects(query: "KON", followed: [kOn]).map(\.id),
            [kOn.id]
        )
        XCTAssertEqual(
            IOSSearchLogic.matchingFollowedSubjects(query: "ＫＯＮ", followed: [kOn]).map(\.id),
            [kOn.id]
        )

        let originalOrder = [exact, prefix, unfollowed, genreHit]
        XCTAssertEqual(
            IOSSearchLogic.filteredAndSortedResults(
                originalOrder,
                sort: .relevance,
                followFilter: .all,
                followedIDs: ["bgm-301", "bgm-302"]
            ).map(\.id),
            ["bgm-301", "bgm-302", "bgm-304", "bgm-303"]
        )
        XCTAssertEqual(
            IOSSearchLogic.filteredAndSortedResults(
                originalOrder,
                sort: .rating,
                followFilter: .followedOnly,
                followedIDs: ["bgm-301", "bgm-302"]
            ).map(\.id),
            ["bgm-302", "bgm-301"]
        )
        XCTAssertEqual(
            IOSSearchLogic.filteredAndSortedResults(
                originalOrder,
                sort: .latest,
                followFilter: .unfollowedOnly,
                followedIDs: ["bgm-301", "bgm-302"]
            ).map(\.id),
            ["bgm-304", "bgm-303"]
        )

        XCTAssertEqual(IOSSearchLogic.sortChipTitle(for: .relevance).title, "排序")
        XCTAssertFalse(IOSSearchLogic.sortChipTitle(for: .relevance).active)
        XCTAssertEqual(IOSSearchLogic.sortChipTitle(for: .rating).title, "评分最高")
        XCTAssertTrue(IOSSearchLogic.sortChipTitle(for: .rating).active)
        XCTAssertFalse(IOSSearchLogic.hasActiveRefinements(sort: .relevance, followFilter: .all))
        XCTAssertTrue(IOSSearchLogic.hasActiveRefinements(sort: .latest, followFilter: .all))
        XCTAssertTrue(IOSSearchLogic.hasActiveRefinements(sort: .relevance, followFilter: .followedOnly))
    }

    @MainActor
    func testDiscoverCurationLayoutGenresAndCreators() {
        let model = AppModel()
        model.usesFixtures = true
        model.installDiscoveryFixtures()
        model.installDiscoveryCurationFixtures()

        XCTAssertTrue(model.discoverySectionLayout.isVisible(.studios))
        model.setDiscoverySectionVisible(.studios, false)
        XCTAssertFalse(model.discoverySectionLayout.isVisible(.studios))
        model.resetDiscoveryLayout()
        XCTAssertTrue(model.discoverySectionLayout.isVisible(.studios))

        XCTAssertEqual(model.discoverGenres.count, DiscoveryCuration.genres.count)
        XCTAssertEqual(model.discoverCreators.count, 12)
        model.openCatalogWithGenre("科幻")
        XCTAssertEqual(model.selectedTab, .catalog)
        XCTAssertEqual(model.catalogBrowser.query.tag, "科幻")
    }

    @MainActor
    func testPosterColorExtractorPaletteCacheInvalidatesOnRememberHeroColor() {
        let extractor = IOSPosterColorExtractor()
        let subject = makeSubject(id: "bgm-cache-99", title: "Palette Cache", rating: 8.2)
        let initialPalette = extractor.themePalette(for: subject, scheme: .dark, pureBlack: false)
        let repeatPalette = extractor.themePalette(for: subject, scheme: .dark, pureBlack: false)
        XCTAssertEqual(initialPalette, repeatPalette)

        let updatedHSB = IOSHSVColor(h: 0.05, s: 0.62, b: 0.42)
        extractor.rememberHeroColor(updatedHSB, for: subject.id)
        let updatedPalette = extractor.themePalette(for: subject, scheme: .dark, pureBlack: false)
        XCTAssertNotEqual(updatedPalette.heroMeltHSB, initialPalette.heroMeltHSB)
        XCTAssertEqual(updatedPalette, extractor.themePalette(for: subject, scheme: .dark, pureBlack: false))
    }

    @MainActor
    func testIOSHeroPagerSettlesInterruptedDragAndSyncsExternalSelection() {
        let subjects = (0..<4).map { makeSubject(id: "bgm-\($0 + 1)", title: "Hero \($0 + 1)", rating: 8.0) }
        var selected = ""
        func page(_ subject: Subject) -> IOSHeroPage {
            IOSHeroPage(subject: subject, synopsis: "", badge: nil, isSynopsisLoading: false)
        }
        func makeParent(selection: String, pureBlack: Bool = false) -> IOSNativeHeroPager {
            IOSNativeHeroPager(
                pages: subjects.map(page),
                selection: selection,
                appearance: IOSHeroAppearance(
                    scheme: .dark,
                    pureBlack: pureBlack,
                    effects: .standard,
                    loadingAnimationStyle: .prism
                ),
                reduceMotion: false,
                onScroll: { _ in },
                onSelect: { selected = $0 },
                open: { _ in }
            )
        }

        let view = IOSHeroPagingView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
        view.layoutIfNeeded()
        let parent = makeParent(selection: "bgm-1")
        let coordinator = parent.makeCoordinator()
        view.collection.dataSource = coordinator
        view.collection.delegate = coordinator
        coordinator.view = view
        view.onResize = { [weak coordinator] in coordinator?.resize() }
        view.onMoveToWindow = { [weak coordinator] in coordinator?.settleIfInterrupted() }
        coordinator.update(parent)
        view.layoutIfNeeded()

        XCTAssertEqual(view.collection.contentOffset.x, 4 * 400, accuracy: 0.5)
        XCTAssertEqual(view.pageControl.currentPage, 0)

        // Swipe toward page 2, then leave the window before deceleration ends.
        let collection = view.collection
        coordinator.scrollViewWillBeginDragging(collection)
        collection.contentOffset = CGPoint(x: 4.5 * 400, y: 0)
        var target = CGPoint(x: 5 * 400, y: 0)
        withUnsafeMutablePointer(to: &target) { pointer in
            coordinator.scrollViewWillEndDragging(collection, withVelocity: .zero, targetContentOffset: pointer)
        }
        coordinator.settleIfInterrupted()

        XCTAssertEqual(selected, "bgm-2")
        XCTAssertEqual(view.pageControl.currentPage, 1)
        XCTAssertEqual(collection.contentOffset.x, 5 * 400, accuracy: 0.5)

        // External selection updates move an idle pager as well.
        coordinator.update(makeParent(selection: "bgm-4"))
        XCTAssertEqual(collection.contentOffset.x, 7 * 400, accuracy: 0.5)
        XCTAssertEqual(view.pageControl.currentPage, 3)

        // A page-dot move interrupted before it finishes lands on the dot's target page.
        view.pageControl.currentPage = 0
        coordinator.choosePage(view.pageControl)
        coordinator.settleIfInterrupted()
        XCTAssertEqual(selected, "bgm-1")
        XCTAssertEqual(view.pageControl.currentPage, 0)
        XCTAssertEqual(collection.contentOffset.x, 4 * 400, accuracy: 0.5)

        // Appearance-only updates still apply after settling.
        coordinator.update(makeParent(selection: "bgm-1", pureBlack: true))
        XCTAssertEqual(view.pageControl.currentPage, 0)
    }

    func testHeroPosterRendererKeepsBitmapOpaqueForGroupedCrossfadeMask() async throws {
        let width = 60
        let height = 90
        let sourceContext = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        sourceContext.setFillColor(CGColor(gray: 1, alpha: 1))
        sourceContext.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let source = try XCTUnwrap(sourceContext.makeImage())

        let renderedOptional = await IOSHeroPosterRenderer.shared.render(source, quality: .original, soften: false)
        let rendered = try XCTUnwrap(renderedOptional)
        XCTAssertEqual(rendered.image.width, width)
        XCTAssertEqual(rendered.image.height, height)
        // The bottom fade is applied once around the crossfading group, not baked into
        // each poster's alpha (which let the other cover bleed through mid-swipe).
        for y in [0, height / 2, height - 1] {
            XCTAssertEqual(alphaByte(of: rendered.image, x: width / 2, y: y), 255, "row \(y) should stay opaque")
        }
    }

    @MainActor
    func testIOSZoomCoordinatorSupportsPerSubjectRegistrationTTLAndClear() {
        var clock: TimeInterval = 100.0
        let coordinator = IOSZoomCoordinator(ttl: 1.5, now: { clock })

        coordinator.register(sourceID: "top10-bgm-1", for: "bgm-1")
        coordinator.register(sourceID: "shelf-bgm-2", for: "bgm-2")
        XCTAssertEqual(coordinator.sourceID(for: "bgm-1"), "top10-bgm-1")
        XCTAssertEqual(coordinator.sourceID(for: "bgm-2"), "shelf-bgm-2")

        // Clearing one subject (e.g. tapping Hero) leaves other entries intact.
        coordinator.clear(for: "bgm-1")
        XCTAssertNil(coordinator.sourceID(for: "bgm-1"))
        XCTAssertEqual(coordinator.sourceID(for: "bgm-2"), "shelf-bgm-2")

        // Registrations expire after TTL so stale gestures never hijack later navigations.
        clock += 2.0
        XCTAssertNil(coordinator.sourceID(for: "bgm-2"))

        // Fresh registration after expiry works and clear() wipes all entries.
        coordinator.register(sourceID: "studio-bgm-3", for: "bgm-3")
        XCTAssertEqual(coordinator.sourceID(for: "bgm-3"), "studio-bgm-3")
        coordinator.clear()
        XCTAssertNil(coordinator.sourceID(for: "bgm-3"))
    }

    @MainActor
    func testIOSHeroPosterCacheSyncLookupAndCapacityEviction() async throws {
        let width = 30
        let height = 45
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())

        let cache = IOSHeroPosterCache(capacity: 2)
        let portraitURL = URL(string: "https://image.tmdb.org/t/p/w780/test-portrait.jpg")!
        var s1 = makeSubject(id: "bgm-901", title: "Hero One", rating: 8.5)
        s1.heroPortraitURL = portraitURL
        let key1 = IOSHeroPosterKey(s1)
        let prepared1 = IOSPreparedHeroPoster(image: cg, color: nil, quality: .tmdbPortrait, soften: true)

        cache.store(prepared1, for: key1)
        XCTAssertNotNil(cache.poster(for: key1, soften: true))
        XCTAssertNil(cache.poster(for: key1, soften: false), "soften mismatch should not hit")

        // Detail with the same portrait URL hits synchronously even if originalURL differs.
        let detailKey1 = IOSHeroPosterKey(s1, detailPortrait: portraitURL)
        XCTAssertEqual(cache.poster(for: detailKey1, soften: true)?.quality, .tmdbPortrait)

        // Eviction respects capacity (LRU by store order).
        let s2 = makeSubject(id: "bgm-902", title: "Hero Two", rating: 8.1)
        let s3 = makeSubject(id: "bgm-903", title: "Hero Three", rating: 8.3)
        cache.store(IOSPreparedHeroPoster(image: cg, color: nil, quality: .original, soften: true), for: IOSHeroPosterKey(s2))
        cache.store(IOSPreparedHeroPoster(image: cg, color: nil, quality: .original, soften: true), for: IOSHeroPosterKey(s3))
        XCTAssertNil(cache.poster(for: key1, soften: true), "oldest entry should be evicted past capacity")
        XCTAssertNotNil(cache.poster(for: IOSHeroPosterKey(s3), soften: true))
    }

    private func alphaByte(of image: CGImage, x: Int, y: Int) -> UInt8? {
        guard let crop = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel[3]
    }

    private func makeSubject(
        id: String,
        title: String,
        originalTitle: String? = nil,
        genres: [String] = ["奇幻"],
        year: Int = 2026,
        rating: Double?,
        aliases: [String]? = nil
    ) -> Subject {
        Subject(
            id: id,
            bgmSubjectId: Int(id.replacingOccurrences(of: "bgm-", with: "")) ?? 1,
            title: title,
            originalTitle: originalTitle ?? title,
            tagline: "",
            synopsis: "",
            year: year,
            season: "秋季",
            genres: genres,
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "8BB8C8",
            rating: rating,
            totalEpisodes: 12,
            weekday: 6,
            broadcastTime: "23:00",
            followState: .planned,
            updateState: .available,
            isSeasonPick: false,
            aliases: aliases
        )
    }
}
