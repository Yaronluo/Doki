#if os(macOS) && DEBUG
import AppKit
import AVFoundation
import Foundation
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore
import DokiDanmaku

/// Walks the main DokiMac screens on debug launch (`--demo-capture-dir <path>`)
/// using self-hosted buffered `NSWindow` views and `PlaybackScreenshotComposer`
/// composited frames, never capturing the desktop or other user windows.
/// `--demo-capture-offline` skips the network refresh; combine it with
/// `--demo-fixtures` or a warm cache for deterministic screenshots.
@MainActor
enum MacDebugTour {
    private static var hasStarted = false
    private static var retainedWindow: NSWindow?

    static func showDiscoveryTestWindow(model: AppModel) {
        let window = makeBrowseWindow(model: model, title: "Doki · 发现验收")
        retainedWindow = window
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    static func showCreditTestWindow(model: AppModel, creditID: Int) {
        let window = makeBufferedWindow(size: NSSize(width: 1200, height: 780), title: "Doki · 人物验收")
        window.appearance = NSAppearance(named: model.appearanceMode.colorScheme == .dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(
            rootView: MacCreditTestRoot(model: model, creditID: creditID)
                .environment(\.dokiPureBlackDark, model.pureBlackDark)
                .environment(\.dokiVisualEffectsLevel, model.visualEffectsLevel)
                .preferredColorScheme(model.appearanceMode.colorScheme)
                .frame(width: 1200, height: 780)
        )
        retainedWindow = window
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    #if DEBUG
    static func showDetailTestWindow(model: AppModel, subjectID: String) {
        let size = NSSize(width: 1200, height: 780)
        let window = makeBufferedWindow(size: size, title: "Doki · 详情验收")
        window.appearance = NSAppearance(named: model.appearanceMode.colorScheme == .dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(
            rootView: NavigationStack {
                MacSubjectDetailView(model: model, subjectID: subjectID, viewportSize: size)
            }
            .environment(\.dokiPureBlackDark, model.pureBlackDark)
            .environment(\.dokiVisualEffectsLevel, model.visualEffectsLevel)
            .preferredColorScheme(model.appearanceMode.colorScheme)
            .frame(width: size.width, height: size.height)
        )
        retainedWindow = window
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    #endif

    static func startIfRequested(model: AppModel) {
        let args = ProcessInfo.processInfo.arguments
        guard !hasStarted,
              let flagIdx = args.firstIndex(of: "--demo-capture-dir"),
              args.indices.contains(flagIdx + 1) else {
            return
        }
        hasStarted = true
        let dirURL = URL(fileURLWithPath: args[flagIdx + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let probeSubject = ProcessInfo.processInfo.environment["DOKI_PROBE_SUBJECT"]

        // Hard OS-level watchdog guarantees immediate exit even if AppKit run loop stalls.
        let isLiveBench = args.contains("--demo-live-scroll-bench")
        DispatchQueue.global().asyncAfter(deadline: .now() + (isLiveBench ? 95 : (probeSubject == nil && !args.contains("--demo-polish-only") ? 38 : 75))) {
            fputs("[MacDebugTour] watchdog exit\n", stderr)
            fflush(nil)
            _exit(0)
        }

        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)

        Task { @MainActor in
            if isLiveBench {
                await runLiveScrollBenchmark(model: model, dirURL: dirURL)
                _exit(0)
            }
            if args.contains("--demo-integration-settings-only") {
                model.usesFixtures = true
                model.bangumiRouteLatencyMilliseconds = 259
                @MainActor
                func snapSettings(_ name: String, size: NSSize, scheme: ColorScheme, _ view: AnyView) async {
                    let win = NSWindow(
                        contentRect: NSRect(x: 80, y: 80, width: size.width, height: size.height),
                        styleMask: [.titled, .closable, .resizable],
                        backing: .buffered,
                        defer: false
                    )
                    win.isReleasedWhenClosed = false
                    win.title = "服务与凭据"
                    win.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    win.contentView = NSHostingView(
                        rootView: view
                            .environment(\.dokiPureBlackDark, false)
                            .environment(\.dokiVisualEffectsLevel, .standard)
                            .preferredColorScheme(scheme)
                            .frame(width: size.width, height: size.height)
                    )
                    retainedWindow = win
                    win.makeKeyAndOrderFront(nil)
                    try? await Task.sleep(for: .milliseconds(550))
                    captureWindow(win, to: dirURL.appendingPathComponent(name))
                    win.orderOut(nil)
                }

                let collapsedSize = NSSize(width: 620, height: 680)
                let expandedSize = NSSize(width: 620, height: 1120)
                await snapSettings("mac-integration-collapsed-light.png", size: collapsedSize, scheme: .light, AnyView(
                    NavigationStack { SharedIntegrationSettingsView(model: model, initialExpandAdvanced: false) }
                ))
                await snapSettings("mac-integration-collapsed-dark.png", size: collapsedSize, scheme: .dark, AnyView(
                    NavigationStack { SharedIntegrationSettingsView(model: model, initialExpandAdvanced: false) }
                ))
                await snapSettings("mac-integration-expanded-light.png", size: expandedSize, scheme: .light, AnyView(
                    NavigationStack { SharedIntegrationSettingsView(model: model, initialExpandAdvanced: true) }
                ))
                await snapSettings("mac-integration-expanded-dark.png", size: expandedSize, scheme: .dark, AnyView(
                    NavigationStack { SharedIntegrationSettingsView(model: model, initialExpandAdvanced: true) }
                ))
                await snapSettings("mac-sync-settings-light.png", size: NSSize(width: 620, height: 1180), scheme: .light, AnyView(
                    NavigationStack { SharedProgressSyncSettingsView(model: model) }
                ))
                _exit(0)
            }
            if args.contains("--demo-credit-page-live") {
                model.selectedTab = .discover
                model.discoverPath = [.credit(4765, false)]
                let window = makeBrowseWindow(
                    model: model,
                    title: "Doki · 人物",
                    appearance: .light,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = window
                window.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .seconds(7))
                if let sheet = window.attachedSheet {
                    try? await Task.sleep(for: .seconds(1))
                    captureWindow(sheet, to: dirURL.appendingPathComponent("mac-credit-sheet.png"))
                } else {
                    captureWindow(window, to: dirURL.appendingPathComponent("mac-credit-page.png"))
                }
                _exit(0)
            }
            if args.contains("--demo-sheet-tour") {
                model.usesFixtures = true
                guard let subject = model.library.subjects.first else { _exit(0) }
                model.catalogSubjects[subject.id] = subject
                let stills = (1...8).map { index in
                    SubjectStill(
                        id: "fixture-\(index)",
                        thumbURL: URL(string: "https://image.tmdb.org/t/p/w780/fixture-\(index).jpg")!,
                        viewerURL: URL(string: "https://image.tmdb.org/t/p/w1280/fixture-\(index).jpg")!,
                        fixtureAsset: String(format: "backdrop-%02d", (index - 1) % 6 + 1)
                    )
                }
                model.subjectStills[subject.id] = stills
                let episode = model.episodes(for: subject).first
                let person = CatalogPersonDetail(
                    id: 41419,
                    name: "石上静香",
                    summary: """
                    日本的女性声优，东京都出身，所属大泽事务所。

                    東京メディアアカデミー声優ボーカル科（現：東京声優アカデミー）を卒業。81プロデュース所属後、プロ・フィット養成所を経て
                    2014年2月よりプロ・フィット所属となる。
                    名前付きの初めての役は、『凪のあすから』の潮留晃。
                    オーディションをして初めて受かった役は『健全ロボ ダイミダラー』の喜友名霧子。
                    2022年1月1日、プロ・フィットが同年3月末で閉鎖することに伴い、大沢事務所へ移籍。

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
                        ])),
                        CatalogPersonInfoBox(key: "血型", value: .string("O 型"))
                    ]
                )

                @MainActor
                func snapSheet(_ name: String, size: NSSize, scheme: ColorScheme, _ view: AnyView, reduceEffects: Bool = false) async {
                    let win = makeBufferedWindow(size: size, title: name)
                    win.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    win.contentView = NSHostingView(
                        rootView: view
                            .environment(\.dokiPureBlackDark, false)
                            .environment(\.dokiVisualEffectsLevel, reduceEffects ? .minimal : .standard)
                            .preferredColorScheme(scheme)
                            .tint(DokiTheme.accent)
                            .frame(width: size.width, height: size.height)
                    )
                    retainedWindow = win
                    win.makeKeyAndOrderFront(nil)
                    try? await Task.sleep(for: .milliseconds(750))
                    captureWindow(win, to: dirURL.appendingPathComponent(name))
                    win.orderOut(nil)
                }

                await snapSheet("mac-sheet-bio-light.png", size: NSSize(width: 700, height: 580), scheme: .light, AnyView(
                    MacCreditBioSheet(
                        model: model,
                        creditID: person.id,
                        character: false,
                        detail: person,
                        worksCount: 124,
                        watchedCount: 6,
                        fallbackName: person.name
                    )
                ))
                await snapSheet("mac-sheet-bio-dark.png", size: NSSize(width: 700, height: 580), scheme: .dark, AnyView(
                    MacCreditBioSheet(
                        model: model,
                        creditID: person.id,
                        character: false,
                        detail: person,
                        worksCount: 124,
                        watchedCount: 6,
                        fallbackName: person.name
                    )
                ))
                await snapSheet("mac-sheet-stills-dark.png", size: NSSize(width: 1180, height: 760), scheme: .dark, AnyView(
                    MacSubjectStillViewer(
                        model: model,
                        selection: SubjectStillViewerSelection(subjectID: subject.id, index: 0)
                    )
                ))
                await snapSheet("mac-sheet-stills-reduce-dark.png", size: NSSize(width: 960, height: 620), scheme: .dark, AnyView(
                    MacSubjectStillViewer(
                        model: model,
                        selection: SubjectStillViewerSelection(subjectID: subject.id, index: 0)
                    )
                ), reduceEffects: true)
                await snapSheet("mac-sheet-review-light.png", size: NSSize(width: 660, height: 540), scheme: .light, AnyView(
                    SharedCollectionEditorSheet(model: model, subject: subject)
                ))
                await snapSheet("mac-sheet-review-dark.png", size: NSSize(width: 660, height: 540), scheme: .dark, AnyView(
                    SharedCollectionEditorSheet(model: model, subject: subject)
                ))
                if let episode {
                    await snapSheet("mac-sheet-danmaku-light.png", size: NSSize(width: 560, height: 620), scheme: .light, AnyView(
                        SharedDanmakuMatchSheet(model: model, subject: subject, episode: episode)
                    ))
                    await snapSheet("mac-sheet-danmaku-dark.png", size: NSSize(width: 560, height: 620), scheme: .dark, AnyView(
                        SharedDanmakuMatchSheet(model: model, subject: subject, episode: episode)
                    ))
                }
                let randomSubject = model.library.subjects.first(where: { $0.posterAsset != nil || $0.preferredCardPosterURL != nil }) ?? subject
                let randomPick = DiscoveryRandomPick(subject: randomSubject, reason: "因为你喜欢治愈与奇幻")
                await snapSheet("mac-sheet-random-light.png", size: NSSize(width: 740, height: 440), scheme: .light, AnyView(
                    SharedRandomBoxSheet(model: model, initialPick: randomPick, onOpenSubject: { _ in })
                ))
                await snapSheet("mac-sheet-random-dark.png", size: NSSize(width: 740, height: 440), scheme: .dark, AnyView(
                    SharedRandomBoxSheet(model: model, initialPick: randomPick, onOpenSubject: { _ in })
                ))
                await snapSheet("mac-sheet-layout-light.png", size: NSSize(width: 520, height: 560), scheme: .light, AnyView(
                    SharedDiscoverLayoutSheet(model: model)
                ))

                @MainActor
                func snapNativeSheet(_ name: String, size: NSSize, scheme: ColorScheme, _ view: AnyView) async {
                    let host = makeBufferedWindow(size: NSSize(width: 1200, height: 780), title: "Doki")
                    host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    host.contentView = NSHostingView(
                        rootView: Color(nsColor: .windowBackgroundColor)
                            .frame(width: 1200, height: 780)
                    )
                    retainedWindow = host
                    host.makeKeyAndOrderFront(nil)

                    let sheet = NSWindow(
                        contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.titled, .closable],
                        backing: .buffered,
                        defer: false
                    )
                    sheet.isReleasedWhenClosed = false
                    sheet.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    sheet.contentView = NSHostingView(
                        rootView: view
                            .preferredColorScheme(scheme)
                            .tint(DokiTheme.accent)
                            .frame(width: size.width, height: size.height)
                    )
                    host.beginSheet(sheet) { _ in }
                    try? await Task.sleep(for: .milliseconds(1_000))
                    captureWindow(sheet, to: dirURL.appendingPathComponent(name))
                    host.endSheet(sheet)
                    sheet.orderOut(nil)
                    host.orderOut(nil)
                }

                await snapNativeSheet("mac-sheet-bio-native-light.png", size: NSSize(width: 700, height: 580), scheme: .light, AnyView(
                    MacCreditBioSheet(
                        model: model,
                        creditID: person.id,
                        character: false,
                        detail: person,
                        worksCount: 124,
                        watchedCount: 6,
                        fallbackName: person.name
                    )
                ))
                await snapNativeSheet("mac-sheet-stills-native-dark.png", size: NSSize(width: 960, height: 620), scheme: .dark, AnyView(
                    MacSubjectStillViewer(
                        model: model,
                        selection: SubjectStillViewerSelection(subjectID: subject.id, index: 0)
                    )
                ))
                let studioDetail = CatalogPersonDetail(
                    id: 2481,
                    name: "京都アニメーション",
                    summary: """
                    以[url=https://bgm.tv/person/1]动画[/url]的企划、制作为主，总部位于京都府宇治市。

                    1981年成立。代表作品包括《凉宫春日的忧郁》《轻音少女》《吹响吧！上低音号》等。
                    """,
                    type: 2,
                    infobox: [
                        CatalogPersonInfoBox(key: "简体中文名", value: .string("京都动画")),
                        CatalogPersonInfoBox(key: "成立时间", value: .string("1981年")),
                        CatalogPersonInfoBox(key: "总部", value: .string("京都府宇治市")),
                        CatalogPersonInfoBox(key: "代表取締役 社长", value: .string("八田英明")),
                        CatalogPersonInfoBox(key: "员工数", value: .string("172名"))
                    ]
                )
                let studioFacts = StudioProfileFacts.build(
                    detail: studioDetail,
                    curated: DiscoveryCuration.studio(personID: 2481),
                    fallbackName: "京都动画"
                )
                await snapNativeSheet("mac-sheet-studio-native-light.png", size: NSSize(width: 720, height: 600), scheme: .light, AnyView(
                    MacStudioBioSheet(facts: studioFacts, onClose: {})
                ))
                await snapNativeSheet("mac-sheet-review-native-light.png", size: NSSize(width: 660, height: 540), scheme: .light, AnyView(
                    SharedCollectionEditorSheet(model: model, subject: subject)
                ))
                await snapNativeSheet("mac-sheet-bio-empty-native-light.png", size: NSSize(width: 600, height: 460), scheme: .light, AnyView(
                    MacCreditBioSheet(
                        model: model,
                        creditID: 0,
                        character: false,
                        detail: nil,
                        worksCount: 0,
                        watchedCount: 0,
                        fallbackName: "人物"
                    )
                ))
                await snapNativeSheet("mac-sheet-stills-empty-native-dark.png", size: NSSize(width: 960, height: 620), scheme: .dark, AnyView(
                    MacSubjectStillViewer(
                        model: model,
                        selection: SubjectStillViewerSelection(subjectID: "missing-subject", index: 0)
                    )
                ))

                await snapSheet("mac-page-about-light.png", size: NSSize(width: 900, height: 700), scheme: .light, AnyView(
                    MacAboutView(model: model)
                ))
                await snapSheet("mac-page-about-dark.png", size: NSSize(width: 900, height: 700), scheme: .dark, AnyView(
                    MacAboutView(model: model)
                ))
                await snapSheet("mac-page-offline-light.png", size: NSSize(width: 1000, height: 700), scheme: .light, AnyView(
                    MacOfflinePacksView(model: model)
                ))
                await snapSheet("mac-page-account-guest-light.png", size: NSSize(width: 1100, height: 760), scheme: .light, AnyView(
                    MacAccountView(model: model)
                ))
                model.accountStatus = HubAccountStatus(
                    paired: false,
                    bangumi: BangumiAccount(id: 100001, username: "doki_demo", nickname: "Doki 用户", avatar: nil)
                )
                await snapSheet("mac-page-account-light.png", size: NSSize(width: 1100, height: 760), scheme: .light, AnyView(
                    MacAccountView(model: model)
                ))
                _exit(0)
            }
            if args.contains("--demo-polish-only") {
                model.usesFixtures = true
                await model.refreshDiscoveryCuration()
                model.catalogBrowser.resume()
                model.normalizeCalendarSelection()
                try? await Task.sleep(for: .milliseconds(350))

                // Populate realistic signed-in demo account & rich history items (including missing-still items)
                let demoUser = BangumiAccount(
                    id: 100001,
                    username: "doki_demo",
                    nickname: "Doki 用户",
                    avatar: nil
                )
                model.accountStatus = HubAccountStatus(
                    paired: false,
                    bangumi: demoUser
                )
                for (offset, subject) in model.library.subjects.prefix(4).enumerated() {
                    if let ep = model.episodes(for: subject).first {
                        model.progress.record(
                            subjectID: subject.id,
                            episodeID: ep.id,
                            positionSeconds: offset == 0 ? 512 : (offset == 1 ? 904 : 1400),
                            durationSeconds: 1440,
                            sourceID: nil
                        )
                    }
                }

                @MainActor
                func snap(_ name: String, size: NSSize, scheme: ColorScheme, transparentBar: Bool = true, _ view: AnyView) async {
                    let win = NSWindow(
                        contentRect: NSRect(x: 80, y: 80, width: size.width, height: size.height),
                        styleMask: transparentBar ? [.titled, .closable, .resizable, .fullSizeContentView] : [.titled, .closable, .resizable],
                        backing: .buffered,
                        defer: false
                    )
                    win.isReleasedWhenClosed = false
                    win.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    if transparentBar {
                        win.titlebarAppearsTransparent = true
                        win.titleVisibility = .hidden
                    }
                    win.contentView = NSHostingView(
                        rootView: view
                            .environment(\.dokiPureBlackDark, false)
                            .environment(\.dokiVisualEffectsLevel, .standard)
                            .preferredColorScheme(scheme)
                            .frame(width: size.width, height: size.height)
                    )
                    retainedWindow = win
                    win.makeKeyAndOrderFront(nil)
                    try? await Task.sleep(for: .milliseconds(550))
                    captureWindow(win, to: dirURL.appendingPathComponent(name))
                    win.orderOut(nil)
                }

                let std = NSSize(width: 1200, height: 780)
                let compact = NSSize(width: 960, height: 620)
                let settingsSize = NSSize(width: 620, height: 560)

                // 1. Account (signed-in Light & Dark, signed-out Light)
                await snap("polish-account-signedin-light.png", size: std, scheme: .light, transparentBar: false, AnyView(
                    NavigationStack { MacAccountView(model: model, onboarding: false) }
                ))
                await snap("polish-account-signedin-dark.png", size: std, scheme: .dark, transparentBar: false, AnyView(
                    NavigationStack { MacAccountView(model: model, onboarding: false) }
                ))
                await snap("polish-account-signedout-light.png", size: std, scheme: .light, transparentBar: false, AnyView(
                    NavigationStack { MacAccountView(model: model, onboarding: true) }
                ))

                // 2. Playback History (Light & Dark, plus pushed from Profile to verify zero toolbar overlap!)
                await snap("polish-history-light.png", size: std, scheme: .light, transparentBar: false, AnyView(
                    NavigationStack { MacPlaybackHistoryView(model: model) }
                ))
                await snap("polish-history-dark.png", size: std, scheme: .dark, transparentBar: false, AnyView(
                    NavigationStack { MacPlaybackHistoryView(model: model) }
                ))

                // 3. Settings (Tabbed macOS Settings: General Light & Dark, Account Dark, Playback Dark)
                await snap("polish-settings-general-light.png", size: settingsSize, scheme: .light, transparentBar: false, AnyView(
                    MacSettingsView(model: model, initialTab: .general)
                ))
                await snap("polish-settings-general-dark.png", size: settingsSize, scheme: .dark, transparentBar: false, AnyView(
                    MacSettingsView(model: model, initialTab: .general)
                ))
                await snap("polish-settings-account-dark.png", size: settingsSize, scheme: .dark, transparentBar: false, AnyView(
                    MacSettingsView(model: model, initialTab: .account)
                ))
                await snap("polish-settings-playback-dark.png", size: settingsSize, scheme: .dark, transparentBar: false, AnyView(
                    MacSettingsView(model: model, initialTab: .playback)
                ))

                // 4. Full App Shell with Sidebar (Account Capsule + Tonight Airing) + Discover Light/Dark + Scrolled Light
                model.selectedTab = .discover
                let fullLight = makeBrowseWindow(model: model, title: "Doki", appearance: .light, size: std)
                retainedWindow = fullLight
                fullLight.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .milliseconds(700))
                captureWindow(fullLight, to: dirURL.appendingPathComponent("polish-discover-light.png"))
                fullLight.orderOut(nil)

                let fullDark = makeBrowseWindow(model: model, title: "Doki", appearance: .dark, size: std)
                retainedWindow = fullDark
                fullDark.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .milliseconds(700))
                captureWindow(fullDark, to: dirURL.appendingPathComponent("polish-discover-dark.png"))
                fullDark.orderOut(nil)

                await snap("polish-discover-scrolled-light.png", size: std, scheme: .light, AnyView(
                    NavigationStack { MacDiscoverView(model: model, viewportSize: std, initialScrollTarget: .popularTopTen) }
                ))

                // 5. Profile (Light, Dark, Compact 960x620)
                await snap("polish-profile-light.png", size: std, scheme: .light, AnyView(
                    NavigationStack { MacProfileView(model: model, viewportSize: std) }
                ))
                await snap("polish-profile-dark.png", size: std, scheme: .dark, AnyView(
                    NavigationStack { MacProfileView(model: model, viewportSize: std) }
                ))
                await snap("polish-profile-compact-light.png", size: compact, scheme: .light, AnyView(
                    NavigationStack { MacProfileView(model: model, viewportSize: compact) }
                ))

                // 6. Detail (Light & Dark) + Calendar (Light & Dark) + Secondary Pages (About, Offline, Collections)
                if let subject = model.library.subjects.first {
                    await snap("polish-detail-dark.png", size: std, scheme: .dark, AnyView(
                        NavigationStack { MacSubjectDetailView(model: model, subjectID: subject.id, viewportSize: std) }
                    ))
                    await snap("polish-detail-light.png", size: std, scheme: .light, AnyView(
                        NavigationStack { MacSubjectDetailView(model: model, subjectID: subject.id, viewportSize: std) }
                    ))
                }
                await snap("polish-calendar-light.png", size: std, scheme: .light, AnyView(
                    NavigationStack { MacCalendarView(model: model, viewportSize: std) }
                ))
                await snap("polish-calendar-dark.png", size: std, scheme: .dark, AnyView(
                    NavigationStack { MacCalendarView(model: model, viewportSize: std) }
                ))
                await snap("polish-offline-dark.png", size: std, scheme: .dark, transparentBar: false, AnyView(
                    NavigationStack { MacOfflinePacksView(model: model) }
                ))
                await snap("polish-about-light.png", size: std, scheme: .light, transparentBar: false, AnyView(
                    NavigationStack { MacAboutView(model: model) }
                ))

                fputs("[MacDebugTour] completed polish captures\n", stderr)
                fflush(nil)
                exit(0)
            }

            if args.contains("--demo-player-only") {
                if let subject = model.library.subjects.first,
                   let episode = model.library.episodes(for: subject).first {
                    let captureCinema: (String, NSSize, AnyView) async -> Void = { filename, size, view in
                        let win = makeBufferedWindow(size: size, title: subject.title)
                        win.appearance = NSAppearance(named: .darkAqua)
                        win.backgroundColor = .black
                        win.contentView = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
                        retainedWindow = win
                        NSApp.activate(ignoringOtherApps: true)
                        win.makeKeyAndOrderFront(nil)
                        try? await Task.sleep(for: .seconds(1.2))
                        captureWindow(win, to: dirURL.appendingPathComponent(filename))
                        win.orderOut(nil)
                    }

                    // 1. Immersive wait stage (auto-searching)
                    let waitSelection = DirectSourceSelection(
                        subject: subject,
                        episode: episode,
                        startAt: nil,
                        autoStart: true
                    )
                    model.automaticPlaybackStatus = "正在查找本集可用线路"
                    model.automaticPlaybackError = nil
                    model.sourceSelection = nil
                    model.playerRoute = nil
                    await captureCinema(
                        "mac-player-wait-searching.png",
                        NSSize(width: 1120, height: 630),
                        AnyView(
                            MacPlaybackWaitOverlay(
                                model: model,
                                selection: waitSelection,
                                subject: subject,
                                subjectTitle: subject.title,
                                episodeID: episode.id,
                                episodeLine: "第 \(episode.number) 话\(episode.title.isEmpty ? "" : " · \(episode.title)")",
                                isFirstFrameLoading: false,
                                statusText: "正在查找本集可用线路",
                                isFullScreen: false,
                                isDrawerOpen: false,
                                onCancel: {},
                                onRetryAuto: {},
                                onOpenManualSources: {},
                                onSwitchToAuto: {},
                                onEditKeyword: {}
                            )
                            .preferredColorScheme(.dark)
                        )
                    )

                    // 2. Immersive wait stage (failure recovery)
                    model.automaticPlaybackError = "当前 9 个站点均未返回确定匹配，可尝试修改搜索词或手动挑选片源。"
                    await captureCinema(
                        "mac-player-wait-failure.png",
                        NSSize(width: 1120, height: 630),
                        AnyView(
                            MacPlaybackWaitOverlay(
                                model: model,
                                selection: waitSelection,
                                subject: subject,
                                subjectTitle: subject.title,
                                episodeID: episode.id,
                                episodeLine: "第 \(episode.number) 话\(episode.title.isEmpty ? "" : " · \(episode.title)")",
                                isFirstFrameLoading: false,
                                statusText: "未找到可自动播放的确定匹配",
                                isFullScreen: false,
                                isDrawerOpen: false,
                                onCancel: {},
                                onRetryAuto: {},
                                onOpenManualSources: {},
                                onSwitchToAuto: {},
                                onEditKeyword: {}
                            )
                            .preferredColorScheme(.dark)
                        )
                    )
                    model.automaticPlaybackError = nil

                    // 3. Cinema player HUD + Skip Intro + Danmaku
                    if let demoURL = model.demoMediaURL {
                        model.ensureFixtureDanmakuMapping(for: episode)
                        model.danmakuPreferences.enabled = true
                        let route = PlaybackRoute(
                            episodeID: episode.id,
                            subjectID: subject.id,
                            subjectTitle: subject.title,
                            episodeNumber: episode.number,
                            episodeTitle: episode.title,
                            sourceID: "demo-orange",
                            sourceDisplayName: "橘子动漫",
                            startAtSeconds: 4,
                            durationSeconds: Double(max(60, episode.durationSeconds)),
                            mediaURL: demoURL
                        )
                        model.playerRoute = route

                        await captureCinema(
                            "mac-player-cinema-hud.png",
                            NSSize(width: 1120, height: 630),
                            AnyView(
                                MacPlayerScreen(
                                    model: model,
                                    route: route,
                                    debugForceControlsVisible: true,
                                    debugForceSkipIntro: true
                                )
                                .tint(MacSidebarPalette.iconAccent)
                                .preferredColorScheme(.dark)
                            )
                        )

                        // 4. Episodes drawer with 16:9 stills
                        await captureCinema(
                            "mac-player-episodes-drawer.png",
                            NSSize(width: 1120, height: 630),
                            AnyView(
                                MacPlayerScreen(
                                    model: model,
                                    route: route,
                                    debugInitialDrawer: .episodes,
                                    debugForceControlsVisible: true
                                )
                                .tint(MacSidebarPalette.iconAccent)
                                .preferredColorScheme(.dark)
                            )
                        )

                        // 5. Sources drawer grouped by availability
                        model.installMaintainedSources()
                        await captureCinema(
                            "mac-player-sources-drawer.png",
                            NSSize(width: 1120, height: 630),
                            AnyView(
                                MacPlayerScreen(
                                    model: model,
                                    route: route,
                                    debugInitialDrawer: .sources,
                                    debugForceControlsVisible: true
                                )
                                .tint(MacSidebarPalette.iconAccent)
                                .preferredColorScheme(.dark)
                            )
                        )

                        // 5b. Complete 3-Tab Danmaku settings drawer
                        await captureCinema(
                            "mac-player-danmaku-drawer.png",
                            NSSize(width: 1120, height: 630),
                            AnyView(
                                MacPlayerScreen(
                                    model: model,
                                    route: route,
                                    debugInitialDrawer: .danmaku,
                                    debugForceControlsVisible: true
                                )
                                .tint(MacSidebarPalette.iconAccent)
                                .preferredColorScheme(.dark)
                            )
                        )

                        // 6. Floating Up Next card
                        await captureCinema(
                            "mac-player-up-next.png",
                            NSSize(width: 1120, height: 630),
                            AnyView(
                                MacPlayerScreen(
                                    model: model,
                                    route: route,
                                    debugForceControlsVisible: true,
                                    debugForceUpNext: true
                                )
                                .tint(MacSidebarPalette.iconAccent)
                                .preferredColorScheme(.dark)
                            )
                        )

                        // 7. Compact minimum window (760x460)
                        await captureCinema(
                            "mac-player-compact.png",
                            NSSize(width: 760, height: 460),
                            AnyView(
                                MacPlayerScreen(
                                    model: model,
                                    route: route,
                                    debugForceControlsVisible: true
                                )
                                .tint(MacSidebarPalette.iconAccent)
                                .preferredColorScheme(.dark)
                            )
                        )

                        model.dismissPlayer()
                    }
                }

                fputs("[MacDebugTour] completed player captures\n", stderr)
                fflush(nil)
                exit(0)
            }
            if args.contains("--demo-sidebar-only") {
                model.selectedTab = .discover
                model.discoverPath = []

                let demoMixedSchedule = MacSidebarScheduleSnapshot(
                    sectionTitle: "追更排期",
                    items: [
                        MacSidebarAiringItem(
                            id: "sidebar-demo-1",
                            title: "星海邮差",
                            subtitle: "23:30 · 下一部",
                            posterAsset: "poster-01",
                            posterURL: nil,
                            accentHex: "355E63",
                            isNextUp: true
                        ),
                        MacSidebarAiringItem(
                            id: "sidebar-demo-2",
                            title: "你好，我是受心上人委托制作媚药的魔女",
                            subtitle: "明日 00:30",
                            posterAsset: "poster-02",
                            posterURL: nil,
                            accentHex: "6B5B4A",
                            isNextUp: false
                        ),
                        MacSidebarAiringItem(
                            id: "sidebar-demo-3",
                            title: "雾都侦探社 · 缺失封面回退示例",
                            subtitle: "明日更新",
                            posterAsset: nil,
                            posterURL: nil,
                            accentHex: "4B5568",
                            isNextUp: false
                        )
                    ]
                )
                let demoTomorrowOnlySchedule = MacSidebarScheduleSnapshot(
                    sectionTitle: "明日预告",
                    items: [
                        MacSidebarAiringItem(
                            id: "sidebar-demo-tomorrow",
                            title: "你好，我是受心上人委托制作媚药的魔女",
                            subtitle: "明日更新",
                            posterAsset: "poster-02",
                            posterURL: nil,
                            accentHex: "6B5B4A",
                            isNextUp: true
                        )
                    ]
                )
                let demoFooter = MacSidebarFooterSnapshot(
                    displayName: "Doki 用户",
                    subtitle: "Bangumi · 已同步",
                    avatarURL: nil,
                    isSignedIn: true,
                    isExpired: false,
                    pendingCount: 0
                )

                let configs: [(ColorScheme, Bool, CGFloat, MacSidebarScheduleSnapshot, String)] = [
                    (.light, true, 206, demoMixedSchedule, "mac-sidebar-active-light.png"),
                    (.light, false, 206, demoTomorrowOnlySchedule, "mac-sidebar-tomorrow-light.png"),
                    (.dark, true, 206, demoMixedSchedule, "mac-sidebar-active-dark.png"),
                    (.dark, false, 206, demoTomorrowOnlySchedule, "mac-sidebar-tomorrow-dark.png")
                ]

                for (scheme, active, sidebarWidth, scheduleSnapshot, filename) in configs {
                    let window = makeBufferedWindow(size: NSSize(width: sidebarWidth, height: 560), title: "Doki · 侧边栏")
                    window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    let root = MacSidebarView(
                        selectedTab: .discover,
                        onSelect: { _ in },
                        schedule: scheduleSnapshot,
                        onOpenSubject: { _ in },
                        footer: demoFooter,
                        onTapAccount: {}
                    )
                    .scrollContentBackground(.hidden)
                    .background(
                        scheme == .dark
                            ? Color(red: 0.11, green: 0.11, blue: 0.13)
                            : Color(red: 0.95, green: 0.94, blue: 0.95)
                    )
                    .frame(width: sidebarWidth, height: 560)
                    .environment(\.colorScheme, scheme)
                    window.contentView = NSHostingView(rootView: root)
                    retainedWindow = window
                    if active {
                        NSApp.activate(ignoringOtherApps: true)
                        window.makeKeyAndOrderFront(nil)
                        if let outline = firstOutlineView(in: window.contentView) {
                            window.makeFirstResponder(outline)
                        }
                    } else {
                        window.orderBack(nil)
                    }
                    try? await Task.sleep(for: .milliseconds(600))
                    if filename == "mac-sidebar-active-light.png",
                       let resolved = NSColor.controlAccentColor.usingColorSpace(.sRGB) {
                        fputs(String(format: "[MacDebugTour] controlAccentColor sRGB=(%.3f, %.3f, %.3f)\n",
                                     resolved.redComponent, resolved.greenComponent, resolved.blueComponent), stderr)
                    }
                    captureWindow(window, to: dirURL.appendingPathComponent(filename))
                    window.orderOut(nil)
                }

                let fullLightWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = fullLightWindow
                NSApp.activate(ignoringOtherApps: true)
                fullLightWindow.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(fullLightWindow, to: dirURL.appendingPathComponent("mac-sidebar-full-light.png"))
                fullLightWindow.orderOut(nil)

                let fullDarkWindow = makeBrowseWindow(
                    model: model,
                    appearance: .dark,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = fullDarkWindow
                NSApp.activate(ignoringOtherApps: true)
                fullDarkWindow.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(fullDarkWindow, to: dirURL.appendingPathComponent("mac-sidebar-full-dark.png"))
                fullDarkWindow.orderOut(nil)

                fputs("[MacDebugTour] completed sidebar captures\n", stderr)
                fflush(nil)
                exit(0)
            }
            if args.contains("--demo-catalog-only") {
                let savedListMode = UserDefaults.standard.object(forKey: "doki.mac.catalog.listMode")
                defer {
                    if let savedListMode {
                        UserDefaults.standard.set(savedListMode, forKey: "doki.mac.catalog.listMode")
                    } else {
                        UserDefaults.standard.removeObject(forKey: "doki.mac.catalog.listMode")
                    }
                }

                UserDefaults.standard.set(false, forKey: "doki.mac.catalog.listMode")
                model.selectedTab = .catalog
                model.catalogPath = []
                model.catalogBrowser.reload()
                for _ in 0..<30 where model.catalogBrowser.subjects.isEmpty {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                fputs("[MacDebugTour] catalog subjects=\(model.catalogBrowser.subjects.count) error=\(model.catalogBrowser.error ?? "nil")\n", stderr)

                let lightCatalogWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = lightCatalogWindow
                lightCatalogWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.5))
                captureWindow(lightCatalogWindow, to: dirURL.appendingPathComponent("mac-catalog-light.png"))

                UserDefaults.standard.set(true, forKey: "doki.mac.catalog.listMode")
                try? await Task.sleep(for: .seconds(0.8))
                captureWindow(lightCatalogWindow, to: dirURL.appendingPathComponent("mac-catalog-list-light.png"))
                lightCatalogWindow.orderOut(nil)

                UserDefaults.standard.set(false, forKey: "doki.mac.catalog.listMode")
                let darkCatalogWindow = makeBrowseWindow(
                    model: model,
                    appearance: .dark,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = darkCatalogWindow
                darkCatalogWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(darkCatalogWindow, to: dirURL.appendingPathComponent("mac-catalog-dark.png"))
                darkCatalogWindow.orderOut(nil)

                let compactCatalogWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 960, height: 620)
                )
                retainedWindow = compactCatalogWindow
                compactCatalogWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(compactCatalogWindow, to: dirURL.appendingPathComponent("mac-catalog-compact-light.png"))
                compactCatalogWindow.orderOut(nil)

                fputs("[MacDebugTour] completed catalog captures\n", stderr)
                fflush(nil)
                exit(0)
            }
            if args.contains("--demo-calendar-only") {
                let savedListMode = UserDefaults.standard.object(forKey: "doki.mac.calendar.listMode")
                defer {
                    if let savedListMode {
                        UserDefaults.standard.set(savedListMode, forKey: "doki.mac.calendar.listMode")
                    } else {
                        UserDefaults.standard.removeObject(forKey: "doki.mac.calendar.listMode")
                    }
                }

                UserDefaults.standard.set(false, forKey: "doki.mac.calendar.listMode")
                model.selectedTab = .calendar
                model.calendarPath = []
                model.normalizeCalendarSelection()
                fputs("[MacDebugTour] calendar day=\(model.selectedCalendarDate) subjects=\(model.calendarSubjects(for: model.selectedCalendarDate).count)\n", stderr)

                let lightCalendarWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = lightCalendarWindow
                lightCalendarWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(lightCalendarWindow, to: dirURL.appendingPathComponent("mac-calendar-light.png"))

                UserDefaults.standard.set(true, forKey: "doki.mac.calendar.listMode")
                try? await Task.sleep(for: .seconds(0.8))
                captureWindow(lightCalendarWindow, to: dirURL.appendingPathComponent("mac-calendar-list-light.png"))
                lightCalendarWindow.orderOut(nil)

                UserDefaults.standard.set(false, forKey: "doki.mac.calendar.listMode")
                let darkCalendarWindow = makeBrowseWindow(
                    model: model,
                    appearance: .dark,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = darkCalendarWindow
                darkCalendarWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(darkCalendarWindow, to: dirURL.appendingPathComponent("mac-calendar-dark.png"))
                darkCalendarWindow.orderOut(nil)

                let compactCalendarWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 960, height: 620)
                )
                retainedWindow = compactCalendarWindow
                compactCalendarWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(compactCalendarWindow, to: dirURL.appendingPathComponent("mac-calendar-compact-light.png"))
                compactCalendarWindow.orderOut(nil)

                fputs("[MacDebugTour] completed calendar captures\n", stderr)
                fflush(nil)
                exit(0)
            }
            if args.contains("--demo-search-only") {
                let savedListMode = UserDefaults.standard.object(forKey: "doki.mac.search.listMode")
                let savedHistory = model.searchHistory
                let savedQuery = model.searchQuery
                defer {
                    model.searchQuery = savedQuery
                    model.searchHistory = savedHistory
                    if let savedListMode {
                        UserDefaults.standard.set(savedListMode, forKey: "doki.mac.search.listMode")
                    } else {
                        UserDefaults.standard.removeObject(forKey: "doki.mac.search.listMode")
                    }
                }

                if let index = args.firstIndex(of: "--demo-alias-query"), index + 1 < args.count {
                    let query = args[index + 1]
                    model.selectedTab = .search
                    model.searchPath = []
                    model.searchQuery = query
                    await model.searchCatalog(revalidate: true)
                    let slug = query.lowercased().map { character in
                        character.isLetter || character.isNumber ? String(character) : "-"
                    }.joined()
                    fputs(
                        "[MacDebugTour] alias query=\(query) total=\(model.searchDisplayTotal) first=\(model.searchResults.first?.title ?? "-")\n",
                        stderr
                    )
                    UserDefaults.standard.set(true, forKey: "doki.mac.search.listMode")
                    let aliasLight = makeBrowseWindow(
                        model: model,
                        appearance: .light,
                        size: NSSize(width: 1200, height: 780)
                    )
                    retainedWindow = aliasLight
                    aliasLight.orderFrontRegardless()
                    try? await Task.sleep(for: .seconds(2.5))
                    captureWindow(aliasLight, to: dirURL.appendingPathComponent("mac-search-alias-\(slug)-light.png"))
                    aliasLight.orderOut(nil)

                    let aliasDark = makeBrowseWindow(
                        model: model,
                        appearance: .dark,
                        size: NSSize(width: 1200, height: 780)
                    )
                    retainedWindow = aliasDark
                    aliasDark.orderFrontRegardless()
                    try? await Task.sleep(for: .seconds(2.5))
                    captureWindow(aliasDark, to: dirURL.appendingPathComponent("mac-search-alias-\(slug)-dark.png"))
                    aliasDark.orderOut(nil)
                    fflush(nil)
                    exit(0)
                }

                UserDefaults.standard.set(true, forKey: "doki.mac.search.listMode")
                model.selectedTab = .search
                model.searchPath = []
                model.searchQuery = ""
                model.searchHistory = ["星海邮差", "科幻", "月光图书馆", "日常"]

                let lightIdleWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = lightIdleWindow
                lightIdleWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(lightIdleWindow, to: dirURL.appendingPathComponent("mac-search-idle-light.png"))
                lightIdleWindow.orderOut(nil)

                let darkIdleWindow = makeBrowseWindow(
                    model: model,
                    appearance: .dark,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = darkIdleWindow
                darkIdleWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(darkIdleWindow, to: dirURL.appendingPathComponent("mac-search-idle-dark.png"))
                darkIdleWindow.orderOut(nil)

                model.searchQuery = "治愈"
                await model.searchCatalog(revalidate: true)

                UserDefaults.standard.set(true, forKey: "doki.mac.search.listMode")
                let resultsListWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = resultsListWindow
                resultsListWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(resultsListWindow, to: dirURL.appendingPathComponent("mac-search-results-list-light.png"))

                UserDefaults.standard.set(false, forKey: "doki.mac.search.listMode")
                try? await Task.sleep(for: .seconds(0.8))
                captureWindow(resultsListWindow, to: dirURL.appendingPathComponent("mac-search-results-grid-light.png"))
                resultsListWindow.orderOut(nil)

                UserDefaults.standard.set(true, forKey: "doki.mac.search.listMode")
                let compactWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 960, height: 620)
                )
                retainedWindow = compactWindow
                compactWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(compactWindow, to: dirURL.appendingPathComponent("mac-search-compact-light.png"))
                compactWindow.orderOut(nil)

                fputs("[MacDebugTour] completed search captures\n", stderr)
                fflush(nil)
                exit(0)
            }
            if args.contains("--demo-profile-only") {
                let savedListMode = UserDefaults.standard.object(forKey: "doki.mac.profile.listMode")
                let savedFilter = model.libraryFilter
                defer {
                    model.libraryFilter = savedFilter
                    if let savedListMode {
                        UserDefaults.standard.set(savedListMode, forKey: "doki.mac.profile.listMode")
                    } else {
                        UserDefaults.standard.removeObject(forKey: "doki.mac.profile.listMode")
                    }
                }

                UserDefaults.standard.set(false, forKey: "doki.mac.profile.listMode")
                model.selectedTab = .profile
                model.profilePath = []
                model.libraryFilter = .watching

                let lightWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = lightWindow
                lightWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.5))
                captureWindow(lightWindow, to: dirURL.appendingPathComponent("mac-profile-light.png"))

                UserDefaults.standard.set(true, forKey: "doki.mac.profile.listMode")
                try? await Task.sleep(for: .seconds(0.8))
                captureWindow(lightWindow, to: dirURL.appendingPathComponent("mac-profile-list-light.png"))
                lightWindow.orderOut(nil)

                UserDefaults.standard.set(false, forKey: "doki.mac.profile.listMode")
                let darkWindow = makeBrowseWindow(
                    model: model,
                    appearance: .dark,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = darkWindow
                darkWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(darkWindow, to: dirURL.appendingPathComponent("mac-profile-dark.png"))
                darkWindow.orderOut(nil)

                let compactWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 960, height: 620)
                )
                retainedWindow = compactWindow
                compactWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(compactWindow, to: dirURL.appendingPathComponent("mac-profile-compact-light.png"))
                compactWindow.orderOut(nil)

                fputs("[MacDebugTour] completed profile captures\n", stderr)
                fflush(nil)
                exit(0)
            }
            if args.contains("--demo-detail-only"),
               var subject = model.library.subjects.first {
                let savedListMode = UserDefaults.standard.object(forKey: "doki.mac.detail.episodeListMode")
                defer {
                    if let savedListMode {
                        UserDefaults.standard.set(savedListMode, forKey: "doki.mac.detail.episodeListMode")
                    } else {
                        UserDefaults.standard.removeObject(forKey: "doki.mac.detail.episodeListMode")
                    }
                }

                if subject.statistics == nil {
                    subject.statistics = SubjectStatistics(
                        rank: 18,
                        ratingCount: 3420,
                        distribution: [
                            "10": 1020, "9": 1280, "8": 720, "7": 260,
                            "6": 90, "5": 28, "4": 10, "3": 6, "2": 3, "1": 3
                        ],
                        watching: 1840,
                        wish: 620,
                        collected: 960
                    )
                    model.catalogSubjects[subject.id] = subject
                    if let idx = model.library.subjects.firstIndex(where: { $0.id == subject.id }) {
                        model.library.subjects[idx] = subject
                    }
                }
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

                UserDefaults.standard.set(false, forKey: "doki.mac.detail.episodeListMode")
                model.selectedTab = .discover
                model.discoverPath = [.subject(subject.id)]

                let lightWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = lightWindow
                lightWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.5))
                captureWindow(lightWindow, to: dirURL.appendingPathComponent("mac-detail-light.png"))
                lightWindow.orderOut(nil)

                let episodesGridWindow = makeBufferedWindow(size: NSSize(width: 1200, height: 780), title: "Doki · 分集网格")
                episodesGridWindow.appearance = NSAppearance(named: .aqua)
                let episodesGridRoot = NavigationStack {
                    MacSubjectDetailView(
                        model: model,
                        subjectID: subject.id,
                        viewportSize: CGSize(width: 1200, height: 780),
                        initialEpisodeListMode: false,
                        initialScrollTarget: .episodes
                    )
                }
                .frame(width: 1200, height: 780)
                .tint(DokiTheme.accent)
                .environment(\.colorScheme, .light)
                episodesGridWindow.contentView = NSHostingView(rootView: episodesGridRoot)
                retainedWindow = episodesGridWindow
                episodesGridWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.0))
                captureWindow(episodesGridWindow, to: dirURL.appendingPathComponent("mac-detail-episodes-light.png"))
                episodesGridWindow.orderOut(nil)

                let episodesListWindow = makeBufferedWindow(size: NSSize(width: 1200, height: 780), title: "Doki · 分集列表")
                episodesListWindow.appearance = NSAppearance(named: .aqua)
                let episodesListRoot = NavigationStack {
                    MacSubjectDetailView(
                        model: model,
                        subjectID: subject.id,
                        viewportSize: CGSize(width: 1200, height: 780),
                        initialEpisodeListMode: true,
                        initialScrollTarget: .episodes
                    )
                }
                .frame(width: 1200, height: 780)
                .tint(DokiTheme.accent)
                .environment(\.colorScheme, .light)
                episodesListWindow.contentView = NSHostingView(rootView: episodesListRoot)
                retainedWindow = episodesListWindow
                episodesListWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.0))
                captureWindow(episodesListWindow, to: dirURL.appendingPathComponent("mac-detail-list-light.png"))
                episodesListWindow.orderOut(nil)

                UserDefaults.standard.set(false, forKey: "doki.mac.detail.episodeListMode")
                let darkWindow = makeBrowseWindow(
                    model: model,
                    appearance: .dark,
                    size: NSSize(width: 1200, height: 780)
                )
                retainedWindow = darkWindow
                darkWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(darkWindow, to: dirURL.appendingPathComponent("mac-detail-dark.png"))
                darkWindow.orderOut(nil)

                let compactWindow = makeBrowseWindow(
                    model: model,
                    appearance: .light,
                    size: NSSize(width: 960, height: 620)
                )
                retainedWindow = compactWindow
                compactWindow.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(compactWindow, to: dirURL.appendingPathComponent("mac-detail-compact-light.png"))
                compactWindow.orderOut(nil)

                fputs("[MacDebugTour] completed detail captures\n", stderr)
                fflush(nil)
                exit(0)
            }
            if args.contains("--demo-review-capture"), model.usesFixtures,
               let subject = model.library.subjects.first {
                let original = model.collectionEditorDraft(for: subject)
                var sample = original
                sample.rate = 9
                sample.comment = "最喜欢邮差在群星间送出第一封信的那一幕。"
                sample.tagsText = "科幻，治愈"
                model.saveCollectionEditorDraft(sample, original: original, subject: subject)
                model.selectedTab = .discover
                model.discoverPath = [.subject(subject.id)]
                let isLight = args.contains("--demo-light")
                let host = makeBrowseWindow(model: model, appearance: isLight ? .light : .dark)
                retainedWindow = host
                host.makeKeyAndOrderFront(nil)
                for _ in 0..<30 {
                    if host.attachedSheet != nil { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                guard let sheet = host.attachedSheet else {
                    fputs("[MacDebugTour] review sheet failed to present\n", stderr)
                    exit(1)
                }
                _ = sheet.makeFirstResponder(nil)
                try? await Task.sleep(for: .milliseconds(350))
                captureWindow(sheet, to: dirURL.appendingPathComponent(isLight ? "mac-review-light.png" : "mac-review-dark.png"))
                exit(0)
            }
            if probeSubject == nil && !args.contains("--demo-capture-offline") {
                // A keychain prompt or a dead network must not keep the tour
                // from capturing the restored catalog. Race the refresh
                // against a short deadline; the captures below use whatever
                // is already on disk or in fixtures.
                let refresh = Task { @MainActor in
                    await model.refreshCurrentPage(force: true, coldStart: false)
                }
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { await refresh.value }
                    group.addTask {
                        do { try await Task.sleep(for: .seconds(6)) } catch {}
                    }
                    await group.next()
                    group.cancelAll()
                }
                refresh.cancel()
            }

            // 1. Discover + Detail via self-hosted MacRootView window
            let hostWindow = makeBrowseWindow(
                model: model,
                appearance: .dark,
                size: probeSubject == nil ? NSSize(width: 1200, height: 780) : NSSize(width: 1200, height: 1000)
            )
            retainedWindow = hostWindow
            hostWindow.orderFrontRegardless()

            model.selectedTab = .discover
            model.discoverPath = []
            try? await Task.sleep(for: .seconds(1.5))
            captureWindow(hostWindow, to: dirURL.appendingPathComponent("mac-discover.png"))

            model.selectedTab = .profile
            try? await Task.sleep(for: .seconds(2.5))
            captureWindow(hostWindow, to: dirURL.appendingPathComponent("mac-profile.png"))

            let lightWindow = makeBrowseWindow(
                model: model, appearance: .light, size: NSSize(width: 1200, height: 780)
            )
            retainedWindow = lightWindow
            lightWindow.orderFrontRegardless()
            model.selectedTab = .profile
            try? await Task.sleep(for: .seconds(2.0))
            captureWindow(lightWindow, to: dirURL.appendingPathComponent("mac-profile-light.png"))
            model.selectedTab = .discover
            try? await Task.sleep(for: .seconds(1.5))
            captureWindow(lightWindow, to: dirURL.appendingPathComponent("mac-discover-light.png"))
            lightWindow.orderOut(nil)

            let compactLightWindow = makeBrowseWindow(
                model: model, appearance: .light, size: NSSize(width: 960, height: 620)
            )
            retainedWindow = compactLightWindow
            compactLightWindow.orderFrontRegardless()
            model.selectedTab = .discover
            try? await Task.sleep(for: .seconds(1.2))
            captureWindow(compactLightWindow, to: dirURL.appendingPathComponent("mac-discover-compact-light.png"))
            compactLightWindow.orderOut(nil)

            let scrolledLightWindow = makeBufferedWindow(size: NSSize(width: 1000, height: 780), title: "Doki · TOP 10")
            scrolledLightWindow.appearance = NSAppearance(named: .aqua)
            let scrolledRoot = NavigationStack {
                MacDiscoverView(
                    model: model,
                    viewportSize: CGSize(width: 1000, height: 780),
                    initialScrollTarget: .popularTopTen
                )
            }
            .frame(width: 1000, height: 780)
            .tint(DokiTheme.accent)
            .environment(\.colorScheme, .light)
            scrolledLightWindow.contentView = NSHostingView(rootView: scrolledRoot)
            retainedWindow = scrolledLightWindow
            scrolledLightWindow.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(1.0))
            captureWindow(scrolledLightWindow, to: dirURL.appendingPathComponent("mac-discover-scrolled-light.png"))
            scrolledLightWindow.orderOut(nil)

            model.selectedTab = .discover

            if let probeSubject, !probeSubject.isEmpty {
                let id = probeSubject.hasPrefix("bgm-") ? probeSubject : "bgm-\(probeSubject)"
                await model.loadDetail(id)
                model.discoverPath = [.subject(id)]
                try? await Task.sleep(for: .seconds(3))
                captureWindow(hostWindow, to: dirURL.appendingPathComponent("mac-detail.png"))
            } else if let subject = model.popularSubjects.first ?? model.library.subjects.first {
                model.discoverPath = [.subject(subject.id)]
                try? await Task.sleep(for: .seconds(1.2))
                captureWindow(hostWindow, to: dirURL.appendingPathComponent("mac-detail.png"))
            }

            // 2. Player screen + composited frame + floating danmaku panel
            if let subject = model.library.subjects.first,
               let episode = model.library.episodes(for: subject).first,
               let demoURL = model.demoMediaURL {
                model.ensureFixtureDanmakuMapping(for: episode)
                model.danmakuPreferences.enabled = true
                let route = PlaybackRoute(
                    episodeID: episode.id,
                    subjectID: subject.id,
                    subjectTitle: subject.title,
                    episodeNumber: episode.number,
                    episodeTitle: episode.title,
                    sourceID: "demo",
                    sourceDisplayName: "演示源",
                    startAtSeconds: 4,
                    durationSeconds: Double(max(60, episode.durationSeconds)),
                    mediaURL: demoURL
                )
                model.playerRoute = route
                let playerWindow = makeBufferedWindow(size: NSSize(width: 1000, height: 680), title: subject.title)
                let playerView = MacPlayerScreen(model: model, route: route)
                    .tint(DokiTheme.accent)
                    .preferredColorScheme(.dark)
                    .frame(width: 1000, height: 680)
                playerWindow.contentView = NSHostingView(rootView: playerView)
                playerWindow.orderFrontRegardless()
                retainedWindow = playerWindow

                try? await Task.sleep(for: .seconds(2.2))
                captureWindow(playerWindow, to: dirURL.appendingPathComponent("mac-player.png"))

                if let url = model.demoMediaURL {
                    let item = AVPlayerItem(asset: AVURLAsset(url: url))
                    let composed = await PlaybackScreenshotComposer.captureResult(
                        player: AVPlayer(playerItem: item),
                        includeDanmaku: true,
                        mediaTime: 13.5,
                        timeline: model.timeline(for: episode) ?? DanmakuFixture.demoTimeline,
                        preferences: model.danmakuPreferences
                    )
                    if let fileURL = composed.fileURL {
                        let dest = dirURL.appendingPathComponent("mac-player-composed.png")
                        try? FileManager.default.removeItem(at: dest)
                        try? FileManager.default.copyItem(at: fileURL, to: dest)
                        fputs("[MacDebugTour] wrote mac-player-composed.png\n", stderr)
                    }
                }

                NotificationCenter.default.post(name: .dokiToggleMacFloatingPlayer, object: nil)
                try? await Task.sleep(for: .seconds(1.2))
                if MacFloatingPlayerController.shared.floatingPanel == nil {
                    MacFloatingPlayerController.shared.present(
                        player: AVPlayer(url: demoURL),
                        title: "\(subject.title) · 第 \(episode.number) 话",
                        timeline: { model.timeline(for: episode) ?? DanmakuFixture.demoTimeline },
                        preferences: { model.danmakuPreferences },
                        reduceMotion: false,
                        isActive: { true },
                        playbackRate: { 1.0 },
                        mediaTime: { 10.0 },
                        onTogglePlayPause: {},
                        onSkipIntro: {},
                        onToggleDanmaku: {},
                        onReturnToMain: {}
                    )
                    try? await Task.sleep(for: .seconds(1.0))
                }
                if let floatWindow = MacFloatingPlayerController.shared.floatingPanel
                    ?? NSApp.windows.first(where: { $0.level == .floating }) {
                    floatWindow.orderFrontRegardless()
                    captureWindow(floatWindow, to: dirURL.appendingPathComponent("mac-floating.png"))
                }
                MacFloatingPlayerController.shared.close()
                model.dismissPlayer()
                playerWindow.orderOut(nil)
            }

            // 3. Settings screen
            let settingsWindow = makeBufferedWindow(size: NSSize(width: 620, height: 560), title: "设置")
            let settingsView = MacSettingsView(model: model)
                .preferredColorScheme(.dark)
                .frame(width: 620, height: 560)
            settingsWindow.contentView = NSHostingView(rootView: settingsView)
            settingsWindow.orderFrontRegardless()
            retainedWindow = settingsWindow
            try? await Task.sleep(for: .seconds(1.0))
            captureWindow(settingsWindow, to: dirURL.appendingPathComponent("mac-settings.png"))

            hostWindow.orderOut(nil)
            settingsWindow.orderOut(nil)
            fputs("[MacDebugTour] completed captures\n", stderr)
            fflush(nil)
            exit(0)
        }
    }

    private struct MacCreditTestRoot: View {
        @Bindable var model: AppModel
        let creditID: Int

        var body: some View {
            NavigationStack(path: $model.discoverPath) {
                MacCreditDetailView(model: model, creditID: creditID, character: true)
                    .sharedBrowseDestinations(model: model)
            }
            .tint(DokiTheme.accent)
        }
    }

    private static func makeBrowseWindow(
        model: AppModel,
        title: String = "Doki",
        appearance: ColorScheme? = nil,
        size: NSSize = NSSize(width: 1200, height: 780)
    ) -> NSWindow {
        let window = makeBufferedWindow(size: size, title: title)
        let root = SharedSessionShell(model: model) {
            MacRootView(model: model)
        }
        .environment(\.dokiPureBlackDark, model.pureBlackDark)
        .environment(\.dokiVisualEffectsLevel, model.visualEffectsLevel)
        .preferredColorScheme(appearance ?? model.appearanceMode.colorScheme)
        .frame(width: size.width, height: size.height)
        window.contentView = NSHostingView(rootView: root)
        return window
    }

    private static func makeBufferedWindow(size: NSSize, title: String) -> NSWindow {
        let win = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: size.width, height: size.height),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = title
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isReleasedWhenClosed = false
        return win
    }

    private static func firstOutlineView(in view: NSView?) -> NSOutlineView? {
        guard let view else { return nil }
        if let outline = view as? NSOutlineView { return outline }
        for child in view.subviews {
            if let found = firstOutlineView(in: child) { return found }
        }
        return nil
    }

    private static func captureWindow(_ window: NSWindow, to url: URL) {
        guard let targetView = window.contentView?.superview ?? window.contentView else { return }
        window.displayIfNeeded()
        targetView.layoutSubtreeIfNeeded()
        let bounds = targetView.bounds
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0,
              let rep = targetView.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        targetView.cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url, options: .atomic)
        fputs("[MacDebugTour] wrote \(url.lastPathComponent)\n", stderr)
    }

    private static func widestScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        var candidates: [NSScrollView] = []
        func walk(_ node: NSView) {
            if let sv = node as? NSScrollView, sv.bounds.width > 300 {
                candidates.append(sv)
            }
            for child in node.subviews { walk(child) }
        }
        walk(view)
        return candidates.max(by: { $0.bounds.width < $1.bounds.width })
    }

    /// Real-data macOS scroll benchmark & visual capture (never sets `usesFixtures`).
    /// Loads live Bangumi catalog/library/calendar/discover data, measures realistic
    /// 60Hz trackpad-step frame times inside the real `MacRootView` (`NavigationSplitView`),
    /// and saves live-data screenshots to `dirURL`.
    private static func runLiveScrollBenchmark(model: AppModel, dirURL: URL) async {
        model.usesFixtures = false
        await model.refreshAfterActivation(entering: true)
        model.catalogBrowser.resume()

        // Wait for live catalog page 0 + load 2 extra pages (~72+ real anime)
        for _ in 0..<40 {
            if !model.catalogBrowser.subjects.isEmpty && !model.catalogBrowser.isLoading {
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        for _ in 0..<2 {
            guard model.catalogBrowser.hasMore else { break }
            let before = model.catalogBrowser.subjects.count
            model.catalogBrowser.loadMore()
            for _ in 0..<30 {
                if model.catalogBrowser.subjects.count > before || !model.catalogBrowser.isLoadingMore {
                    break
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        model.normalizeCalendarSelection()

        let catalogCount = model.catalogBrowser.subjects.count
        let libraryCount = model.allFollowedSubjects.count
        let discoverCount = model.discoverPopularShelfSubjects.count
        fputs("[LiveBench] loaded real data: catalog=\(catalogCount) followed=\(libraryCount) popular=\(discoverCount)\n", stderr)

        // Warm first ~36 real catalog & library posters so we measure steady-state scrolling
        let warmURLs = (model.catalogBrowser.subjects.prefix(36) + model.allFollowedSubjects.prefix(24))
            .compactMap(\.preferredCardPosterURL)
        await withTaskGroup(of: Void.self) { group in
            for url in warmURLs {
                group.addTask {
                    _ = try? await DokiArtworkView.loadImage(at: url, pixelLimit: MacDesignTokens.cardPosterPixelLimit)
                }
            }
        }

        let size = NSSize(width: 1200, height: 780)
        let win = makeBufferedWindow(size: size, title: "Doki · Real-Data Scroll Benchmark")
        win.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(
            rootView: MacRootView(model: model)
                .environment(\.dokiPureBlackDark, false)
                .environment(\.dokiVisualEffectsLevel, .standard)
                .preferredColorScheme(.dark)
                .frame(width: size.width, height: size.height)
        )
        win.contentView = host
        retainedWindow = win
        win.makeKeyAndOrderFront(nil)

        func measureScroll(_ label: String, steps: Int = 140) -> (downP50: Double, downP95: Double, downMax: Double, downDrops: Int, upP50: Double, upP95: Double, upMax: Double, upDrops: Int, docH: CGFloat)? {
            host.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            guard let sv = widestScrollView(in: host), let doc = sv.documentView else {
                fputs("[LiveBench] \(label): no NSScrollView found\n", stderr)
                return nil
            }
            let maxY = max(1, doc.bounds.height - sv.contentView.bounds.height)
            let dist = min(maxY, 6400)
            func pass(down: Bool) -> (Double, Double, Double, Int) {
                var times: [Double] = []
                times.reserveCapacity(steps)
                for s in 1...steps {
                    let frac = down ? (CGFloat(s) / CGFloat(steps)) : (1.0 - CGFloat(s) / CGFloat(steps))
                    let y = dist * frac
                    let t0 = CFAbsoluteTimeGetCurrent()
                    sv.contentView.scroll(to: NSPoint(x: 0, y: y))
                    sv.reflectScrolledClipView(sv.contentView)
                    host.layoutSubtreeIfNeeded()
                    host.displayIfNeeded()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.0005))
                    times.append((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
                }
                let sorted = times.sorted()
                let p50 = sorted[sorted.count / 2]
                let p95 = sorted[Int(Double(sorted.count) * 0.95)]
                let mx = sorted.last ?? 0
                let drops = times.filter { $0 > 16.0 }.count
                return (p50, p95, mx, drops)
            }
            let d = pass(down: true)
            let u = pass(down: false)
            // Scroll back to top cleanly for screenshot
            sv.contentView.scroll(to: .zero)
            sv.reflectScrolledClipView(sv.contentView)
            host.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            fputs(String(format: "[LiveBench] %-22s | docH=%5.0f | DOWN p50=%5.2f p95=%5.2f max=%5.2f drops=%2d/%d | UP p50=%5.2f p95=%5.2f max=%5.2f drops=%2d/%d\n",
                         (label as NSString).utf8String!, doc.bounds.height,
                         d.0, d.1, d.2, d.3, steps,
                         u.0, u.1, u.2, u.3, steps), stderr)
            fflush(nil)
            return (d.0, d.1, d.2, d.3, u.0, u.1, u.2, u.3, doc.bounds.height)
        }

        // 1. Live Catalog (Poster Wall, Dark & Light)
        UserDefaults.standard.set(false, forKey: "doki.mac.catalog.listMode")
        model.selectedTab = .catalog
        try? await Task.sleep(for: .milliseconds(900))
        _ = measureScroll("live-catalog-grid")
        try? await Task.sleep(for: .milliseconds(300))
        captureWindow(win, to: dirURL.appendingPathComponent("live-catalog-grid-dark.png"))

        // Switch to Light mode for Catalog Grid
        win.appearance = NSAppearance(named: .aqua)
        host.rootView = MacRootView(model: model)
            .environment(\.dokiPureBlackDark, false)
            .environment(\.dokiVisualEffectsLevel, .standard)
            .preferredColorScheme(.light)
            .frame(width: size.width, height: size.height)
        try? await Task.sleep(for: .milliseconds(500))
        captureWindow(win, to: dirURL.appendingPathComponent("live-catalog-grid-light.png"))

        // 2. Live Catalog (Rich List, Dark)
        win.appearance = NSAppearance(named: .darkAqua)
        UserDefaults.standard.set(true, forKey: "doki.mac.catalog.listMode")
        host.rootView = MacRootView(model: model)
            .environment(\.dokiPureBlackDark, false)
            .environment(\.dokiVisualEffectsLevel, .standard)
            .preferredColorScheme(.dark)
            .frame(width: size.width, height: size.height)
        try? await Task.sleep(for: .milliseconds(700))
        _ = measureScroll("live-catalog-list")
        captureWindow(win, to: dirURL.appendingPathComponent("live-catalog-list-dark.png"))
        UserDefaults.standard.set(false, forKey: "doki.mac.catalog.listMode")

        // 3. Live Profile (My Library — all 133 real followed anime, Grid & List, Dark & Light)
        UserDefaults.standard.set(false, forKey: "doki.mac.profile.listMode")
        model.selectedTab = .profile
        try? await Task.sleep(for: .milliseconds(700))
        // Switch after initial .task (which defaults .all -> .watching) so we benchmark all followed anime
        model.libraryFilter = .all
        try? await Task.sleep(for: .milliseconds(700))
        _ = measureScroll("live-profile-grid")
        captureWindow(win, to: dirURL.appendingPathComponent("live-profile-grid-dark.png"))

        win.appearance = NSAppearance(named: .aqua)
        host.rootView = MacRootView(model: model)
            .environment(\.dokiPureBlackDark, false)
            .environment(\.dokiVisualEffectsLevel, .standard)
            .preferredColorScheme(.light)
            .frame(width: size.width, height: size.height)
        try? await Task.sleep(for: .milliseconds(400))
        model.libraryFilter = .all
        try? await Task.sleep(for: .milliseconds(400))
        captureWindow(win, to: dirURL.appendingPathComponent("live-profile-grid-light.png"))

        win.appearance = NSAppearance(named: .darkAqua)
        UserDefaults.standard.set(true, forKey: "doki.mac.profile.listMode")
        host.rootView = MacRootView(model: model)
            .environment(\.dokiPureBlackDark, false)
            .environment(\.dokiVisualEffectsLevel, .standard)
            .preferredColorScheme(.dark)
            .frame(width: size.width, height: size.height)
        try? await Task.sleep(for: .milliseconds(400))
        model.libraryFilter = .all
        try? await Task.sleep(for: .milliseconds(500))
        _ = measureScroll("live-profile-list")
        UserDefaults.standard.set(false, forKey: "doki.mac.profile.listMode")

        // 4. Live Discover (Dark)
        win.appearance = NSAppearance(named: .darkAqua)
        model.selectedTab = .discover
        host.rootView = MacRootView(model: model)
            .environment(\.dokiPureBlackDark, false)
            .environment(\.dokiVisualEffectsLevel, .standard)
            .preferredColorScheme(.dark)
            .frame(width: size.width, height: size.height)
        try? await Task.sleep(for: .milliseconds(900))
        _ = measureScroll("live-discover")
        captureWindow(win, to: dirURL.appendingPathComponent("live-discover-dark.png"))

        // 5. Live Calendar (Light)
        win.appearance = NSAppearance(named: .aqua)
        model.selectedTab = .calendar
        host.rootView = MacRootView(model: model)
            .environment(\.dokiPureBlackDark, false)
            .environment(\.dokiVisualEffectsLevel, .standard)
            .preferredColorScheme(.light)
            .frame(width: size.width, height: size.height)
        try? await Task.sleep(for: .milliseconds(800))
        _ = measureScroll("live-calendar")
        captureWindow(win, to: dirURL.appendingPathComponent("live-calendar-light.png"))

        // 6. Live Search ("命运石之门", Light)
        model.selectedTab = .search
        model.searchQuery = "命运石之门"
        await model.searchCatalog(loadMore: false)
        try? await Task.sleep(for: .milliseconds(900))
        _ = measureScroll("live-search")
        captureWindow(win, to: dirURL.appendingPathComponent("live-search-light.png"))

        win.orderOut(nil)
        fputs("[LiveBench] completed\n", stderr)
    }
}
#endif
