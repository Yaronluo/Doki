import AppKit
import SwiftUI
import Observation
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

extension Notification.Name {
    static let dokiMacOpenAIChat = Notification.Name("doki.mac.openAIChat")
    static let dokiMacToggleAIContextDrawer = Notification.Name("doki.mac.toggleAIContextDrawer")
    static let dokiMacOpenAIContext = Notification.Name("doki.mac.openAIContext")
    static let dokiMacCloseAIContextDrawer = Notification.Name("doki.mac.closeAIContextDrawer")
    static let dokiMacSetVisibleAIContext = Notification.Name("doki.mac.setVisibleAIContext")
}

private struct DokiMacOpenAIContextKey: EnvironmentKey {
    static let defaultValue: (@MainActor (AIPageContext) -> Void)? = nil
}

extension EnvironmentValues {
    var dokiOpenAIContext: (@MainActor (AIPageContext) -> Void)? {
        get { self[DokiMacOpenAIContextKey.self] }
        set { self[DokiMacOpenAIContextKey.self] = newValue }
    }
}

@MainActor
@Observable
final class MacAICompanionHostState {
    var isShowingMainChat = false
    var mainChatPath: [AppRoute] = []
    var isContextDrawerOpen = false
    var contextDrawerContext: AIPageContext? = nil
    /// Tracks the currently visible Subject / Studio / Broadcast page so `⌘J`
    /// can open the contextual AI floating drawer directly for the page on screen.
    var activeVisibleContext: AIPageContext? = nil

    var isContextDrawerVisible: Bool {
        isContextDrawerOpen && (!isShowingMainChat || !mainChatPath.isEmpty)
    }

    static func floatingDrawerWidth(forWindowWidth windowWidth: CGFloat) -> CGFloat {
        min(384, max(336, (windowWidth * 0.33).rounded()))
    }

    func openMainChat(preservingContext context: AIPageContext? = nil) {
        isContextDrawerOpen = false
        contextDrawerContext = nil
        mainChatPath.removeAll()
        isShowingMainChat = true
        _ = context
    }

    func openContextDrawer(_ context: AIPageContext? = nil) {
        if isShowingMainChat && mainChatPath.isEmpty {
            isShowingMainChat = false
        }
        contextDrawerContext = context
        isContextDrawerOpen = true
    }

    func closeContextDrawer() {
        isContextDrawerOpen = false
        contextDrawerContext = nil
    }

    func clearContextDrawerBinding() {
        contextDrawerContext = nil
    }
}

enum MacSidebarPalette {
    /// Adaptive berry-rose / soft sakura icon tint matching Bgmori's macOS 27
    /// verified sidebar palette: deep berry rose in Light Mode (`#C7335E`) for
    /// crisp contrast over both translucent glass and soft sakura selection,
    /// and luminous sakura pink (`#FF87A3`) in Dark Mode.
    static var iconAccentNSColor: NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 1.00, green: 0.53, blue: 0.64, alpha: 1)
                : NSColor(srgbRed: 0.78, green: 0.20, blue: 0.37, alpha: 1)
        }
    }

    static var iconAccent: Color {
        Color(nsColor: iconAccentNSColor)
    }
}

struct MacSidebarFooterSnapshot: Equatable, Sendable {
    let displayName: String
    let subtitle: String
    let avatarURL: URL?
    let isSignedIn: Bool
    let isExpired: Bool
    let pendingCount: Int
}

struct MacSidebarAiringItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let posterAsset: String?
    let posterURL: URL?
    let accentHex: String
    let isNextUp: Bool
}

struct MacSidebarScheduleSnapshot: Equatable, Sendable {
    let sectionTitle: String
    let items: [MacSidebarAiringItem]
}

struct MacRootView: View {
    @Bindable var model: AppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var aiHost = MacAICompanionHostState()

    static let macBrowseTabs: [AppTab] = [.discover, .catalog, .calendar, .search]

    static func normalizedSidebarTab(_ tab: AppTab) -> AppTab {
        switch tab {
        case .settings: .discover
        case .library: .profile
        default: tab
        }
    }

    static func macSidebarTitle(for tab: AppTab) -> String {
        tab == .calendar ? "放送" : tab.title
    }

    static func macSidebarSystemImage(for tab: AppTab, selected: Bool) -> String {
        tab.systemImage(selected: selected)
    }

    static func makeSidebarSchedule(
        from schedule: (title: String, isPersonal: Bool, items: [DiscoveryScheduleItem])
    ) -> MacSidebarScheduleSnapshot? {
        let visible = Array(schedule.items.prefix(3))
        guard !visible.isEmpty else { return nil }

        let hasToday = visible.contains { $0.dayLabel == "今天" }
        let hasTomorrow = visible.contains { $0.dayLabel == "明天" }
        let sectionTitle: String
        if hasToday && hasTomorrow {
            sectionTitle = schedule.isPersonal ? "追更排期" : "近期放送"
        } else if hasToday {
            sectionTitle = schedule.isPersonal ? "今日追更" : "今日放送"
        } else if hasTomorrow {
            sectionTitle = "明日预告"
        } else {
            sectionTitle = "近期放送"
        }

        let items = visible.map { item in
            MacSidebarAiringItem(
                id: item.subject.id,
                title: item.subject.title,
                subtitle: sidebarAiringSubtitle(for: item),
                posterAsset: item.subject.posterAsset,
                posterURL: item.subject.preferredCardPosterURL,
                accentHex: item.subject.accentHex,
                isNextUp: item.isNext
            )
        }
        return MacSidebarScheduleSnapshot(sectionTitle: sectionTitle, items: items)
    }

    static func sidebarAiringSubtitle(for item: DiscoveryScheduleItem) -> String {
        let rawTime = item.timeLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if item.dayLabel == "明天" {
            if rawTime.hasPrefix("明 ") {
                return "明日 " + rawTime.dropFirst(2)
            }
            return rawTime.isEmpty ? "明日更新" : rawTime
        }
        if rawTime.isEmpty {
            return "今日放送"
        }
        let isClock = rawTime.contains(":")
        if isClock {
            if item.isNext {
                return "\(rawTime) · 下一部"
            }
            if item.statusLabel == "今日已播" {
                return "\(rawTime) · 已播"
            }
            return rawTime
        }
        return rawTime
    }

    private func openAIContextDrawer(_ context: AIPageContext?) {
        if let context {
            model.ai.stagePageContext(context)
        } else {
            model.ai.clearPageContext()
        }
        aiHost.openContextDrawer(context)
    }

    private func closeAIContextDrawer(clearingContext: Bool = true) {
        aiHost.closeContextDrawer()
        if clearingContext {
            model.ai.clearPageContext()
        }
    }

    private func openAIMainChat(preservingContext context: AIPageContext? = nil) {
        if let context {
            model.ai.stagePageContext(context)
        } else {
            model.ai.clearPageContext()
        }
        aiHost.openMainChat(preservingContext: context)
    }

    private func leaveAIToBrowse() {
        if aiHost.isContextDrawerOpen {
            aiHost.closeContextDrawer()
        }
        if aiHost.isShowingMainChat {
            aiHost.isShowingMainChat = false
        }
        model.ai.clearPageContext()
    }

    private func toggleAIContextDrawer(for context: AIPageContext) {
        if aiHost.isContextDrawerVisible && aiHost.contextDrawerContext == context {
            closeAIContextDrawer()
        } else {
            openAIContextDrawer(context)
        }
    }

    var body: some View {
        // Keep catalog/follow/sync observation inside `MacSidebarColumn`, and
        // keep AI floating drawer observation isolated inside
        // `MacAIFloatingDrawerOverlay` so opening/closing the drawer runs as a
        // pure GPU compositor animation with zero split-view or toolbar relayout.
        NavigationSplitView(columnVisibility: $columnVisibility) {
            MacSidebarColumn(
                model: model,
                aiHost: aiHost,
                onOpenMainChat: { openAIMainChat() },
                onLeaveAI: { leaveAIToBrowse() }
            )
        } detail: {
            MacDetailPane(
                model: model,
                aiHost: aiHost,
                onToggleAIContext: toggleAIContextDrawer(for:)
            )
        }
        .navigationSplitViewStyle(.balanced)
        .overlay(alignment: .trailing) {
            MacAIFloatingDrawerOverlay(
                model: model,
                aiHost: aiHost,
                onCloseDrawer: { closeAIContextDrawer() },
                onExpandMainChat: { ctx in openAIMainChat(preservingContext: ctx) }
            )
        }
        .environment(aiHost)
        .background(Color(nsColor: .windowBackgroundColor))
        .background {
            MacLifecycleObserver(model: model)
        }
        .environment(\.dokiOpenAIContext) { @MainActor context in
            toggleAIContextDrawer(for: context)
        }
        .onReceive(NotificationCenter.default.publisher(for: .dokiMacOpenAIChat)) { _ in
            openAIMainChat()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dokiMacOpenAIContext)) { note in
            let context = note.object as? AIPageContext
            if context == nil, aiHost.isContextDrawerVisible, aiHost.contextDrawerContext == nil {
                closeAIContextDrawer()
            } else {
                openAIContextDrawer(context)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dokiMacCloseAIContextDrawer)) { _ in
            closeAIContextDrawer()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dokiMacSetVisibleAIContext)) { note in
            aiHost.activeVisibleContext = note.object as? AIPageContext
        }
        .onReceive(NotificationCenter.default.publisher(for: .dokiMacToggleAIContextDrawer)) { _ in
            guard NSApp.keyWindow?.identifier?.rawValue != "doki-mac-player-window" else { return }
            if aiHost.isContextDrawerVisible {
                closeAIContextDrawer()
            } else if let visibleCtx = aiHost.activeVisibleContext {
                openAIContextDrawer(visibleCtx)
            } else if aiHost.isShowingMainChat && aiHost.mainChatPath.isEmpty {
                leaveAIToBrowse()
            } else {
                openAIMainChat()
            }
        }
        .macPlaybackPresentation(model: model)
        .task {
            #if DEBUG
            MacDebugLaunch.apply(to: model, aiHost: aiHost)
            #endif
        }
    }
}

#if DEBUG
@MainActor
private enum MacDebugLaunch {
    /// UI-test-only deep link shared with the iPhone/tvOS `--demo-studio`
    /// captures, so a real studio page can be opened without fixture clicks.
    static func apply(to model: AppModel, aiHost: MacAICompanionHostState) {
        guard ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1" else { return }
        let arguments = ProcessInfo.processInfo.arguments

        if arguments.contains("--demo-ai-chat") {
            aiHost.openMainChat()
            return
        }

        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
                return nil
            }
            return arguments[index + 1]
        }

        if let raw = value(after: "--demo-studio"), let id = Int(raw) {
            model.selectedTab = .discover
            model.discoverPath = [
                .studioPerson(
                    personID: id,
                    fallbackName: value(after: "--demo-studio-name") ?? "动画厂牌"
                )
            ]
        }
    }
}
#endif

/// Sidebar-owned snapshots: this view observes the broad catalog/account
/// collections, but its updates stay inside the leading split-view column.
private struct MacSidebarColumn: View {
    let model: AppModel
    @Bindable var aiHost: MacAICompanionHostState
    let onOpenMainChat: () -> Void
    let onLeaveAI: () -> Void
    @Environment(\.openSettings) private var openSettings

    private var footerSnapshot: MacSidebarFooterSnapshot {
        let pendingCount = model.bangumiPendingSyncCount
        let subtitle: String
        if model.accountSessionExpired {
            subtitle = "授权已过期"
        } else if model.isBangumiSignedIn {
            if model.bangumiHasSyncFailure {
                subtitle = pendingCount > 0 ? "同步失败 · \(pendingCount) 项" : "同步异常"
            } else if model.accountError != nil {
                subtitle = "Bangumi 同步异常"
            } else {
                subtitle = pendingCount == 0 ? "Bangumi · 已同步" : "\(pendingCount) 项待同步"
            }
        } else {
            subtitle = "游客模式 · 点击登录"
        }
        return MacSidebarFooterSnapshot(
            displayName: model.profileDisplayName,
            subtitle: subtitle,
            avatarURL: model.profileAvatarURL,
            isSignedIn: model.isBangumiSignedIn,
            isExpired: model.accountSessionExpired,
            pendingCount: pendingCount
        )
    }

    private var sidebarSchedule: MacSidebarScheduleSnapshot? {
        MacRootView.makeSidebarSchedule(from: model.discoverSchedule)
    }

    private var isCinemaDiscoverActive: Bool {
        !aiHost.isShowingMainChat
            && MacRootView.normalizedSidebarTab(model.selectedTab) == .discover
            && model.discoverPath.isEmpty
    }

    var body: some View {
        MacSidebarView(
            selectedTab: MacRootView.normalizedSidebarTab(model.selectedTab),
            isAIChatSelected: aiHost.isShowingMainChat,
            isCinemaDiscoverActive: isCinemaDiscoverActive,
            aiPersona: model.ai.activePersona,
            isAIStreaming: model.ai.isStreaming,
            onSelect: { tab in
                onLeaveAI()
                model.selectedTab = tab
            },
            onSelectAIChat: {
                onOpenMainChat()
            },
            schedule: sidebarSchedule,
            onOpenSubject: { subjectID in
                onLeaveAI()
                model.openSubjectFromAnyTab(subjectID)
            },
            footer: footerSnapshot,
            onTapAccount: {
                onLeaveAI()
                if MacRootView.normalizedSidebarTab(model.selectedTab) == .profile {
                    model.profilePath.append(.bangumiAuth)
                } else {
                    model.selectedTab = .profile
                }
            },
            onSyncNow: {
                Task { await model.syncAll(trigger: .manual) }
            },
            onOpenSettings: { openSettings() }
        )
    }
}

/// Isolated sidebar view: depends solely on lightweight value snapshots (never
/// `scenePhase`, Spotlight counts, or detail geometry) so background/foreground
/// transitions never rebuild the backing `NSOutlineView`.
///
/// Explicitly constructs each `Label` with `Text` + monochrome `Image` and
/// `.labelStyle(.titleAndIcon)` instead of `Label(_:systemImage:)` so macOS 27
/// Stage Manager / window restore never drops or flashes unselected icons.
struct MacSidebarView: View {
    let selectedTab: AppTab
    var isAIChatSelected: Bool = false
    var isCinemaDiscoverActive: Bool = false
    var aiPersona: AIPersona = .dokiDefault
    var isAIStreaming: Bool = false
    let onSelect: (AppTab) -> Void
    var onSelectAIChat: (() -> Void)? = nil
    var schedule: MacSidebarScheduleSnapshot? = nil
    var onOpenSubject: ((String) -> Void)? = nil
    var footer: MacSidebarFooterSnapshot? = nil
    var onTapAccount: (() -> Void)? = nil
    var onSyncNow: (() -> Void)? = nil
    var onOpenSettings: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Namespace private var selectionPillNamespace

    static func personaDisplayName(for persona: AIPersona) -> String {
        let trimmed = persona.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "助手" : trimmed
    }

    private var personaDisplayName: String {
        Self.personaDisplayName(for: aiPersona)
    }

    private var activeSelectionDestination: MacSidebarDestination {
        MacSidebarDestination.resolve(selectedTab: selectedTab, isShowingMainChat: isAIChatSelected)
    }

    private func sectionHeader(_ title: String, topPadding: CGFloat = 14) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, topPadding)
            .padding(.bottom, 5)
            .accessibilityAddTraits(.isHeader)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 2) {
                sectionHeader("浏览", topPadding: 6)
                ForEach(MacRootView.macBrowseTabs, id: \.self) { tab in
                    MacSidebarNavRow(
                        tab: tab,
                        isSelected: !isAIChatSelected && selectedTab == tab,
                        selectionNamespace: selectionPillNamespace,
                        action: {
                            if isAIChatSelected || tab != selectedTab {
                                onSelect(tab)
                            }
                        }
                    )
                    .accessibilityIdentifier("mac-sidebar-\(tab.rawValue)")
                }

                if let onSelectAIChat {
                    sectionHeader("助手")
                    MacSidebarAINavRow(
                        persona: aiPersona,
                        displayName: personaDisplayName,
                        isSelected: isAIChatSelected,
                        isStreaming: isAIStreaming,
                        selectionNamespace: selectionPillNamespace,
                        action: onSelectAIChat
                    )
                    .accessibilityIdentifier("mac-sidebar-ai")
                }

                sectionHeader("个人")
                MacSidebarNavRow(
                    tab: .profile,
                    isSelected: !isAIChatSelected && selectedTab == .profile,
                    selectionNamespace: selectionPillNamespace,
                    action: {
                        if isAIChatSelected || selectedTab != .profile {
                            onSelect(.profile)
                        }
                    }
                )
                .accessibilityIdentifier("mac-sidebar-profile")

                if let schedule, !schedule.items.isEmpty, let onOpenSubject {
                    sectionHeader(schedule.sectionTitle, topPadding: 18)
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(schedule.items) { item in
                            MacSidebarTonightRow(item: item) {
                                onOpenSubject(item.id)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
            .animation(reduceMotion ? nil : MacMotion.sidebarSelection, value: activeSelectionDestination)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let footer, let onTapAccount {
                MacSidebarAccountCapsule(
                    footer: footer,
                    onTap: onTapAccount,
                    onSyncNow: onSyncNow,
                    onOpenSettings: onOpenSettings
                )
            }
        }
        .navigationSplitViewColumnWidth(min: 186, ideal: 206, max: 248)
        .navigationTitle("Doki")
    }
}

private struct MacSidebarNavButtonStyle: ButtonStyle {
    @Environment(\.dokiReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Refined sidebar navigation row: cross-section sliding neutral gray glass
/// selection pill (`matchedGeometryEffect`), hierarchical SF Symbol depth, and
/// tailored SF Symbol hover micro-animations that respect Reduce Motion.
private struct MacSidebarNavRow: View {
    let tab: AppTab
    let isSelected: Bool
    let selectionNamespace: Namespace.ID
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var hoverTick = 0

    private var title: String {
        MacRootView.macSidebarTitle(for: tab)
    }

    private var symbolName: String {
        MacRootView.macSidebarSystemImage(for: tab, selected: isSelected)
    }

    private var selectedPillFill: Color {
        Color.primary.opacity(scheme == .dark ? 0.165 : 0.115)
    }

    private var selectedPillStroke: Color {
        scheme == .dark ? Color.white.opacity(0.13) : Color.primary.opacity(0.08)
    }

    private var hoverPillFill: Color {
        hovering && !isSelected
            ? Color.primary.opacity(scheme == .dark ? 0.085 : 0.055)
            : .clear
    }

    private var iconForeground: Color {
        if isSelected {
            return Color.primary.opacity(0.96)
        }
        return Color.primary.opacity(hovering ? 0.92 : 0.68)
    }

    private var labelForeground: Color {
        if isSelected {
            return Color.primary
        }
        return Color.primary.opacity(hovering ? 0.96 : 0.82)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8.5, style: .continuous)
        Button(action: action) {
            HStack(spacing: 9) {
                animatedIcon
                    .frame(width: 20, height: 20)

                Text(title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(labelForeground)
                    .lineLimit(1)
                    .offset(x: hovering && !isSelected && !reduceMotion ? 1.5 : 0)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background {
                ZStack {
                    shape.fill(hoverPillFill)
                    if isSelected {
                        shape
                            .fill(selectedPillFill)
                            .overlay {
                                shape.strokeBorder(selectedPillStroke, lineWidth: 0.6)
                            }
                            .matchedGeometryEffect(
                                id: "doki-mac-sidebar-selection-pill",
                                in: selectionNamespace
                            )
                    }
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(MacSidebarNavButtonStyle())
        .onHover { inside in
            if inside && !hovering && !reduceMotion {
                hoverTick &+= 1
            }
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                    hovering = inside
                }
            }
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var animatedIcon: some View {
        let base = Image(systemName: symbolName)
            .font(.system(size: 14.5, weight: isSelected ? .semibold : .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(iconForeground)
            .contentTransition(.symbolEffect(.replace.offUp))

        if reduceMotion {
            base
        } else {
            switch tab {
            case .discover:
                base
                    .symbolEffect(.wiggle.clockwise.byLayer, value: hoverTick)
                    .scaleEffect(hovering ? 1.07 : 1.0)
            case .catalog:
                base
                    .symbolEffect(.bounce.up.byLayer, value: hoverTick)
                    .scaleEffect(hovering ? 1.05 : 1.0)
            case .calendar:
                base
                    .symbolEffect(.wiggle.byLayer, value: hoverTick)
                    .scaleEffect(hovering ? 1.06 : 1.0)
            case .search:
                base
                    .symbolEffect(.bounce.byLayer, value: hoverTick)
                    .scaleEffect(hovering ? 1.08 : 1.0)
            default:
                base
                    .symbolEffect(.bounce.byLayer, value: hoverTick)
                    .scaleEffect(hovering ? 1.06 : 1.0)
            }
        }
    }
}

private struct MacSidebarAINavRow: View {
    let persona: AIPersona
    let displayName: String
    let isSelected: Bool
    let isStreaming: Bool
    let selectionNamespace: Namespace.ID
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var hoverTick = 0

    private var selectedPillFill: Color {
        Color.primary.opacity(scheme == .dark ? 0.165 : 0.115)
    }

    private var selectedPillStroke: Color {
        scheme == .dark ? Color.white.opacity(0.13) : Color.primary.opacity(0.08)
    }

    private var hoverPillFill: Color {
        hovering && !isSelected
            ? Color.primary.opacity(scheme == .dark ? 0.085 : 0.055)
            : .clear
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8.5, style: .continuous)
        Button(action: action) {
            HStack(spacing: 9) {
                Group {
                    if persona.customAvatarData == nil && persona.avatarURL == nil {
                        let sparkle = Image(systemName: "sparkles")
                            .font(.system(size: 14.5, weight: isSelected ? .semibold : .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.primary.opacity(isSelected ? 0.96 : (hovering ? 0.92 : 0.68)))
                        if reduceMotion {
                            sparkle
                        } else {
                            sparkle
                                .symbolEffect(.bounce.byLayer, value: hoverTick)
                                .scaleEffect(hovering ? 1.08 : 1.0)
                        }
                    } else {
                        SharedAIAvatar(persona: persona, size: 20)
                            .overlay {
                                Circle()
                                    .strokeBorder(
                                        Color.primary.opacity(hovering || isSelected ? 0.28 : 0.16),
                                        lineWidth: 0.75
                                    )
                            }
                            .shadow(color: .black.opacity(hovering || isSelected ? 0.20 : 0.08), radius: hovering || isSelected ? 4 : 2, y: 1)
                            .scaleEffect(reduceMotion ? 1.0 : (hovering ? 1.10 : (isSelected ? 1.04 : 1.0)))
                            .rotationEffect(.degrees(hovering && !reduceMotion ? -6 : 0))
                    }
                }
                .frame(width: 20, height: 20)

                Text(displayName)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(hovering ? 0.96 : 0.82))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .offset(x: hovering && !isSelected && !reduceMotion ? 1.5 : 0)

                Spacer(minLength: 0)

                if isStreaming {
                    SharedAIProcessPulseDot(tint: SharedAITheme.accent, size: 5)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background {
                ZStack {
                    shape.fill(hoverPillFill)
                    if isSelected {
                        shape
                            .fill(selectedPillFill)
                            .overlay {
                                shape.strokeBorder(selectedPillStroke, lineWidth: 0.6)
                            }
                            .matchedGeometryEffect(
                                id: "doki-mac-sidebar-selection-pill",
                                in: selectionNamespace
                            )
                    }
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(MacSidebarNavButtonStyle())
        .onHover { inside in
            if inside && !hovering && !reduceMotion {
                hoverTick &+= 1
            }
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.74)) {
                    hovering = inside
                }
            }
        }
        .help(displayName)
        .accessibilityLabel(displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct MacSidebarAiringButtonStyle: ButtonStyle {
    @Environment(\.dokiReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct MacSidebarTonightRow: View {
    let item: MacSidebarAiringItem
    let onOpen: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var hoverAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.16)
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                posterThumbnail

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    HStack(spacing: 4) {
                        if item.isNextUp {
                            Circle()
                                .fill(MacDesignTokens.accent(for: scheme))
                                .frame(width: 5, height: 5)
                        }
                        Text(item.subtitle)
                            .font(.caption2.weight(item.isNextUp ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(item.isNextUp ? MacDesignTokens.accent(for: scheme) : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 8)
                    .opacity(hovering ? 0.72 : 0)
                    .offset(x: hovering || reduceMotion ? 0 : -2)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .background(
                hovering ? Color.primary.opacity(scheme == .dark ? 0.085 : 0.055) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(hoverAnimation, value: hovering)
        }
        .buttonStyle(MacSidebarAiringButtonStyle())
        .onHover { inside in
            hovering = inside
        }
        .help("\(item.title) · \(item.subtitle)")
        .accessibilityIdentifier("mac-sidebar-airing-\(item.id)")
    }

    @ViewBuilder
    private var posterThumbnail: some View {
        Group {
            if item.posterURL != nil || item.posterAsset != nil {
                DokiArtworkView(
                    assetName: item.posterAsset,
                    title: "",
                    accentHex: item.accentHex,
                    remoteURL: item.posterURL,
                    retainWhileLoading: true,
                    pixelLimit: 120,
                    animateTransition: true
                )
                .scaleEffect(hovering && !reduceMotion ? 1.04 : 1.0)
            } else {
                ZStack {
                    Color(dokiHex: item.accentHex).opacity(scheme == .dark ? 0.28 : 0.16)
                    Image(systemName: "tv")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 24, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .strokeBorder(
                    Color.primary.opacity(hovering ? (scheme == .dark ? 0.26 : 0.16) : (scheme == .dark ? 0.16 : 0.10)),
                    lineWidth: 0.5
                )
        }
    }
}

private struct MacSidebarAccountCapsule: View {
    let footer: MacSidebarFooterSnapshot
    let onTap: () -> Void
    let onSyncNow: (() -> Void)?
    let onOpenSettings: (() -> Void)?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let dotColor: Color = if footer.isExpired {
            .orange
        } else if footer.isSignedIn {
            footer.pendingCount == 0 ? MacDesignTokens.live(for: scheme) : .orange
        } else {
            .secondary.opacity(0.55)
        }

        Button(action: onTap) {
            HStack(spacing: 9) {
                ZStack(alignment: .bottomTrailing) {
                    if let avatarURL = footer.avatarURL {
                        DokiArtworkView(
                            assetName: nil,
                            title: footer.displayName,
                            accentHex: "2C2D36",
                            remoteURL: avatarURL,
                            retainWhileLoading: true,
                            pixelLimit: 96,
                            animateTransition: true
                        )
                        .frame(width: 30, height: 30)
                        .clipShape(Circle())
                    } else {
                        ZStack {
                            Circle()
                                .fill(MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency))
                            Image(systemName: footer.isSignedIn ? "person.fill" : "person")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 30, height: 30)
                    }

                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                        .overlay {
                            Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                        }
                        .offset(x: 1, y: 1)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(footer.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(footer.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(hovering ? .secondary : .tertiary)
                    .offset(x: hovering && !reduceMotion ? 2 : 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency)
                    .opacity(hovering ? 1.35 : 1.0),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(MacDesignTokens.hairline(for: scheme, hovering: hovering), lineWidth: hovering ? 0.9 : 0.6)
            }
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.98))
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .contextMenu {
            if footer.isSignedIn, let onSyncNow {
                Button {
                    onSyncNow()
                } label: {
                    Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            if let onOpenSettings {
                Button {
                    onOpenSettings()
                } label: {
                    Label("打开设置…", systemImage: "gearshape")
                }
            }
        }
        .accessibilityIdentifier("mac-sidebar-account-capsule")
    }
}

/// Hosts foreground activation, connectivity recovery, and Spotlight indexing
/// outside `NavigationSplitView` so lifecycle state mutations never invalidate
/// the sidebar list.
private struct MacLifecycleObserver: View {
    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var connectivity = NetworkState()
    /// Sidebar/tab changes restart the lifecycle task; only an app foreground
    /// transition may rotate the personal discovery rows.
    @State private var handledForegroundActivation = false

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: [String(describing: scenePhase), model.catalogReadIdentity]) {
                guard scenePhase == .active else { return }
                let entering = !handledForegroundActivation
                handledForegroundActivation = true
                await model.refreshAfterActivation(entering: entering)
                // Spotlight is best-effort and must never block first paint / UITest cold start.
                SpotlightIndexer.shared.scheduleRefresh(from: model)
                model.prepareContinueWatchingStills()
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(model.nextAutomaticRefreshDelay())) } catch { return }
                    await model.refreshAfterActivation(entering: false)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase != .active else { return }
                handledForegroundActivation = false
                model.flushPendingWrites()
                model.flushSourceHealth()
            }
            .onChange(of: connectivity.online) { wasOnline, online in
                guard online, !wasOnline, scenePhase == .active else { return }
                Task { await model.refreshAfterActivation(entering: false, recoveringNetwork: true) }
            }
            .onChange(of: model.followOverrides.count) { _, _ in
                guard model.playerRoute == nil else { return }
                SpotlightIndexer.shared.scheduleRefresh(from: model)
            }
            .onChange(of: model.progress.positions.count) { _, _ in
                guard model.playerRoute == nil else { return }
                SpotlightIndexer.shared.scheduleRefresh(from: model)
            }
            .onChange(of: model.playerRoute == nil) { wasClosed, isClosed in
                MacMainThreadWatchdog.shared.updateContext(isClosed ? "tab:\(model.selectedTab.rawValue)" : "player:active")
                if !wasClosed && isClosed {
                    SpotlightIndexer.shared.scheduleRefresh(from: model)
                }
            }
            .onChange(of: model.selectedTab) { _, tab in
                MacMainThreadWatchdog.shared.updateContext(model.playerRoute == nil ? "tab:\(tab.rawValue)" : "player:active")
                if tab == .library {
                    model.selectedTab = .profile
                }
            }
    }
}

enum MacSidebarDestination: Equatable, Hashable, CaseIterable, Sendable {
    case discover
    case catalog
    case calendar
    case search
    case profile
    case aiChat

    static func resolve(selectedTab: AppTab, isShowingMainChat: Bool) -> MacSidebarDestination {
        if isShowingMainChat {
            return .aiChat
        }
        switch selectedTab {
        case .discover, .settings: return .discover
        case .catalog: return .catalog
        case .calendar: return .calendar
        case .search: return .search
        case .library, .profile: return .profile
        }
    }
}

@MainActor
@Observable
final class MacTabCrossfadeState {
    private(set) var displayedDestination: MacSidebarDestination
    /// Lazily mounted destinations kept alive inside the single `NavigationStack`
    /// so returning to any visited tab is instant with zero skeleton flash.
    private(set) var visitedDestinations: Set<MacSidebarDestination>
    private(set) var transitionSequence: Int = 0
    private(set) var isCrossfading: Bool = false
    /// Fallback fade-in opacity used when a live AppKit layer is unavailable.
    var incomingOpacity: Double = 1.0

    @ObservationIgnored private var fadeStartTask: Task<Void, Never>?
    @ObservationIgnored private var cleanupTask: Task<Void, Never>?
    @ObservationIgnored private let fadeDurationSeconds: Double

    init(
        initial: MacSidebarDestination,
        fadeDurationSeconds: Double = MacMotion.tabCrossfadeDuration
    ) {
        self.displayedDestination = initial
        self.visitedDestinations = [initial]
        self.fadeDurationSeconds = fadeDurationSeconds
    }

    func transition(
        to destination: MacSidebarDestination,
        reduceMotion: Bool,
        beginGPUCrossfade: (_ duration: Double) -> Bool,
        clearTransition: @escaping @MainActor () -> Void
    ) {
        guard destination != displayedDestination else { return }

        fadeStartTask?.cancel()
        cleanupTask?.cancel()
        fadeStartTask = nil
        cleanupTask = nil
        transitionSequence &+= 1
        let sequence = transitionSequence
        visitedDestinations.insert(destination)

        var instantTransaction = Transaction()
        instantTransaction.disablesAnimations = true

        if reduceMotion {
            clearTransition()
            isCrossfading = false
            incomingOpacity = 1.0
            withTransaction(instantTransaction) {
                displayedDestination = destination
            }
            return
        }

        let duration = fadeDurationSeconds
        // Attach a zero-CPU-cost Core Animation `CATransition(.fade)` to the detail
        // split container layer BEFORE swapping `displayedDestination`. WindowServer
        // cross-dissolves the previous GPU texture directly into the kept-alive new
        // page on the very next vsync frame (< 0.1ms main-thread overhead).
        if beginGPUCrossfade(duration) {
            isCrossfading = true
            incomingOpacity = 1.0
            withTransaction(instantTransaction) {
                displayedDestination = destination
            }

            let cleanupDelayNanos = UInt64((duration + 0.04) * 1_000_000_000)
            cleanupTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: cleanupDelayNanos)
                guard let self, !Task.isCancelled, self.transitionSequence == sequence else { return }
                self.finishTransition(sequence: sequence, clearTransition: clearTransition)
            }
        } else {
            // Headless / offscreen fallback: fade the incoming page in cleanly.
            clearTransition()
            isCrossfading = true
            incomingOpacity = 0.0
            withTransaction(instantTransaction) {
                displayedDestination = destination
            }

            fadeStartTask = Task { @MainActor [weak self] in
                await Task.yield()
                guard let self, !Task.isCancelled, self.transitionSequence == sequence else { return }
                withAnimation(.easeOut(duration: duration)) {
                    self.incomingOpacity = 1.0
                }
            }

            let cleanupDelayNanos = UInt64((duration + 0.04) * 1_000_000_000)
            cleanupTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: cleanupDelayNanos)
                guard let self, !Task.isCancelled, self.transitionSequence == sequence else { return }
                self.finishTransition(sequence: sequence, clearTransition: clearTransition)
            }
        }
    }

    func finishTransition(sequence: Int, clearTransition: @MainActor () -> Void) {
        guard sequence == transitionSequence else { return }
        clearTransition()
        isCrossfading = false
        incomingOpacity = 1.0
        fadeStartTask = nil
        cleanupTask = nil
    }

    func cancelAll(clearTransition: @MainActor () -> Void) {
        fadeStartTask?.cancel()
        cleanupTask?.cancel()
        fadeStartTask = nil
        cleanupTask = nil
        clearTransition()
        isCrossfading = false
        incomingOpacity = 1.0
    }
}

/// Zero-copy GPU `CATransition(.fade)` bridge for `MacDetailPane` crossfades.
/// Attaches a compositor-thread dissolve directly to the `NSSplitView` detail
/// container layer (keeping `NSToolbar` and sidebar rows untouched) with < 0.1ms
/// main-thread cost and zero bitmap allocation.
@MainActor
final class MacTabCrossfadeOverlayController {
    static let transitionKey = kCATransition

    weak var hostView: MacTabCrossfadeHostNSView?
    private weak var lastAnimatedLayer: CALayer?

    var hasActiveTransition: Bool {
        lastAnimatedLayer?.animation(forKey: Self.transitionKey) != nil
    }

    /// Only bind views attached to a live `NSWindow` so SwiftUI's unattached
    /// `NavigationSplitView` measurement clones can never clobber the active
    /// detail-pane anchor.
    func register(_ view: MacTabCrossfadeHostNSView) {
        if view.window != nil {
            hostView = view
        } else if hostView == nil {
            hostView = view
        }
    }

    func unregister(_ view: MacTabCrossfadeHostNSView) {
        if hostView === view {
            hostView = nil
        }
    }

    @discardableResult
    func beginGPUCrossfade(duration: Double) -> Bool {
        guard let anchor = hostView,
              anchor.window != nil,
              let target = anchor.resolveCaptureTarget()
        else {
            return false
        }
        target.wantsLayer = true
        guard let layer = target.layer else { return false }

        let transition = CATransition()
        transition.type = .fade
        transition.duration = duration
        transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
        transition.isRemovedOnCompletion = true
        layer.add(transition, forKey: Self.transitionKey)
        lastAnimatedLayer = layer
        return true
    }

    func clearTransition() {
        lastAnimatedLayer?.removeAnimation(forKey: Self.transitionKey)
        lastAnimatedLayer = nil
    }
}

@MainActor
final class MacTabCrossfadeHostNSView: NSView {
    weak var controller: MacTabCrossfadeOverlayController?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            controller?.register(self)
        } else {
            controller?.unregister(self)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func resolveCaptureTarget() -> NSView? {
        var current: NSView? = self
        while let view = current {
            if view.superview is NSSplitView {
                return view
            }
            current = view.superview
        }
        return window?.contentView ?? superview
    }
}

private struct MacTabCrossfadeOverlay: NSViewRepresentable {
    let controller: MacTabCrossfadeOverlayController

    func makeNSView(context: Context) -> MacTabCrossfadeHostNSView {
        let view = MacTabCrossfadeHostNSView(frame: .zero)
        view.controller = controller
        controller.register(view)
        return view
    }

    func updateNSView(_ nsView: MacTabCrossfadeHostNSView, context: Context) {
        nsView.controller = controller
        controller.register(nsView)
    }
}

private struct MacDetailPane: View {
    @Bindable var model: AppModel
    @Bindable var aiHost: MacAICompanionHostState
    let onToggleAIContext: @MainActor (AIPageContext) -> Void
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var detailSize: CGSize = CGSize(width: 1200, height: 780)
    @State private var hasMeasuredDetailSize = false
    @State private var detailSizeDebounceTask: Task<Void, Never>?
    @State private var crossfade: MacTabCrossfadeState
    @State private var crossfadeOverlay = MacTabCrossfadeOverlayController()

    init(
        model: AppModel,
        aiHost: MacAICompanionHostState,
        onToggleAIContext: @escaping @MainActor (AIPageContext) -> Void
    ) {
        self.model = model
        self.aiHost = aiHost
        self.onToggleAIContext = onToggleAIContext
        self._crossfade = State(
            initialValue: MacTabCrossfadeState(
                initial: MacSidebarDestination.resolve(
                    selectedTab: model.selectedTab,
                    isShowingMainChat: aiHost.isShowingMainChat
                )
            )
        )
    }

    private var targetDestination: MacSidebarDestination {
        MacSidebarDestination.resolve(
            selectedTab: model.selectedTab,
            isShowingMainChat: aiHost.isShowingMainChat
        )
    }

    private var activeTab: AppTab {
        switch model.selectedTab {
        case .library: .profile
        case .settings: .discover
        default: model.selectedTab
        }
    }

    private func routeFromMainAI(_ route: AppRoute) {
        if route == .aiSettings || route == .sourceSubscription || route == .sourceSettings {
            MacSettingsRouter.shared.select(MacSettingsRouter.tab(for: route))
            openSettings()
            return
        }
        aiHost.mainChatPath.append(route)
    }

    private func routeFromContextDrawer(_ route: AppRoute) {
        if route == .aiSettings || route == .sourceSubscription || route == .sourceSettings {
            MacSettingsRouter.shared.select(MacSettingsRouter.tab(for: route))
            openSettings()
            return
        }
        aiHost.closeContextDrawer()
        switch activeTab {
        case .discover: model.discoverPath.append(route)
        case .catalog: model.catalogPath.append(route)
        case .calendar: model.calendarPath.append(route)
        case .search: model.searchPath.append(route)
        case .library, .profile: model.profilePath.append(route)
        case .settings: model.discoverPath.append(route)
        }
    }

    private var displayedTopRoute: AppRoute? {
        switch crossfade.displayedDestination {
        case .aiChat: return aiHost.mainChatPath.last
        case .discover: return model.discoverPath.last
        case .catalog: return model.catalogPath.last
        case .calendar: return model.calendarPath.last
        case .search: return model.searchPath.last
        case .profile: return model.profilePath.last
        }
    }

    private var isShowingCinemaBackdrop: Bool {
        if (crossfade.displayedDestination == .discover && model.discoverPath.isEmpty)
            || (crossfade.displayedDestination == .calendar && model.calendarPath.isEmpty) {
            return true
        }
        guard let displayedTopRoute else { return false }
        switch displayedTopRoute {
        case .subject, .credit, .discoveryStudio, .studioPerson:
            return true
        default:
            return false
        }
    }

    private var activePathBinding: Binding<[AppRoute]> {
        Binding(
            get: {
                switch crossfade.displayedDestination {
                case .aiChat: aiHost.mainChatPath
                case .discover: model.discoverPath
                case .catalog: model.catalogPath
                case .calendar: model.calendarPath
                case .search: model.searchPath
                case .profile: model.profilePath
                }
            },
            set: { newValue in
                switch crossfade.displayedDestination {
                case .aiChat: aiHost.mainChatPath = newValue
                case .discover: model.discoverPath = newValue
                case .catalog: model.catalogPath = newValue
                case .calendar: model.calendarPath = newValue
                case .search: model.searchPath = newValue
                case .profile: model.profilePath = newValue
                }
            }
        )
    }

    @ViewBuilder
    private func keptAliveTabSlot<Content: View>(
        for destination: MacSidebarDestination,
        displayed: MacSidebarDestination,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let isActive = displayed == destination
        content()
            .environment(\.dokiMacTabActive, isActive)
            .opacity(isActive ? crossfade.incomingOpacity : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 1 : 0)
    }

    var body: some View {
        let visited = crossfade.visitedDestinations
        let displayed = crossfade.displayedDestination
        NavigationStack(path: activePathBinding) {
            // Explicit static `if` branches (NOT `ForEach(allCases)`) so SwiftUI's
            // `@Observable` tracking always mounts newly visited tabs under Swift 6 `-O`.
            ZStack {
                if visited.contains(.discover) {
                    keptAliveTabSlot(for: .discover, displayed: displayed) {
                        MacDiscoverView(model: model, viewportSize: detailSize)
                    }
                }
                if visited.contains(.catalog) {
                    keptAliveTabSlot(for: .catalog, displayed: displayed) {
                        MacCatalogView(model: model, viewportSize: detailSize)
                    }
                }
                if visited.contains(.calendar) {
                    keptAliveTabSlot(for: .calendar, displayed: displayed) {
                        MacCalendarView(model: model, viewportSize: detailSize)
                    }
                }
                if visited.contains(.search) {
                    keptAliveTabSlot(for: .search, displayed: displayed) {
                        MacSearchView(model: model, viewportSize: detailSize)
                    }
                }
                if visited.contains(.profile) {
                    keptAliveTabSlot(for: .profile, displayed: displayed) {
                        MacProfileView(model: model, viewportSize: detailSize)
                    }
                }
                if visited.contains(.aiChat) {
                    keptAliveTabSlot(for: .aiChat, displayed: displayed) {
                        MacAIChatView(
                            model: model,
                            isContextDrawer: false,
                            onNavigateRoute: routeFromMainAI
                        )
                        .navigationTitle("")
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("")
            .sharedBrowseDestinations(model: model)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.dokiOpenAIContext) { @MainActor context in
            onToggleAIContext(context)
        }
        .onChange(of: targetDestination) { _, newDestination in
            crossfade.transition(
                to: newDestination,
                reduceMotion: reduceMotion || MacMotion.isAutomatedCapture,
                beginGPUCrossfade: { duration in
                    crossfadeOverlay.beginGPUCrossfade(duration: duration)
                },
                clearTransition: { crossfadeOverlay.clearTransition() }
            )
        }
        .onChange(of: model.selectedTab) { _, newTab in
            guard newTab == .settings else { return }
            let targetTab = MacSettingsRouter.tab(for: model.settingsPath.first)
            model.settingsPath = []
            model.selectedTab = .discover
            MacSettingsRouter.shared.select(targetTab)
            openSettings()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Keep the window backdrop stable while non-immersive tabs swap pages,
        // while leaving cinema pages (Discover root & Subject Detail) clear so
        // macOS 26 `.backgroundExtensionEffect()` bleeds seamlessly under the glass sidebar.
        .background(
            isShowingCinemaBackdrop
                ? Color.clear
                : Color(nsColor: .windowBackgroundColor)
        )
        .overlay {
            MacTabCrossfadeOverlay(controller: crossfadeOverlay)
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(false)
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            CGSize(
                width: proxy.size.width,
                height: proxy.size.height + proxy.safeAreaInsets.top
            )
        } action: { newSize in
            guard newSize.width > 100, newSize.height > 100 else { return }
            if !hasMeasuredDetailSize {
                hasMeasuredDetailSize = true
                detailSize = newSize
                return
            }
            let deltaW = abs(detailSize.width - newSize.width)
            let deltaH = abs(detailSize.height - newSize.height)
            guard deltaW >= 16 || deltaH >= 16 else { return }
            detailSizeDebounceTask?.cancel()
            detailSizeDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
                detailSize = newSize
            }
        }
        .onDisappear {
            detailSizeDebounceTask?.cancel()
            detailSizeDebounceTask = nil
            crossfade.cancelAll { crossfadeOverlay.clearTransition() }
        }
    }
}

/// Pure-GPU floating Liquid Glass AI drawer docked cleanly below the native
/// window toolbar on the trailing edge. Slides in/out via compositor transform
/// without resizing `NavigationSplitView` or mutating `NSToolbar`, keeping the
/// underlying detail/browse page completely stationary and 60/120fps smooth.
private struct MacAIFloatingDrawerOverlay: View {
    @Bindable var model: AppModel
    @Bindable var aiHost: MacAICompanionHostState
    let onCloseDrawer: () -> Void
    let onExpandMainChat: (AIPageContext?) -> Void

    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var containerWidth: CGFloat = 1200
    @AppStorage("doki.mac.aiDrawerCustomWidth.v1") private var customDrawerWidth: Double = 0
    @State private var dragStartWidth: CGFloat? = nil

    private var activeTab: AppTab {
        switch model.selectedTab {
        case .library: .profile
        case .settings: .discover
        default: model.selectedTab
        }
    }

    private func routeFromContextDrawer(_ route: AppRoute) {
        if route == .aiSettings || route == .sourceSubscription || route == .sourceSettings {
            MacSettingsRouter.shared.select(MacSettingsRouter.tab(for: route))
            openSettings()
            return
        }
        // Keep the floating AI drawer open while browsing recommended anime/credits/studios
        // so users can compare multiple recommendations without repeatedly reopening ⌘J.
        if aiHost.isShowingMainChat {
            aiHost.mainChatPath.append(route)
            return
        }
        switch activeTab {
        case .discover: model.discoverPath.append(route)
        case .catalog: model.catalogPath.append(route)
        case .calendar: model.calendarPath.append(route)
        case .search: model.searchPath.append(route)
        case .library, .profile: model.profilePath.append(route)
        case .settings: model.discoverPath.append(route)
        }
    }

    private var drawerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
    }

    private var drawerBorder: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(scheme == .dark ? 0.22 : 0.80),
                Color.primary.opacity(scheme == .dark ? 0.10 : 0.08)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var drawerTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .move(edge: .trailing)
                .combined(with: .opacity)
                .combined(with: .scale(scale: 0.985, anchor: .trailing)),
            removal: .move(edge: .trailing)
                .combined(with: .opacity)
                .combined(with: .scale(scale: 0.985, anchor: .trailing))
        )
    }

    var body: some View {
        let isVisible = aiHost.isContextDrawerVisible
        let defaultWidth = MacAICompanionHostState.floatingDrawerWidth(forWindowWidth: containerWidth)
        let maxAllowedWidth = max(360, min(620, containerWidth * 0.52))
        let drawerWidth = customDrawerWidth > 0
            ? min(maxAllowedWidth, max(340, CGFloat(customDrawerWidth)))
            : defaultWidth

        ZStack(alignment: .trailing) {
            if isVisible {
                MacAIChatView(
                    model: model,
                    initialPageContext: aiHost.contextDrawerContext,
                    isContextDrawer: true,
                    onClose: onCloseDrawer,
                    onExpandFullScreen: {
                        onExpandMainChat(model.ai.activePageContext)
                    },
                    onNavigateRoute: routeFromContextDrawer,
                    onClearPageContext: {
                        aiHost.clearContextDrawerBinding()
                    }
                )
                .frame(width: drawerWidth)
                .frame(maxHeight: .infinity)
                .clipped()
                .overlay(alignment: .leading) {
                    Color.clear
                        .frame(width: 12)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside {
                                NSCursor.resizeLeftRight.push()
                            } else {
                                NSCursor.pop()
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                                .onChanged { value in
                                    let base = dragStartWidth ?? drawerWidth
                                    if dragStartWidth == nil { dragStartWidth = drawerWidth }
                                    let proposed = base - value.translation.width
                                    customDrawerWidth = Double(min(maxAllowedWidth, max(340, proposed)))
                                }
                                .onEnded { _ in
                                    dragStartWidth = nil
                                }
                        )
                        .accessibilityLabel("拖拽调整看板娘面板宽度")
                }
                .background {
                    if !reduceTransparency {
                        drawerShape.fill(.ultraThinMaterial)
                    }
                }
                .clipShape(drawerShape)
                .overlay {
                    drawerShape.strokeBorder(drawerBorder, lineWidth: 0.9)
                }
                .shadow(
                    color: Color.black.opacity(scheme == .dark ? 0.48 : 0.16),
                    radius: 26,
                    x: -4,
                    y: 10
                )
                .shadow(
                    color: Color.black.opacity(scheme == .dark ? 0.22 : 0.06),
                    radius: 6,
                    y: 2
                )
                .padding(.top, 54)
                .padding(.trailing, 12)
                .padding(.bottom, 12)
                .transition(drawerTransition)
                .zIndex(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .ignoresSafeArea(.container, edges: .top)
        .animation(reduceMotion ? nil : MacMotion.drawer, value: isVisible)
        .macDebouncedWidth(debounceMilliseconds: 150, threshold: 24) { newWidth in
            containerWidth = newWidth
        }
    }
}
