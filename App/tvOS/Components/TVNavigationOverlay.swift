import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAppCore

/// The content keeps its own navigation stacks. This is only the transient
/// navigation layer, with a translucent material that retains scene color.
struct TVNavigationOverlay: View {
    @Bindable var model: AppModel
    var previewActive = false
    let close: () -> Void
    @FocusState private var avatarFocused: Bool
    @State private var trackedFocus: TrackedFocus?
    @State private var keepVisualMenu = false
    @State private var hideVisualMenuTask: Task<Void, Never>?
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    private let contentDestinations: [AppTab] = [.search, .discover, .catalog, .calendar, .profile]
    private let dividerHeight: CGFloat = 18

    private struct TrackedFocus: Equatable {
        let presentationID: Int
        let itemID: String
    }

    private let panelWidth: CGFloat = 360
    private var panelHeight: CGFloat {
        72 + 20
            + CGFloat(contentDestinations.count) * (64 + 10)
            + dividerHeight
            + (64 + 10)
    }

    var body: some View {
        GeometryReader { _ in
            let expanded = model.navigationExpanded
            let searchHidesAvatar = model.selectedTab == .search && model.searchUIIsActive
            let collapsedVisible = !previewActive && !searchHidesAvatar && (model.selectedTab == .discover
                ? (model.discoverHeroVisible && !model.discoverBrowsingShelf)
                : (model.rootHeaderVisible[model.selectedTab] ?? true))
            let visible = expanded || collapsedVisible
            let radius: CGFloat = expanded ? 32 : 36
            let panelMotion: Animation? = reduceMotion ? nil : .spring(response: 0.40, dampingFraction: 1)
            let activeFocusID = trackedFocus?.presentationID == model.navigationPresentationID
                ? (trackedFocus?.itemID ?? "navigation-\(model.selectedTab.rawValue)")
                : "navigation-\(model.selectedTab.rawValue)"
            ZStack(alignment: .topLeading) {
                if expanded {
                    TVContentWall(sections: menuSections, active: true,
                        focusID: "navigation-\(model.selectedTab.rawValue)",
                        horizontalInset: 16, fixedViewport: true, navigationOverlay: true,
                        onFocus: { id in
                            trackedFocus = TrackedFocus(presentationID: model.navigationPresentationID, itemID: id)
                        }, onBoundary: { direction in
                            if direction == .right || direction == .down { close() }
                        })
                        .id(model.navigationPresentationID)
                        .frame(width: panelWidth, height: panelHeight)
                        .transition(.identity)
                } else if visible {
                    if model.selectedTab == .settings {
                        // The settings Form owns the first focus target. Keep the
                        // account chip visible, but do not let its invisible hit
                        // target steal the initial focus; Up/Left still opens the
                        // rail through the focus bridge.
                        Color.clear.frame(width: 250, height: 72)
                            .allowsHitTesting(false)
                    } else {
                        Button { open() } label: { Color.clear.frame(width: 250, height: 72) }
                            .buttonStyle(NavigationButtonStyle()).focusEffectDisabled()
                            .focused($avatarFocused)
                            .accessibilityLabel("\(accountName)，打开导航")
                            .accessibilityIdentifier("navigation-avatar")
                            .onMoveCommand { direction in
                                if direction == .up || direction == .left { open() }
                            }
                            .transition(.identity)
                    }
                }
                if expanded || keepVisualMenu {
                    visualMenu(activeFocusID: activeFocusID)
                        .accessibilityElement(children: .ignore)
                        .accessibilityHidden(true)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: activeFocusID)
                        .frame(width: panelWidth, height: panelHeight, alignment: .topLeading)
                        .opacity(expanded ? 1 : 0)
                        .animation(panelMotion, value: expanded)
                        .allowsHitTesting(false)
                }
                // One persistent identity at fixed coordinates, throughout both directions.
                // Controls underneath own focus; the label never crossfades with a duplicate.
                HStack(spacing: 12) {
                    avatar(size: 44)
                    Text(accountName).font(.system(size: 23, weight: .medium)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                }
                .padding(.horizontal, 14).frame(width: panelWidth - 32, height: 72, alignment: .leading)
                .frame(width: expanded ? panelWidth : 250, height: 72, alignment: .leading)
                .clipped()
                .allowsHitTesting(false).accessibilityHidden(true)
            }
            .frame(width: expanded ? panelWidth : 250,
                   height: expanded ? panelHeight : 72, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .modifier(NavigationMaterial(reduceTransparency: reduceTransparency, radius: radius,
                                         focused: !expanded && avatarFocused))
            .opacity(visible ? 1 : 0)
            .animation(panelMotion, value: expanded)
            .animation(panelMotion, value: visible)
            .allowsHitTesting(visible).disabled(!visible).accessibilityHidden(!visible)
            .padding(.leading, 48).padding(.top, 40)
        }
        .ignoresSafeArea()
        .onChange(of: model.navigationExpanded, initial: true) { _, expanded in
            hideVisualMenuTask?.cancel()
            hideVisualMenuTask = nil
            if expanded {
                keepVisualMenu = true
            } else if keepVisualMenu {
                if reduceMotion {
                    keepVisualMenu = false
                } else {
                    hideVisualMenuTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        guard !Task.isCancelled, !model.navigationExpanded else { return }
                        keepVisualMenu = false
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var accountName: String {
        guard let account = model.accountStatus?.bangumi else { return "未登录" }
        return account.nickname.isEmpty ? account.username : account.nickname
    }

    @ViewBuilder
    private func visualMenu(activeFocusID: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 30)
                .strokeBorder(.white.opacity(activeFocusID == "navigation-account" ? 1 : 0), lineWidth: 3)
                .frame(width: panelWidth - 32, height: 72)
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            ForEach(contentDestinations, id: \.self) { tab in
                navigationRowVisual(tab, focused: activeFocusID == "navigation-\(tab.rawValue)")
                    .frame(width: panelWidth - 32, height: 64)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            Rectangle().fill(Color.white.opacity(0.24))
                .frame(height: 1)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .frame(width: panelWidth, height: dividerHeight, alignment: .top)
            navigationRowVisual(.settings, focused: activeFocusID == "navigation-settings")
                .frame(width: panelWidth - 32, height: 64)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
        }
    }

    private func navigationRowVisual(_ tab: AppTab, focused: Bool) -> some View {
        let isSelected = model.selectedTab == tab
        return HStack(spacing: 16) {
            Capsule()
                .fill(focused ? Color(dokiHex: "0B0C10") : (isSelected ? DokiTheme.accent : .clear))
                .frame(width: 4, height: isSelected || focused ? 24 : 0)
            Image(systemName: tab.systemImage(selected: isSelected || focused))
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(focused ? Color(dokiHex: "0B0C10") : (isSelected ? .white : .white.opacity(0.76)))
                .frame(width: 28)
            Text(tab.title)
                .font(.system(size: 25, weight: isSelected || focused ? .semibold : .medium))
                .foregroundStyle(focused ? Color(dokiHex: "0B0C10") : (isSelected ? .white : .white.opacity(0.84)))
            Spacer()
        }
        .padding(.leading, 14)
        .padding(.trailing, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if focused {
                Capsule().fill(Color.white)
            } else if isSelected {
                Capsule().fill(Color.white.opacity(0.13))
            }
        }
        .shadow(color: .black.opacity(focused ? 0.32 : 0), radius: focused ? 14 : 0, y: focused ? 5 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
    }

    private func navigationRow(_ tab: AppTab) -> TVWallSection {
        TVWallSection(id: "navigation-row-\(tab.rawValue)", size: CGSize(width: panelWidth - 32, height: 64), spacing: 10,
            items: [TVWallItem(id: "navigation-\(tab.rawValue)", label: tab.title, content: { _ in
                AnyView(Color.clear)
            }, select: { model.selectedTab = tab; close() })])
    }

    private var menuSections: [TVWallSection] {
        var sections = [TVWallSection(id: "navigation-account-row", size: CGSize(width: panelWidth - 32, height: 72), spacing: 20,
            items: [TVWallItem(id: "navigation-account", label: accountName, content: { _ in
                AnyView(Color.clear)
            }, select: { model.selectedTab = .profile; close() })])]
        for tab in contentDestinations {
            sections.append(navigationRow(tab))
        }
        sections.append(TVWallSection(id: "navigation-divider", header: AnyView(Color.clear), headerHeight: dividerHeight))
        sections.append(navigationRow(.settings))
        return sections
    }

    private func avatar(size: CGFloat) -> some View {
        Group {
            if let raw = model.accountStatus?.bangumi?.avatar,
               let url = model.bangumiRoutePolicy.imageURL(raw) ?? CatalogSubject.approvedImage(raw) {
                DokiArtworkView(assetName: nil, title: "用户头像", accentHex: "8BB8C8", remoteURL: url)
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable().scaledToFit().foregroundStyle(.primary.opacity(0.85))
                    .padding(2).background(Color.primary.opacity(0.08))
            }
        }.frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
    }
    private func open() {
        guard !model.navigationExpanded else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.88)) { model.navigationExpanded = true }
    }
}

private struct NavigationMaterial: ViewModifier {
    let reduceTransparency: Bool
    var radius: CGFloat = 44
    var focused = false
    func body(content: Content) -> some View {
        content.background {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color(dokiHex: "171920"))
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(Color(dokiHex: "0B0C10").opacity(0.56))
                    )
            }
        }
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.95), lineWidth: 3)
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.28), Color.white.opacity(0.08), Color.white.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.2
                    )
            }
        }
        .shadow(color: .black.opacity(focused ? 0.45 : 0.34), radius: focused ? 24 : 18, y: focused ? 10 : 8)
    }
}

private struct NavigationButtonStyle: ButtonStyle {
    var highlightOnFocus = false
    @Environment(\.isFocused) private var focused
    @Environment(\.dokiReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .overlay {
                if highlightOnFocus, focused {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.92), lineWidth: 3)
                }
            }
            .scaleEffect(highlightOnFocus && focused ? 1.025 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
    }
}

/// Focus boundary events cover both directional clicks and touchpad swipes.
/// Normal movement between content cards and menu rows remains system-owned.
struct TVNavigationFocusBridge: ViewModifier {
    let enabled: Bool
    let expanded: Bool
    let open: () -> Void
    let close: () -> Void
    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: UIFocusSystem.movementDidFailNotification)) { notification in
            guard enabled,
                  let context = notification.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext,
                  // A native sheet / full-screen cover owns its own focus
                  // island. An Up/Left failure at its edge must not open the
                  // page's navigation rail behind the presentation.
                  !context.dokiFocusIsInPresentation else { return }
            let heading = context.focusHeading
            if !expanded, !(context.previouslyFocusedView is TVWallCell),
               heading.contains(.up) || heading.contains(.left) { open() }
        }
    }
}

private extension UIFocusUpdateContext {
    /// True while the failed move happened inside a presented controller
    /// (system sheet, full-screen cover or action panel) rather than the root
    /// page. The presenting root may be a hosting controller inside the focus
    /// root, so prefer the responder chain and fall back to the window root.
    var dokiFocusIsInPresentation: Bool {
        guard let view = previouslyFocusedView else { return false }
        if let root = view.window?.rootViewController, root.presentedViewController != nil {
            return true
        }
        var responder: UIResponder? = view
        while let current = responder {
            if let controller = current as? UIViewController,
               controller.presentingViewController != nil {
                return true
            }
            responder = current.next
        }
        return false
    }
}
