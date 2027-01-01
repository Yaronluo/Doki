import SwiftUI
import UIKit
import XCTest
@testable import DokiiOS
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

final class BrowseModelTests: XCTestCase {
    @MainActor
    func testBrowseTabsAndLibraryFilterDefaults() {
        let model = AppModel()
        XCTAssertEqual(model.libraryFilter, .all)
        XCTAssertEqual(model.selectedTab, .discover)
        model.selectedTab = .catalog
        XCTAssertEqual(model.selectedTab, .catalog)
        XCTAssertEqual(AppTab.search.title, "搜索")
        XCTAssertEqual(DokiClientIdentity.defaultTokenName, "Doki iPhone")
    }

    @MainActor
    func testDiscoverSplitsHeroAndPopularShelfWithoutOverlap() throws {
        let suiteName = "com.doki.ios.tests.\(UUID().uuidString)"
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

        // While only the provisional lead is published, Hero shows #1 and the shelf waits.
        model.popularIsProvisional = true
        model.catalogPopular = ["bgm-1"]
        XCTAssertEqual(model.discoverHeroSubjects.map(\.id), ["bgm-1"])
        XCTAssertEqual(model.discoverHeroBadge(for: "bgm-1"), "全站热播 #1")
        XCTAssertTrue(model.discoverPopularShelfSubjects.isEmpty)

        // Full 16-item chart (Plan A): TOP 10 shows true ranks #1-#10, Hero shows 6 distinct curated entries starting at #1.
        model.popularIsProvisional = false
        model.catalogPopular = (1...16).map { "bgm-\($0)" }
        let heroIDs = model.discoverHeroSubjects.map(\.id)
        let shelfIDs = model.discoverPopularShelfSubjects.map(\.id)
        XCTAssertEqual(heroIDs, (1...6).map { "bgm-\($0)" })
        XCTAssertEqual(shelfIDs, (1...10).map { "bgm-\($0)" })
        XCTAssertEqual(Set(heroIDs).count, 6)
    }

    @MainActor
    func testDetailInitialStateAndExternalQuickPlayIntent() {
        let suiteName = "com.doki.ios.resilience.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = false
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
        }
        let subject = Subject(
            id: "bgm-8801",
            bgmSubjectId: 8801,
            title: "测试新番",
            originalTitle: "Test Show",
            tagline: "",
            synopsis: "",
            year: 2025,
            season: "TV",
            genres: ["奇幻"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FF2D55",
            rating: 8.0,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            airDate: "2025-01-01"
        )
        model.catalogSubjects[subject.id] = subject

        XCTAssertEqual(model.episodesState(for: subject.id), .loadingInitial)
        XCTAssertEqual(model.externalPlayIntent(for: subject), .optimisticFirstEpisode)
        model.playSubjectExternally(subject)
        XCTAssertEqual(model.sourceSelection?.subject.id, subject.id)
    }

    @MainActor
    func testIOSPosterGridRowAlignmentAndSkeletonRowRender() async throws {
        let suiteName = "com.doki.ios.grid-align.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        let templates = model.library.subjects
        XCTAssertFalse(templates.isEmpty)

        // 8 items in 3 columns with hasMore == true -> renders 6 (2 full rows), buffers 2.
        var subjects8: [Subject] = []
        for idx in 0..<8 {
            let tpl = templates[idx % templates.count]
            subjects8.append(Subject(
                id: "ios-align-\(idx)",
                bgmSubjectId: 980_000 + idx,
                title: tpl.title,
                originalTitle: tpl.originalTitle,
                tagline: tpl.tagline,
                synopsis: tpl.synopsis,
                year: tpl.year,
                season: tpl.season,
                genres: tpl.genres,
                posterAsset: tpl.posterAsset,
                backdropAsset: tpl.backdropAsset,
                accentHex: tpl.accentHex,
                rating: tpl.rating,
                totalEpisodes: tpl.totalEpisodes,
                weekday: tpl.weekday,
                broadcastTime: tpl.broadcastTime,
                followState: tpl.followState,
                updateState: tpl.updateState,
                isSeasonPick: tpl.isSeasonPick
            ))
        }
        XCTAssertEqual(IOSMetrics.gridColumns, 3)
        XCTAssertEqual(GridRowAlignment.visibleItems(subjects8, columns: 3, hasMore: true).count, 6)
        XCTAssertEqual(GridRowAlignment.visibleItems(subjects8, columns: 3, hasMore: false).count, 8)

        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let size = CGSize(width: 402, height: 820)
        for (name, scheme) in [("ios-grid-aligned-3col-light", ColorScheme.light), ("ios-grid-aligned-3col-dark", ColorScheme.dark)] {
            let content = NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        IOSPosterGrid(
                            subjects: subjects8,
                            posterRadius: 10,
                            model: model,
                            ratingMeta: { subject in
                                (score: subject.rating, tail: subject.year > 0 ? String(subject.year) : nil)
                            },
                            hasMore: true,
                            showsLoadingSkeletonRow: true
                        )
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                    .padding(.top, 16)
                }
                .background(IOSPalette.background(for: scheme))
            }
            .environment(\.colorScheme, scheme)

            let host = UIHostingController(rootView: content)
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
            try await Task.sleep(for: .milliseconds(300))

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
    func testIOSTagBrowseViewAndDetailTagRowRender() async throws {
        let suiteName = "com.doki.ios.tag-browse.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        model.selectedTab = .discover
        let subject = try XCTUnwrap(model.library.subjects.first)
        let tag = subject.genres.first ?? "奇幻"

        model.discoverPath = [.subject(subject.id)]
        model.openTagSearch(tag)
        XCTAssertEqual(model.selectedTab, .discover)
        XCTAssertEqual(model.discoverPath, [.subject(subject.id), .tagBrowse(tag)])
        XCTAssertNil(model.catalogBrowser.query.tag)

        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let size = CGSize(width: 402, height: 874)
        let specs: [(String, ColorScheme, AnyView)] = [
            (
                "ios-tag-browse-light",
                .light,
                AnyView(
                    NavigationStack(path: .constant([AppRoute.tagBrowse(tag)])) {
                        Color.clear
                            .navigationDestination(for: AppRoute.self) { route in
                                if case .tagBrowse(let t) = route {
                                    IOSTagBrowseView(model: model, tag: t)
                                }
                            }
                    }
                )
            ),
            (
                "ios-tag-browse-dark",
                .dark,
                AnyView(
                    NavigationStack(path: .constant([AppRoute.tagBrowse(tag)])) {
                        Color.clear
                            .navigationDestination(for: AppRoute.self) { route in
                                if case .tagBrowse(let t) = route {
                                    IOSTagBrowseView(model: model, tag: t)
                                }
                            }
                    }
                )
            ),
            (
                "ios-detail-tags-dark",
                .dark,
                AnyView(
                    NavigationStack {
                        IOSSubjectDetailView(model: model, subjectID: subject.id)
                    }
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
    }

    @MainActor
    func testContextMenuFollowStatusCheckedStateOnlyMarksCollectedSubjects() throws {
        let suiteName = "com.doki.ios.follow-menu.\(UUID().uuidString)"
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

        XCTAssertNil(
            FollowStatusChoices.checkedState(for: realSubject, in: model),
            "Uncollected catalog subject must not show a default checkmark on 想看"
        )
        XCTAssertNil(
            FollowStatusChoices.checkedState(for: fixtureUnfollowed, in: model),
            "Uncollected planned fixture subject must not show a checkmark"
        )
        XCTAssertEqual(
            FollowStatusChoices.checkedState(for: fixtureWatching, in: model),
            .watching,
            "Fixture subject with watching followState should check 在看"
        )

        model.accountCollectionIDs.insert(realSubject.id)
        model.accountCollectionTypes[realSubject.id] = 1
        XCTAssertEqual(
            FollowStatusChoices.checkedState(for: realSubject, in: model),
            .planned,
            "Explicitly collected 想看 subject should check 想看"
        )

        model.accountCollectionTypes[realSubject.id] = 3
        XCTAssertEqual(
            FollowStatusChoices.checkedState(for: realSubject, in: model),
            .watching
        )

        model.setFollowState(realSubject, state: .completed)
        XCTAssertEqual(
            FollowStatusChoices.checkedState(for: realSubject, in: model),
            .completed
        )
    }

    @MainActor
    func testIOSCommentAvatarViewResolvesURLAndRendersFallback() throws {
        let suiteName = "com.doki.ios.comment-avatar.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        let commentJSON = #"{"id":201,"user":{"username":"u1","nickname":"不士","avatar":{"small":"https://lain.bgm.tv/r/100/pic/user/l/icon.jpg","medium":"https://lain.bgm.tv/r/200/pic/user/l/icon.jpg"}},"rate":8,"comment":"测试吐槽","updatedAt":1700000000}"#
        let withAvatar = try JSONDecoder().decode(CatalogComment.self, from: Data(commentJSON.utf8))
        let resolvedURL = SharedCommentAvatarView.resolvedURL(for: withAvatar, in: model)
        XCTAssertNotNil(resolvedURL)
        XCTAssertTrue(resolvedURL?.absoluteString.contains("icon.jpg") == true)

        let withoutAvatar = CatalogComment(id: 202, user: .init(username: "u2", nickname: "假想市民"), rate: 9, comment: "无头像兜底", updatedAt: 1700000000)
        XCTAssertNil(SharedCommentAvatarView.resolvedURL(for: withoutAvatar, in: model))

        let host = UIHostingController(
            rootView: HStack(spacing: 8) {
                SharedCommentAvatarView(comment: withAvatar, avatarURL: resolvedURL, size: 22)
                SharedCommentAvatarView(comment: withoutAvatar, avatarURL: nil, size: 26)
            }
            .padding()
        )
        host.view.frame = CGRect(x: 0, y: 0, width: 120, height: 60)
        host.view.layoutIfNeeded()
        let renderer = UIGraphicsImageRenderer(size: host.view.bounds.size)
        let image = renderer.image { ctx in
            host.view.layer.render(in: ctx.cgContext)
        }
        XCTAssertFalse(try XCTUnwrap(image.pngData()).isEmpty)
    }

    @MainActor
    func testIOSCommentsSheetAutoLoadTriggerAndLightDarkRendering() async throws {
        // 1. Auto-load threshold logic: triggers within last 4 rows only when hasMore && !isLoading && !hasError
        XCTAssertFalse(IOSDetailCommentsSheet.shouldTriggerAutoLoad(index: 15, count: 20, hasMore: true, isLoading: false, hasError: false))
        XCTAssertTrue(IOSDetailCommentsSheet.shouldTriggerAutoLoad(index: 16, count: 20, hasMore: true, isLoading: false, hasError: false))
        XCTAssertTrue(IOSDetailCommentsSheet.shouldTriggerAutoLoad(index: 19, count: 20, hasMore: true, isLoading: false, hasError: false))
        XCTAssertFalse(IOSDetailCommentsSheet.shouldTriggerAutoLoad(index: 19, count: 20, hasMore: false, isLoading: false, hasError: false))
        XCTAssertFalse(IOSDetailCommentsSheet.shouldTriggerAutoLoad(index: 19, count: 20, hasMore: true, isLoading: true, hasError: false))
        XCTAssertFalse(IOSDetailCommentsSheet.shouldTriggerAutoLoad(index: 19, count: 20, hasMore: true, isLoading: false, hasError: true))
        XCTAssertFalse(IOSDetailCommentsSheet.shouldTriggerAutoLoad(index: 0, count: 0, hasMore: true, isLoading: false, hasError: false))

        // 2. Render IOSDetailCommentsSheet in Light (all loaded) & Dark (loading more) at 402x874
        let suiteName = "com.doki.ios.comments-autoload.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        let subject = try XCTUnwrap(model.library.subjects.first)
        var feed = CatalogCommentFeed()
        let pageJSON = #"{"total":3,"data":[{"id":1,"user":{"username":"u1","nickname":"不士"},"rate":7,"comment":"丸户史明对女角色的刻画水平一如既往的强","updatedAt":1700000000},{"id":2,"user":{"username":"u2","nickname":"假想市民"},"rate":9,"comment":"重看一遍，更觉得惠这个角色是具有不可替代性的","updatedAt":1700000001},{"id":3,"user":{"username":"u3","nickname":"知足常乐"},"rate":8,"comment":"收尾非常稳健，观感舒适。","updatedAt":1700000002}]}"#
        let page = try JSONDecoder().decode(CatalogCommentPage.self, from: Data(pageJSON.utf8))
        feed.accept(page, at: 0)
        model.commentSources[subject.id] = model.catalogReadIdentity
        model.subjectComments[subject.id] = feed

        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let size = CGSize(width: 402, height: 874)

        for (scheme, loadingMore, name) in [
            (ColorScheme.light, false, "ios-comments-autoload-end-light"),
            (ColorScheme.dark, true, "ios-comments-autoload-loading-dark")
        ] {
            if loadingMore {
                model.loadingComments.insert(subject.id)
            } else {
                model.loadingComments.remove(subject.id)
            }
            let host = UIHostingController(
                rootView: IOSDetailCommentsSheet(model: model, subject: subject)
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
            try await Task.sleep(for: .milliseconds(250))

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
    func testIOSPlaybackHistoryMergesBySubjectAndRendersLightDark() async throws {
        let suiteName = "com.doki.ios.history-merge.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        model.progress = ProgressBook()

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

        XCTAssertEqual(model.playbackHistoryItems.count, 4)
        XCTAssertEqual(model.playbackHistoryGroups.count, 2)
        XCTAssertEqual(model.profileLocalHistoryCount, 2)

        let size = CGSize(width: 402, height: 874)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let renders: [(String, ColorScheme)] = [
            ("ios-history-merged-light", .light),
            ("ios-history-merged-dark", .dark),
        ]
        for (name, scheme) in renders {
            let host = UIHostingController(
                rootView: NavigationStack {
                    SharedPlaybackHistoryView(model: model)
                }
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
            try await Task.sleep(for: .milliseconds(260))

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
    func testIOSDetailStudiosAndStudioProfileLightDarkRendering() async throws {
        let suiteName = "com.doki.ios.studio-profile.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        model.installDiscoveryFixtures()
        model.installDiscoveryCurationFixtures()

        let kyoaniURL = try XCTUnwrap(URL(string: "https://lain.bgm.tv/r/400/pic/crt/l/ios-studio-kyoani-test.jpg"))
        let lantisURL = try XCTUnwrap(URL(string: "https://lain.bgm.tv/r/400/pic/crt/l/ios-studio-lantis-test.jpg"))
        let badgeURL = try XCTUnwrap(URL(string: "https://lain.bgm.tv/r/400/pic/crt/l/ios-studio-badge-test.jpg"))
        let tinyURL = try XCTUnwrap(URL(string: "https://lain.bgm.tv/r/400/pic/crt/l/ios-studio-tiny-test.jpg"))
        let curatedKyoaniURL = try XCTUnwrap(CuratedStudioLogo.url(for: "kyoani"))
        let heroURL = BangumiImageRendition.url(kyoaniURL, width: .hero)

        func makeLogoImage(width: Int, height: Int, draw: (CGContext) -> Void) throws -> UIImage {
            let ctx = try XCTUnwrap(CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            draw(ctx)
            return UIImage(cgImage: try XCTUnwrap(ctx.makeImage()))
        }

        let kyoImg = try makeLogoImage(width: 160, height: 160) { ctx in
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
            ctx.setFillColor(red: 0.93, green: 0.30, blue: 0.04, alpha: 1)
            ctx.fillEllipse(in: CGRect(x: 34, y: 34, width: 92, height: 92))
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fillEllipse(in: CGRect(x: 68, y: 68, width: 24, height: 24))
        }
        let lantisImg = try makeLogoImage(width: 240, height: 120) { ctx in
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 120))
            ctx.setFillColor(red: 0.92, green: 0.08, blue: 0.08, alpha: 1)
            ctx.fillEllipse(in: CGRect(x: 20, y: 34, width: 52, height: 52))
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 40, y: 52, width: 12, height: 16))
            ctx.setFillColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1)
            ctx.fill(CGRect(x: 92, y: 42, width: 34, height: 36))
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 103, y: 53, width: 12, height: 14))
            ctx.setFillColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1)
            ctx.fill(CGRect(x: 140, y: 42, width: 76, height: 14))
            ctx.fill(CGRect(x: 140, y: 64, width: 76, height: 14))
        }
        let badgeImg = try makeLogoImage(width: 120, height: 120) { ctx in
            ctx.setFillColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 24, y: 46, width: 72, height: 28))
        }
        let tinyImg = try makeLogoImage(width: 127, height: 30) { ctx in
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 127, height: 30))
            ctx.setFillColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1)
            // Gapped bars keep this a wordmark rather than a solid dark badge,
            // so dark processing lifts it to off-white like a real logo.
            for x in [8, 48, 88] {
                ctx.fill(CGRect(x: x, y: 8, width: 20, height: 14))
            }
        }

        // Unique URL whose raw bitmap is seeded but whose processed-logo cache
        // stays cold, so the detail card must run its async .task to produce it.
        let asyncLogoURL = try XCTUnwrap(URL(string: "https://lain.bgm.tv/r/600/pic/crt/l/ios-detail-async-logo-test.jpg"))
        let asyncLogoImg = try makeLogoImage(width: 480, height: 120) { ctx in
            ctx.setFillColor(red: 0.93, green: 0.30, blue: 0.04, alpha: 1)
            ctx.fill(CGRect(x: 40, y: 30, width: 400, height: 60))
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 190, y: 45, width: 100, height: 30))
        }
        DokiStudioLogoView.seedRawCache(asyncLogoImg, for: asyncLogoURL, pixelLimit: 480)

        let cardAssets: [(UIImage, URL)] = [
            (kyoImg, kyoaniURL), (lantisImg, lantisURL), (badgeImg, badgeURL), (tinyImg, tinyURL)
        ]
        for (img, rawURL) in cardAssets {
            let routed = model.bangumiRoutePolicy.imageURL(rawURL.absoluteString) ?? rawURL
            for targetURL in Set([rawURL, routed]) {
                let finalURL = BangumiImageRendition.url(targetURL, width: .card)
                _ = StudioLogoProcessor.process(
                    img,
                    cacheKey: DokiStudioLogoView.cacheKey(for: finalURL, limit: 480, darkSurface: false),
                    darkSurface: false,
                    maxDimension: 480
                )
                _ = StudioLogoProcessor.process(
                    img,
                    cacheKey: DokiStudioLogoView.cacheKey(for: finalURL, limit: 480, darkSurface: true),
                    darkSurface: true,
                    maxDimension: 480
                )
            }
        }
        for dark in [false, true] {
            _ = StudioLogoProcessor.process(
                kyoImg,
                cacheKey: DokiStudioLogoView.cacheKey(for: heroURL, limit: 800, darkSurface: dark),
                darkSurface: dark,
                maxDimension: 800
            )
            _ = StudioLogoProcessor.process(
                kyoImg,
                cacheKey: DokiStudioLogoView.cacheKey(for: curatedKyoaniURL, limit: 480, darkSurface: dark),
                darkSurface: dark,
                maxDimension: 480
            )
            _ = StudioLogoProcessor.process(
                kyoImg,
                cacheKey: DokiStudioLogoView.cacheKey(for: curatedKyoaniURL, limit: 800, darkSurface: dark),
                darkSurface: dark,
                maxDimension: 800
            )
        }

        let subject = try XCTUnwrap(model.library.subjects.first)
        model.staffCredits[subject.id] = [
            CatalogCredit(id: 2481, name: "京都アニメーション", type: 2, relation: "动画制作", images: .init(large: kyoaniURL.absoluteString)),
            CatalogCredit(id: 645, name: "ランティス", type: 2, relation: "製作", images: .init(large: lantisURL.absoluteString)),
            CatalogCredit(id: 985, name: "THE BADGE", type: 2, relation: "製作", images: .init(large: badgeURL.absoluteString)),
            CatalogCredit(id: 9999, name: "TINY TEST", type: 2, relation: "製作", images: .init(large: tinyURL.absoluteString)),
            CatalogCredit(id: 1001, name: "山田尚子", type: 1, relation: "监督")
        ]
        let studios = model.subjectStudios(for: subject.id)
        XCTAssertEqual(studios.count, 4)
        XCTAssertEqual(studios.first?.curatedStudioID, "kyoani")
        XCTAssertEqual(model.subjectPersonalStaff(for: subject.id).map(\.name), ["山田尚子"])

        let size = CGSize(width: 402, height: 874)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let renders: [(String, ColorScheme, CGSize, AnyView)] = [
            (
                "ios-studio-profile-light",
                .light,
                size,
                AnyView(NavigationStack { IOSStudioProfileView(model: model, target: .curated("kyoani")) })
            ),
            (
                "ios-studio-profile-dark",
                .dark,
                size,
                AnyView(NavigationStack { IOSStudioProfileView(model: model, target: .curated("kyoani")) })
            ),
            (
                "ios-detail-studio-shelf-dark",
                .dark,
                CGSize(width: 402, height: 420),
                AnyView(
                    NavigationStack {
                        VStack(alignment: .leading, spacing: 20) {
                            // Hero floating cutout logo preview (dark mode, no extra box inside hero card)
                            VStack(alignment: .leading, spacing: 12) {
                                DokiStudioLogoView(
                                    remoteURLs: [heroURL],
                                    pixelLimit: 800,
                                    maxLogoSize: CGSize(width: 200, height: 62),
                                    maxUpscale: 1.5
                                )
                                .shadow(color: .black.opacity(0.28), radius: 10, y: 2)
                                Text("京都动画")
                                    .font(.title3.weight(.bold))
                            }
                            .padding(18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                LinearGradient(
                                    colors: [Color(dokiHex: "3B82F6").opacity(0.24), IOSPalette.surface(for: .dark).opacity(0.88)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                            )
                            .padding(.horizontal, 16)

                            // Detail studio shelf (dark mode)
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("出品与制作方").font(.system(size: 19, weight: .semibold))
                                    Text("\(studios.count)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 20)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 12) {
                                        ForEach(studios) { studio in
                                            IOSDetailStudioCard(
                                                studio: studio,
                                                route: model.studioRoute(for: studio),
                                                fallbackAccentHex: subject.accentHex
                                            )
                                        }
                                    }
                                    .padding(.horizontal, 20)
                                }
                            }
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
                "ios-detail-studio-shelf-light",
                .light,
                CGSize(width: 402, height: 220),
                AnyView(
                    NavigationStack {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("出品与制作方").font(.system(size: 19, weight: .semibold))
                                Text("\(studios.count)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 20)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(studios) { studio in
                                        IOSDetailStudioCard(
                                            studio: studio,
                                            route: model.studioRoute(for: studio),
                                            fallbackAccentHex: subject.accentHex
                                        )
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        }
                        .padding(.vertical, 20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(Color(dokiHex: "E6D8D5"))
                    }
                )
            ),
            (
                "ios-studio-tiny-logo",
                .dark,
                CGSize(width: 260, height: 180),
                AnyView(
                    VStack(spacing: 10) {
                        DokiStudioLogoView(
                            remoteURLs: [BangumiImageRendition.url(tinyURL, width: .card)],
                            pixelLimit: 480,
                            maxLogoSize: CGSize(width: 118, height: 46),
                            maxUpscale: 1.5
                        ) {
                            Text("TINY TEST")
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.white)
                        }
                        Text("TINY TEST · text fallback (no monogram)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(dokiHex: "2B2B1F"))
                )
            ),
            (
                "ios-detail-studio-card-async-logo-dark",
                .dark,
                CGSize(width: 200, height: 144),
                AnyView(
                    NavigationStack {
                        IOSDetailStudioCard(
                            studio: SubjectStudioEntry(
                                id: "person-async-logo",
                                personID: 645,
                                curatedStudioID: nil,
                                name: "Aniplex",
                                displayName: "异步厂牌",
                                role: .producer,
                                roleLabel: "出品 / 製作",
                                imageURL: asyncLogoURL
                            ),
                            route: nil,
                            fallbackAccentHex: subject.accentHex
                        )
                        .padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(dokiHex: "2B2B1F"))
                    }
                )
            ),
            (
                "ios-detail-studio-cards-aligned-dark",
                .dark,
                CGSize(width: 380, height: 144),
                AnyView(
                    NavigationStack {
                        HStack(spacing: 12) {
                            IOSDetailStudioCard(
                                studio: studios[0],
                                route: nil,
                                fallbackAccentHex: subject.accentHex
                            )
                            IOSDetailStudioCard(
                                studio: SubjectStudioEntry(
                                    id: "person-no-logo",
                                    personID: 99998,
                                    curatedStudioID: nil,
                                    name: "无图厂牌",
                                    displayName: "无图厂牌",
                                    role: .producer,
                                    roleLabel: "出品 / 製作",
                                    imageURL: nil
                                ),
                                route: nil,
                                fallbackAccentHex: subject.accentHex
                            )
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(dokiHex: "2B2B1F"))
                    }
                )
            )
        ]
        for (name, scheme, renderSize, rootView) in renders {
            let host = UIHostingController(
                rootView: rootView
                    .environment(\.colorScheme, scheme)
            )
            host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(origin: .zero, size: renderSize))
            window.frame = CGRect(origin: .zero, size: renderSize)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }

            host.view.frame = CGRect(origin: .zero, size: renderSize)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(320))

            let renderer = UIGraphicsImageRenderer(size: renderSize)
            let uiImage = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: renderSize), afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(uiImage.pngData())
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        let asyncProcessedKey = DokiStudioLogoView.cacheKey(for: asyncLogoURL, limit: 480, darkSurface: true)
        XCTAssertNotNil(
            StudioLogoProcessor.cachedProcessed(forKey: asyncProcessedKey),
            "Detail studio card must run its async .task and display the logo when only raw cache is warm"
        )
    }

    @MainActor
    func testIOSRelatedRailReservesFullYearLineForLongTitles() async throws {
        let suiteName = "com.doki.ios.related-rail.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true

        func makeSubject(_ bgmID: Int, _ title: String, _ year: Int) throws -> Subject {
            let payload = """
            {"id": \(bgmID), "type": 2, "name": "\(title)", "name_cn": "\(title)", "date": "\(year)-01-01", "platform": "TV", "eps": 12}
            """
            return try JSONDecoder()
                .decode(CatalogSubject.self, from: Data(payload.utf8))
                .subject()
        }

        let subjects = [
            try makeSubject(910001, "为美好的世界献上祝福！", 2017),
            try makeSubject(910002, "为美好的世界献上祝福！2", 2019),
            try makeSubject(910003, "电影 为美好的世界献上祝福！红传说", 2019),
            try makeSubject(910004, "为美好的世界献上祝福！3", 2024)
        ]
        XCTAssertEqual(subjects.map(\.year), [2017, 2019, 2019, 2024])

        final class HeightRecorder {
            var height: CGFloat = 0
        }
        struct HeightProbe: View {
            let recorder: HeightRecorder
            let content: AnyView

            var body: some View {
                content.onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    recorder.height = height
                }
            }
        }

        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        func measuredHeight(_ card: IOSCleanPosterCard) async throws -> CGFloat {
            let recorder = HeightRecorder()
            let host = UIHostingController(
                rootView: HeightProbe(recorder: recorder, content: AnyView(card))
                    .frame(width: 114, alignment: .topLeading)
            )
            let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 1_000))
            window.frame = CGRect(x: 0, y: 0, width: 200, height: 1_000)
            window.overrideUserInterfaceStyle = .dark
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }

            host.view.frame = window.frame
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(180))
            return recorder.height
        }

        let longTitleSubject = subjects[2]
        let shortTitleSubject = try makeSubject(910005, "短标题", 2024)
        let longTitleHeight = try await measuredHeight(
            IOSCleanPosterCard(
                subject: longTitleSubject,
                width: 114,
                height: 171,
                subtitle: "2019",
                reservesTitleHeight: true
            )
        )
        let shortTitleHeight = try await measuredHeight(
            IOSCleanPosterCard(
                subject: shortTitleSubject,
                width: 114,
                height: 171,
                subtitle: "2024",
                reservesTitleHeight: true
            )
        )
        XCTAssertEqual(longTitleHeight, shortTitleHeight, accuracy: 1,
                       "reserved title space must keep long and short cards the same height")
        XCTAssertGreaterThanOrEqual(longTitleHeight, 226,
                                    "rail card must fit poster, two title lines and the year line")

        let renderSize = CGSize(width: 402, height: 340)
        let renders: [(String, ColorScheme)] = [
            ("ios-related-rail-long-years-light", .light),
            ("ios-related-rail-long-years-dark", .dark)
        ]
        for (name, scheme) in renders {
            let host = UIHostingController(
                rootView: NavigationStack {
                    IOSRelatedSubjectsRail(
                        title: "系列关联",
                        subjects: subjects,
                        identifier: "detail-series-shelf",
                        model: model
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 12)
                    .background(IOSPalette.background(for: scheme, pureBlack: false))
                }
                .environment(\.colorScheme, scheme)
            )
            host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(origin: .zero, size: renderSize))
            window.frame = CGRect(origin: .zero, size: renderSize)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }

            host.view.frame = CGRect(origin: .zero, size: renderSize)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(260))

            let renderer = UIGraphicsImageRenderer(size: renderSize)
            let uiImage = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: renderSize), afterScreenUpdates: true)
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
    func testIOSRelatedRailPreservesYearUnderDynamicTypeAndMixedYears() async throws {
        let suiteName = "com.doki.ios.related-rail-dyntype.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true

        func makeSubject(_ bgmID: Int, _ title: String, _ year: Int) throws -> Subject {
            let dateField = year > 0 ? "\"date\": \"\(year)-01-01\"," : ""
            let payload = """
            {"id": \(bgmID), "type": 2, "name": "\(title)", "name_cn": "\(title)", \(dateField) "platform": "TV", "eps": 12}
            """
            return try JSONDecoder()
                .decode(CatalogSubject.self, from: Data(payload.utf8))
                .subject()
        }

        // First card has no year (like Bangumi recs before fallback) while later cards have long titles + years.
        let mixedSubjects = [
            try makeSubject(920001, "ReLIFE", 0),
            try makeSubject(920002, "辉夜大小姐想让我告白～天才们的恋爱头脑战～", 2022),
            try makeSubject(920003, "四月是你的谎言", 2014),
            try makeSubject(920004, "电影 为美好的世界献上祝福！红传说", 2019)
        ]

        final class Box {
            var noYearCardHeight: CGFloat = 0
            var cardHeight: CGFloat = 0
            var railHeight: CGFloat = 0
        }

        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        for typeSize in [DynamicTypeSize.xSmall, .large, .xxxLarge] {
            let box = Box()
            let probeView = VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    IOSCleanPosterCard(
                        subject: mixedSubjects[0],
                        width: 114,
                        height: 171,
                        subtitle: nil,
                        reservesTitleHeight: true,
                        reservesSubtitleHeight: true
                    )
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { box.noYearCardHeight = $0 }

                    IOSCleanPosterCard(
                        subject: mixedSubjects[1],
                        width: 114,
                        height: 171,
                        subtitle: "2022",
                        reservesTitleHeight: true,
                        reservesSubtitleHeight: true
                    )
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { box.cardHeight = $0 }
                }

                IOSRelatedSubjectsRail(
                    title: "同类推荐",
                    subjects: mixedSubjects,
                    identifier: "detail-recommendations-shelf",
                    model: model
                )
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { box.railHeight = $0 }
            }
            .environment(\.dynamicTypeSize, typeSize)

            let renderSize = CGSize(width: 402, height: 660)
            let host = UIHostingController(rootView: NavigationStack {
                probeView
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 12)
                    .background(IOSPalette.background(for: .dark, pureBlack: false))
            }.environment(\.colorScheme, .dark))
            host.overrideUserInterfaceStyle = .dark
            let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(origin: .zero, size: renderSize))
            window.frame = CGRect(origin: .zero, size: renderSize)
            window.overrideUserInterfaceStyle = .dark
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }

            host.view.frame = CGRect(origin: .zero, size: renderSize)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(240))

            XCTAssertEqual(box.noYearCardHeight, box.cardHeight, accuracy: 1,
                           "no-year card with reservesSubtitleHeight must match year card at \(typeSize)")
            XCTAssertGreaterThanOrEqual(box.cardHeight, 218, "card height must stay unclipped at \(typeSize)")
            XCTAssertGreaterThanOrEqual(
                box.railHeight,
                box.cardHeight + 34,
                "rail must reserve full card height + heading without clipping at \(typeSize)"
            )

            if typeSize == .xSmall || typeSize == .large {
                let renderer = UIGraphicsImageRenderer(size: renderSize)
                let uiImage = renderer.image { _ in
                    window.drawHierarchy(in: CGRect(origin: .zero, size: renderSize), afterScreenUpdates: true)
                }
                let data = try XCTUnwrap(uiImage.pngData())
                let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
                attachment.name = "ios-related-rail-mixed-\(typeSize)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    @MainActor
    func testIOSDetailPosterKeyPrefersTextlessDetailPortrait() throws {
        var subject = try XCTUnwrap(AppModel().library.subjects.first)
        let detail = URL(string: "https://image.tmdb.org/t/p/w1280/detail-textless.jpg")!
        let key = IOSHeroPosterKey(subject, detailPortrait: detail)
        XCTAssertEqual(key.portrait, detail)
        XCTAssertEqual(key.original, subject.preferredHeroPosterURL)
        XCTAssertEqual(IOSHeroPosterKey(subject).portrait, subject.heroPortraitURL)

        subject.detailPortraitURL = detail
        XCTAssertEqual(IOSHeroPosterKey(subject).portrait, detail)
    }

    @MainActor
    func testIOSDetailStillsRailAndViewerLightDarkRendering() async throws {
        let suiteName = "com.doki.ios.stills.\(UUID().uuidString)"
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

        let size = CGSize(width: 402, height: 874)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let renders: [(String, ColorScheme, CGSize, AnyView)] = [
            (
                "ios-detail-stills-rail-light",
                .light,
                CGSize(width: 402, height: 280),
                AnyView(
                    VStack(alignment: .leading, spacing: 16) {
                        IOSSubjectStillsRail(model: model, subjectID: subject.id) { _ in }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 16)
                    .background(IOSPalette.background(for: .light, pureBlack: false))
                )
            ),
            (
                "ios-detail-stills-rail-dark",
                .dark,
                CGSize(width: 402, height: 280),
                AnyView(
                    VStack(alignment: .leading, spacing: 16) {
                        IOSSubjectStillsRail(model: model, subjectID: subject.id) { _ in }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 16)
                    .background(IOSPalette.background(for: .dark, pureBlack: false))
                )
            ),
            (
                "ios-detail-stills-viewer-dark",
                .dark,
                size,
                AnyView(
                    IOSSubjectStillViewer(
                        model: model,
                        selection: SubjectStillViewerSelection(subjectID: subject.id, index: 0)
                    )
                )
            )
        ]

        for (name, scheme, renderSize, content) in renders {
            let host = UIHostingController(rootView: content.environment(\.colorScheme, scheme))
            host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            let window: UIWindow
            if let windowScene {
                window = UIWindow(windowScene: windowScene)
            } else {
                window = UIWindow(frame: CGRect(origin: .zero, size: renderSize))
            }
            window.frame = CGRect(origin: .zero, size: renderSize)
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.frame = CGRect(origin: .zero, size: renderSize)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(300))

            let renderer = UIGraphicsImageRenderer(size: renderSize)
            let image = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: renderSize), afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(image.pngData())
            XCTAssertFalse(data.isEmpty)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testDetailCreditsRatingChartAndVoiceActorsHorizontalStrip() async throws {
        // 1. Short-edge-preserving decode ceiling keeps tall 1:3 standing character art sharp.
        XCTAssertEqual(
            DokiArtworkView.effectiveMaxPixelSize(width: 246, height: 776, pixelLimit: 400, minimumShortEdge: 280),
            776
        )
        XCTAssertEqual(
            DokiArtworkView.effectiveMaxPixelSize(width: 465, height: 837, pixelLimit: 400, minimumShortEdge: 280),
            504
        )
        XCTAssertEqual(
            DokiArtworkView.effectiveMaxPixelSize(width: 400, height: 2400, pixelLimit: 400, minimumShortEdge: 280),
            1600
        )

        let suiteName = "com.doki.ios.detail-credits-ui.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        model.installDiscoveryFixtures()
        model.installDiscoveryCurationFixtures()

        let base = try XCTUnwrap(model.library.subjects.first)
        var ratedSubject = base
        ratedSubject.statistics = SubjectStatistics(
            rank: 184,
            ratingCount: 35842,
            distribution: [
                "10": 6200, "9": 11500, "8": 20200, "7": 9800,
                "6": 2600, "5": 540, "4": 180, "3": 90, "2": 60, "1": 80
            ],
            watching: 375,
            wish: 3200,
            collected: 41200
        )

        let rawStaff: [CatalogCredit] = [
            CatalogCredit(id: 901, name: "补间动画A", type: 1, relation: "补间动画"),
            CatalogCredit(id: 902, name: "阪井利早", type: 1, relation: "制片人"),
            CatalogCredit(id: 903, name: "門脇未来", type: 1, relation: "人物设定"),
            CatalogCredit(id: 904, name: "武本康弘", type: 1, relation: "OP・ED 分镜 / 分镜 / 导演"),
            CatalogCredit(id: 905, name: "クール教信者", type: 1, relation: "原作")
        ]
        model.staffCredits[ratedSubject.id] = rawStaff
        let rankedStaff = model.subjectPersonalStaff(for: ratedSubject.id)
        XCTAssertEqual(rankedStaff.map(\.name), ["武本康弘", "クール教信者", "門脇未来", "阪井利早", "补间动画A"])
        XCTAssertEqual(rankedStaff.first?.relation, "导演 / 分镜 / OP・ED 分镜")

        let seededCharacter = CreditDetailModel()
        seededCharacter.detail = CatalogPersonDetail(
            id: 66900,
            name: "白銀御行",
            summary: "本作的另一个主角。秀知院学园高中部2年B班的男学生，担任学生会的会长。"
        )
        seededCharacter.hasCastMetadata = true
        seededCharacter.voiceActors = [
            CharacterCastEntry(id: 12483, name: "古川慎", animeCount: 7, gameCount: 2),
            CharacterCastEntry(id: 10869, name: "大地葉", animeCount: 2)
        ]
        seededCharacter.liveActionActors = [
            CharacterCastEntry(id: 34187, name: "平野紫耀", liveActionCount: 3)
        ]
        seededCharacter.actors = [
            CatalogCredit(id: 12483, name: "古川慎"),
            CatalogCredit(id: 10869, name: "大地葉"),
            CatalogCredit(id: 34187, name: "平野紫耀")
        ]
        seededCharacter.works = Array(model.library.subjects.prefix(2))

        let size = CGSize(width: 402, height: 874)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let detailView = IOSSubjectDetailView(model: model, subjectID: ratedSubject.id)
        let renders: [(String, ColorScheme, AnyView)] = [
            (
                "ios-detail-credits-and-rating-light",
                .light,
                AnyView(NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            detailView.creditRail(rankedStaff, character: false, accentHex: "4B89DC")
                            detailView.infoAndScoreSection(
                                ratedSubject,
                                studios: [SubjectStudioEntry(
                                    id: "comix",
                                    personID: nil,
                                    curatedStudioID: nil,
                                    name: "CoMix Wave Films",
                                    displayName: "CoMix Wave",
                                    role: .animationProduction,
                                    roleLabel: "动画制作",
                                    imageURL: nil,
                                    tagline: nil,
                                    accentHex: nil
                                )],
                                characters: [],
                                staff: rankedStaff
                            )
                        }
                        .padding(.vertical, 20)
                    }
                    .background(IOSPalette.background(for: .light, pureBlack: false))
                })
            ),
            (
                "ios-detail-credits-and-rating-dark",
                .dark,
                AnyView(NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            detailView.creditRail(rankedStaff, character: false, accentHex: "4B89DC")
                            detailView.infoAndScoreSection(
                                ratedSubject,
                                studios: [SubjectStudioEntry(
                                    id: "comix",
                                    personID: nil,
                                    curatedStudioID: nil,
                                    name: "CoMix Wave Films",
                                    displayName: "CoMix Wave",
                                    role: .animationProduction,
                                    roleLabel: "动画制作",
                                    imageURL: nil,
                                    tagline: nil,
                                    accentHex: nil
                                )],
                                characters: [],
                                staff: rankedStaff
                            )
                        }
                        .padding(.vertical, 20)
                    }
                    .background(IOSPalette.background(for: .dark, pureBlack: false))
                })
            ),
            (
                "ios-credit-voice-actors-light",
                .light,
                AnyView(NavigationStack {
                    IOSCreditDetailView(
                        model: model,
                        creditID: 19081,
                        character: true,
                        seededData: seededCharacter
                    )
                })
            ),
            (
                "ios-credit-voice-actors-dark",
                .dark,
                AnyView(NavigationStack {
                    IOSCreditDetailView(
                        model: model,
                        creditID: 19081,
                        character: true,
                        seededData: seededCharacter
                    )
                })
            )
        ]

        for (name, scheme, content) in renders {
            let host = UIHostingController(
                rootView: content.environment(\.colorScheme, scheme)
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
            try await Task.sleep(for: .milliseconds(250))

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
    func testCreditDetailEditorialPersonAndCharacterRender() async throws {
        let suiteName = "com.doki.ios.credit.editorial.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true

        let pool = model.library.subjects
        XCTAssertGreaterThanOrEqual(pool.count, 4)

        let seededPerson = CreditDetailModel()
        seededPerson.detail = CatalogPersonDetail(
            id: 2064,
            name: "新海誠",
            summary: "新海诚（Makoto Shinkai，1973年2月9日—），日本动画作家和电影导演，长野县南佐久郡小海町出身，现居东京。代表作品有《秒速5厘米》《言叶之庭》《你的名字。》《天气之子》《铃芽之旅》等。",
            career: ["director", "writer", "producer"],
            infobox: [
                CatalogPersonInfoBox(key: "生日", value: .string("1973年2月9日")),
                CatalogPersonInfoBox(key: "出身", value: .string("长野县")),
                CatalogPersonInfoBox(key: "所属", value: .string("CoMix Wave Films"))
            ]
        )
        let customDates = ["2025-10-12", "2022-11-11", "2022-03-04", "2019-07-19", "2016-08-26", "2013-05-31"]
        let customRoles: [[String]] = [
            ["导演", "原作", "脚本"],
            ["导演", "原作", "脚本"],
            ["分镜", "演出"],
            ["导演", "原作"],
            ["导演", "脚本"],
            ["导演", "原作"]
        ]
        var personWorks: [Subject] = []
        for idx in 0..<6 {
            let base = pool[idx % pool.count]
            let sid = "demo-shinkai-\(idx + 1)"
            let s = Subject(
                id: sid,
                bgmSubjectId: 90000 + idx,
                title: ["铃芽之旅", "天气之子", "你的名字。", "言叶之庭", "秒速5厘米", "星之声"][idx],
                originalTitle: base.originalTitle,
                tagline: base.tagline,
                synopsis: base.synopsis,
                year: Int(customDates[idx].prefix(4)) ?? 2022,
                season: "剧场版",
                genres: ["奇幻", "恋爱"],
                posterAsset: base.posterAsset,
                backdropAsset: base.backdropAsset,
                accentHex: "#4A78C2",
                rating: [7.8, 7.5, 8.4, 7.7, 8.0, 7.4][idx],
                totalEpisodes: 1,
                weekday: 0,
                broadcastTime: "",
                followState: idx < 2 ? .completed : (idx == 2 ? .watching : .planned),
                updateState: .available,
                isSeasonPick: false,
                airDate: customDates[idx]
            )
            personWorks.append(s)
            seededPerson.rolesBySubjectID[sid] = customRoles[idx]
            if idx < 2 {
                model.followOverrides[sid] = .completed
            } else if idx == 2 {
                model.followOverrides[sid] = .watching
            }
        }
        seededPerson.works = personWorks

        let entries = seededPerson.timelineEntries(model: model)
        XCTAssertEqual(entries.count, 6)
        XCTAssertTrue(entries[0].showYearLabel)
        XCTAssertTrue(entries[1].showYearLabel)
        XCTAssertFalse(entries[2].showYearLabel, "Same-year consecutive work should collapse duplicate year heading")
        XCTAssertEqual(entries[0].roleSummary, "导演 · 原作 · 脚本")

        // Verify seamless opposite-column vertical drift math & bounds.
        let tileH: CGFloat = 210
        let gap: CGFloat = 11
        let pitch = tileH + gap
        let cycle = pitch * CGFloat(DokiCreditCollageMotion.tilesPerCycle)
        XCTAssertLessThan(DokiCreditCollageMotion.columnSpeed(column: 0, style: .fullBleedCentered), 0)
        XCTAssertGreaterThan(DokiCreditCollageMotion.columnSpeed(column: 1, style: .fullBleedCentered), 0)
        for t in stride(from: 0.0, through: 120.0, by: 3.5) {
            for col in 0..<3 {
                let y = DokiCreditCollageMotion.columnOffset(
                    elapsed: t,
                    column: col,
                    style: .fullBleedCentered,
                    tileHeight: tileH,
                    spacing: gap
                )
                XCTAssertLessThanOrEqual(y, -pitch + 0.001)
                XCTAssertGreaterThanOrEqual(y, -cycle - pitch - 0.001)
            }
        }

        let seededFewWorkCharacter = CreditDetailModel()
        seededFewWorkCharacter.detail = CatalogPersonDetail(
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
        seededFewWorkCharacter.hasCastMetadata = true
        seededFewWorkCharacter.voiceActors = [
            CharacterCastEntry(id: 24912, name: "富田美憂", animeCount: 1)
        ]
        seededFewWorkCharacter.works = Array(personWorks.prefix(2))
        for work in seededFewWorkCharacter.works {
            seededFewWorkCharacter.rolesBySubjectID[work.id] = ["主角"]
        }

        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let renders: [(String, CGSize, AnyView)] = [
            (
                "ios-credit-person-portrait-cinema",
                CGSize(width: 402, height: 874),
                AnyView(NavigationStack {
                    IOSCreditDetailView(model: model, creditID: 2064, character: false, seededData: seededPerson, overrideViewMode: .timeline)
                })
            ),
            (
                "ios-credit-person-landscape-cinema",
                CGSize(width: 874, height: 402),
                AnyView(NavigationStack {
                    IOSCreditDetailView(model: model, creditID: 2064, character: false, seededData: seededPerson, overrideViewMode: .timeline)
                })
            ),
            (
                "ios-credit-person-reduce-transparency",
                CGSize(width: 402, height: 874),
                AnyView(NavigationStack {
                    IOSCreditDetailView(model: model, creditID: 2064, character: false, seededData: seededPerson, overrideViewMode: .timeline)
                }.environment(\.dokiVisualEffectsLevel, .minimal))
            ),
            (
                "ios-credit-character-wide-stage-portrait",
                CGSize(width: 402, height: 874),
                AnyView(NavigationStack {
                    IOSCreditDetailView(model: model, creditID: 133201, character: true, seededData: seededFewWorkCharacter, overrideViewMode: .timeline)
                })
            ),
            (
                "ios-credit-portrait-viewer",
                CGSize(width: 402, height: 874),
                AnyView(
                    DokiCreditPortraitViewer(
                        title: "陸奥こまろ",
                        roleLabel: "登场角色",
                        remoteURL: nil,
                        themeSubject: seededFewWorkCharacter.works.first
                    )
                )
            )
        ]

        for (name, size, content) in renders {
            let host = UIHostingController(rootView: content)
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
            try await Task.sleep(for: .milliseconds(280))

            let renderer = UIGraphicsImageRenderer(size: size)
            let uiImage = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            let png = try XCTUnwrap(uiImage.pngData())
            XCTAssertFalse(png.isEmpty)
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)

            if name == "ios-credit-person-portrait-cinema" {
                try await Task.sleep(for: .milliseconds(1500))
                let movedImage = renderer.image { _ in
                    window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
                }
                let movedPNG = try XCTUnwrap(movedImage.pngData())
                XCTAssertNotEqual(png, movedPNG, "Tilted poster collage should drift vertically over time when Reduce Motion is off")
                let movedAttachment = XCTAttachment(data: movedPNG, uniformTypeIdentifier: "public.png")
                movedAttachment.name = "ios-credit-person-portrait-cinema-t1"
                movedAttachment.lifetime = .keepAlways
                add(movedAttachment)
            }
        }
    }

    @MainActor
    func testIOSSeriesShelfIncludesSpinOffsChronologicallyWhileSeasonMenuStaysMainline() throws {
        let suiteName = "com.doki.ios.series-relations.\(UUID().uuidString)"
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
        XCTAssertEqual(presentation.menuTitle, "TV")
        XCTAssertEqual(presentation.menuSections.map(\.title), ["正传", "衍生 · OVA · 其他"])
        XCTAssertEqual(presentation.menuSections[1].items.map(\.bgmSubjectId), [162771, 385209])
        XCTAssertEqual(SubjectSeriesPresentation(subject: s2, seasonSeries: seasons, allSeries: full).menuTitle, "第 2 季")
    }

    @MainActor
    func testIOSDetailTwoStageLowerLoadingLightDarkRendering() async throws {
        let suiteName = "com.doki.ios.detail-loading.\(UUID().uuidString)"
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
                case "/v0/subjects/8801":
                    body = #"{"id":8801,"type":2,"name":"Sousou no Frieren","name_cn":"葬送的芙莉莲","summary":"打倒魔王后的冒险物语。","eps":28}"#
                case "/v0/episodes":
                    body = #"{"total":1,"limit":100,"offset":0,"data":[{"id":880101,"sort":1,"ep":1,"name":"冒险的结束","name_cn":"冒险的结束","duration":"00:24:00"}]}"#
                case "/v0/subjects/8801/characters":
                    body = #"[{"id":501,"name":"芙莉莲","type":1,"relation":"主角","actors":[{"id":601,"name":"種崎敦美"}]}]"#
                case "/v0/subjects/8801/persons":
                    body = #"[{"id":701,"name":"MADHOUSE","type":2,"relation":"动画制作"}]"#
                case "/p1/subjects/8801/comments":
                    body = #"{"total":1,"data":[{"id":1,"user":{"username":"u1","nickname":"观众"},"rate":9,"comment":"非常治愈的冒险旅程。","updatedAt":1700000000}]}"#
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
            id: "bgm-8801",
            bgmSubjectId: 8801,
            title: "葬送的芙莉莲",
            originalTitle: "葬送のフリーレン",
            tagline: "",
            synopsis: "打倒魔王后的冒险物语。",
            year: 2023,
            season: "TV",
            genres: ["奇幻", "冒险"],
            posterAsset: "poster-01",
            backdropAsset: "backdrop-01",
            accentHex: "#62A9DC",
            rating: 8.9,
            totalEpisodes: 28,
            weekday: 5,
            broadcastTime: "23:00",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            airDate: "2023-09-29"
        )
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [
            Episode(id: "bgm-ep-880101", bgmEpisodeId: 880101, subjectID: subject.id, number: 1, sort: 1,
                    title: "冒险的结束", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .available)
        ]

        // 1. Before lower sections settle: must show loadingInitial (not fake bottom).
        XCTAssertEqual(model.detailLowerSectionsState(for: subject.id), .loadingInitial)

        // Use 402x1180 so episodes + lower loading indicator / ready sections are both visible below the fold.
        let size = CGSize(width: 402, height: 1180)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first

        func capture(_ name: String, scheme: ColorScheme) throws {
            let host = UIHostingController(
                rootView: NavigationStack {
                    IOSSubjectDetailView(model: model, subjectID: subject.id)
                }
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
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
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

        try capture("ios-detail-lower-loading-dark", scheme: .dark)
        try capture("ios-detail-lower-loading-light", scheme: .light)

        // 2. Complete loading via fast stub and verify ready transition & screenshot.
        await transport.setDelay(0)
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )
        await model.loadDetailPage(subject.id, includeCalendar: false, force: true)
        XCTAssertEqual(model.detailLowerSectionsState(for: subject.id), .ready(isLoadingMore: false))
        try capture("ios-detail-lower-ready-dark", scheme: .dark)
    }

    @MainActor
    func testIOSSubjectDetailTaglineLightDarkRendering() throws {
        let suiteName = "com.doki.ios.tagline.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults)
        model.usesFixtures = true

        let subject = try XCTUnwrap(model.library.subjects.first)
        let size = CGSize(width: 402, height: 874)
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first

        func capture(_ name: String, scheme: ColorScheme) throws {
            let host = UIHostingController(
                rootView: NavigationStack {
                    IOSSubjectDetailView(model: model, subjectID: subject.id)
                }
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
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let renderer = UIGraphicsImageRenderer(size: size)
            let image = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(image.pngData())
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        try capture("ios-detail-no-tagline-dark", scheme: .dark)
        model.tmdbTaglineBySubject[subject.id] = "我该用怎样的速度，才能与你相遇？"
        XCTAssertEqual(model.displayTagline(for: subject), "我该用怎样的速度，才能与你相遇？")
        try capture("ios-detail-tagline-dark", scheme: .dark)
        try capture("ios-detail-tagline-light", scheme: .light)
    }

    @MainActor
    func testIOSSubjectDetailChineseFirstSynopsisOverJapaneseBangumi() throws {
        let suiteName = "com.doki.ios.synopsis.\(UUID().uuidString)"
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
    func testIOSLibraryEmptyStatesRenderLightDark() async throws {
        let suiteName = "com.doki.ios.library-empty.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        model.library.subjects = model.library.subjects.filter { $0.followState == .completed }
        model.progress = ProgressBook()
        model.demoAccountID = 900001
        model.libraryFilter = .today
        XCTAssertTrue(model.libraryEntries().isEmpty)
        XCTAssertEqual(model.libraryEmptyStateSpec().title, "今天没有追番放送")

        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let size = CGSize(width: 402, height: 874)
        for (name, scheme) in [
            ("ios-library-empty-today-light", ColorScheme.light),
            ("ios-library-empty-today-dark", ColorScheme.dark),
        ] {
            let host = UIHostingController(
                rootView: IOSProfileEmptySnapshotHost(model: model)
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
            try await Task.sleep(for: .milliseconds(500))

            let renderer = UIGraphicsImageRenderer(size: size)
            let image = renderer.image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(image.pngData())
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        // Calendar unavailable state when no broadcast schedule is loaded.
        let unavailableSuite = "com.doki.ios.library-empty-unavailable.\(UUID().uuidString)"
        let unavailableDefaults = try XCTUnwrap(UserDefaults(suiteName: unavailableSuite))
        defer { unavailableDefaults.removePersistentDomain(forName: unavailableSuite) }
        let unavailableModel = AppModel(
            defaults: unavailableDefaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        unavailableModel.usesFixtures = false
        let payload = #"{"id":5201,"type":2,"name":"Completed","name_cn":"已看完","platform":"TV"}"#
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(payload.utf8)).subject()
        unavailableModel.catalogSubjects[subject.id] = subject
        unavailableModel.followOverrides[subject.id] = .completed
        unavailableModel.applyFollowOverrides()
        unavailableModel.catalogDays = [:]
        unavailableModel.libraryFilter = .today
        XCTAssertEqual(unavailableModel.libraryEmptyStateSpec().title, "暂时无法确认今日放送")

        let cardSize = CGSize(width: 402, height: 300)
        let cardHost = UIHostingController(
            rootView: ScrollView {
                IOSLibraryEmptyCard(model: unavailableModel)
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                    .padding(.top, 20)
            }
            .background(IOSPalette.background(for: .dark))
            .environment(\.colorScheme, .dark)
        )
        cardHost.overrideUserInterfaceStyle = .dark
        let cardWindow = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(origin: .zero, size: cardSize))
        cardWindow.frame = CGRect(origin: .zero, size: cardSize)
        cardWindow.overrideUserInterfaceStyle = .dark
        cardWindow.rootViewController = cardHost
        cardWindow.makeKeyAndVisible()
        defer { cardWindow.isHidden = true; cardWindow.rootViewController = nil }
        cardHost.view.frame = CGRect(origin: .zero, size: cardSize)
        cardHost.view.setNeedsLayout()
        cardHost.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        let cardRenderer = UIGraphicsImageRenderer(size: cardSize)
        let cardImage = cardRenderer.image { _ in
            cardWindow.drawHierarchy(in: CGRect(origin: .zero, size: cardSize), afterScreenUpdates: true)
        }
        let cardData = try XCTUnwrap(cardImage.pngData())
        let cardAttachment = XCTAttachment(data: cardData, uniformTypeIdentifier: "public.png")
        cardAttachment.name = "ios-library-empty-unavailable-dark"
        cardAttachment.lifetime = .keepAlways
        add(cardAttachment)
    }

    @MainActor
    func testIOSDiscoverChromeAndAIEntryButtonSnapshots() async throws {
        let suite = "com.doki.ios.discover-chrome.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true

        let avatarRenderer = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96))
        let avatarImage = avatarRenderer.image { ctx in
            UIColor(red: 0.98, green: 0.45, blue: 0.60, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: 24, y: 18, width: 48, height: 48)).fill()
            UIBezierPath(roundedRect: CGRect(x: 18, y: 66, width: 60, height: 34), cornerRadius: 16).fill()
        }
        let customAvatarPersona = AIPersona(
            id: "persona-snapshot-avatar",
            name: "平沢唯",
            customAvatarData: avatarImage.jpegData(compressionQuality: 0.85),
            workTitle: "轻音少女",
            isBuiltIn: false
        )

        let windowScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first

        let avatarSuite = "com.doki.ios.discover-chrome-avatar.\(UUID().uuidString)"
        let avatarDefaults = try XCTUnwrap(UserDefaults(suiteName: avatarSuite))
        defer { avatarDefaults.removePersistentDomain(forName: avatarSuite) }

        let avatarModel = AppModel(
            defaults: avatarDefaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        avatarModel.usesFixtures = true
        avatarModel.ai.upsertPersona(customAvatarPersona, activate: true)

        let specs: [(String, UIUserInterfaceStyle, CGSize, AnyView, CGFloat)] = [
            ("ios-ai-btn-discover-default", .light, CGSize(width: 402, height: 874), AnyView(IOSDiscoverSnapshotHost(model: model)), 0),
            ("ios-ai-btn-discover-avatar", .light, CGSize(width: 402, height: 874), AnyView(IOSDiscoverSnapshotHost(model: avatarModel)), 0),
            ("ios-ai-btn-discover-scrolled", .dark, CGSize(width: 402, height: 874), AnyView(IOSDiscoverSnapshotHost(model: model)), 680),
            ("ios-ai-btn-broadcast-default-light", .light, CGSize(width: 402, height: 420), AnyView(IOSBroadcastSnapshotHost(model: model)), 0),
            ("ios-ai-btn-broadcast-avatar-light", .light, CGSize(width: 402, height: 420), AnyView(IOSBroadcastSnapshotHost(model: avatarModel)), 0),
            ("ios-ai-btn-mydoki-avatar-light", .light, CGSize(width: 402, height: 420), AnyView(IOSProfileEmptySnapshotHost(model: avatarModel)), 0),
            ("ios-ai-btn-mydoki-default-dark", .dark, CGSize(width: 402, height: 420), AnyView(IOSProfileEmptySnapshotHost(model: model)), 0),
            ("ios-ai-btn-detail-avatar", .dark, CGSize(width: 402, height: 420), AnyView(NavigationStack { IOSSubjectDetailView(model: avatarModel, subjectID: avatarModel.library.subjects[0].id) }), 0)
        ]

        for (name, style, size, view, scrollY) in specs {
            let host = UIHostingController(rootView: view)
            host.overrideUserInterfaceStyle = style
            let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(origin: .zero, size: size))
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = style
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(350))

            if scrollY > 0, let scrollView = Self.findVerticalScrollView(in: host.view) {
                scrollView.setContentOffset(CGPoint(x: 0, y: scrollY), animated: false)
                scrollView.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(350))
            }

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

    private static func findVerticalScrollView(in root: UIView) -> UIScrollView? {
        if let scroll = root as? UIScrollView, scroll.contentSize.height > scroll.bounds.height + 80 {
            return scroll
        }
        for subview in root.subviews {
            if let found = findVerticalScrollView(in: subview) {
                return found
            }
        }
        return nil
    }
}

private struct IOSDiscoverSnapshotHost: View {
    @Bindable var model: AppModel
    @Namespace private var namespace

    var body: some View {
        NavigationStack {
            IOSDiscoverView(
                model: model,
                zoomNamespace: namespace,
                zoomCoordinator: IOSZoomCoordinator(),
                onOpenAIChat: {}
            )
        }
    }
}

private struct IOSBroadcastSnapshotHost: View {
    @Bindable var model: AppModel
    @Namespace private var namespace

    var body: some View {
        NavigationStack {
            IOSBroadcastView(
                model: model,
                zoomNamespace: namespace,
                zoomCoordinator: IOSZoomCoordinator()
            )
        }
    }
}

private struct IOSProfileEmptySnapshotHost: View {
    @Bindable var model: AppModel
    @Namespace private var namespace

    var body: some View {
        NavigationStack {
            IOSMyDokiView(
                model: model,
                zoomNamespace: namespace,
                zoomCoordinator: IOSZoomCoordinator(),
                onOpenSettings: {}
            )
        }
    }
}
