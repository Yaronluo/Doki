import SwiftUI
import UIKit
import UserNotifications
import DokiCore
import DokiUI
import DokiAppCore

@main
struct DokiiOSApp: App {
    @UIApplicationDelegateAdaptor(IOSAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AppModel

    init() {
        PlatformEnvironment.defaultFactory = { .iOS() }
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            SharedSessionShell(model: model) {
                IOSRootView(model: model)
            }
            .environment(\.dokiPureBlackDark, model.pureBlackDark)
            .environment(\.dokiVisualEffectsLevel, model.visualEffectsLevel)
            .environment(\.dokiLoadingAnimationStyle, model.loadingAnimationStyle)
            .preferredColorScheme(model.appearanceMode.colorScheme)
            .task {
                await ResourceCache.artwork.setBudget(model.artworkBudgetMB * 1024 * 1024)
                model.refreshTopShelfSnapshot()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active || phase == .background {
                    model.refreshTopShelfSnapshot()
                }
            }
            .onOpenURL { url in
                handleDeepLink(url)
            }
            .onContinueUserActivity(DokiHandoffActivity.browseActivityType) { activity in
                _ = DokiHandoffActivity.handle(activity, model: model)
            }
            .onContinueUserActivity(DokiHandoffActivity.playActivityType) { activity in
                _ = DokiHandoffActivity.handle(activity, model: model)
            }
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard let destination = DokiDeepLink.parse(url) else { return }
        switch destination {
        case .subject(let subjectID):
            model.openSubjectFromAnyTab(subjectID)
        case .play(let subjectID, let episodeID):
            let packs = model.listedOfflinePacks()
            if let pack = episodeID.flatMap({ eid in packs.first { $0.episodeID == eid } })
                ?? packs.first(where: { $0.subjectID == subjectID }) {
                model.playOfflinePack(pack)
                return
            }
            model.handleDeepLink(url)
        case .tab, .subscribe:
            model.handleDeepLink(url)
        }
    }
}

final class IOSAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = AiringNotificationDelegate.shared
        return true
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { IOSPlayerOrientation.supportedOrientations(for: window) }
    }
}
