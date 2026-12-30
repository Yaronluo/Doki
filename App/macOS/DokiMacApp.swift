import SwiftUI
import AppKit
import CoreSpotlight
import DokiCore
import DokiUI
import DokiAppCore

@main
struct DokiMacApp: App {
    @State private var model: AppModel
    @State private var menuBarVisibility = MacMenuBarVisibilityStore.shared

    init() {
        PlatformEnvironment.defaultFactory = { .macOS() }
        MacMainThreadWatchdog.shared.startIfAllowed()
        let createdModel = AppModel()
        _model = State(initialValue: createdModel)
        #if DEBUG
        if ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1",
           ProcessInfo.processInfo.arguments.contains("--demo-dark-horse-artwork") {
            DispatchQueue.main.async {
                MacDebugTour.showDiscoveryTestWindow(model: createdModel)
            }
        }
        if ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1",
           ProcessInfo.processInfo.arguments.contains("--demo-credit-test"),
           let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--demo-credit"),
           index + 1 < ProcessInfo.processInfo.arguments.count,
           let creditID = Int(ProcessInfo.processInfo.arguments[index + 1]) {
            DispatchQueue.main.async {
                MacDebugTour.showCreditTestWindow(model: createdModel, creditID: creditID)
            }
        }
        if ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1",
           let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--demo-detail-subject"),
           index + 1 < ProcessInfo.processInfo.arguments.count {
            let subjectID = ProcessInfo.processInfo.arguments[index + 1]
            DispatchQueue.main.async {
                MacDebugTour.showDetailTestWindow(model: createdModel, subjectID: subjectID)
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--demo-capture-dir") {
            NSApplication.shared.setActivationPolicy(.regular)
            NSApplication.shared.activate(ignoringOtherApps: true)
            DispatchQueue.main.async {
                MacDebugTour.startIfRequested(model: createdModel)
            }
        }
        #endif
        Self.scheduleUITestWindowFix()
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            SharedSessionShell(model: model) {
                MacRootView(model: model)
            }
            .tint(MacSidebarPalette.iconAccent)
            .environment(\.dokiPureBlackDark, model.pureBlackDark)
            .environment(\.dokiVisualEffectsLevel, model.visualEffectsLevel)
            .environment(\.dokiLoadingAnimationStyle, model.loadingAnimationStyle)
            .preferredColorScheme(model.appearanceMode.colorScheme)
            .frame(minWidth: 960, minHeight: 620)
            .task {
                await ResourceCache.artwork.setBudget(model.artworkBudgetMB * 1024 * 1024)
                #if DEBUG
                MacDebugTour.startIfRequested(model: model)
                #endif
            }
            .onAppear {
                Self.scheduleUITestWindowFix()
            }
            .onOpenURL { url in
                handleSpotlightURL(url)
            }
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                handleSpotlightActivity(activity)
            }
            .onContinueUserActivity(DokiHandoffActivity.browseActivityType) { activity in
                _ = DokiHandoffActivity.handle(activity, model: model)
            }
            .onContinueUserActivity(DokiHandoffActivity.playActivityType) { activity in
                _ = DokiHandoffActivity.handle(activity, model: model)
            }
        }
        .defaultSize(width: 1200, height: 780)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("播放") {
                Button("打开本地视频…") {
                    MacLocalVideoImporter.openPanel(into: model)
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("悬浮窗") {
                    guard model.playerRoute != nil else { return }
                    NotificationCenter.default.post(name: .dokiToggleMacFloatingPlayer, object: nil)
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model.playerRoute == nil)
                Button("跳过片头") {
                    guard model.playerRoute != nil else { return }
                    NotificationCenter.default.post(name: .dokiMacSkipIntro, object: nil)
                }
                .disabled(model.playerRoute == nil || model.playbackPreferences.effectiveManualSkipIntroSeconds == nil)
            }
            CommandMenu("看板娘") {
                Button("打开看板娘主视图") {
                    NotificationCenter.default.post(name: .dokiMacOpenAIChat, object: nil)
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])

                Button("切换看板娘面板") {
                    NotificationCenter.default.post(name: .dokiMacToggleAIContextDrawer, object: nil)
                }
                .keyboardShortcut("j", modifiers: [.command])

                Divider()

                Button("开启新话题") {
                    model.ai.startNewTopic()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("停止生成") {
                    model.ai.stopStreaming()
                }
                .keyboardShortcut(".", modifiers: [.command])
                .disabled(!model.ai.isStreaming)
            }
        }

        Settings {
            MacSettingsView(model: model)
                .environment(\.dokiPureBlackDark, model.pureBlackDark)
                .environment(\.dokiVisualEffectsLevel, model.visualEffectsLevel)
                .environment(\.dokiLoadingAnimationStyle, model.loadingAnimationStyle)
                .preferredColorScheme(model.appearanceMode.colorScheme)
                .frame(minWidth: 640, idealWidth: 680, maxWidth: 740, minHeight: 540, idealHeight: 620)
                .dokiToastOverlay(model: model)
        }

        MenuBarExtra(isInserted: menuBarVisibility.binding) {
            #if DEBUG
            if ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1" {
                Text("Doki")
                    .padding()
            } else {
                MacMenuBarSceneContent(model: model)
            }
            #else
            MacMenuBarSceneContent(model: model)
            #endif
        } label: {
            MacMenuBarStatusLabel(model: model)
        }
        .menuBarExtraStyle(.window)
    }

    private func handleSpotlightActivity(_ activity: NSUserActivity) {
        guard let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else {
            return
        }
        if identifier.hasPrefix("subject:") {
            let subjectID = String(identifier.dropFirst("subject:".count))
            model.openSubjectFromAnyTab(subjectID)
        } else if identifier.hasPrefix("history:") {
            let episodeID = String(identifier.dropFirst("history:".count))
            if let ep = model.episode(id: episodeID), let subject = model.subject(id: ep.subjectID) {
                model.presentPlayer(for: subject, episode: ep)
            } else if let position = model.progress(for: episodeID) {
                let subjectID = position.subjectID
                model.openSubjectFromAnyTab(subjectID)
                Task { @MainActor in
                    await model.refreshSubjectMetadata(subjectID)
                    if let subject = model.subject(id: subjectID),
                       let ep = model.episode(id: episodeID) ?? model.nextEpisode(for: subject) {
                        model.presentPlayer(for: subject, episode: ep)
                    }
                }
            } else if let entry = model.playbackHistoryItems.first(where: { $0.id == episodeID }),
                      let sid = entry.subject?.id {
                model.openSubjectFromAnyTab(sid)
            }
        }
    }

    private func handleSpotlightURL(_ url: URL) {
        if let destination = DokiDeepLink.parse(url) {
            switch destination {
            case .subject(let subjectID):
                model.openSubjectFromAnyTab(subjectID)
            case .play(let subjectID, let episodeID):
                let packs = model.listedOfflinePacks()
                if let pack = episodeID.flatMap({ eid in packs.first { $0.episodeID == eid } })
                    ?? packs.first(where: { $0.subjectID == subjectID }) {
                    model.playOfflinePack(pack)
                } else {
                    model.handleDeepLink(url)
                }
            case .tab, .subscribe:
                model.handleDeepLink(url)
            }
            return
        }
        guard url.scheme == "doki" else { return }
        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host == "subject", let id = parts.first {
            model.openSubjectFromAnyTab(id)
        } else if parts.first == "subject", parts.count > 1 {
            model.openSubjectFromAnyTab(parts[1])
        }
    }

    /// XCTest launches can leave the first window with an invalid frame (`inf`),
    /// which makes the entire AX tree invisible to UI tests.
    private static func scheduleUITestWindowFix() {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1" else { return }
        for delay in [0.0, 0.35, 1.0, 2.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                NSApp.activate(ignoringOtherApps: true)
                for window in NSApp.windows {
                    let frame = window.frame
                    if !frame.width.isFinite || frame.width < 200 || !frame.height.isFinite || frame.height < 200 {
                        window.setFrame(NSRect(x: 80, y: 80, width: 1200, height: 780), display: true)
                    }
                    window.makeKeyAndOrderFront(nil)
                }
            }
        }
        #endif
    }
}
