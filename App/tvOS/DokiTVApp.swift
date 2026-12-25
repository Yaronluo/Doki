import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAppCore

@main
struct DokiTVApp: App {
    @State private var model: AppModel

    init() {
        PlatformEnvironment.defaultFactory = { .tvOS() }
        #if DEBUG
        // One-shot developer reset, used only for the user's requested clean
        // simulator install. Uninstall clears the sandbox; Keychain survives it.
        if ProcessInfo.processInfo.arguments.contains("--reset-local-credentials") {
            TVCredentialStore.testingNamespace = nil
            let directCleared = TVCredentialStore.clearAll()
            let legacyCleared = DeviceCredentialStore.clearAll()
            let noSavedSecrets = TVCredentialStore.read("bangumi") == nil && TVCredentialStore.read("services") == nil
            TVCredentialStore.testingNamespace = "auth-ui-tests"
            let testCleared = TVCredentialStore.clearAll()
            TVCredentialStore.testingNamespace = nil
            let report = ["directCleared": directCleared, "legacyCleared": legacyCleared,
                          "noSavedSecrets": noSavedSecrets, "testCleared": testCleared]
            let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("doki-reset-status.json")
            try? JSONEncoder().encode(report).write(to: file, options: .atomic)
        }
        #endif
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            AppSessionView(model: model)
                .tint(DokiTheme.accent)
                .environment(\.dokiPureBlackDark, model.pureBlackDark)
                .environment(\.dokiVisualEffectsLevel, model.visualEffectsLevel)
                .environment(\.dokiLoadingAnimationStyle, model.loadingAnimationStyle)
                .onOpenURL { url in
                    model.handleDeepLink(url)
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    DokiArtworkView.clearMemoryCache()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                    model.refreshTopShelfSnapshot()
                }
                .task {
                    await ResourceCache.artwork.setBudget(model.artworkBudgetMB * 1024 * 1024)
                    model.refreshTopShelfSnapshot()
                }
                .preferredColorScheme(model.appearanceMode.colorScheme)
                .overlay(alignment: .top) {
                    if let toast = model.toast {
                        ToastBanner(message: toast.message)
                            .padding(.top, 36)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }
                }
                .animation(.easeOut(duration: 0.22), value: model.toast?.id)
        }
    }
}


/// New installs offer sign-in or explicit local-only access. A saved account
/// opens the local app immediately and is validated in the background.
private struct AppSessionView: View {
    @Bindable var model: AppModel
    var body: some View {
        ZStack {
            if model.permitsAppContent {
                #if DEBUG
                if let destination = TVDebugLaunch.destination {
                    NavigationStack {
                        switch destination {
                        case .credit(let creditID, let character):
                            CreditDetailView(model: model, creditID: creditID, character: character)
                                .onAppear {
                                    model.selectedTab = .discover
                                    model.discoverPath = [.credit(creditID, character)]
                                }
                        case .studio(let personID, let name):
                            TVStudioProfileView(
                                model: model,
                                target: .person(id: personID, fallbackName: name),
                                route: .studioPerson(personID: personID, fallbackName: name)
                            )
                            .onAppear {
                                model.selectedTab = .discover
                                model.discoverPath = [.studioPerson(personID: personID, fallbackName: name)]
                            }
                        }
                    }
                } else {
                    RootTabView(model: model)
                }
                #else
                RootTabView(model: model)
                #endif
            } else {
                NavigationStack {
                    BangumiAuthView(model: model, onboarding: true)
                        .navigationDestination(for: AppRoute.self) { route in
                            // The onboarding screen owns its own stack; only the
                            // two sign-in methods are reachable from it.
                            switch route {
                            case .bangumiEmailLogin: BangumiEmailLoginView(model: model)
                            case .bangumiTokenLogin: BangumiTokenLoginView(model: model)
                            default: EmptyView()
                            }
                        }
                }
            }
        }
        // Toasts may animate elsewhere in the scene. Revoking access must
        // remove protected UIKit hosts immediately, without a fading snapshot
        // or focusable content underneath the login form.
        .transaction { transaction in
            if !model.permitsAppContent {
                transaction.disablesAnimations = true
                transaction.animation = nil
            }
        }
        .task { await model.restoreBangumiAccess() }
        .onChange(of: model.permitsAppContent) { _, allowed in
            if !allowed { model.resetProtectedNavigation() }
        }
        .sheet(item: $model.pendingDeepLinkSubscription) { pending in
            TVDeepLinkSubscriptionConfirmView(model: model, pending: pending)
        }
    }
}

#if DEBUG
private enum TVDebugLaunch {
    enum Destination {
        case credit(Int, character: Bool)
        case studio(id: Int, name: String)
    }

    static var destination: Destination? {
        let arguments = ProcessInfo.processInfo.arguments
        guard ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1" else { return nil }

        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }

        if let raw = value(after: "--demo-credit"), let id = Int(raw) {
            return .credit(id, character: true)
        }
        if let raw = value(after: "--demo-person"), let id = Int(raw) {
            return .credit(id, character: false)
        }
        if let raw = value(after: "--demo-studio"), let id = Int(raw) {
            return .studio(id: id, name: value(after: "--demo-studio-name") ?? "动画厂牌")
        }
        return nil
    }
}
#endif
