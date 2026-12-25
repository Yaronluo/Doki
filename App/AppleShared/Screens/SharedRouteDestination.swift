import SwiftUI
import DokiCore
import DokiAppCore

/// Shared navigation destinations for iPhone / Mac browse stacks.
struct SharedRouteDestination: View {
    @Bindable var model: AppModel
    let route: AppRoute

    var body: some View {
        switch route {
        case .subject(let id):
            #if os(macOS)
            MacSubjectDetailView(model: model, subjectID: id)
            #elseif os(iOS)
            IOSSubjectDetailView(model: model, subjectID: id)
            #endif
        case .credit(let id, let character):
            #if os(macOS)
            MacCreditDetailView(model: model, creditID: id, character: character)
            #else
            SharedCreditDetailView(model: model, creditID: id, character: character)
            #endif
        case .discoveryShelf(let id):
            #if os(macOS)
            MacDiscoveryShelfView(model: model, shelfID: id)
            #else
            SharedDiscoveryShelfView(model: model, shelfID: id)
            #endif
        case .discoveryCollection(let id):
            #if os(macOS)
            MacDiscoveryDestinationView(model: model, destination: .collection(id))
            #else
            SharedDiscoveryDestinationView(model: model, destination: .collection(id))
            #endif
        case .discoveryAllCollections:
            #if os(macOS)
            MacDiscoveryAllCollectionsView(model: model)
            #else
            SharedDiscoveryAllCollectionsView(model: model)
            #endif
        case .discoveryStudio(let id):
            #if os(macOS)
            MacStudioProfileView(model: model, target: .curated(id))
            #elseif os(iOS)
            IOSStudioProfileView(model: model, target: .curated(id))
            #else
            SharedDiscoveryDestinationView(model: model, destination: .studio(id))
            #endif
        case .studioPerson(let personID, let fallbackName):
            #if os(macOS)
            MacStudioProfileView(model: model, target: .person(id: personID, fallbackName: fallbackName))
            #elseif os(iOS)
            IOSStudioProfileView(model: model, target: .person(id: personID, fallbackName: fallbackName))
            #else
            SharedCreditDetailView(model: model, creditID: personID, character: false)
            #endif
        case .discoveryRanking(let id):
            #if os(macOS)
            MacDiscoveryDestinationView(model: model, destination: .ranking(id))
            #else
            SharedDiscoveryDestinationView(model: model, destination: .ranking(id))
            #endif
        case .discoveryDarkHorses:
            #if os(macOS)
            MacDiscoveryDestinationView(model: model, destination: .darkHorses)
            #else
            SharedDiscoveryDestinationView(model: model, destination: .darkHorses)
            #endif
        case .tagBrowse(let tag):
            #if os(macOS)
            MacTagBrowseView(model: model, tag: tag)
            #elseif os(iOS)
            IOSTagBrowseView(model: model, tag: tag)
            #endif
        case .bangumiAuth:
            #if os(macOS)
            MacAccountView(model: model, onboarding: false)
            #else
            SharedBangumiAuthView(model: model, onboarding: false)
            #endif
        case .bangumiEmailLogin:
            #if os(macOS)
            SharedBangumiEmailLoginView(model: model)
                .macSecondaryFormChrome(title: "邮箱登录")
            #else
            SharedBangumiEmailLoginView(model: model)
            #endif
        case .bangumiTokenLogin:
            #if os(macOS)
            SharedBangumiTokenLoginView(model: model)
                .macSecondaryFormChrome(title: "个人令牌")
            #else
            SharedBangumiTokenLoginView(model: model)
            #endif
        case .playbackHistory, .playbackHistoryManage:
            #if os(macOS)
            MacPlaybackHistoryView(model: model)
            #else
            SharedPlaybackHistoryView(model: model)
            #endif
        case .sourceSettings, .sourceSubscription, .sourceDetail:
            #if os(macOS)
            SharedSourceSettingsView(model: model)
                .macSecondaryFormChrome()
            #else
            SharedSourceSettingsView(model: model)
            #endif
        case .danmakuSettings:
            #if os(macOS)
            SharedDanmakuSettingsView(model: model)
                .macSecondaryFormChrome()
            #else
            SharedDanmakuSettingsView(model: model)
            #endif
        case .integrationSettings, .tmdbTokenEditor, .danmakuCredentialEditor:
            #if os(macOS)
            SharedIntegrationSettingsView(model: model)
                .macSecondaryFormChrome()
            #else
            SharedIntegrationSettingsView(model: model)
            #endif
        case .aiSettings:
            #if os(macOS)
            SharedAISettingsView(model: model)
                .macSecondaryFormChrome()
            #else
            SharedAISettingsView(model: model)
            #endif
        case .storageSettings, .diagnostics:
            #if os(macOS)
            SharedBackupDiagnosticsView(model: model)
                .macSecondaryFormChrome()
            #else
            SharedBackupDiagnosticsView(model: model)
            #endif
        case .appearanceSettings:
            #if os(macOS)
            MacSettingsView(model: model, initialTab: .general)
            #else
            SharedSettingsView(model: model)
            #endif
        #if os(iOS)
        case .notificationSettings:
            SharedNotificationSettingsView(model: model)
        #endif
        case .licenses:
            #if os(macOS)
            SharedLicensesView()
                .macSecondaryFormChrome()
            #else
            SharedLicensesView()
            #endif
        case .about:
            #if os(macOS)
            MacAboutView(model: model)
            #else
            SharedAboutView(model: model)
            #endif
        case .progressSyncSettings:
            #if os(macOS)
            SharedProgressSyncSettingsView(model: model)
                .macSecondaryFormChrome()
            #else
            SharedProgressSyncSettingsView(model: model)
            #endif
        case .offlinePacks:
            #if os(macOS)
            MacOfflinePacksView(model: model)
            #else
            SharedOfflinePacksView(model: model)
            #endif
        default:
            ContentUnavailableView(
                "暂未接入",
                systemImage: "hammer",
                description: Text("请从设置或发现页面进入相关功能。")
            )
        }
    }
}

extension View {
    func sharedBrowseDestinations(model: AppModel) -> some View {
        navigationDestination(for: AppRoute.self) { route in
            SharedRouteDestination(model: model, route: route)
        }
    }
}
