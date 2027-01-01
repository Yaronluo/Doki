#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

enum IOSMyDokiLogic {
    static func ambientSpotlightSubject(
        continueItems: [ContinueWatchingItem],
        watchingSubjects: [Subject],
        fallbackSubjects: [Subject]
    ) -> Subject? {
        continueItems.first?.subject ?? watchingSubjects.first ?? fallbackSubjects.first
    }

    static func syncStatusBadge(
        isSignedIn: Bool,
        isSessionExpired: Bool,
        pendingCount: Int,
        failedCount: Int = 0
    ) -> (text: String, isWarning: Bool) {
        if isSignedIn {
            if failedCount > 0 {
                return ("\(failedCount) 项同步失败", true)
            }
            if pendingCount > 0 {
                return ("\(pendingCount) 项待同步", true)
            }
            return ("已同步", false)
        }
        if isSessionExpired {
            return ("重新授权", true)
        }
        return ("登录", false)
    }

    static func guestSubtitle(localFollowedCount: Int, isSessionExpired: Bool) -> String {
        if isSessionExpired {
            return "登录已失效，点击重新授权 Bangumi"
        }
        if localFollowedCount > 0 {
            return "本机已收藏 \(localFollowedCount) 部 · 登录同步三端"
        }
        return "跨 Apple TV / Mac 同步收藏与进度"
    }

    static func offlineRowSummary(
        packCount: Int,
        totalBytes: Int64,
        activeDownloadCount: Int
    ) -> String {
        if activeDownloadCount > 0 {
            return "正在缓存 \(activeDownloadCount) 集"
        }
        if packCount <= 0 {
            return "通勤无网看弹幕"
        }
        let sizeText = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        return "\(packCount) 集 · \(sizeText) · 含弹幕"
    }

    static func historyRowSummary(
        count: Int,
        latestTitle: String?,
        latestEpisodeLine: String?
    ) -> String {
        guard count > 0, let title = latestTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return "暂无观看记录"
        }
        if let episode = latestEpisodeLine?.trimmingCharacters(in: .whitespacesAndNewlines), !episode.isEmpty {
            return "共 \(count) 条 · \(title) \(episode)"
        }
        return "共 \(count) 条 · \(title)"
    }

    static func filterChipLabel(for filter: LibraryFilter, count: Int) -> String {
        count > 0 ? "\(filter.title) \(count)" : filter.title
    }
}

struct IOSMyDokiView: View {
    @Bindable var model: AppModel
    var zoomNamespace: Namespace.ID
    var zoomCoordinator: IOSZoomCoordinator
    var onOpenSettings: () -> Void
    var onOpenAIChat: () -> Void = {}

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private var entries: [LibraryEntry] {
        model.libraryEntries(filter: model.libraryFilter, sort: model.librarySort)
    }

    private func spotlightSubject(entries: [LibraryEntry]) -> Subject? {
        IOSMyDokiLogic.ambientSpotlightSubject(
            continueItems: model.profileContinueItems,
            watchingSubjects: model.profileWatchingSubjects,
            fallbackSubjects: entries.map(\.subject)
        )
    }

    var body: some View {
        let currentEntries = entries
        let headerSpotlight = spotlightSubject(entries: currentEntries)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                identitySection
                    .padding(.horizontal, IOSMetrics.horizontalPadding)

                continueWatchingSection

                utilityRowsSection

                librarySection(entries: currentEntries)
            }
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                IOSPalette.background(for: scheme, pureBlack: pureBlack).ignoresSafeArea()
                IOSAmbientHeaderBackdrop(subject: headerSpotlight)
            }
        }
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                IOSAIToolbarButton(
                    persona: model.ai.activePersona,
                    isStreaming: model.ai.isStreaming,
                    accessibilityLabel: model.ai.activePersona.name,
                    accessibilityIdentifier: "ios-open-ai-chat",
                    action: onOpenAIChat
                )
            }
            .sharedBackgroundVisibility(.hidden)

            ToolbarSpacer(.fixed, placement: .topBarTrailing)

            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .accessibilityIdentifier("ios-open-settings")
                .accessibilityLabel("设置")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile-root")
        .task {
            await model.preloadLibraryEpisodes(limit: 24)
        }
    }

    // MARK: - ① Frameless Identity Row

    @ViewBuilder
    private var identitySection: some View {
        if model.isBangumiSignedIn {
            signedInIdentityRow
        } else {
            guestIdentityRow
        }
    }

    private var signedInIdentityRow: some View {
        let badge = IOSMyDokiLogic.syncStatusBadge(
            isSignedIn: true,
            isSessionExpired: model.accountSessionExpired,
            pendingCount: model.syncQueue.items.filter { $0.scope == model.activeAccountScope }.count,
            failedCount: model.bangumiFailedSyncCount
        )

        return NavigationLink(value: AppRoute.bangumiAuth) {
            HStack(spacing: 14) {
                avatarView(size: 52)

                VStack(alignment: .leading, spacing: 3) {
                    Text(model.profileDisplayName)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(model.profileHandle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text("·")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                        Circle()
                            .fill(badge.isWarning ? Color(dokiHex: "F59E0B") : Color(dokiHex: "34D399"))
                            .frame(width: 6, height: 6)
                        Text(badge.text)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(badge.isWarning ? Color(dokiHex: "F59E0B") : .secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile-account-link")
    }

    private var guestIdentityRow: some View {
        let localCount = model.libraryCounts[.all] ?? 0
        let subtitle = IOSMyDokiLogic.guestSubtitle(
            localFollowedCount: localCount,
            isSessionExpired: model.accountSessionExpired
        )
        let titleText = model.accountSessionExpired ? "登录已失效" : "登录 Bangumi"
        let ctaText = model.accountSessionExpired ? "重新登录" : "登录"

        return NavigationLink(value: AppRoute.bangumiAuth) {
            HStack(spacing: 14) {
                Image(systemName: model.accountSessionExpired ? "exclamationmark.triangle.fill" : "person.crop.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(
                        model.accountSessionExpired
                            ? Color(dokiHex: "F59E0B")
                            : .secondary
                    )
                    .frame(width: 48, height: 48)
                    .background(
                        model.accountSessionExpired
                            ? Color(dokiHex: "F59E0B").opacity(0.14)
                            : Color.primary.opacity(scheme == .dark ? 0.10 : 0.06),
                        in: Circle()
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(titleText)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Text(ctaText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(IOSPalette.primaryCTAForeground(for: scheme))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile-account-link")
    }

    @ViewBuilder
    private func avatarView(size: CGFloat) -> some View {
        if let avatarURL = model.profileAvatarURL {
            DokiArtworkView(
                assetName: nil,
                title: model.profileDisplayName,
                accentHex: "2A2A32",
                remoteURL: avatarURL,
                retainWhileLoading: true,
                pixelLimit: 240
            )
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay {
                Circle().strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.8)
            }
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: size * 0.72))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .background(Color.primary.opacity(scheme == .dark ? 0.10 : 0.06), in: Circle())
        }
    }

    // MARK: - ② Continue Watching

    @ViewBuilder
    private var continueWatchingSection: some View {
        let items = model.profileContinueItems
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("继续观看")
                        .font(.title3.weight(.bold))
                    Spacer()
                    NavigationLink(value: AppRoute.playbackHistory) {
                        HStack(spacing: 3) {
                            Text("全部")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("profile-continue-all-link")
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(items) { item in
                            IOSContinueWatchingCard(
                                item: item,
                                model: model,
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator,
                                onPlay: { model.resume(item) },
                                onRestart: { model.presentPlayer(for: item.subject, episode: item.episode, startAt: 0) }
                            )
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
                .task(id: items.map(\.id)) { model.prepareContinueWatchingStills() }
            }
        }
    }

    // MARK: - ④ Netflix-style Frameless Utility Rows

    private var utilityRowsSection: some View {
        let packs = model.listedOfflinePacks()
        let totalBytes = packs.reduce(Int64(0)) { $0 + $1.byteCount }
        let activeCount = model.activeOfflineDownloads.count
        let offlineSummary = IOSMyDokiLogic.offlineRowSummary(
            packCount: packs.count,
            totalBytes: totalBytes,
            activeDownloadCount: activeCount
        )

        let latest = model.playbackHistoryItems.first
        let historySummary = IOSMyDokiLogic.historyRowSummary(
            count: model.profileLocalHistoryCount,
            latestTitle: latest?.title,
            latestEpisodeLine: latest?.episodeLine
        )

        return VStack(spacing: 0) {
            hairlineDivider

            NavigationLink(value: AppRoute.offlinePacks) {
                framelessUtilityRow(
                    symbol: "arrow.down.circle.fill",
                    tint: Color(dokiHex: "14B8A6"),
                    title: "离线缓存",
                    subtitle: offlineSummary,
                    showsSpinner: activeCount > 0
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile-offline-link")

            hairlineDivider
                .padding(.leading, IOSMetrics.horizontalPadding + 46)

            NavigationLink(value: AppRoute.playbackHistory) {
                framelessUtilityRow(
                    symbol: "clock.arrow.circlepath",
                    tint: Color(dokiHex: "F59E0B"),
                    title: "播放历史",
                    subtitle: historySummary,
                    showsSpinner: false
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile-history-link")

            hairlineDivider
        }
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(IOSPalette.hairline(for: scheme))
            .frame(height: 0.5)
    }

    private func framelessUtilityRow(
        symbol: String,
        tint: Color,
        title: String,
        subtitle: String,
        showsSpinner: Bool
    ) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(tint, in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if showsSpinner {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, IOSMetrics.horizontalPadding)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    // MARK: - ⑤ My Library (Glass Capsules + Clean Poster Wall)

    private func librarySection(entries: [LibraryEntry]) -> some View {
        let lookup = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text("我的追番")
                    .font(.title3.weight(.bold))
                Spacer()
                Menu {
                    ForEach(LibrarySort.allCases) { sort in
                        Button {
                            model.librarySort = sort
                        } label: {
                            if model.librarySort == sort {
                                Label(sort.title, systemImage: "checkmark")
                            } else {
                                Text(sort.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.caption2.weight(.semibold))
                        Text(model.librarySort.title)
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .iosDetailGlassSurface(in: Capsule(), reduceTransparency: reduceTransparency, scheme: scheme)
                }
                .accessibilityIdentifier("library-sort")
                .accessibilityLabel("追番排序，当前 \(model.librarySort.title)")
            }
            .padding(.horizontal, IOSMetrics.horizontalPadding)

            ScrollView(.horizontal, showsIndicators: false) {
                IOSGlassGroupContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(LibraryFilter.allCases) { filter in
                            let selected = model.libraryFilter == filter
                            let count = model.libraryCounts[filter] ?? 0
                            let title = IOSMyDokiLogic.filterChipLabel(for: filter, count: count)
                            Button {
                                if reduceMotion {
                                    model.libraryFilter = filter
                                } else {
                                    withAnimation(.snappy(duration: 0.2)) {
                                        model.libraryFilter = filter
                                    }
                                }
                            } label: {
                                Group {
                                    if selected {
                                        Text(title)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(IOSPalette.primaryCTAForeground(for: scheme))
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 7)
                                            .background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
                                    } else {
                                        Text(title)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 7)
                                            .iosDetailGlassSurface(in: Capsule(), reduceTransparency: reduceTransparency, scheme: scheme)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library-filter-\(filter.rawValue)")
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
            }

            if entries.isEmpty {
                emptyLibraryView
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                    .padding(.top, 8)
            } else {
                IOSPosterGrid(
                    subjects: entries.map(\.subject),
                    posterRadius: 10,
                    model: model,
                    subtitle: { lookup[$0.id]?.statusLine },
                    sourcePrefix: "profilelib",
                    zoomNamespace: zoomNamespace,
                    zoomCoordinator: zoomCoordinator
                )
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .accessibilityIdentifier("library-grid")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-root")
    }

    private var emptyLibraryView: some View {
        IOSLibraryEmptyCard(model: model)
    }
}

/// Empty card for the「我的追番」category wall. Copy, symbol, and next steps
/// come from the shared spec so every category explains itself clearly.
struct IOSLibraryEmptyCard: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        let spec = model.libraryEmptyStateSpec(for: model.libraryFilter)
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        VStack(spacing: 10) {
            Image(systemName: spec.systemImage)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .background(IOSPalette.secondaryCTABackground(for: scheme), in: Circle())

            Text(spec.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            Text(spec.message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            VStack(spacing: 8) {
                Button(spec.primaryAction.title) {
                    perform(spec.primaryAction.action)
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(IOSPalette.primaryCTAForeground(for: scheme))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
                .buttonStyle(IOSPressScaleButtonStyle())
                .accessibilityIdentifier("library-empty-primary")

                if let secondary = spec.secondaryAction {
                    Button(secondary.title) {
                        perform(secondary.action)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .iosDetailGlassSurface(in: Capsule(), reduceTransparency: reduceTransparency, scheme: scheme)
                    .buttonStyle(IOSPressScaleButtonStyle())
                    .accessibilityIdentifier("library-empty-secondary")
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.horizontal, 16)
        .iosDetailGlassSurface(in: shape, interactive: false, reduceTransparency: reduceTransparency, scheme: scheme)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-empty-card")
    }

    private func perform(_ action: LibraryEmptyAction) {
        switch action {
        case .selectFilter, .retryCalendar:
            if reduceMotion {
                model.performLibraryEmptyAction(action)
            } else {
                withAnimation(.snappy(duration: 0.2)) {
                    model.performLibraryEmptyAction(action)
                }
            }
        default:
            model.performLibraryEmptyAction(action)
        }
    }
}
#endif
