import XCTest
import SwiftUI
import UIKit
import DokiCore
import DokiDanmaku
import DokiPlayback
import DokiUI
@testable import Doki
@testable import DokiAppCore

@MainActor
final class OptimizationAppTests: XCTestCase {
    private func makeModel() -> AppModel {
        let model = AppModel(defaults: UserDefaults(suiteName: "doki.opt.\(UUID().uuidString)")!)
        model.usesFixtures = true
        return model
    }

    func testPlaybackHistoryManageRoutesActiveTabStack() {
        let model = makeModel()
        model.selectedTab = .profile
        model.profilePath = [.playbackHistory]
        model.openPlaybackHistoryManage()
        XCTAssertEqual(model.profilePath, [.playbackHistory, .playbackHistoryManage])
        XCTAssertTrue(model.settingsPath.isEmpty)

        let settingsModel = makeModel()
        settingsModel.selectedTab = .settings
        settingsModel.settingsPath = [.playbackHistory]
        settingsModel.openPlaybackHistoryManage()
        XCTAssertEqual(settingsModel.settingsPath, [.playbackHistory, .playbackHistoryManage])
    }

    func testFullBackupV2RoundTripRestoresPreferencesAndRules() throws {
        let source = makeModel()
        source.pureBlackDark = true
        source.visualEffectsLevel = .minimal
        source.playbackPreferences.opEdSkipSeconds = 90
        source.playbackPreferences.autoPlayNext = true
        source.playbackPreferences.hlsAdFilteringMode = .all
        source.danmakuPreferences.deduplicateBurst = false
        source.danmakuPreferences.regexRules = [
            DanmakuRegexRule(name: "Spoiler", pattern: "(?i)spoiler")
        ]
        source.sourceSelectionPreferences.resolution = .p1080
        source.sourceSelectionPreferences.channel = .chineseSubtitle

        let payload = try source.exportFullBackupData()

        let restored = makeModel()
        try restored.importFullBackupData(payload)
        XCTAssertTrue(restored.pureBlackDark)
        XCTAssertEqual(restored.visualEffectsLevel, .minimal)
        XCTAssertEqual(restored.playbackPreferences.opEdSkipSeconds, 90)
        XCTAssertTrue(restored.playbackPreferences.autoPlayNext)
        XCTAssertEqual(restored.playbackPreferences.hlsAdFilteringMode, .all)
        XCTAssertFalse(restored.danmakuPreferences.deduplicateBurst)
        XCTAssertEqual(restored.danmakuPreferences.regexRules.count, 1)
        XCTAssertEqual(restored.sourceSelectionPreferences.resolution, .p1080)
        XCTAssertEqual(restored.sourceSelectionPreferences.channel, .chineseSubtitle)
    }

    func testDiagnosticsTimelineCapsAt120AndFormatsText() {
        let model = makeModel()
        for idx in 1...135 {
            model.appendDiagnostic(stage: "probe", sourceName: "Site\(idx)", message: "event \(idx)", isError: idx % 5 == 0)
        }
        XCTAssertEqual(model.playbackDiagnostics.count, 120)
        XCTAssertEqual(model.playbackDiagnostics.first?.detail, "event 16")
        let exported = model.exportDiagnosticsText()
        XCTAssertTrue(exported.contains("[ERROR] [probe] [Site135] event 135"))
        model.clearDiagnostics()
        XCTAssertTrue(model.playbackDiagnostics.isEmpty)
    }

    func testTitleLogoContrastAnalyzerDetectsDarkTransparentLogos() {
        let size = CGSize(width: 48, height: 48)
        let darkRenderer = UIGraphicsImageRenderer(size: size)
        let darkLogo = darkRenderer.image { ctx in
            UIColor(red: 0.04, green: 0.04, blue: 0.04, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let darkEval = TitleLogoContrastAnalyzer.evaluate(darkLogo)
        let darkEvalCached = TitleLogoContrastAnalyzer.evaluate(darkLogo)
        XCTAssertEqual(darkEval, darkEvalCached)
        XCTAssertTrue(darkEval.needsSoftLightBackingOnDark)
        XCTAssertFalse(darkEval.needsSoftDarkBackingOnLight)

        let whiteLogo = darkRenderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let whiteEval = TitleLogoContrastAnalyzer.evaluate(whiteLogo)
        XCTAssertEqual(whiteEval, TitleLogoContrastAnalyzer.evaluate(whiteLogo))
        XCTAssertFalse(whiteEval.needsSoftLightBackingOnDark)
        XCTAssertTrue(whiteEval.needsSoftDarkBackingOnLight)
    }

    func testTopShelfSnapshotBuildsSectionsAndDeepLinks() {
        let model = makeModel()
        model.refreshTopShelfSnapshot()
        XCTAssertNotNil(model.pickRandomDiscoverySubject())
        model.selectedTab = .discover
        model.discoverPath = [.subject("demo-subject-01")]
        model.openTagSearch("科幻")
        XCTAssertEqual(model.selectedTab, .discover)
        XCTAssertEqual(model.discoverPath.last, .tagBrowse("科幻"))
        XCTAssertNil(model.catalogBrowser.query.tag)
    }

    func testDemotedMediaHostsAndPlaybackRouteProxyFlagsPersistAndReset() {
        let model = makeModel()
        XCTAssertTrue(MediaHostReputation.isAdHeavyOrDemoted("hn.bfvvs.com", demoted: model.sourceSelectionPreferences.demotedMediaHosts))
        XCTAssertFalse(model.isMediaHostDemoted("custom-ad.example"))

        model.toggleDemotedMediaHost("Custom-Ad.Example")
        XCTAssertTrue(model.isMediaHostDemoted("custom-ad.example"))
        XCTAssertTrue(MediaHostReputation.isAdHeavyOrDemoted("cdn.custom-ad.example", demoted: model.sourceSelectionPreferences.demotedMediaHosts))
        XCTAssertEqual(model.sourceSelectionPreferences.demotedMediaHosts, ["custom-ad.example"])

        model.resetDemotedMediaHosts()
        XCTAssertFalse(model.isMediaHostDemoted("custom-ad.example"))
        XCTAssertTrue(model.sourceSelectionPreferences.demotedMediaHosts.isEmpty)

        let subject = model.library.subjects.first!
        let episode = model.episodes(for: subject).first!
        let route = PlaybackRoute(
            episodeID: episode.id,
            subjectID: subject.id,
            subjectTitle: subject.title,
            episodeNumber: episode.number,
            episodeTitle: episode.title,
            sourceID: "src-1",
            sourceDisplayName: "橘子动漫",
            startAtSeconds: 12,
            durationSeconds: 1440,
            mediaURL: URL(string: "https://cdn.example/clip.mknvideo")!
        ).withMedia(userAgent: "UA", headers: [:], mediaType: "mp4", requiresProxy: true)
        XCTAssertEqual(route.mediaType, "mp4")
        XCTAssertTrue(route.requiresMediaProxy)

        let copied = PlaybackRoute(copying: route, startAtSeconds: 45)
        XCTAssertEqual(copied.mediaType, "mp4")
        XCTAssertTrue(copied.requiresMediaProxy)
    }

    func testCreditDetailCastSeparatesMediaAndRendersNote() async throws {
        let model = makeModel()
        model.selectedTab = .discover
        model.pushSubjectRoute(.credit(66900, true))
        let seeded = CreditDetailModel()
        seeded.detail = CatalogPersonDetail(
            id: 66900,
            name: "白銀御行",
            summary: "本作的另一个主角。秀知院学园高中部2年B班的男学生，担任学生会的会长。"
        )
        seeded.hasCastMetadata = true
        seeded.voiceActors = [
            CharacterCastEntry(id: 12483, name: "古川慎", animeCount: 7, gameCount: 2),
            CharacterCastEntry(id: 10869, name: "大地葉", animeCount: 2)
        ]
        seeded.liveActionActors = [
            CharacterCastEntry(id: 34187, name: "平野紫耀", liveActionCount: 3)
        ]
        seeded.actors = [
            CatalogCredit(id: 12483, name: "古川慎"),
            CatalogCredit(id: 10869, name: "大地葉"),
            CatalogCredit(id: 34187, name: "平野紫耀")
        ]
        seeded.works = Array(model.library.subjects.prefix(7))

        let view = CreditDetailView(model: model, creditID: 66900, character: true, seededData: seeded)
        let size = CGSize(width: 1920, height: 1080)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        for (name, scheme) in [("tv-credit-cast-dark", ColorScheme.dark), ("tv-credit-cast-light", .light)] {
            let host = UIHostingController(rootView: view.environment(\.colorScheme, scheme))
            host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            let window: UIWindow
            if let windowScene {
                window = UIWindow(windowScene: windowScene)
            } else {
                window = UIWindow(frame: CGRect(origin: .zero, size: size))
            }
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(500))

            let renderer = UIGraphicsImageRenderer(size: size)
            let image = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(image.pngData())
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testTVCreditDetailEditorialPersonWithCollageAndDualShelves() async throws {
        let model = makeModel()
        model.selectedTab = .discover
        model.discoverPath = [.credit(2064, false)]

        let pool = model.library.subjects
        XCTAssertGreaterThanOrEqual(pool.count, 4)

        let seeded = CreditDetailModel()
        seeded.detail = CatalogPersonDetail(
            id: 2064,
            name: "新海誠",
            summary: "新海诚（Makoto Shinkai，1973年2月9日—），日本动画作家和电影导演，长野县南佐久郡小海町出身，现居东京。以细腻光影与细腻情感闻名。",
            career: ["director", "writer", "producer"],
            infobox: [
                CatalogPersonInfoBox(key: "生日", value: .string("1973年2月9日")),
                CatalogPersonInfoBox(key: "出身", value: .string("长野县"))
            ]
        )
        for idx in 0..<14 {
            let base = pool[idx % pool.count]
            let sid = "tv-shinkai-\(idx + 1)"
            let year = 2025 - idx
            let s = Subject(
                id: sid,
                bgmSubjectId: 92000 + idx,
                title: idx < 6 ? ["铃芽之旅", "天气之子", "你的名字。", "言叶之庭", "秒速5厘米", "星之声"][idx] : "\(base.title) \(year)",
                originalTitle: base.originalTitle,
                tagline: base.tagline,
                synopsis: base.synopsis,
                year: year,
                season: "剧场版",
                genres: ["奇幻", "恋爱"],
                posterAsset: base.posterAsset,
                backdropAsset: base.backdropAsset,
                accentHex: "#4A78C2",
                rating: 8.6 - Double(idx) * 0.12,
                totalEpisodes: 1,
                weekday: 0,
                broadcastTime: "",
                followState: idx < 3 ? .completed : .planned,
                updateState: .available,
                isSeasonPick: false,
                airDate: "\(year)-08-15"
            )
            seeded.works.append(s)
            seeded.rolesBySubjectID[sid] = idx % 2 == 0 ? ["导演", "原作"] : ["脚本", "分镜"]
            if idx < 3 { model.followOverrides[sid] = .completed }
        }

        XCTAssertEqual(seeded.featuredMasterpieces.count, 8)

        let view = CreditDetailView(model: model, creditID: 2064, character: false, seededData: seeded)
        let size = CGSize(width: 1920, height: 1080)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        for (name, scheme) in [("tv-credit-person-editorial-dark", ColorScheme.dark), ("tv-credit-person-editorial-light", .light)] {
            let host = UIHostingController(rootView: view.environment(\.colorScheme, scheme))
            host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(origin: .zero, size: size))
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(500))

            let renderer = UIGraphicsImageRenderer(size: size)
            let image = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            let png = try XCTUnwrap(image.pngData())
            XCTAssertFalse(png.isEmpty)
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testTVCreditDetailFewWorkWideStageAndPortraitViewer() async throws {
        let model = makeModel()
        model.selectedTab = .discover
        model.discoverPath = [.credit(133201, true)]

        let pool = model.library.subjects
        XCTAssertGreaterThanOrEqual(pool.count, 2)

        let seeded = CreditDetailModel()
        seeded.detail = CatalogPersonDetail(
            id: 133201,
            name: "陸奥こまろ",
            summary: "学生会庶务。努力活着的女孩。拿手科目是数学，喜欢的食物是红豆面包，喜欢的花是蒲公英。",
            type: 1,
            career: [],
            infobox: [
                CatalogPersonInfoBox(key: "生日", value: .string("11月18日")),
                CatalogPersonInfoBox(key: "血型", value: .string("O")),
                CatalogPersonInfoBox(key: "身高", value: .string("131cm"))
            ]
        )
        seeded.hasCastMetadata = true
        seeded.voiceActors = [
            CharacterCastEntry(id: 24912, name: "富田美憂", animeCount: 1)
        ]
        for idx in 0..<2 {
            let base = pool[idx % pool.count]
            let sid = "tv-komaro-\(idx + 1)"
            let s = Subject(
                id: sid,
                bgmSubjectId: 96000 + idx,
                title: idx == 0 ? "学生会也有洞！" : "学生会也有洞！动画CM",
                originalTitle: base.originalTitle,
                tagline: base.tagline,
                synopsis: base.synopsis,
                year: idx == 0 ? 2026 : 2024,
                season: "2026年10月",
                genres: ["日常", "喜剧"],
                posterAsset: base.posterAsset,
                backdropAsset: base.backdropAsset,
                accentHex: "#D96A88",
                rating: idx == 0 ? 7.8 : 6.7,
                totalEpisodes: idx == 0 ? 12 : 1,
                weekday: 6,
                broadcastTime: "23:30",
                followState: idx == 0 ? .watching : .planned,
                updateState: .available,
                isSeasonPick: false,
                airDate: idx == 0 ? "2026-10-03" : "2024-07-01"
            )
            seeded.works.append(s)
            seeded.rolesBySubjectID[sid] = ["主角"]
            if idx == 0 { model.followOverrides[sid] = .watching }
        }
        XCTAssertTrue(DokiCreditStagePolicy.usesWideStillStage(workCount: seeded.works.count))

        let size = CGSize(width: 1920, height: 1080)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let renders: [(String, ColorScheme, AnyView)] = [
            (
                "tv-credit-character-wide-stage-dark",
                .dark,
                AnyView(CreditDetailView(model: model, creditID: 133201, character: true, seededData: seeded))
            ),
            (
                "tv-credit-character-wide-stage-light",
                .light,
                AnyView(CreditDetailView(model: model, creditID: 133201, character: true, seededData: seeded))
            ),
            (
                "tv-credit-portrait-viewer",
                .dark,
                AnyView(
                    DokiCreditPortraitViewer(
                        title: "陸奥こまろ",
                        roleLabel: "登场角色",
                        remoteURL: nil,
                        themeSubject: seeded.works.first
                    )
                )
            )
        ]

        for (name, scheme, content) in renders {
            let host = UIHostingController(rootView: content.environment(\.colorScheme, scheme))
            host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(origin: .zero, size: size))
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(450))

            let renderer = UIGraphicsImageRenderer(size: size)
            let image = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            let png = try XCTUnwrap(image.pngData())
            XCTAssertFalse(png.isEmpty)
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testTVTagBrowseViewAndDetailTagRowRender() async throws {
        let model = makeModel()
        model.selectedTab = .discover
        let subject = try XCTUnwrap(model.library.subjects.first)
        let tag = subject.genres.first ?? "奇幻"
        let route = AppRoute.tagBrowse(tag)
        model.discoverPath = [.subject(subject.id), route]

        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let size = CGSize(width: 1920, height: 1080)
        let specs: [(String, ColorScheme, AnyView)] = [
            (
                "tv-tag-browse-dark",
                .dark,
                AnyView(TVTagBrowseView(model: model, tag: tag, route: route))
            ),
            (
                "tv-tag-browse-light",
                .light,
                AnyView(TVTagBrowseView(model: model, tag: tag, route: route))
            ),
            (
                "tv-detail-tags-dark",
                .dark,
                AnyView(
                    SubjectDetailView(model: model, subjectID: subject.id, initialFocusOverride: "detail-tag-\(tag)")
                        .onAppear { model.discoverPath = [.subject(subject.id)] }
                )
            )
        ]

        for (name, scheme, content) in specs {
            let host = UIHostingController(rootView: content.environment(\.colorScheme, scheme))
            host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            let window: UIWindow
            if let windowScene {
                window = UIWindow(windowScene: windowScene)
            } else {
                window = UIWindow(frame: CGRect(origin: .zero, size: size))
            }
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(450))

            let renderer = UIGraphicsImageRenderer(size: size)
            let uiImage = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(uiImage.pngData())
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testTVDetailTwoStageLowerLoadingLightDarkRendering() async throws {
        let suiteName = "com.doki.tv.detail-loading.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official

        actor StubTransport: BangumiTransport {
            var delaySeconds: Double = 5.0
            func setDelay(_ seconds: Double) { delaySeconds = seconds }
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                if delaySeconds > 0 {
                    try await Task.sleep(for: .seconds(delaySeconds))
                }
                let path = request.url?.path ?? ""
                let body: String
                switch path {
                case "/v0/subjects/8803":
                    body = #"{"id":8803,"type":2,"name":"K-ON!","name_cn":"轻音少女","summary":"樱丘高中轻音部的校园日常。","eps":12}"#
                case "/v0/episodes":
                    body = #"{"total":1,"limit":100,"offset":0,"data":[{"id":880301,"sort":1,"ep":1,"name":"废部！","name_cn":"废部！","duration":"00:24:00"}]}"#
                case "/v0/subjects/8803/characters":
                    body = #"[{"id":503,"name":"平沢唯","type":1,"relation":"主角","actors":[{"id":603,"name":"豊崎愛生"}]}]"#
                case "/v0/subjects/8803/persons":
                    body = #"[{"id":703,"name":"京都アニメーション","type":2,"relation":"动画制作"}]"#
                case "/p1/subjects/8803/comments":
                    body = #"{"total":1,"data":[{"id":3,"user":{"username":"u3","nickname":"观众3"},"rate":9,"comment":"放学后茶会永不落幕。","updatedAt":1700000000}]}"#
                case "/v0/subjects/8803/subjects":
                    body = #"[]"#
                default:
                    body = #"{"total":0,"data":[]}"#
                }
                return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }
        let transport = StubTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )

        let subject = Subject(
            id: "bgm-8803",
            bgmSubjectId: 8803,
            title: "轻音少女",
            originalTitle: "けいおん！",
            tagline: "",
            synopsis: "樱丘高中轻音部的校园日常。",
            year: 2009,
            season: "TV",
            genres: ["音乐", "校园"],
            posterAsset: "poster-03",
            backdropAsset: "backdrop-03",
            accentHex: "#F59E0B",
            rating: 8.6,
            totalEpisodes: 12,
            weekday: 5,
            broadcastTime: "01:59",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            airDate: "2009-04-03"
        )
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [
            Episode(id: "bgm-ep-880301", bgmEpisodeId: 880301, subjectID: subject.id, number: 1, sort: 1,
                    title: "废部！", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .available)
        ]

        XCTAssertEqual(model.detailLowerSectionsState(for: subject.id), .loadingInitial)

        let size = CGSize(width: 1920, height: 1080)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first

        func capture(_ name: String, scheme: ColorScheme) async throws {
            let host = UIHostingController(
                rootView: SubjectDetailView(model: model, subjectID: subject.id, initialFocusOverride: "detail-tag-音乐")
                    .onAppear { model.discoverPath = [.subject(subject.id)] }
                    .environment(\.colorScheme, scheme)
            )
            host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(origin: .zero, size: size))
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(350))

            let renderer = UIGraphicsImageRenderer(size: size)
            let uiImage = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(uiImage.pngData())
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        try await capture("tv-detail-lower-loading-dark", scheme: .dark)
        try await capture("tv-detail-lower-loading-light", scheme: .light)

        await transport.setDelay(0)
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )
        await model.loadDetailPage(subject.id, force: true)
        XCTAssertEqual(model.detailLowerSectionsState(for: subject.id), .ready(isLoadingMore: false))
        try await capture("tv-detail-lower-ready-dark", scheme: .dark)
    }

    @MainActor
    func testTVContentWallDetailLowerTransitionDuringActiveSpringNeverOverlapsEpisodes() async throws {
        let suiteName = "com.doki.tvtests.detail.transition.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        model.discoverPath = [.subject("bgm-8804")]

        actor DelayTransport: BangumiTransport {
            private var holdLowerSections = true
            private var waiters: [CheckedContinuation<Void, Never>] = []

            func releaseLowerSections() {
                holdLowerSections = false
                let pending = waiters
                waiters.removeAll()
                pending.forEach { $0.resume() }
            }

            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                if path != "/v0/subjects/8804", path != "/v0/episodes", holdLowerSections {
                    await withCheckedContinuation { continuation in
                        waiters.append(continuation)
                    }
                }
                let body: String
                switch path {
                case "/v0/subjects/8804":
                    body = #"{"id":8804,"type":2,"name":"CLANNAD","name_cn":"CLANNAD","summary":"小镇家族与羁绊。","date":"2007-10-04","eps":24,"rating":{"score":8.9,"total":1000},"tags":[{"name":"治愈","count":200},{"name":"校园","count":180}]}"#
                case "/v0/episodes":
                    body = #"{"total":1,"limit":100,"offset":0,"data":[{"id":880401,"sort":1,"ep":1,"name":"桜舞い散る坂道で","name_cn":"樱花飞舞的坡道上","duration":"00:24:00"}]}"#
                case "/v0/subjects/8804/characters":
                    body = #"[{"id":504,"name":"古河渚","type":1,"relation":"主角","actors":[{"id":604,"name":"中原麻衣"}]}]"#
                case "/v0/subjects/8804/persons":
                    body = #"[{"id":704,"name":"京都アニメーション","type":2,"relation":"动画制作"}]"#
                case "/v0/subjects/8804/subjects":
                    body = #"[{"id":8805,"type":2,"name":"CLANNAD AFTER STORY","name_cn":"CLANNAD ～AFTER STORY～","relation":"续集"}]"#
                case "/v0/subjects/8805":
                    body = #"{"id":8805,"type":2,"name":"CLANNAD AFTER STORY","name_cn":"CLANNAD ～AFTER STORY～","summary":"毕业之后的故事。","date":"2008-10-02","eps":24,"rating":{"score":9.2,"total":1200},"tags":[{"name":"治愈","count":260}]}"#
                case "/v0/subjects/8805/subjects":
                    body = #"[]"#
                case "/p1/subjects/8804/comments":
                    body = #"{"total":1,"data":[{"id":4,"user":{"username":"u4","nickname":"观众4"},"rate":10,"comment":"人生。","updatedAt":1700000000}]}"#
                default:
                    body = #"{"total":0,"data":[]}"#
                }
                return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }

        let transport = DelayTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )

        let subject = Subject(
            id: "bgm-8804",
            bgmSubjectId: 8804,
            title: "CLANNAD",
            originalTitle: "CLANNAD",
            tagline: "",
            synopsis: "小镇家族与羁绊。",
            year: 2007,
            season: "TV",
            genres: ["治愈", "校园"],
            posterAsset: "poster-03",
            backdropAsset: "backdrop-03",
            accentHex: "#F59E0B",
            rating: 8.9,
            totalEpisodes: 24,
            weekday: 5,
            broadcastTime: "01:59",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            airDate: "2007-10-04"
        )
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [
            Episode(id: "bgm-ep-880401", bgmEpisodeId: 880401, subjectID: subject.id, number: 1, sort: 1,
                    title: "樱花飞舞的坡道上", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .available)
        ]

        let size = CGSize(width: 1920, height: 1080)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let host = UIHostingController(
            rootView: SubjectDetailView(model: model, subjectID: subject.id, initialFocusOverride: "detail-tag-治愈")
                .onAppear { model.discoverPath = [.subject(subject.id)] }
                .environment(\.colorScheme, .dark)
        )
        host.overrideUserInterfaceStyle = .dark
        let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(origin: .zero, size: size))
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(250))

        func findWallController(in vc: UIViewController) -> TVWallController? {
            if let wall = vc as? TVWallController { return wall }
            for child in vc.children {
                if let found = findWallController(in: child) { return found }
            }
            return nil
        }

        func findSubview(withID identifier: String, in root: UIView) -> UIView? {
            if root.accessibilityIdentifier == identifier { return root }
            for subview in root.subviews {
                if let found = findSubview(withID: identifier, in: subview) { return found }
            }
            return nil
        }

        let wall = try XCTUnwrap(findWallController(in: host))

        // Start TVContentWall scroll spring, then release lower-section barrier mid-spring.
        _ = wall.move(.down)
        _ = wall.move(.down)
        await transport.releaseLowerSections()
        for _ in 0..<25 {
            if model.detailLowerSectionsState(for: subject.id) == .ready(isLoadingMore: false),
               !(model.subjectSeries[subject.id]?.ids.isEmpty ?? true) {
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(model.detailLowerSectionsState(for: subject.id), .ready(isLoadingMore: false))
        XCTAssertEqual(model.series(for: subject.id).count, 2)

        try await Task.sleep(for: .milliseconds(650))
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        _ = wall.move(.down)
        try await Task.sleep(for: .milliseconds(350))

        let episodesView = try XCTUnwrap(findSubview(withID: "subject-episodes", in: wall.view))
        let seriesView = try XCTUnwrap(findSubview(withID: "subject-series", in: wall.view))
        let charactersView = try XCTUnwrap(findSubview(withID: "subject-characters", in: wall.view))

        XCTAssertFalse(seriesView.isHidden)
        XCTAssertGreaterThan(seriesView.frame.minY, episodesView.frame.maxY - 1,
                             "Series shelf \(seriesView.frame) must not overlap episodes \(episodesView.frame) at y=0")
        XCTAssertGreaterThan(charactersView.frame.minY, episodesView.frame.maxY - 1,
                             "Characters shelf \(charactersView.frame) must not overlap episodes \(episodesView.frame) at y=0")

        let renderer = UIGraphicsImageRenderer(size: size)
        let uiImage = renderer.image { _ in
            window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        let data = try XCTUnwrap(uiImage.pngData())
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = "tv-detail-transition-no-overlap-dark"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
