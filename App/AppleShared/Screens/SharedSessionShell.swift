import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Shared session gate: login/guest onboarding → platform root content.
struct SharedSessionShell<Content: View>: View {
    @Bindable var model: AppModel
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            if model.permitsAppContent {
                content()
            } else {
                NavigationStack {
                    #if os(macOS)
                    MacAccountView(model: model, onboarding: true)
                    #else
                    SharedBangumiAuthView(model: model, onboarding: true)
                    #endif
                }
                .accessibilityIdentifier("auth-onboarding")
            }
        }
        .transaction { transaction in
            if !model.permitsAppContent {
                transaction.disablesAnimations = true
                transaction.animation = nil
            }
        }
        #if os(iOS)
        .dokiToastOverlay(model: model, bottomPadding: 76)
        #else
        .dokiToastOverlay(model: model)
        #endif
        .task { await model.restoreBangumiAccess() }
        .onChange(of: model.permitsAppContent) { _, allowed in
            if !allowed { model.resetProtectedNavigation() }
        }
        .sheet(item: $model.pendingDeepLinkSubscription) { pending in
            SourceSubscriptionImportSheet(
                model: model,
                initialURL: pending.url,
                initialName: pending.suggestedName
            ) { sub in
                model.showToast("已添加订阅：\(sub.name)")
            }
        }
    }
}
