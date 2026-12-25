import SwiftUI
import DokiUI
import DokiAppCore

/// Shared success/failure feedback for iPhone, Mac and sheets. tvOS renders its
/// own `ToastBanner` in `DokiTVApp`; this host exists so every `showToast` call
/// in shared settings/player code is visible on the other platforms too.
struct DokiToastBanner: View {
    let message: String

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background {
            if reduceTransparency {
                Capsule().fill(Color(white: scheme == .dark ? 0.16 : 0.96))
            } else {
                Capsule().fill(.regularMaterial)
            }
        }
        .overlay {
            Capsule().strokeBorder(.primary.opacity(0.10), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("doki-toast")
    }
}

private struct DokiToastOverlayModifier: ViewModifier {
    @Bindable var model: AppModel
    var bottomPadding: CGFloat

    @Environment(\.dokiReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let toast = model.toast {
                    DokiToastBanner(message: toast.message)
                        .padding(.horizontal, 24)
                        .padding(.bottom, bottomPadding)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .bottom).combined(with: .opacity)
                        )
                        .allowsHitTesting(false)
                        .zIndex(10_000)
                }
            }
            .animation(
                reduceMotion ? nil : .easeOut(duration: 0.22),
                value: model.toast?.id
            )
    }
}

extension View {
    /// Adds the shared toast layer. Use the default padding on sheets and a
    /// larger bottom padding on the iOS tab shell so it clears the tab bar.
    func dokiToastOverlay(model: AppModel, bottomPadding: CGFloat = 28) -> some View {
        modifier(DokiToastOverlayModifier(model: model, bottomPadding: bottomPadding))
    }
}
