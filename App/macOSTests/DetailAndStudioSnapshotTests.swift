import AppKit
import SwiftUI
import XCTest
@testable import DokiMac
import DokiCore
import DokiAI
import DokiUI
import DokiAppCore


final class DetailAndStudioSnapshotTests: XCTestCase {
    @MainActor
    func testMacSubjectDetailViewRendersLightDarkCompactAndList() async throws {
        let suiteName = "com.doki.mac.detail.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true

        var subject = try XCTUnwrap(model.library.subjects.first)
        subject.statistics = SubjectStatistics(
            rank: 18,
            ratingCount: 3420,
            distribution: ["10": 1020, "9": 1280, "8": 720, "7": 260, "6": 90],
            watching: 1840,
            wish: 620,
            collected: 960
        )
        model.catalogSubjects[subject.id] = subject
        model.accountCollectionRates[subject.id] = 9
        if let ep = model.episodes(for: subject).dropFirst().first {
            model.progress.record(
                subjectID: subject.id,
                episodeID: ep.id,
                positionSeconds: 428,
                durationSeconds: 1440,
                sourceID: nil
            )
        }

        let configs: [(NSSize, ColorScheme, Bool, String)] = [
            (NSSize(width: 1200, height: 780), .light, false, "light"),
            (NSSize(width: 1200, height: 780), .dark, false, "dark"),
            (NSSize(width: 1200, height: 780), .light, true, "list-light"),
            (NSSize(width: 960, height: 620), .light, false, "compact-light")
        ]

        for (size, scheme, listMode, name) in configs {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let root = NavigationStack {
                MacSubjectDetailView(
                    model: model,
                    subjectID: subject.id,
                    viewportSize: size,
                    initialEpisodeListMode: listMode
                )
            }
            .frame(width: size.width, height: size.height)
            .tint(DokiTheme.accent)
            .environment(\.colorScheme, scheme)

            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)

            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-detail-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        // Also snapshot the Bento Archive & Reputation Board, All Episodes Sheet, and Poster Viewer.
        let extraSpecs: [(String, NSSize, AnyView)] = [
            (
                "mac-detail-bento-wide",
                NSSize(width: 1160, height: 340),
                AnyView(
                    VStack(alignment: .leading, spacing: 0) {
                        MacDetailBentoArchiveSection(
                            model: model,
                            subject: subject,
                            primaryEpisode: model.episodes(for: subject).first,
                            sideBySide: true,
                            onInspectPoster: {},
                            onEditReview: {},
                            onDanmakuMatch: { _ in }
                        )
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 20)
                    .background(
                        SharedFullPageThemeBackground(subject: subject, preferBackdrop: true)
                            .environment(\.colorScheme, .dark)
                    )
                    .environment(\.colorScheme, .dark)
                )
            ),
            (
                "mac-detail-all-episodes-sheet",
                NSSize(width: 1020, height: 700),
                AnyView(
                    MacDetailAllEpisodesSheet(
                        model: model,
                        subject: subject,
                        episodes: model.episodes(for: subject),
                        focusEpisodeID: model.episodes(for: subject).dropFirst().first?.id,
                        onSelectDanmaku: { _ in }
                    )
                )
            ),
            (
                "mac-detail-poster-viewer",
                NSSize(width: 780, height: 720),
                AnyView(MacSubjectPosterViewer(subject: subject))
            )
        ]

        for (name, size, content) in extraSpecs {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            let view = NSHostingView(
                rootView: content
                    .frame(width: size.width, height: size.height)
                    .tint(DokiTheme.accent)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)

            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacSubjectStillsSectionAndViewerLightDarkRendering() async throws {
        let suiteName = "com.doki.mac.stills.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        let subject = try XCTUnwrap(model.library.subjects.first)
        model.catalogSubjects[subject.id] = subject
        model.subjectStills[subject.id] = (1...8).map { index in
            let thumb = URL(string: "https://image.tmdb.org/t/p/w780/fixture-\(index).jpg")!
            let viewer = URL(string: "https://image.tmdb.org/t/p/w1280/fixture-\(index).jpg")!
            return SubjectStill(
                id: "fixture-\(index)",
                thumbURL: thumb,
                viewerURL: viewer,
                fixtureAsset: String(format: "backdrop-%02d", (index - 1) % 6 + 1)
            )
        }

        let specs: [(String, NSSize, ColorScheme, AnyView)] = [
            (
                "mac-detail-stills-light",
                NSSize(width: 1200, height: 340),
                .light,
                AnyView(
                    VStack(alignment: .leading, spacing: 0) {
                        MacSubjectStillsSection(model: model, subjectID: subject.id) { _ in }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 24)
                    .background(Color(nsColor: .windowBackgroundColor))
                )
            ),
            (
                "mac-detail-stills-dark",
                NSSize(width: 1200, height: 340),
                .dark,
                AnyView(
                    VStack(alignment: .leading, spacing: 0) {
                        MacSubjectStillsSection(model: model, subjectID: subject.id) { _ in }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 24)
                    .background(Color(dokiHex: "0E0F12"))
                )
            ),
            (
                "mac-detail-stills-viewer-dark",
                NSSize(width: 1180, height: 760),
                .dark,
                AnyView(
                    MacSubjectStillViewer(
                        model: model,
                        selection: SubjectStillViewerSelection(subjectID: subject.id, index: 0)
                    )
                )
            ),
            (
                "mac-detail-stills-viewer-light",
                NSSize(width: 1180, height: 760),
                .light,
                AnyView(
                    MacSubjectStillViewer(
                        model: model,
                        selection: SubjectStillViewerSelection(subjectID: subject.id, index: 2)
                    )
                )
            ),
            (
                "mac-detail-stills-viewer-compact",
                NSSize(width: 960, height: 620),
                .dark,
                AnyView(
                    MacSubjectStillViewer(
                        model: model,
                        selection: SubjectStillViewerSelection(subjectID: subject.id, index: 1)
                    )
                )
            )
        ]

        for (name, size, scheme, content) in specs {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let view = NSHostingView(
                rootView: content
                    .frame(width: size.width, height: size.height)
                    .tint(DokiTheme.accent)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)

            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacCreditBioSheetRendersLightDarkWithCleanedSummary() async throws {
        let suiteName = "com.doki.mac.credit-bio.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true

        let detail = CatalogPersonDetail(
            id: 41419,
            name: "石上静香",
            summary: """
            日本的女性声优，东京都出身，所属大泽事务所。

            東京メディアアカデミー声優ボーカル科（現：東京声優アカデミー）を卒業。81プロデュース所属後、プロ・フィット養成所を経て
            2014年2月よりプロ・フィット所属となる。
            2025年6月30日发表与[url=https://bgm.tv/person/41419]柳晃平[/url]结婚
            """,
            type: 1,
            career: ["声优", "演员"],
            infobox: [
                CatalogPersonInfoBox(key: "生日", value: .string("7月14日")),
                CatalogPersonInfoBox(key: "出生地", value: .string("东京都")),
                CatalogPersonInfoBox(key: "所属", value: .string("大泽事务所")),
                CatalogPersonInfoBox(key: "职业", value: .pairs([
                    .init(value: "声优"),
                    .init(value: "演员")
                ]))
            ]
        )

        for (name, scheme) in [("mac-credit-bio-light", ColorScheme.light), ("mac-credit-bio-dark", .dark)] {
            let size = NSSize(width: 700, height: 580)
            let root = MacCreditBioSheet(
                model: model,
                creditID: detail.id,
                character: false,
                detail: detail,
                worksCount: 124,
                watchedCount: 6,
                fallbackName: detail.name
            )
            .frame(width: size.width, height: size.height)
            .tint(DokiTheme.accent)
            .environment(\.colorScheme, scheme)

            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let view = NSHostingView(rootView: root)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(350))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)

            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacHeroPlayButtonAndDetailResilienceStatesRenderCleanly() async throws {
        let suiteName = "com.doki.mac.resilience.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        actor ResilienceTestTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let urlString = request.url?.absoluteString ?? ""
                if urlString.contains("9102") || urlString.contains("9103") {
                    throw URLError(.cannotConnectToHost)
                }
                try await Task.sleep(for: .seconds(10))
                throw URLError(.timedOut)
            }
        }
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: ResilienceTestTransport()),
                cacheIdentity: UUID().uuidString
            )
        )
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
        }

        let aired = Subject(
            id: "bgm-9101",
            bgmSubjectId: 9101,
            title: "葬送的芙莉莲",
            originalTitle: "葬送のフリーレン",
            tagline: "",
            synopsis: "打倒魔王之后的冒险旅程。",
            year: 2023,
            season: "TV",
            genres: ["奇幻", "冒险"],
            posterAsset: "poster-01",
            backdropAsset: "backdrop-01",
            accentHex: "#4F86F7",
            rating: 8.8,
            totalEpisodes: 28,
            weekday: 6,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            airDate: "2023-09-29"
        )
        let unknownOutage = Subject(
            id: "bgm-9102",
            bgmSubjectId: 9102,
            title: "应急直选测试番",
            originalTitle: "Emergency Test",
            tagline: "",
            synopsis: "当 Bangumi 不可达且未知总话数时，仍可直接搜源选集播放。",
            year: 2025,
            season: "TV",
            genres: ["科幻"],
            posterAsset: "poster-02",
            backdropAsset: "backdrop-02",
            accentHex: "#FF2D55",
            rating: 8.2,
            totalEpisodes: 0,
            weekday: 1,
            broadcastTime: "",
            followState: .planned,
            updateState: .available,
            isSeasonPick: false,
            airDate: "2025-01-01"
        )
        let provisionalOutage = Subject(
            id: "bgm-9103",
            bgmSubjectId: 9103,
            title: "降级分集测试番",
            originalTitle: "Provisional Test",
            tagline: "",
            synopsis: "当 Bangumi 不可达但已知总话数时，按话数生成临时分集并支持直选片源。",
            year: 2025,
            season: "TV",
            genres: ["日常"],
            posterAsset: "poster-03",
            backdropAsset: "backdrop-03",
            accentHex: "#34C759",
            rating: 8.4,
            totalEpisodes: 6,
            weekday: 3,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            airDate: "2025-01-01"
        )
        model.catalogSubjects[aired.id] = aired
        model.catalogSubjects[unknownOutage.id] = unknownOutage
        model.catalogSubjects[provisionalOutage.id] = provisionalOutage
        model.catalogPopular = [aired.id]
        model.popularIsProvisional = false

        // 1. Even with 0 loaded episodes in memory, Mac Hero has playable intent ("播放第 1 话").
        XCTAssertTrue(model.catalogEpisodes[aired.id]?.isEmpty ?? true)
        let heroIntent = model.externalPlayIntent(for: aired)
        XCTAssertEqual(heroIntent, .optimisticFirstEpisode)
        XCTAssertEqual(heroIntent.buttonTitle, "播放第 1 话")

        // 2. Detail frame-0 reports loadingInitial (never empty).
        XCTAssertEqual(model.episodesState(for: aired.id), .loadingInitial)

        // 3. Simulate Bangumi outage on unknownOutage -> degradedSourceDirect with empty provisional -> "搜源选集播放".
        await model.loadDetail(unknownOutage.id, includeCredits: false)
        if case let .degradedSourceDirect(provisional, _) = model.episodesState(for: unknownOutage.id) {
            XCTAssertTrue(provisional.isEmpty)
        } else {
            XCTFail("Expected degradedSourceDirect for unknownOutage, got \(model.episodesState(for: unknownOutage.id))")
        }

        // 3b. Simulate Bangumi outage on provisionalOutage -> degradedSourceDirect with 6 provisional episodes.
        await model.loadDetail(provisionalOutage.id, includeCredits: false)
        if case let .degradedSourceDirect(provisional, _) = model.episodesState(for: provisionalOutage.id) {
            XCTAssertEqual(provisional.count, 6)
            XCTAssertTrue(provisional.allSatisfy(\.isProvisional))
        } else {
            XCTFail("Expected degradedSourceDirect with 6 provisional episodes, got \(model.episodesState(for: provisionalOutage.id))")
        }

        // 4. Render Mac Discover Hero (dark/light) & Detail skeleton + emergency + provisional views as PNG attachments.
        let renderSpecs: [(String, NSSize, ColorScheme, AnyView)] = [
            ("mac-hero-optimistic-dark", NSSize(width: 1200, height: 760), .dark, AnyView(NavigationStack { MacDiscoverView(model: model, viewportSize: CGSize(width: 1200, height: 760)) })),
            ("mac-hero-optimistic-light", NSSize(width: 1200, height: 760), .light, AnyView(NavigationStack { MacDiscoverView(model: model, viewportSize: CGSize(width: 1200, height: 760)) })),
            ("mac-detail-loading-dark", NSSize(width: 1200, height: 820), .dark, AnyView(NavigationStack { MacSubjectDetailView(model: model, subjectID: aired.id, viewportSize: CGSize(width: 1200, height: 820)) })),
            ("mac-detail-emergency-dark", NSSize(width: 1200, height: 820), .dark, AnyView(NavigationStack { MacSubjectDetailView(model: model, subjectID: unknownOutage.id, viewportSize: CGSize(width: 1200, height: 820)) })),
            ("mac-detail-provisional-dark", NSSize(width: 1200, height: 820), .dark, AnyView(NavigationStack { MacSubjectDetailView(model: model, subjectID: provisionalOutage.id, viewportSize: CGSize(width: 1200, height: 820)) }))
        ]
        for (name, size, scheme, content) in renderSpecs {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let view = NSHostingView(
                rootView: content
                    .frame(width: size.width, height: size.height)
                    .tint(DokiTheme.accent)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacTagBrowseViewAndDetailTagRowRender() async throws {
        let suite = "doki.mac.tag-browse.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults)
        model.usesFixtures = true
        model.selectedTab = .discover
        let subject = try XCTUnwrap(model.library.subjects.first)
        let tag = subject.genres.first ?? "奇幻"

        model.discoverPath = [.subject(subject.id)]
        model.openTagSearch(tag)
        XCTAssertEqual(model.selectedTab, .discover)
        XCTAssertEqual(model.discoverPath, [.subject(subject.id), .tagBrowse(tag)])
        XCTAssertNil(model.catalogBrowser.query.tag)

        let renderSpecs: [(String, NSSize, ColorScheme, AnyView)] = [
            (
                "mac-tag-browse-light",
                NSSize(width: 1200, height: 780),
                .light,
                AnyView(
                    NavigationStack(path: .constant([AppRoute.tagBrowse(tag)])) {
                        Color.clear
                            .navigationDestination(for: AppRoute.self) { route in
                                SharedRouteDestination(model: model, route: route)
                            }
                    }
                )
            ),
            (
                "mac-tag-browse-dark",
                NSSize(width: 1200, height: 780),
                .dark,
                AnyView(
                    NavigationStack(path: .constant([AppRoute.tagBrowse(tag)])) {
                        Color.clear
                            .navigationDestination(for: AppRoute.self) { route in
                                SharedRouteDestination(model: model, route: route)
                            }
                    }
                )
            ),
            (
                "mac-detail-tags-light",
                NSSize(width: 1200, height: 780),
                .light,
                AnyView(
                    NavigationStack {
                        MacSubjectDetailView(model: model, subjectID: subject.id)
                    }
                )
            )
        ]

        for (name, size, scheme, content) in renderSpecs {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let view = NSHostingView(
                rootView: content
                    .frame(width: size.width, height: size.height)
                    .tint(DokiTheme.accent)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(350))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacCollectionEditorLongCommentAndCommentAvatarResolutionRender() async throws {
        let suiteName = "com.doki.mac.review-avatar.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        let subject = try XCTUnwrap(DemoLibrary().subjects.first)
        model.setFollowState(subject, state: .completed)
        let longComment = String(repeating: "这是一段很长的测试短评内容，用于验证弹窗打开时不会全选且支持多行滚动。", count: 9)
        let original = model.collectionEditorDraft(for: subject)
        var draft = original
        draft.rate = 7
        draft.comment = longComment
        XCTAssertTrue(model.saveCollectionEditorDraft(draft, original: original, subject: subject))

        // Verify avatar URL resolution for comments with and without avatar URLs
        let commentJSON = #"{"id":101,"user":{"username":"u1","nickname":"不士","avatar":{"small":"https://lain.bgm.tv/r/100/pic/user/l/icon.jpg","medium":"https://lain.bgm.tv/r/200/pic/user/l/icon.jpg"}},"rate":7,"comment":"丸户史明对女角色的刻画水平一如既往的强","updatedAt":1700000000}"#
        let withAvatar = try JSONDecoder().decode(CatalogComment.self, from: Data(commentJSON.utf8))
        let resolvedURL = SharedCommentAvatarView.resolvedURL(for: withAvatar, in: model)
        XCTAssertNotNil(resolvedURL)
        XCTAssertTrue(resolvedURL?.absoluteString.contains("icon.jpg") == true)

        let withoutAvatar = CatalogComment(id: 102, user: .init(username: "u2", nickname: "匿名君"), rate: 8, comment: "测试无头像兜底", updatedAt: 1700000000)
        XCTAssertNil(SharedCommentAvatarView.resolvedURL(for: withoutAvatar, in: model))

        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: NSSize(width: 660, height: 540)),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let view = NSHostingView(
                rootView: SharedCollectionEditorSheet(model: model, subject: subject)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(200))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = scheme == .dark ? "mac-review-editor-dark" : "mac-review-editor-light"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacMenuBarExtraLogicAndLightDarkRendering() async throws {
        let suiteName = "com.doki.mac.menubar.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = false

        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: .now) ?? .now
        let weekday = calendar.component(.weekday, from: now)

        func makeSubject(id: Int, title: String, follow: Subject.FollowState) -> Subject {
            Subject(
                id: "bgm-\(id)",
                bgmSubjectId: id,
                title: title,
                originalTitle: title,
                tagline: "",
                synopsis: "",
                year: 2026,
                season: "秋",
                genres: ["奇幻"],
                posterAsset: nil,
                backdropAsset: nil,
                accentHex: "FB7299",
                rating: 8.6,
                totalEpisodes: 12,
                weekday: weekday,
                broadcastTime: "",
                followState: follow,
                updateState: .available,
                isSeasonPick: false
            )
        }

        let noTime = makeSubject(id: 8001, title: "未知时刻新番", follow: .planned)
        let earlyAired = makeSubject(id: 8002, title: "凌晨已播番剧", follow: .planned)
        let recentAired = makeSubject(id: 8003, title: "晚间刚播番剧", follow: .watching)
        let nextUpcoming = makeSubject(id: 8004, title: "今晚下一部在追番", follow: .watching)
        let laterUpcoming = makeSubject(id: 8005, title: "深夜即将放送", follow: .planned)

        for s in [noTime, earlyAired, recentAired, nextUpcoming, laterUpcoming] {
            model.catalogSubjects[s.id] = s
        }
        model.catalogDays[weekday] = [noTime.id, earlyAired.id, recentAired.id, nextUpcoming.id, laterUpcoming.id]
        model.followOverrides[recentAired.id] = .watching
        model.followOverrides[nextUpcoming.id] = .watching

        let anchor0005 = calendar.date(bySettingHour: 0, minute: 5, second: 0, of: now)!
        let anchor2030 = calendar.date(bySettingHour: 20, minute: 30, second: 0, of: now)!
        let anchor2130 = calendar.date(bySettingHour: 21, minute: 30, second: 0, of: now)!
        let anchor2330 = calendar.date(bySettingHour: 23, minute: 30, second: 0, of: now)!
        model.calendarAirings[earlyAired.bgmSubjectId] = BgmlistAiring(anchor: anchor0005)
        model.calendarAirings[recentAired.bgmSubjectId] = BgmlistAiring(anchor: anchor2030)
        model.calendarAirings[nextUpcoming.bgmSubjectId] = BgmlistAiring(anchor: anchor2130)
        model.calendarAirings[laterUpcoming.bgmSubjectId] = BgmlistAiring(anchor: anchor2330)

        // 1. All-today ordering prioritizes upcoming soonest first, then most recently aired,
        //    and NEVER synthesizes "0:00" for unannounced times.
        let allEntries = MacMenuBarExtraLogic.buildAllTodayEntries(from: model, now: now, limit: 5)
        XCTAssertEqual(allEntries.map(\.id), [nextUpcoming.id, laterUpcoming.id, recentAired.id, earlyAired.id, noTime.id])
        XCTAssertTrue(allEntries[0].isNextUp)
        XCTAssertEqual(allEntries[0].subtitle, "21:30 · 下一部")
        XCTAssertEqual(allEntries[1].subtitle, "23:30")
        XCTAssertEqual(allEntries[2].subtitle, "20:30 · 已播")
        XCTAssertEqual(allEntries[4].subtitle, "今日放送")
        XCTAssertFalse(allEntries.contains { $0.subtitle.contains("0:00") })

        // 2. Scope toggle switches cleanly between personal following and all today.
        let personalSnap = MacMenuBarExtraLogic.scheduleSnapshot(from: model, requestedScope: .following, now: now)
        XCTAssertTrue(personalSnap.canToggleScope)
        XCTAssertEqual(personalSnap.activeScope, .following)
        XCTAssertFalse(personalSnap.items.isEmpty)

        let allSnap = MacMenuBarExtraLogic.scheduleSnapshot(from: model, requestedScope: .allToday, now: now)
        XCTAssertTrue(allSnap.canToggleScope)
        XCTAssertEqual(allSnap.activeScope, .allToday)
        XCTAssertEqual(allSnap.sectionTitle, "今日放送")

        // 3. Sync summary & relative time formatting.
        XCTAssertEqual(MacMenuBarExtraLogic.syncSummary(from: model, now: now).tone, .muted)
        XCTAssertEqual(MacMenuBarExtraLogic.relativeSyncTime(since: now.addingTimeInterval(-10), now: now), "刚刚")
        XCTAssertEqual(MacMenuBarExtraLogic.relativeSyncTime(since: now.addingTimeInterval(-180), now: now), "3 分钟前")
        XCTAssertEqual(MacMenuBarExtraLogic.relativeSyncTime(since: now.addingTimeInterval(-7200), now: now), "2 小时前")

        model.accountSessionExpired = true
        let expiredSummary = MacMenuBarExtraLogic.syncSummary(from: model, now: now)
        XCTAssertEqual(expiredSummary.tone, .warning)
        XCTAssertEqual(expiredSummary.text, "登录已过期")
        model.accountSessionExpired = false

        model.activateDirectAccountScope(77)
        model.syncQueue.enqueue(scope: "direct:77", entity: "episode:37166", value: 1, parent: "subject:5649")
        model.directSyncFailures = 1
        model.directSyncLastError = "请求超时"
        let failedWriteSummary = MacMenuBarExtraLogic.syncSummary(from: model, now: now)
        XCTAssertEqual(failedWriteSummary.tone, .warning)
        XCTAssertEqual(failedWriteSummary.text, "Bangumi 同步失败")
        XCTAssertTrue(failedWriteSummary.detail.contains("请求超时"))
        model.syncQueue.items.removeAll()
        model.directSyncFailures = 0
        model.directSyncLastError = nil
        model.accountError = "拉取收藏超时"
        let pullErrorSummary = MacMenuBarExtraLogic.syncSummary(from: model, now: now)
        XCTAssertEqual(pullErrorSummary.tone, .warning)
        XCTAssertEqual(pullErrorSummary.text, "Bangumi 拉取异常")
        model.accountError = nil
        model.activateDirectAccountScope(nil)

        // 4. Visual renders for light (rich), dark (active playback + floating banner), and light (empty guest).
        func captureMenuBar(
            for renderModel: AppModel,
            scheme: ColorScheme,
            attachmentName: String
        ) async throws {
            let root = MacMenuBarExtraContent(model: renderModel)
                .tint(MacSidebarPalette.iconAccent)
                .environment(\.colorScheme, scheme)
                .background(
                    scheme == .dark
                        ? Color(red: 0.12, green: 0.125, blue: 0.14)
                        : Color(red: 0.96, green: 0.965, blue: 0.975)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.18 : 0.12), lineWidth: 0.8)
                }
                .padding(12)

            let hosting = NSHostingView(rootView: root)
            let fit = hosting.fittingSize
            let targetSize = NSSize(
                width: max(MacMenuBarExtraLogic.popoverWidth + 24, fit.width),
                height: max(260, fit.height)
            )

            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: targetSize),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            window.backgroundColor = .clear
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            hosting.frame = NSRect(origin: .zero, size: targetSize)
            window.contentView = hosting
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(220))
            hosting.layoutSubtreeIfNeeded()
            let updatedFit = hosting.fittingSize
            if abs(updatedFit.height - targetSize.height) > 2 {
                let adjusted = NSSize(width: targetSize.width, height: max(260, updatedFit.height))
                window.setContentSize(adjusted)
                hosting.frame = NSRect(origin: .zero, size: adjusted)
                hosting.layoutSubtreeIfNeeded()
            }
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = attachmentName
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        // Fixture-populated rich model for Light & Dark (with active playback)
        let richSuite = "com.doki.mac.menubar.rich.\(UUID().uuidString)"
        let richDefaults = try XCTUnwrap(UserDefaults(suiteName: richSuite))
        defer { richDefaults.removePersistentDomain(forName: richSuite) }
        let richModel = AppModel(
            defaults: richDefaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        richModel.usesFixtures = true
        richModel.lastUnifiedSyncAt = Date.now.addingTimeInterval(-120)
        let demoSubjects = richModel.library.subjects
        if demoSubjects.count >= 3 {
            if let ep2 = richModel.library.episodes(for: demoSubjects[2]).first {
                richModel.progress.record(
                    subjectID: demoSubjects[2].id,
                    episodeID: ep2.id,
                    positionSeconds: 1410,
                    durationSeconds: 1440,
                    sourceID: nil
                )
            }
            if let ep1 = richModel.library.episodes(for: demoSubjects[1]).first {
                richModel.progress.record(
                    subjectID: demoSubjects[1].id,
                    episodeID: ep1.id,
                    positionSeconds: 320,
                    durationSeconds: 1440,
                    sourceID: nil
                )
            }
            if let ep0 = richModel.library.episodes(for: demoSubjects[0]).first {
                richModel.progress.record(
                    subjectID: demoSubjects[0].id,
                    episodeID: ep0.id,
                    positionSeconds: 780,
                    durationSeconds: 1440,
                    sourceID: nil
                )
            }
        }
        XCTAssertGreaterThanOrEqual(richModel.continueWatching.count, 2)
        try await captureMenuBar(for: richModel, scheme: .light, attachmentName: "mac-menubar-rich-light")

        if let firstSubject = richModel.library.subjects.first,
           let firstEpisode = richModel.library.episodes(for: firstSubject).first {
            richModel.playerRoute = PlaybackRoute(
                subject: firstSubject,
                episode: firstEpisode,
                sourceID: "demo",
                startAtSeconds: 420
            )
        }
        try await captureMenuBar(for: richModel, scheme: .dark, attachmentName: "mac-menubar-playing-dark")

        // Empty guest model
        let emptySuite = "com.doki.mac.menubar.empty.\(UUID().uuidString)"
        let emptyDefaults = try XCTUnwrap(UserDefaults(suiteName: emptySuite))
        defer { emptyDefaults.removePersistentDomain(forName: emptySuite) }
        let emptyModel = AppModel(
            defaults: emptyDefaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        emptyModel.usesFixtures = false
        try await captureMenuBar(for: emptyModel, scheme: .light, attachmentName: "mac-menubar-empty-light")

        // 5. Render custom menu bar template icon preview (idle & playing at 1x and zoomed on dark/light strips).
        let idleIcon = MacMenuBarBrandIcon.image(isPlaying: false)
        let playingIcon = MacMenuBarBrandIcon.image(isPlaying: true)
        XCTAssertTrue(idleIcon.isTemplate)
        XCTAssertTrue(playingIcon.isTemplate)
        XCTAssertEqual(idleIcon.size, NSSize(width: 18, height: 18))
        XCTAssertEqual(playingIcon.size, NSSize(width: 18, height: 18))

        let iconPreview = VStack(spacing: 12) {
            HStack(spacing: 24) {
                VStack(spacing: 6) {
                    Image(nsImage: idleIcon)
                        .renderingMode(.template)
                        .foregroundStyle(.white)
                    Text("Idle 18pt").font(.caption2).foregroundStyle(.white.opacity(0.8))
                }
                VStack(spacing: 6) {
                    Image(nsImage: playingIcon)
                        .renderingMode(.template)
                        .foregroundStyle(.white)
                    Text("Playing 18pt").font(.caption2).foregroundStyle(.white.opacity(0.8))
                }
                VStack(spacing: 6) {
                    Image(nsImage: idleIcon)
                        .renderingMode(.template)
                        .resizable()
                        .frame(width: 48, height: 48)
                        .foregroundStyle(.white)
                    Text("Idle 48pt").font(.caption2).foregroundStyle(.white.opacity(0.8))
                }
                VStack(spacing: 6) {
                    Image(nsImage: playingIcon)
                        .renderingMode(.template)
                        .resizable()
                        .frame(width: 48, height: 48)
                        .foregroundStyle(.white)
                    Text("Playing 48pt").font(.caption2).foregroundStyle(.white.opacity(0.8))
                }
            }
            .padding(16)
            .background(Color(red: 0.19, green: 0.30, blue: 0.56), in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 24) {
                Image(nsImage: idleIcon)
                    .renderingMode(.template)
                    .foregroundStyle(.black)
                Image(nsImage: playingIcon)
                    .renderingMode(.template)
                    .foregroundStyle(.black)
                Image(nsImage: idleIcon)
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 48, height: 48)
                    .foregroundStyle(.black)
                Image(nsImage: playingIcon)
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 48, height: 48)
                    .foregroundStyle(.black)
            }
            .padding(16)
            .background(Color(white: 0.94), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(12)
        .background(Color(white: 0.14))

        let iconHost = NSHostingView(rootView: iconPreview)
        let iconSize = iconHost.fittingSize
        let iconWindow = NSWindow(
            contentRect: NSRect(origin: .zero, size: iconSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        iconWindow.isReleasedWhenClosed = false
        iconHost.frame = NSRect(origin: .zero, size: iconSize)
        iconWindow.contentView = iconHost
        iconWindow.orderBack(nil)
        defer { iconWindow.close() }
        try await Task.sleep(for: .milliseconds(120))
        iconHost.layoutSubtreeIfNeeded()
        iconWindow.displayIfNeeded()
        let iconBitmap = try XCTUnwrap(iconHost.bitmapImageRepForCachingDisplay(in: iconHost.bounds))
        iconHost.cacheDisplay(in: iconHost.bounds, to: iconBitmap)
        let iconData = try XCTUnwrap(iconBitmap.representation(using: .png, properties: [:]))
        let iconAttachment = XCTAttachment(data: iconData, uniformTypeIdentifier: "public.png")
        iconAttachment.name = "mac-menubar-brand-icon"
        iconAttachment.lifetime = .keepAlways
        add(iconAttachment)
    }

    @MainActor
    func testMacPlaybackHistoryMergesBySubjectAndRendersLightDark() async throws {
        let suiteName = "com.doki.mac.history-merge.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        model.progress = ProgressBook()
        model.accountStatus = HubAccountStatus(
            paired: false,
            bangumi: BangumiAccount(id: 1, username: "doki_demo", nickname: "Doki 用户", avatar: nil)
        )

        let subjects = Array(model.library.subjects.prefix(2))
        XCTAssertEqual(subjects.count, 2)
        let s0Eps = model.episodes(for: subjects[0])
        let s1Eps = model.episodes(for: subjects[1])
        XCTAssertGreaterThanOrEqual(s0Eps.count, 2)
        XCTAssertGreaterThanOrEqual(s1Eps.count, 2)

        let now = Date()
        model.progress.record(subjectID: subjects[0].id, episodeID: s0Eps[1].id, positionSeconds: 185, durationSeconds: 1_501, at: now)
        model.progress.record(subjectID: subjects[0].id, episodeID: s0Eps[0].id, positionSeconds: 1_490, durationSeconds: 1_500, at: now.addingTimeInterval(-300))
        model.progress.record(subjectID: subjects[1].id, episodeID: s1Eps[1].id, positionSeconds: 1_430, durationSeconds: 1_440, at: now.addingTimeInterval(-3_600))
        model.progress.record(subjectID: subjects[1].id, episodeID: s1Eps[0].id, positionSeconds: 1_430, durationSeconds: 1_440, at: now.addingTimeInterval(-90_000))

        let groups = model.playbackHistoryGroups
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.filter(MacPlaybackHistoryFilter.all.includes).count, 2)
        XCTAssertEqual(groups.filter(MacPlaybackHistoryFilter.resumable.includes).count, 1)
        XCTAssertEqual(groups.filter(MacPlaybackHistoryFilter.watched.includes).count, 1)
        XCTAssertEqual(model.playbackHistoryCountText, "2 部番剧 · 共 4 话记录")

        let renders: [(String, ColorScheme, Set<String>)] = [
            ("mac-history-merged-light", .light, []),
            ("mac-history-merged-expanded-dark", .dark, [subjects[0].id, subjects[1].id]),
        ]
        for (name, scheme, expanded) in renders {
            let size = NSSize(width: 1020, height: 740)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let host = NSHostingView(
                rootView: NavigationStack {
                    MacPlaybackHistoryView(model: model, initialExpandedSubjects: expanded)
                }
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, scheme)
            )
            window.contentView = host
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(220))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacContinuationSeasonDetailAndHistoryUnifiedDisplayRendering() async throws {
        let suiteName = "com.doki.mac.continuation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true

        let subject = Subject(
            id: "bgm-552001",
            bgmSubjectId: 552001,
            title: "正相反的你与我",
            originalTitle: "正反対な君と僕 第2期",
            tagline: "续编号第二季测试条目",
            synopsis: "总是充满活力却在意周围目光的女孩——铃木，以及沉静但能坚定表达自己意见的男孩——谷。",
            year: 2026,
            season: "TV",
            genres: ["恋爱", "校园", "日常"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FB7299",
            rating: 8.1,
            totalEpisodes: 13,
            weekday: 1,
            broadcastTime: "23:00",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false
        )
        let titles = ["平安夜", "冬夜的两难", "辞旧迎新", "新学期", "情人节", "春天的前夕"]
        let episodes = (0..<13).map { idx in
            Episode(
                id: "bgm-ep-\(552100 + idx)",
                bgmEpisodeId: 552100 + idx,
                subjectID: subject.id,
                number: idx + 1,
                sort: Double(13 + idx),
                title: idx < titles.count ? titles[idx] : "第 \(13 + idx) 话",
                synopsis: "",
                durationSeconds: 1440,
                airDate: nil,
                availability: .available
            )
        }
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = episodes

        let ep13 = episodes[0]
        XCTAssertEqual(model.episodeShortLabel(for: ep13, in: subject), "第 13 话")
        XCTAssertEqual(model.episodeBadge(for: ep13, in: subject), "EP 13")
        XCTAssertEqual(model.episodeFullLine(for: ep13, in: subject), "第 13 话 · 平安夜")
        XCTAssertEqual(model.episodeMatchingLabel(for: ep13, in: subject), "第 13 话（本季第 1 话）")

        model.progress.record(
            subjectID: subject.id,
            episodeID: ep13.id,
            positionSeconds: 420,
            durationSeconds: 1440,
            sourceID: nil,
            subjectTitle: subject.title,
            episodeTitle: ep13.title,
            episodeNumber: ep13.number,
            episodeSort: ep13.sort
        )
        let historyItem = try XCTUnwrap(model.playbackHistoryItems.first(where: { $0.entry.episodeID == ep13.id }))
        XCTAssertEqual(historyItem.episodeNumber, 13)
        XCTAssertEqual(historyItem.episodeLine, "第 13 话 · 平安夜")

        let outDir = ProcessInfo.processInfo.environment["DOKI_CAPTURE_DIR"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        if let outDir {
            try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        }

        let renders: [(String, ColorScheme, Bool)] = [
            ("mac-continuation-detail-light", .light, false),
            ("mac-continuation-detail-dark", .dark, false),
            ("mac-continuation-history-light", .light, true),
        ]
        for (name, scheme, isHistory) in renders {
            let size = NSSize(width: 1180, height: 760)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let rootView: AnyView = isHistory
                ? AnyView(NavigationStack { MacPlaybackHistoryView(model: model) })
                : AnyView(NavigationStack { MacSubjectDetailView(model: model, subjectID: subject.id, viewportSize: size) })
            let host = NSHostingView(
                rootView: rootView
                    .frame(width: size.width, height: size.height)
                    .tint(DokiTheme.accent)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = host
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(250))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            if let outDir {
                try? data.write(to: outDir.appendingPathComponent("\(name).png"), options: .atomic)
            }
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacDetailStudiosAndStudioProfileLightDarkRendering() async throws {
        let suiteName = "com.doki.mac.studio-profile.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        model.installDiscoveryFixtures()
        model.installDiscoveryCurationFixtures()

        let kyoaniURL = try XCTUnwrap(URL(string: "https://lain.bgm.tv/r/400/pic/crt/l/studio-kyoani-test.jpg"))
        let lantisURL = try XCTUnwrap(URL(string: "https://lain.bgm.tv/r/400/pic/crt/l/studio-lantis-test.jpg"))
        let badgeURL = try XCTUnwrap(URL(string: "https://lain.bgm.tv/r/400/pic/crt/l/studio-badge-test.jpg"))

        let subject = try XCTUnwrap(model.library.subjects.first)
        model.staffCredits[subject.id] = [
            CatalogCredit(id: 2481, name: "京都アニメーション", type: 2, relation: "动画制作", images: .init(large: kyoaniURL.absoluteString)),
            CatalogCredit(id: 645, name: "ランティス", type: 2, relation: "製作", images: .init(large: lantisURL.absoluteString)),
            CatalogCredit(id: 985, name: "THE BADGE", type: 2, relation: "製作", images: .init(large: badgeURL.absoluteString)),
            CatalogCredit(id: 1001, name: "山田尚子", type: 1, relation: "监督")
        ]
        let studios = model.subjectStudios(for: subject.id)
        let personalStaff = model.subjectPersonalStaff(for: subject.id)
        XCTAssertEqual(studios.count, 3)
        XCTAssertEqual(studios.first?.curatedStudioID, "kyoani")
        XCTAssertEqual(model.studioRoute(for: studios[0]), .discoveryStudio("kyoani"))
        XCTAssertEqual(personalStaff.map(\.name), ["山田尚子"])

        func rgbaPixel(in cg: CGImage, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
            var bytes = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
            let ctx = try XCTUnwrap(CGContext(
                data: &bytes,
                width: cg.width,
                height: cg.height,
                bitsPerComponent: 8,
                bytesPerRow: cg.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ))
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            let cx = min(cg.width - 1, max(0, x))
            let cy = min(cg.height - 1, max(0, y))
            let idx = (cy * cg.width + cx) * 4
            return (bytes[idx], bytes[idx + 1], bytes[idx + 2], bytes[idx + 3])
        }

        // 1) Verify StudioLogoProcessor removes opaque outer white backgrounds,
        // trims wasted margins, and preserves white interiors inside colored outlines.
        let logoW = 160, logoH = 160
        let logoCtx = try XCTUnwrap(CGContext(
            data: nil,
            width: logoW,
            height: logoH,
            bitsPerComponent: 8,
            bytesPerRow: logoW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        logoCtx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        logoCtx.fill(CGRect(x: 0, y: 0, width: logoW, height: logoH))
        logoCtx.setFillColor(red: 0.1, green: 0.2, blue: 0.5, alpha: 1)
        logoCtx.fill(CGRect(x: 24, y: 58, width: 112, height: 44))
        logoCtx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        logoCtx.fill(CGRect(x: 68, y: 70, width: 24, height: 20))
        let rawLogoCG = try XCTUnwrap(logoCtx.makeImage())
        let processedLogoCG = try XCTUnwrap(StudioLogoProcessor.processCGImage(rawLogoCG))
        XCTAssertLessThan(processedLogoCG.width, logoW - 20)
        XCTAssertLessThan(processedLogoCG.height, logoH - 60)

        // 2) Mixed colorful emblem + black wordmark with enclosed white counter (Lantis-like).
        let mixedW = 240, mixedH = 120
        let mixedCtx = try XCTUnwrap(CGContext(
            data: nil,
            width: mixedW,
            height: mixedH,
            bitsPerComponent: 8,
            bytesPerRow: mixedW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        mixedCtx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        mixedCtx.fill(CGRect(x: 0, y: 0, width: mixedW, height: mixedH))
        // Red emblem with white interior on left
        mixedCtx.setFillColor(red: 0.92, green: 0.08, blue: 0.08, alpha: 1)
        mixedCtx.fillEllipse(in: CGRect(x: 20, y: 34, width: 52, height: 52))
        mixedCtx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        mixedCtx.fill(CGRect(x: 40, y: 52, width: 12, height: 16))
        // Black wordmark strokes + closed counter on right
        mixedCtx.setFillColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1)
        mixedCtx.fill(CGRect(x: 92, y: 42, width: 34, height: 36))
        mixedCtx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        mixedCtx.fill(CGRect(x: 103, y: 53, width: 12, height: 14))
        mixedCtx.setFillColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1)
        mixedCtx.fill(CGRect(x: 140, y: 42, width: 76, height: 14))
        mixedCtx.fill(CGRect(x: 140, y: 64, width: 76, height: 14))
        let rawLantisCG = try XCTUnwrap(mixedCtx.makeImage())
        let darkLantisCG = try XCTUnwrap(StudioLogoProcessor.processCGImage(rawLantisCG, darkSurface: true))
        // Red oval stays vibrant red
        let redSample = try rgbaPixel(in: darkLantisCG, x: 10, y: darkLantisCG.height / 2)
        XCTAssertGreaterThan(redSample.r, 180)
        XCTAssertLessThan(redSample.g, 60)
        // White interior inside red oval stays opaque white
        let redInterior = try rgbaPixel(in: darkLantisCG, x: 28, y: darkLantisCG.height / 2)
        XCTAssertGreaterThan(redInterior.a, 240)
        XCTAssertGreaterThan(redInterior.r, 220)
        // Black stroke lifts to crisp white on dark glass
        let liftedStroke = try rgbaPixel(in: darkLantisCG, x: darkLantisCG.width - 20, y: 12)
        XCTAssertGreaterThan(liftedStroke.a, 240)
        XCTAssertGreaterThan(liftedStroke.r, 200)
        XCTAssertGreaterThan(liftedStroke.g, 200)
        XCTAssertGreaterThan(liftedStroke.b, 200)
        // White counter enclosed by black stroke is knocked out to transparent
        let blackCounter = try rgbaPixel(in: darkLantisCG, x: 91, y: darkLantisCG.height / 2)
        XCTAssertLessThan(blackCounter.a, 24)

        // 3) Solid black badge with white text (must NOT invert black box to white).
        let badgeW = 120, badgeH = 120
        let badgeCtx = try XCTUnwrap(CGContext(
            data: nil,
            width: badgeW,
            height: badgeH,
            bitsPerComponent: 8,
            bytesPerRow: badgeW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        badgeCtx.setFillColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1)
        badgeCtx.fill(CGRect(x: 0, y: 0, width: badgeW, height: badgeH))
        badgeCtx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        badgeCtx.fill(CGRect(x: 24, y: 46, width: 72, height: 28))
        let rawBadgeCG = try XCTUnwrap(badgeCtx.makeImage())
        let darkBadgeCG = try XCTUnwrap(StudioLogoProcessor.processCGImage(rawBadgeCG, darkSurface: true))
        let darkBgSample = try rgbaPixel(in: darkBadgeCG, x: 10, y: 10)
        XCTAssertGreaterThan(darkBgSample.a, 240)
        XCTAssertLessThan(darkBgSample.r, 40)
        let badgeTextSample = try rgbaPixel(in: darkBadgeCG, x: darkBadgeCG.width / 2, y: darkBadgeCG.height / 2)
        XCTAssertGreaterThan(badgeTextSample.a, 240)
        XCTAssertGreaterThan(badgeTextSample.r, 220)

        // 4) Square orange emblem (Kyoto Animation-like) for hero hug & shelf renders.
        let kyoCtx = try XCTUnwrap(CGContext(
            data: nil,
            width: 160,
            height: 160,
            bitsPerComponent: 8,
            bytesPerRow: 160 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        kyoCtx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        kyoCtx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
        kyoCtx.setFillColor(red: 0.93, green: 0.30, blue: 0.04, alpha: 1)
        kyoCtx.fillEllipse(in: CGRect(x: 34, y: 34, width: 92, height: 92))
        kyoCtx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        kyoCtx.fillEllipse(in: CGRect(x: 68, y: 68, width: 24, height: 24))
        let rawKyoCG = try XCTUnwrap(kyoCtx.makeImage())

        func seedLogo(_ cg: CGImage, url: URL, limit: Int) {
            let src = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            let routed = model.bangumiRoutePolicy.imageURL(url.absoluteString) ?? url
            for targetURL in Set([url, routed]) {
                // The hero plaque still uses the raw URL at 480; the detail
                // cards now request the 600px Bangumi rendition.
                let cardURL = BangumiImageRendition.url(targetURL, width: .card)
                for finalURL in Set([targetURL, cardURL]) {
                    _ = StudioLogoProcessor.process(src, cacheKey: DokiStudioLogoView.cacheKey(for: finalURL, limit: limit, darkSurface: false), darkSurface: false)
                    _ = StudioLogoProcessor.process(src, cacheKey: DokiStudioLogoView.cacheKey(for: finalURL, limit: limit, darkSurface: true), darkSurface: true)
                }
            }
        }
        seedLogo(rawKyoCG, url: kyoaniURL, limit: 360)
        seedLogo(rawKyoCG, url: kyoaniURL, limit: 480)
        seedLogo(rawLantisCG, url: lantisURL, limit: 360)
        seedLogo(rawLantisCG, url: lantisURL, limit: 480)
        seedLogo(rawBadgeCG, url: badgeURL, limit: 360)
        seedLogo(rawBadgeCG, url: badgeURL, limit: 480)
        // Curated KyoAni cards now use the TMDB wordmark instead of the
        // Bangumi person raster. Seed both card brand-color and hero monochrome-white.
        if let curatedKyoaniURL = CuratedStudioLogo.url(for: "kyoani") {
            let largeKyoCtx = try XCTUnwrap(CGContext(
                data: nil,
                width: 640,
                height: 180,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            largeKyoCtx.setFillColor(red: 0.93, green: 0.30, blue: 0.04, alpha: 1)
            largeKyoCtx.fillEllipse(in: CGRect(x: 20, y: 18, width: 144, height: 144))
            largeKyoCtx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            largeKyoCtx.fillEllipse(in: CGRect(x: 72, y: 70, width: 40, height: 40))
            largeKyoCtx.setFillColor(red: 0.12, green: 0.14, blue: 0.18, alpha: 1)
            largeKyoCtx.fill(CGRect(x: 196, y: 54, width: 416, height: 72))
            let largeKyoCG = try XCTUnwrap(largeKyoCtx.makeImage())
            let largeKyoImg = NSImage(cgImage: largeKyoCG, size: NSSize(width: 640, height: 180))
            seedLogo(rawKyoCG, url: curatedKyoaniURL, limit: 360)
            seedLogo(rawKyoCG, url: curatedKyoaniURL, limit: 480)
            _ = StudioLogoProcessor.process(
                largeKyoImg,
                cacheKey: DokiStudioLogoView.cacheKey(
                    for: curatedKyoaniURL,
                    limit: 800,
                    darkSurface: true
                ),
                darkSurface: true,
                maxDimension: 800
            )
        }

        let renders: [(String, ColorScheme, NSSize, AnyView)] = [
            (
                "mac-studio-profile-light",
                .light,
                NSSize(width: 1220, height: 880),
                AnyView(NavigationStack { MacStudioProfileView(model: model, target: .curated("kyoani")) })
            ),
            (
                "mac-studio-profile-dark",
                .dark,
                NSSize(width: 1220, height: 880),
                AnyView(NavigationStack { MacStudioProfileView(model: model, target: .curated("kyoani")) })
            ),
            (
                "mac-studio-profile-fallback-dark",
                .dark,
                NSSize(width: 1220, height: 880),
                AnyView(NavigationStack { MacStudioProfileView(model: model, target: .person(id: 310, fallbackName: "Movic")) })
            ),
            (
                "mac-studio-profile-compact-light",
                .light,
                NSSize(width: 780, height: 880),
                AnyView(NavigationStack { MacStudioProfileView(model: model, target: .curated("kyoani")) })
            ),
            (
                "mac-detail-studios-card-light",
                .light,
                NSSize(width: 1180, height: 760),
                AnyView(NavigationStack { MacSubjectDetailView(model: model, subjectID: subject.id, viewportSize: NSSize(width: 1180, height: 760)) })
            ),
            (
                "mac-detail-studio-shelf-light",
                .light,
                NSSize(width: 960, height: 220),
                AnyView(
                    NavigationStack {
                        VStack(alignment: .leading, spacing: 14) {
                            MacShelfHeader(title: "出品与制作方", badge: "\(studios.count)")
                            HStack(spacing: 14) {
                                ForEach(studios) { studio in
                                    MacDetailStudioCard(
                                        studio: studio,
                                        route: model.studioRoute(for: studio),
                                        fallbackAccentHex: subject.accentHex
                                    )
                                }
                            }
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                        }
                        .padding(.vertical, 20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(Color(dokiHex: "E6D8D5"))
                    }
                )
            ),
            (
                "mac-detail-studio-shelf-dark",
                .dark,
                NSSize(width: 960, height: 220),
                AnyView(
                    NavigationStack {
                        VStack(alignment: .leading, spacing: 14) {
                            MacShelfHeader(title: "出品与制作方", badge: "\(studios.count)")
                            HStack(spacing: 14) {
                                ForEach(studios) { studio in
                                    MacDetailStudioCard(
                                        studio: studio,
                                        route: model.studioRoute(for: studio),
                                        fallbackAccentHex: subject.accentHex
                                    )
                                }
                            }
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                        }
                        .padding(.vertical, 20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(
                            LinearGradient(
                                colors: [Color(dokiHex: "3E3D2A"), Color(dokiHex: "2B2B1F")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                )
            ),
            (
                "mac-detail-studio-shelf-dark-reduced",
                .dark,
                NSSize(width: 960, height: 220),
                AnyView(
                    NavigationStack {
                        VStack(alignment: .leading, spacing: 14) {
                            MacShelfHeader(title: "出品与制作方", badge: "\(studios.count)")
                            HStack(spacing: 14) {
                                ForEach(studios) { studio in
                                    MacDetailStudioCard(
                                        studio: studio,
                                        route: model.studioRoute(for: studio),
                                        fallbackAccentHex: subject.accentHex
                                    )
                                }
                            }
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                        }
                        .padding(.vertical, 20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(Color(dokiHex: "1C1D22"))
                        .environment(\.dokiVisualEffectsLevel, .minimal)
                    }
                )
            ),
            (
                "mac-hero-logo-plaque-dark",
                .dark,
                NSSize(width: 480, height: 220),
                AnyView(
                    VStack(alignment: .leading, spacing: 12) {
                        DokiStudioLogoView(
                            remoteURLs: [kyoaniURL],
                            pixelLimit: 480,
                            maxLogoSize: CGSize(width: 256, height: 84)
                        )
                        .shadow(color: .black.opacity(0.30), radius: 12, y: 3)
                        Text("京都动画")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.primary)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(
                        LinearGradient(
                            colors: [Color(dokiHex: "1A263A"), Color(dokiHex: "0E0F12")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
            )
        ]

        for (name, scheme, size, rootView) in renders {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let host = NSHostingView(
                rootView: rootView
                    .frame(width: size.width, height: size.height)
                    .tint(DokiTheme.accent)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = host
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(320))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testDetailCreditsAvatarPlaceholderAndStaffOrdering() async throws {
        XCTAssertEqual(
            DokiArtworkView.effectiveMaxPixelSize(width: 246, height: 776, pixelLimit: 400, minimumShortEdge: 280),
            776
        )
        XCTAssertEqual(
            DokiArtworkView.effectiveMaxPixelSize(width: 465, height: 837, pixelLimit: 400, minimumShortEdge: 280),
            504
        )

        let suiteName = "com.doki.mac.detail-credits-ui.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        model.installDiscoveryFixtures()

        let subject = try XCTUnwrap(model.library.subjects.first)
        model.staffCredits[subject.id] = [
            CatalogCredit(id: 1, name: "村山健治", type: 1, relation: "补间动画"),
            CatalogCredit(id: 2, name: "冨板紀宏", type: 1, relation: "3DCG 导演"),
            CatalogCredit(id: 3, name: "門脇未来", type: 1, relation: "人物设定"),
            CatalogCredit(id: 4, name: "武本康弘", type: 1, relation: "OP・ED 分镜 / 导演"),
            CatalogCredit(id: 5, name: "クール教信者", type: 1, relation: "原作")
        ]
        let ranked = model.subjectPersonalStaff(for: subject.id)
        XCTAssertEqual(ranked.map(\.name), ["武本康弘", "クール教信者", "門脇未来", "冨板紀宏", "村山健治"])
        XCTAssertEqual(ranked.first?.relation, "导演 / OP・ED 分镜")

        let renders: [(String, ColorScheme, Color)] = [
            ("mac-detail-credits-bust-light", .light, Color(dokiHex: "E8DAC0")),
            ("mac-detail-credits-bust-dark", .dark, Color(dokiHex: "1C1D22"))
        ]
        let size = NSSize(width: 720, height: 210)
        for (name, scheme, bg) in renders {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let rootView = NavigationStack {
                VStack(alignment: .leading, spacing: 14) {
                    Text("制作人员")
                        .font(.title3.weight(.semibold))
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(ranked) { credit in
                            MacDetailCreditItem(
                                credit: credit,
                                avatarURL: nil,
                                isCharacter: false
                            )
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(bg)
            }
            let host = NSHostingView(
                rootView: rootView
                    .frame(width: size.width, height: size.height)
                    .tint(DokiTheme.accent)
                    .environment(\.colorScheme, scheme)
            )
            window.contentView = host
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(250))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacDetailTwoStageLowerLoadingLightDarkRendering() async throws {
        let suiteName = "com.doki.mac.detail-loading.\(UUID().uuidString)"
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
                case "/v0/subjects/8802":
                    body = #"{"id":8802,"type":2,"name":"Bocchi the Rock!","name_cn":"孤独摇滚！","summary":"社恐少女组建乐队的青春日常。","eps":12}"#
                case "/v0/episodes":
                    body = #"{"total":1,"limit":100,"offset":0,"data":[{"id":880201,"sort":1,"ep":1,"name":"孤独转折","name_cn":"孤独转折","duration":"00:24:00"}]}"#
                case "/v0/subjects/8802/characters":
                    body = #"[{"id":502,"name":"后藤一里","type":1,"relation":"主角","actors":[{"id":602,"name":"青山吉能"}]}]"#
                case "/v0/subjects/8802/persons":
                    body = #"[{"id":702,"name":"CloverWorks","type":2,"relation":"动画制作"}]"#
                case "/p1/subjects/8802/comments":
                    body = #"{"total":1,"data":[{"id":2,"user":{"username":"u2","nickname":"观众2"},"rate":9,"comment":"演出极其惊艳。","updatedAt":1700000000}]}"#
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
            id: "bgm-8802",
            bgmSubjectId: 8802,
            title: "孤独摇滚！",
            originalTitle: "ぼっち・ざ・ろっく！",
            tagline: "",
            synopsis: "社恐少女组建乐队的青春日常。",
            year: 2022,
            season: "TV",
            genres: ["音乐", "日常"],
            posterAsset: "poster-02",
            backdropAsset: "backdrop-02",
            accentHex: "#FF5C8D",
            rating: 8.8,
            totalEpisodes: 12,
            weekday: 7,
            broadcastTime: "00:00",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            airDate: "2022-10-09"
        )
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [
            Episode(id: "bgm-ep-880201", bgmEpisodeId: 880201, subjectID: subject.id, number: 1, sort: 1,
                    title: "孤独转折", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .available)
        ]

        XCTAssertEqual(model.detailLowerSectionsState(for: subject.id), .loadingInitial)

        let size = NSSize(width: 1200, height: 1080)
        func capture(_ name: String, scheme: ColorScheme) async throws {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let view = NSHostingView(
                rootView: NavigationStack {
                    MacSubjectDetailView(model: model, subjectID: subject.id, viewportSize: size)
                }
                .frame(width: size.width, height: size.height)
                .tint(DokiTheme.accent)
                .environment(\.colorScheme, scheme)
            )
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        try await capture("mac-detail-lower-loading-dark", scheme: .dark)
        try await capture("mac-detail-lower-loading-light", scheme: .light)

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
        try await capture("mac-detail-lower-ready-dark", scheme: .dark)
    }

    @MainActor
    func testMacSubjectDetailTaglineLightDarkRendering() async throws {
        let suiteName = "com.doki.mac.tagline.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true

        let subject = try XCTUnwrap(model.library.subjects.first)
        model.tmdbTaglineBySubject[subject.id] = "我该用怎样的速度，才能与你相遇？"
        XCTAssertEqual(model.displayTagline(for: subject), "我该用怎样的速度，才能与你相遇？")

        let configs: [(NSSize, ColorScheme, String)] = [
            (NSSize(width: 1200, height: 780), .dark, "mac-detail-tagline-dark"),
            (NSSize(width: 1200, height: 780), .light, "mac-detail-tagline-light"),
            (NSSize(width: 780, height: 680), .dark, "mac-detail-tagline-compact-dark")
        ]

        for (size, scheme, name) in configs {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let view = NSHostingView(
                rootView: NavigationStack {
                    MacSubjectDetailView(model: model, subjectID: subject.id, viewportSize: size)
                }
                .frame(width: size.width, height: size.height)
                .tint(DokiTheme.accent)
                .environment(\.colorScheme, scheme)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacCreditDetailEditorialTimelineRendersInWideAndNarrowWindows() async throws {
        let suiteName = "com.doki.mac.credit.editorial.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true

        let pool = model.library.subjects
        XCTAssertGreaterThanOrEqual(pool.count, 4)

        let seeded = CreditDetailModel()
        seeded.detail = CatalogPersonDetail(
            id: 2064,
            name: "新海誠",
            summary: "新海诚（Makoto Shinkai，1973年2月9日—），日本动画作家和电影导演，长野县南佐久郡小海町出身，现居东京。代表作涵盖《秒速5厘米》《言叶之庭》《你的名字。》《天气之子》《铃芽之旅》。",
            career: ["director", "writer", "producer"],
            infobox: [
                CatalogPersonInfoBox(key: "生日", value: .string("1973年2月9日")),
                CatalogPersonInfoBox(key: "出身", value: .string("长野县")),
                CatalogPersonInfoBox(key: "所属", value: .string("CoMix Wave Films"))
            ]
        )
        let dates = ["2025-10-10", "2022-11-11", "2022-03-01", "2019-07-19", "2016-08-26", "2013-05-31"]
        let titles = ["铃芽之旅", "天气之子", "某春的记忆", "你的名字。", "言叶之庭", "秒速5厘米"]
        for idx in 0..<6 {
            let base = pool[idx % pool.count]
            let sid = "mac-shinkai-\(idx + 1)"
            let s = Subject(
                id: sid,
                bgmSubjectId: 91000 + idx,
                title: titles[idx],
                originalTitle: base.originalTitle,
                tagline: base.tagline,
                synopsis: base.synopsis,
                year: Int(dates[idx].prefix(4)) ?? 2022,
                season: "剧场版",
                genres: ["奇幻", "恋爱"],
                posterAsset: base.posterAsset,
                backdropAsset: base.backdropAsset,
                accentHex: "#4A78C2",
                rating: [7.8, 7.5, 7.1, 8.4, 7.7, 8.0][idx],
                totalEpisodes: 1,
                weekday: 0,
                broadcastTime: "",
                followState: idx < 2 ? .completed : .planned,
                updateState: .available,
                isSeasonPick: false,
                airDate: dates[idx]
            )
            seeded.works.append(s)
            seeded.rolesBySubjectID[sid] = idx % 2 == 0 ? ["导演", "原作", "脚本"] : ["导演", "分镜"]
            if idx < 2 { model.followOverrides[sid] = .completed }
        }

        let groups = seeded.timelineYearGroups(model: model)
        XCTAssertEqual(groups.map(\.yearLabel), ["2025", "2022", "2019", "2016", "2013"])

        let configs: [(NSSize, ColorScheme, String)] = [
            (NSSize(width: 1440, height: 900), .dark, "mac-credit-person-wide-dark"),
            (NSSize(width: 1440, height: 900), .light, "mac-credit-person-wide-light"),
            (NSSize(width: 960, height: 620), .dark, "mac-credit-person-narrow-dark")
        ]

        for (size, scheme, name) in configs {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            let view = NSHostingView(
                rootView: NavigationStack {
                    MacCreditDetailView(model: model, creditID: 2064, character: false, seededData: seeded, overrideViewMode: .timeline)
                }
                .frame(width: size.width, height: size.height)
                .tint(DokiTheme.accent)
                .environment(\.colorScheme, scheme)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(280))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testMacCreditFewWorkCharacterCinemaStageAndAIContext() async throws {
        // 1. Pure layout & stage routing invariants
        XCTAssertTrue(MacCreditCinemaLogic.usesWideStillStage(workCount: 1))
        XCTAssertTrue(MacCreditCinemaLogic.usesWideStillStage(workCount: 2))
        XCTAssertTrue(MacCreditCinemaLogic.usesWideStillStage(workCount: 3))
        XCTAssertFalse(MacCreditCinemaLogic.usesWideStillStage(workCount: 4))
        XCTAssertFalse(MacCreditCinemaLogic.usesWideStillStage(workCount: 0))

        let wideH = MacCreditCinemaLogic.stageHeight(for: 1320, wideStillMode: true)
        let collageH = MacCreditCinemaLogic.stageHeight(for: 1320, wideStillMode: false)
        XCTAssertGreaterThanOrEqual(wideH, 310)
        XCTAssertGreaterThanOrEqual(collageH, wideH)
        XCTAssertGreaterThanOrEqual(MacCreditCinemaLogic.portraitTopPadding(for: wideH), 106)

        let ctx = AIPageContext.credit(id: 12345, isCharacter: true, name: "陆奥こまろ", workCount: 2, watchedCount: 1)
        XCTAssertEqual(ctx.badgeTitle, "角色 · 陆奥こまろ")
        XCTAssertEqual(ctx.badgeSubtitle(allowingProgress: true), "登场 2 部作品 · 在追/已看 1 部")
        XCTAssertEqual(ctx.badgeSubtitle(allowingProgress: false), "登场 2 部作品")
        XCTAssertTrue(ctx.promptSummary(allowingProgress: true).contains("登场角色专刊「陆奥こまろ」"))
        XCTAssertFalse(ctx.promptSummary(allowingProgress: false).contains("在追/已看"))

        // 2. Render few-work character monograph (wide still bokeh stage + centered glass cast pill + chronicle)
        let suiteName = "com.doki.mac.credit-character.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true

        let pool = model.library.subjects
        XCTAssertGreaterThanOrEqual(pool.count, 2)

        let seeded = CreditDetailModel()
        seeded.detail = CatalogPersonDetail(
            id: 145678,
            name: "陆奥こまろ",
            summary: "学生会庶务。努力活着的女孩。拿手科目是数学，喜欢的食物是红豆面包，喜欢的花是蒲公英。很不会待人处世，几乎没有朋友。",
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
            CharacterCastEntry(
                credit: CatalogCredit(id: 24912, name: "富田美憂", relation: "声优")
            )
        ]

        let dates = ["2026-04-05", "2024-09-20"]
        let titles = ["学生会也有洞!", "学生会也有洞! 动画CM"]
        for idx in 0..<2 {
            let base = pool[idx % pool.count]
            let sid = "mac-komaro-\(idx + 1)"
            let s = Subject(
                id: sid,
                bgmSubjectId: 95000 + idx,
                title: titles[idx],
                originalTitle: base.originalTitle,
                tagline: base.tagline,
                synopsis: base.synopsis,
                year: idx == 0 ? 2026 : 2024,
                season: "2026年4月",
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
                airDate: dates[idx]
            )
            seeded.works.append(s)
            seeded.rolesBySubjectID[sid] = ["主角"]
            if idx == 0 { model.followOverrides[sid] = .watching }
        }

        for (mode, suffix) in [(CreditWorksViewMode.timeline, "timeline"), (.grid, "grid")] {
            let size = NSSize(width: 1360, height: 900)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: .darkAqua)

            let view = NSHostingView(
                rootView: NavigationStack {
                    MacCreditDetailView(model: model, creditID: 145678, character: true, seededData: seeded, overrideViewMode: mode)
                }
                .frame(width: size.width, height: size.height)
                .tint(DokiTheme.accent)
            )
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }

            try await Task.sleep(for: .milliseconds(350))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()

            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "mac-credit-character-wide-stage-\(suffix)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
