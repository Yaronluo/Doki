import AppKit
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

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
        switch tab {
        case .discover: "sparkles"
        case .catalog: selected ? "square.grid.2x2.fill" : "square.grid.2x2"
        case .calendar: "calendar"
        case .search: "magnifyingglass"
        case .profile: selected ? "person.crop.circle.fill" : "person.crop.circle"
        default: tab.systemImage
        }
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

    var body: some View {
        // Keep catalog/follow/sync observation inside `MacSidebarColumn`.
        // Reading those broad AppModel collections here rebuilt the whole
        // split view (including the active detail page) on every background
        // refresh; the sidebar now owns its snapshots so browse scrolling is
        // insulated from unrelated model updates.
        NavigationSplitView(columnVisibility: $columnVisibility) {
            MacSidebarColumn(model: model)
        } detail: {
            MacDetailPane(model: model)
        }
        .navigationSplitViewStyle(.balanced)
        .background(Color(nsColor: .windowBackgroundColor))
        .background {
            MacLifecycleObserver(model: model)
        }
        .macPlaybackPresentation(model: model)
        .task {
            #if DEBUG
            MacDebugLaunch.apply(to: model)
            #endif
        }
    }
}

#if DEBUG
@MainActor
private enum MacDebugLaunch {
    /// UI-test-only deep link shared with the iPhone/tvOS `--demo-studio`
    /// captures, so a real studio page can be opened without fixture clicks.
    static func apply(to model: AppModel) {
        guard ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1" else { return }
        let arguments = ProcessInfo.processInfo.arguments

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

    var body: some View {
        MacSidebarView(
            selectedTab: MacRootView.normalizedSidebarTab(model.selectedTab),
            onSelect: { model.selectedTab = $0 },
            schedule: sidebarSchedule,
            onOpenSubject: { model.openSubjectFromAnyTab($0) },
            footer: footerSnapshot,
            onTapAccount: {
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
    let onSelect: (AppTab) -> Void
    var schedule: MacSidebarScheduleSnapshot? = nil
    var onOpenSubject: ((String) -> Void)? = nil
    var footer: MacSidebarFooterSnapshot? = nil
    var onTapAccount: (() -> Void)? = nil
    var onSyncNow: (() -> Void)? = nil
    var onOpenSettings: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var selectionBinding: Binding<AppTab?> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                guard let newValue, newValue != selectedTab else { return }
                onSelect(newValue)
            }
        )
    }

    var body: some View {
        List(selection: selectionBinding) {
            Section("浏览") {
                ForEach(MacRootView.macBrowseTabs, id: \.self) { tab in
                    sidebarLabel(for: tab)
                        .tag(tab)
                        .accessibilityIdentifier("mac-sidebar-\(tab.rawValue)")
                }
            }
            Section("个人") {
                sidebarLabel(for: .profile)
                    .tag(AppTab.profile)
                    .accessibilityIdentifier("mac-sidebar-profile")
            }
            if let schedule, !schedule.items.isEmpty, let onOpenSubject {
                Section(schedule.sectionTitle) {
                    ForEach(schedule.items) { item in
                        MacSidebarTonightRow(item: item) {
                            onOpenSubject(item.id)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .transaction { transaction in
            transaction.animation = nil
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

    private func sidebarLabel(for tab: AppTab) -> some View {
        Label {
            Text(MacRootView.macSidebarTitle(for: tab))
                .foregroundStyle(Color.primary)
        } icon: {
            Image(systemName: MacRootView.macSidebarSystemImage(for: tab, selected: selectedTab == tab))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(MacSidebarPalette.iconAccent)
        }
        .labelStyle(.titleAndIcon)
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

private struct MacDetailPane: View {
    @Bindable var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @State private var detailSize: CGSize = CGSize(width: 1200, height: 780)

    private var activeTab: AppTab {
        switch model.selectedTab {
        case .library: .profile
        case .settings: .discover
        default: model.selectedTab
        }
    }

    var body: some View {
        // Switch tabs directly without `.transition(.opacity)` / `.animation(tabCrossfade)`:
        // keeps macOS window toolbar items strictly scoped to the active NavigationStack
        // while avoiding dual-tree simultaneous fade-overdraw hitches on tab switch.
        Group {
            switch activeTab {
            case .discover:
                NavigationStack(path: $model.discoverPath) {
                    MacDiscoverView(model: model, viewportSize: detailSize)
                        .sharedBrowseDestinations(model: model)
                }
            case .catalog:
                NavigationStack(path: $model.catalogPath) {
                    MacCatalogView(model: model, viewportSize: detailSize)
                        .sharedBrowseDestinations(model: model)
                }
            case .calendar:
                NavigationStack(path: $model.calendarPath) {
                    MacCalendarView(model: model, viewportSize: detailSize)
                        .sharedBrowseDestinations(model: model)
                }
            case .search:
                NavigationStack(path: $model.searchPath) {
                    MacSearchView(model: model, viewportSize: detailSize)
                        .sharedBrowseDestinations(model: model)
                }
            case .library, .profile:
                NavigationStack(path: $model.profilePath) {
                    MacProfileView(model: model, viewportSize: detailSize)
                        .sharedBrowseDestinations(model: model)
                }
            case .settings:
                Color.clear
            }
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
        // Keep the window backdrop stable while the detail column swaps pages
        // so the glass sidebar toggle does not flash white.
        .background(Color(nsColor: .windowBackgroundColor))
        .background(
            GeometryReader { proxy in
                Color.clear
                    .preference(key: MacDetailSizeKey.self, value: proxy.size)
            }
        )
        .onPreferenceChange(MacDetailSizeKey.self) { newSize in
            if abs(detailSize.width - newSize.width) > 0.5 || abs(detailSize.height - newSize.height) > 0.5 {
                detailSize = newSize
            }
        }
    }
}

private struct MacDetailSizeKey: PreferenceKey {
    static let defaultValue = CGSize(width: 1200, height: 780)
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}
