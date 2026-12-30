#if os(macOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Right-side dark frosted drawer for episode switching (with 16:9 stills)
/// and full multi-level manual source selection (direct one-click + site -> work -> channel -> episode).
struct MacPlayerDrawerHost: View {
    @Bindable var model: AppModel
    @Bindable var sourceController: MacSourceDrawerController
    let drawer: MacPlayerDrawer
    let subject: Subject?
    let episodes: [Episode]
    let currentEpisodeID: String
    let currentEpisode: Episode?
    let currentSourceID: String?
    let currentSourceName: String?
    let currentResolutionText: String?
    let currentSourceIsPlaying: Bool
    let videoDuration: Double?
    let switchingTargetRuleID: String?
    let switchingTargetName: String?
    let drawerWidth: CGFloat
    let reduceTransparency: Bool
    let onClose: () -> Void
    let onSelectEpisode: (Episode) -> Void
    let onSelectFallbackSourceRule: (OnlineSourceRule) -> Void
    let onResolveSourceStarted: (OnlineSourceRule, OnlineSourceEpisode) -> Void
    let onResolveSourceFailed: (OnlineSourceRule, String) -> Void
    let onResolvedSourceRoute: (PlaybackRoute) -> Void
    let onCancelSourceSwitch: () -> Void
    let onApplySearchKeyword: (String) -> Void
    let onDanmakuChanged: () -> Void
    var aiDraft: MacPlayerAICompanionDraftState? = nil
    var currentTimeSecondsProvider: (() -> Int)? = nil
    var onCaptureAIFrame: (() async -> CGImage?)? = nil
    var onSeekToTime: ((Int) -> Void)? = nil
    var onOpenAISettings: (() -> Void)? = nil

    private var drawerAccessibilityID: String {
        switch drawer {
        case .episodes: "mac-player-episodes-drawer"
        case .sources: "mac-player-sources-drawer"
        case .danmaku: "mac-player-danmaku-drawer"
        case .ai: "mac-player-ai-drawer"
        }
    }

    var body: some View {
        Group {
            switch drawer {
            case .episodes:
                MacPlayerEpisodesDrawer(
                    model: model,
                    subject: subject,
                    episodes: episodes,
                    currentEpisodeID: currentEpisodeID,
                    reduceTransparency: reduceTransparency,
                    onClose: onClose,
                    onSelectEpisode: onSelectEpisode
                )
            case .sources:
                MacPlayerSourcesDrawer(
                    model: model,
                    controller: sourceController,
                    subject: subject,
                    episode: currentEpisode,
                    currentSourceID: currentSourceID,
                    currentSourceName: currentSourceName,
                    currentResolutionText: currentResolutionText,
                    currentSourceIsPlaying: currentSourceIsPlaying,
                    switchingTargetRuleID: switchingTargetRuleID,
                    switchingTargetName: switchingTargetName,
                    reduceTransparency: reduceTransparency,
                    onClose: onClose,
                    onSelectFallbackRule: onSelectFallbackSourceRule,
                    onResolveStarted: onResolveSourceStarted,
                    onResolveFailed: onResolveSourceFailed,
                    onResolved: onResolvedSourceRoute,
                    onCancelSwitch: onCancelSourceSwitch,
                    onApplySearchKeyword: onApplySearchKeyword
                )
            case .danmaku:
                MacPlayerDanmakuDrawer(
                    model: model,
                    episode: currentEpisode,
                    subject: subject,
                    sourceID: currentSourceID,
                    videoDuration: videoDuration,
                    onClose: onClose,
                    onChanged: onDanmakuChanged
                )
            case .ai:
                if let subject, let currentEpisode, let aiDraft {
                    MacPlayerAICompanionDrawer(
                        model: model,
                        draft: aiDraft,
                        subject: subject,
                        episode: currentEpisode,
                        allEpisodes: episodes,
                        episodeLabel: model.episodeShortLabel(for: currentEpisode, in: subject),
                        currentTimeSecondsProvider: currentTimeSecondsProvider ?? { 0 },
                        reduceTransparency: reduceTransparency,
                        onCaptureFrame: onCaptureAIFrame ?? { nil },
                        onSeekToTime: onSeekToTime,
                        onOpenAISettings: onOpenAISettings ?? {},
                        onClose: onClose
                    )
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.6))
                        Text("本地视频暂不支持番剧上下文陪看")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.72))
                        Button("关闭", action: onClose)
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(width: drawerWidth)
        .frame(maxHeight: .infinity)
        .background {
            if reduceTransparency {
                Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.98)
            } else {
                Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.92)
            }
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 0.75)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(drawerAccessibilityID)
    }
}

// MARK: - Episodes Drawer

private struct MacPlayerEpisodesDrawer: View {
    @Bindable var model: AppModel
    let subject: Subject?
    let episodes: [Episode]
    let currentEpisodeID: String
    let reduceTransparency: Bool
    let onClose: () -> Void
    let onSelectEpisode: (Episode) -> Void

    @State private var reversed = false

    private var displayedEpisodes: [Episode] {
        reversed ? Array(episodes.reversed()) : episodes
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("选集")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    if let subject {
                        Text("\(subject.title) · 共 \(episodes.count) 话")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                    }
                }
                Spacer()

                Button {
                    reversed.toggle()
                } label: {
                    Label(reversed ? "倒序" : "正序", systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("切换分集正倒序")
                .accessibilityIdentifier("mac-player-episodes-sort")

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                }
                .buttonStyle(MacCinemaIconButtonStyle(size: 28, reduceTransparency: reduceTransparency))
                .help("关闭选集 (Esc)")
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider().overlay(Color.white.opacity(0.10))

            if episodes.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 24))
                        .foregroundStyle(.white.opacity(0.45))
                    Text("暂无分集信息")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(displayedEpisodes) { ep in
                                MacEpisodeDrawerRow(
                                    model: model,
                                    subject: subject,
                                    episode: ep,
                                    isCurrent: ep.id == currentEpisodeID,
                                    onSelect: { onSelectEpisode(ep) }
                                )
                                .id(ep.id)
                            }
                        }
                        .padding(14)
                    }
                    .onAppear {
                        DispatchQueue.main.async {
                            proxy.scrollTo(currentEpisodeID, anchor: .center)
                        }
                    }
                }
            }
        }
    }
}

private struct MacEpisodeDrawerRow: View {
    @Bindable var model: AppModel
    let subject: Subject?
    let episode: Episode
    let isCurrent: Bool
    let onSelect: () -> Void

    @State private var hovered = false

    private var watched: Bool { model.isWatched(episode) }
    private var progressRatio: Double {
        guard !watched, let record = model.progress(for: episode.id) else { return 0 }
        let pos = record.positionSeconds
        let dur = max(record.durationSeconds, Double(max(episode.durationSeconds, 1)))
        guard pos > 10, dur > 0 else { return 0 }
        return min(max(0, pos / dur), 1)
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 12) {
                stillThumbnail

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(model.episodeShortLabel(for: episode, in: subject))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isCurrent ? MacPlayerCinemaLogic.brandAccent : .white)
                        if isCurrent {
                            Text("正在播放")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(MacPlayerCinemaLogic.brandAccent, in: Capsule())
                        } else if watched {
                            Text("已看")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.65))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.10), in: Capsule())
                        }
                    }

                    let episodeTitle = model.displayEpisodeTitle(for: episode, subjectID: subject?.id)
                    Text(episodeTitle.isEmpty ? "正片" : episodeTitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(isCurrent ? 0.92 : 0.72))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if progressRatio > 0 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.16))
                                Capsule()
                                    .fill(MacPlayerCinemaLogic.brandAccent)
                                    .frame(width: geo.size.width * progressRatio)
                            }
                        }
                        .frame(height: 3)
                        .padding(.top, 2)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        isCurrent
                            ? MacPlayerCinemaLogic.brandAccent.opacity(0.16)
                            : Color.white.opacity(hovered ? 0.10 : 0.04)
                    )
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isCurrent ? MacPlayerCinemaLogic.brandAccent.opacity(0.55) : Color.white.opacity(hovered ? 0.18 : 0.06),
                        lineWidth: 0.75
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityIdentifier("mac-player-drawer-ep-\(episode.id)")
    }

    private var stillThumbnail: some View {
        let stillURL = subject.flatMap { model.episodeStillURL(subjectID: $0.id, episodeID: episode.bgmEpisodeId) }
        return ZStack {
            if let stillURL {
                DokiArtworkView(
                    assetName: nil,
                    title: model.displayEpisodeTitle(for: episode, subjectID: subject?.id),
                    accentHex: subject?.accentHex ?? "#FB7299",
                    remoteURL: stillURL,
                    retainWhileLoading: true,
                    pixelLimit: 320,
                    animateTransition: false
                )
            } else {
                LinearGradient(
                    colors: [Color.white.opacity(0.10), Color.white.opacity(0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Text(model.episodeBadge(for: episode, in: subject))
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
            }

            if hovered && !isCurrent {
                Color.black.opacity(0.32)
                Image(systemName: "play.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 112, height: 63)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
        }
    }
}

// MARK: - Sources Drawer

struct MacPlayerSourcesDrawer: View {
    @Bindable var model: AppModel
    @Bindable var controller: MacSourceDrawerController
    let subject: Subject?
    let episode: Episode?
    let currentSourceID: String?
    let currentSourceName: String?
    let currentResolutionText: String?
    let currentSourceIsPlaying: Bool
    let switchingTargetRuleID: String?
    let switchingTargetName: String?
    let reduceTransparency: Bool
    let onClose: () -> Void
    let onSelectFallbackRule: (OnlineSourceRule) -> Void
    let onResolveStarted: (OnlineSourceRule, OnlineSourceEpisode) -> Void
    let onResolveFailed: (OnlineSourceRule, String) -> Void
    let onResolved: (PlaybackRoute) -> Void
    let onCancelSwitch: () -> Void
    let onApplySearchKeyword: (String) -> Void

    @State private var keywordDraft = ""
    @State private var showKeywordBar = false
    @State private var siteKeywordDraft = ""

    private var activeOrigin: DirectPlaybackOrigin? {
        model.activePlaybackRouteID.flatMap { model.directPlaybackOrigins[$0] }
    }

    private var currentSourceIDValue: String {
        currentSourceID ?? ""
    }

    private var activeOriginRule: OnlineSourceRule? {
        if let originRule = activeOrigin?.rule {
            return originRule
        }
        guard let episode, let binding = model.sourceBindings[episode.id] else { return nil }
        return model.onlineRules.first(where: { $0.id == binding.ruleID })
    }

    private var continuationPrefix: String {
        guard let episode else { return "" }
        let coords = model.episodeCoordinates(for: episode, in: subject)
        return coords.isContinuation ? "\(EpisodeDisplayFormatter.matchingLabel(coordinates: coords)) · " : ""
    }

    private var groupedRules: [(title: String, bucket: Int, rules: [OnlineSourceRule])] {
        let supported = model.onlineRules.filter(\.supported)
        let statusOf: (OnlineSourceRule) -> EpisodeSourceStatus = { rule in
            guard let episode else { return .untested }
            return model.effectiveSourceStatus(for: rule, episode: episode)
        }
        let sorted = supported.sorted { lhs, rhs in
            let lb = Self.bucket(for: statusOf(lhs), enabled: model.isOnlineRuleEnabled(lhs.id))
            let rb = Self.bucket(for: statusOf(rhs), enabled: model.isOnlineRuleEnabled(rhs.id))
            if lb != rb { return lb < rb }
            let lp = episode.flatMap { model.sourceCheck(for: lhs, episode: $0).probe?.height } ?? 0
            let rp = episode.flatMap { model.sourceCheck(for: rhs, episode: $0).probe?.height } ?? 0
            if lp != rp { return lp > rp }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        let labels: [(Int, String)] = [
            (0, "本集可用"),
            (1, "检测中"),
            (2, "待确认或可重试"),
            (3, model.sourceAuditRunning ? "等待检测" : "尚未检测"),
            (4, "本集不可用"),
            (5, "已停用"),
        ]
        return labels.compactMap { bucket, title in
            let members = sorted.filter {
                Self.bucket(for: statusOf($0), enabled: model.isOnlineRuleEnabled($0.id)) == bucket
            }
            return members.isEmpty ? nil : (title, bucket, members)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            if let switchingTargetName {
                switchingBanner(name: switchingTargetName)
            }

            if controller.selectedRule == nil, showKeywordBar {
                globalKeywordBar
            }

            Divider().overlay(Color.white.opacity(0.10))

            if let rule = controller.selectedRule, let subject, let episode {
                ruleDetailBody(rule: rule, subject: subject, episode: episode)
            } else {
                rootOverviewBody
            }
        }
        .onChange(of: controller.selectedRule?.id) { _, _ in
            siteKeywordDraft = controller.customKeyword ?? subject?.title ?? ""
        }
        .onChange(of: controller.customKeyword) { _, newValue in
            siteKeywordDraft = newValue ?? subject?.title ?? ""
        }
        .onAppear {
            if siteKeywordDraft.isEmpty {
                siteKeywordDraft = controller.customKeyword ?? subject?.title ?? ""
            }
        }
    }

    // MARK: - Header & Banners

    private var headerBar: some View {
        HStack(spacing: 10) {
            if controller.isInSubPage {
                Button {
                    controller.goBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .bold))
                }
                .buttonStyle(MacCinemaIconButtonStyle(size: 28, reduceTransparency: reduceTransparency))
                .help(controller.selectedWork != nil && controller.works.count > 1 ? "返回作品列表 (Esc)" : "返回站点列表 (Esc)")
                .accessibilityIdentifier("mac-source-drawer-back")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(headerTitle)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(headerSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if !controller.isInSubPage {
                if !model.usesFixtures, let subject, let episode {
                    Button {
                        model.sourceAuditMayUseNetwork = true
                        model.startSourceAudit(subject: subject, episode: episode, force: true, prioritize: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(MacCinemaIconButtonStyle(size: 28, reduceTransparency: reduceTransparency))
                    .help("重新检测本集全部站点")
                    .accessibilityIdentifier("mac-source-audit-refresh")
                }

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if !showKeywordBar && keywordDraft.isEmpty {
                            keywordDraft = subject?.title ?? ""
                        }
                        showKeywordBar.toggle()
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(MacCinemaIconButtonStyle(size: 28, isActive: showKeywordBar, reduceTransparency: reduceTransparency))
                .help("修改全站搜索词重试")
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
            }
            .buttonStyle(MacCinemaIconButtonStyle(size: 28, reduceTransparency: reduceTransparency))
            .help("关闭选源 (Esc)")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var headerTitle: String {
        if let rule = controller.selectedRule {
            return rule.name
        }
        if let episode {
            let coords = model.episodeCoordinates(for: episode, in: subject)
            if coords.isContinuation {
                return "选择片源 · \(EpisodeDisplayFormatter.matchingLabel(coordinates: coords))"
            }
        }
        return "选择片源"
    }

    private var headerSubtitle: String {
        if let work = controller.selectedWork {
            return continuationPrefix + work.name
        }
        if controller.selectedRule != nil {
            return continuationPrefix + "选择匹配作品与线路"
        }
        if model.usesFixtures {
            return "演示片源目录"
        }
        return model.sourceAuditKey == nil ? "尚未检测本集站点" : model.sourceAuditProgress
    }

    private func switchingBanner(name: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.mini).tint(.white)
            Text("正在切换至「\(name)」…")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
            Spacer()
            Button("取消", action: onCancelSwitch)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(MacPlayerCinemaLogic.brandAccent)
                .buttonStyle(.plain)
                .accessibilityIdentifier("mac-source-cancel-switch")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(MacPlayerCinemaLogic.brandAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private var globalKeywordBar: some View {
        HStack(spacing: 8) {
            TextField("输入番剧别名或译名…", text: $keywordDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onSubmit { applyGlobalKeyword() }

            Button("应用") { applyGlobalKeyword() }
                .buttonStyle(MacCinemaPillButtonStyle(emphasis: .primaryWhite, height: 28, horizontalPadding: 12, reduceTransparency: reduceTransparency))
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    // MARK: - Level 1: Root Overview

    @ViewBuilder
    private var rootOverviewBody: some View {
        if groupedRules.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "antenna.radiowaves.left.and.right.slash")
                    .font(.system(size: 24))
                    .foregroundStyle(.white.opacity(0.45))
                Text("暂无可用片源规则")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.65))
                Button("载入片源目录") {
                    Task { await model.loadOnlineRules() }
                }
                .buttonStyle(MacCinemaPillButtonStyle(emphasis: .glass, height: 28, horizontalPadding: 12, reduceTransparency: reduceTransparency))
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let currentSourceName, !currentSourceName.isEmpty {
                        currentPlaybackCard(name: currentSourceName)
                    }

                    if !currentSourceIDValue.isEmpty {
                        quickControlRow
                    }

                    ForEach(groupedRules, id: \.bucket) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("\(group.title)（\(group.rules.count)）")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.55))
                                Spacer()
                                if group.bucket == 0 {
                                    Text("点击即切 · 右侧查线路")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.white.opacity(0.42))
                                } else if group.bucket < 5 {
                                    Text("点击手动挑选")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.white.opacity(0.42))
                                }
                            }
                            .padding(.horizontal, 4)

                            ForEach(group.rules) { rule in
                                ruleOverviewRow(rule: rule, bucket: group.bucket)
                            }
                        }
                    }
                }
                .padding(14)
            }
        }
    }

    private func currentPlaybackCard(name: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(currentSourceIsPlaying ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let res = currentResolutionText, !res.isEmpty {
                    Text(res)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.86))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
            }
            Text("切换线路期间保持当前画面，就绪后无缝接续。")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.56))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
        }
    }

    private var quickControlRow: some View {
        HStack(spacing: 8) {
            Button {
                controller.continuePosition.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: controller.continuePosition ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(controller.continuePosition ? MacPlayerCinemaLogic.brandAccent : .white.opacity(0.6))
                    Text("沿用当前进度")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(controller.continuePosition ? 0.94 : 0.68))
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    controller.continuePosition
                        ? MacPlayerCinemaLogic.brandAccent.opacity(0.15)
                        : Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            controller.continuePosition
                                ? MacPlayerCinemaLogic.brandAccent.opacity(0.55)
                                : Color.white.opacity(0.10),
                            lineWidth: 0.75
                        )
                }
            }
            .buttonStyle(.plain)
            .help(controller.continuePosition ? "切源时自动接续当前播放进度（点击改为从头播放）" : "切源时从头播放（点击改为沿用当前进度）")
            .accessibilityIdentifier("mac-source-continue-position")

            if let originRule = activeOriginRule, let subject, let episode, !model.usesFixtures {
                Button {
                    controller.openRule(
                        originRule,
                        model: model,
                        subject: subject,
                        episode: episode,
                        currentSourceID: currentSourceIDValue
                    )
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .semibold))
                        Text("当前站线路")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                    }
                }
                .buttonStyle(.plain)
                .help("查看当前站点的全部作品、线路与分集")
                .accessibilityIdentifier("mac-source-current-rule-detail")
            }
        }
    }

    @ViewBuilder
    private func ruleOverviewRow(rule: OnlineSourceRule, bucket: Int) -> some View {
        let enabled = model.isOnlineRuleEnabled(rule.id)
        let status = episode.map { model.effectiveSourceStatus(for: rule, episode: $0) } ?? .untested
        let check = episode.map { model.sourceCheck(for: rule, episode: $0) }
        let outcome = episode.flatMap { model.sourceSearchOutcome(for: rule.id, episodeID: $0.id) }
        let isCurrent = isCurrentRule(rule)
        let isSwitching = switchingTargetRuleID == rule.id || controller.resolvingRuleID == rule.id
        let adRisk = MediaHostReputation.isAdHeavyOrDemoted(
            check?.probe?.mediaHost,
            demoted: model.sourceSelectionPreferences.demotedMediaHosts
        )
        let resolutionBadge = isCurrent ? nil : check?.probe?.height.map { "\($0)P" }
        let canDirectSwitch = enabled && !isCurrent && !model.usesFixtures
            && bucket == 0 && check?.candidate != nil && !(check?.episodes.isEmpty ?? true)
        let canInspectDetail = enabled && !model.usesFixtures && subject != nil && episode != nil

        let summary: String = {
            if !enabled { return "已在设置中停用" }
            if isSwitching { return "正在解析与缓冲…" }
            if isCurrent { return canInspectDetail ? "正在播放 · 点此可切通道或纠偏" : "当前正在播放" }
            if model.usesFixtures { return "演示片源规则" }
            if let check, check.status != .untested {
                return adRisk ? "\(check.summary) · 含广告风险" : check.summary
            }
            return outcome?.summary ?? check?.summary ?? "点击查看作品与线路"
        }()

        MacSourceDrawerRow(
            rule: rule,
            status: status,
            summary: summary,
            resolutionBadge: resolutionBadge,
            enabled: enabled,
            isCurrent: isCurrent,
            isSwitching: isSwitching,
            canDirectSwitch: canDirectSwitch,
            canInspectDetail: canInspectDetail,
            onPrimaryAction: {
                guard let subject, let episode, !model.usesFixtures else {
                    onSelectFallbackRule(rule)
                    return
                }
                if canDirectSwitch, let check, let candidate = check.candidate {
                    controller.resolve(
                        rule: rule,
                        work: candidate.subject,
                        item: candidate.episode,
                        confirmedEpisodes: check.episodes,
                        model: model,
                        subject: subject,
                        episode: episode,
                        currentSourceID: currentSourceIDValue,
                        onResolveStarted: onResolveStarted,
                        onResolveFailed: onResolveFailed,
                        onResolved: onResolved
                    )
                } else {
                    controller.openRule(
                        rule,
                        model: model,
                        subject: subject,
                        episode: episode,
                        currentSourceID: currentSourceIDValue
                    )
                }
            },
            onInspectDetail: canInspectDetail ? {
                guard let subject, let episode else { return }
                controller.openRule(
                    rule,
                    model: model,
                    subject: subject,
                    episode: episode,
                    currentSourceID: currentSourceIDValue
                )
            } : nil
        )
    }

    // MARK: - Level 2: Rule / Work / Channel / Episode Detail

    @ViewBuilder
    private func ruleDetailBody(rule: OnlineSourceRule, subject: Subject, episode: Episode) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                siteSearchSection(rule: rule, subject: subject, episode: episode)

                if controller.busy {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(.white)
                        Text(
                            controller.selectedWork == nil
                                ? "正在搜索「\(rule.name)」…"
                                : (controller.episodes.isEmpty ? "正在拉取分集与线路…" : "正在加载完整线路与分集…")
                        )
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.86))
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let msg = controller.message {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                            .padding(.top, 1)
                        Text(msg)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.84))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.75)
                    }
                }

                if let work = controller.selectedWork {
                    selectedWorkSection(rule: rule, work: work, subject: subject, episode: episode)
                } else {
                    worksListSection(rule: rule, subject: subject, episode: episode)
                }
            }
            .padding(14)
        }
    }

    private func siteSearchSection(rule: OnlineSourceRule, subject: Subject, episode: Episode) -> some View {
        let activeKeyword = controller.customKeyword ?? subject.title
        let suggestions = SourceSearchPlan(context: model.sourceMatchContext(for: subject, episode: episode))
            .keywords(for: rule)
            .filter { $0 != activeKeyword }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("在该站点搜索番剧名或别名…", text: $siteKeywordDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .onSubmit {
                        submitSiteKeyword(rule: rule, subject: subject, episode: episode)
                    }
                    .accessibilityIdentifier("mac-source-site-keyword-field")

                Button("搜索") {
                    submitSiteKeyword(rule: rule, subject: subject, episode: episode)
                }
                .buttonStyle(MacCinemaPillButtonStyle(emphasis: .primaryWhite, height: 28, horizontalPadding: 12, reduceTransparency: reduceTransparency))
                .accessibilityIdentifier("mac-source-site-keyword-submit")
            }

            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(suggestions.prefix(4), id: \.self) { term in
                            Button {
                                siteKeywordDraft = term
                                controller.queryWorks(
                                    for: rule,
                                    model: model,
                                    subject: subject,
                                    episode: episode,
                                    forceSearch: true,
                                    keywordOverride: term
                                )
                            } label: {
                                Text("改搜「\(term)」")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.78))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func selectedWorkSection(
        rule: OnlineSourceRule,
        work: OnlineSourceSubject,
        subject: Subject,
        episode: Episode
    ) -> some View {
        // Selected work banner + switch work action
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("当前作品")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.48))
                Text(work.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
            Spacer(minLength: 6)
            Button {
                controller.refreshSelectedWorkEpisodes(
                    model: model,
                    subject: subject,
                    episode: episode,
                    currentSourceID: currentSourceIDValue
                )
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.84))
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(controller.busy)
            .help("重新拉取该作品的全部线路与分集")
            .accessibilityIdentifier("mac-source-refresh-episodes")

            Button {
                if controller.works.count > 1 {
                    controller.showWorksList()
                } else {
                    controller.queryWorks(
                        for: rule,
                        model: model,
                        subject: subject,
                        episode: episode,
                        forceSearch: true,
                        keywordOverride: siteKeywordDraft
                    )
                }
            } label: {
                Text(controller.works.count > 1 ? "切换作品（\(controller.works.count)）" : "重搜作品")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("mac-source-switch-work")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
        }

        // Quick matched episodes for current episode
        let quick = controller.quickEpisodes(
            rule: rule,
            work: work,
            allEpisodes: controller.episodes,
            model: model,
            subject: subject,
            episode: episode
        )
        if !quick.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("本集匹配线路（\(quick.count)）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.58))
                    Spacer()
                    Text("点击即切")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .padding(.horizontal, 4)

                ForEach(Array(quick.enumerated()), id: \.offset) { _, item in
                    let isPlaying = isPlayingEpisode(item, rule: rule, work: work)
                    let isResolving = controller.resolvingItemID == item.id
                    let label = item.channel.isEmpty ? item.title : "\(item.channel) · \(item.title)"
                    MacSourceQuickEpisodeRow(
                        title: label,
                        isPlaying: isPlaying,
                        isResolving: isResolving,
                        onSelect: {
                            resolveItem(item, rule: rule, work: work, subject: subject, episode: episode)
                        }
                    )
                }
            }
        }

        // All channels & episode grid
        let channels = ManualEpisodeLayout.channels(controller.episodes)
        if !channels.isEmpty {
            let activeChannel = controller.activeChannel(in: channels) ?? channels[0]
            let quickSet = Set(quick)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(channels.count > 1 ? "全部线路与分集" : (activeChannel.name.isEmpty ? "全部分集" : activeChannel.name))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.58))
                    Spacer()
                    Text("\(activeChannel.episodes.count) 集")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.45))
                }
                .padding(.horizontal, 4)

                if channels.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(channels, id: \.id) { channel in
                                let selected = channel.id == activeChannel.id
                                let displayName = channel.name.isEmpty ? "默认线路" : channel.name
                                Button {
                                    controller.selectedChannelID = channel.id
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(displayName)
                                            .lineLimit(1)
                                        Text("\(channel.episodes.count)")
                                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                                            .foregroundStyle(selected ? .white.opacity(0.88) : .white.opacity(0.52))
                                    }
                                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .white : .white.opacity(0.76))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        selected ? MacPlayerCinemaLogic.brandAccent.opacity(0.28) : Color.white.opacity(0.07),
                                        in: Capsule()
                                    )
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(
                                                selected ? MacPlayerCinemaLogic.brandAccent.opacity(0.75) : Color.white.opacity(0.10),
                                                lineWidth: 0.75
                                            )
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("mac-source-channel-\(channel.id)")
                            }
                        }
                    }
                }

                let columns = [GridItem(.adaptive(minimum: 74, maximum: 116), spacing: 6)]
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(activeChannel.episodes, id: \.id) { item in
                        let isPlaying = isPlayingEpisode(item, rule: rule, work: work)
                        let isResolving = controller.resolvingItemID == item.id
                        let isMatched = quickSet.contains(item)
                        MacSourceEpisodeGridCell(
                            title: item.title,
                            isPlaying: isPlaying,
                            isMatched: isMatched,
                            isResolving: isResolving,
                            onSelect: {
                                resolveItem(item, rule: rule, work: work, subject: subject, episode: episode)
                            }
                        )
                    }
                }

                if !currentSourceIDValue.isEmpty {
                    Button {
                        controller.continuePosition.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: controller.continuePosition ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 11))
                                .foregroundStyle(controller.continuePosition ? MacPlayerCinemaLogic.brandAccent : .white.opacity(0.5))
                            Text(controller.continuePosition ? "切源沿用当前进度（跨集时提示确认）" : "切源从头开始播放")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                        .padding(.top, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func worksListSection(rule: OnlineSourceRule, subject: Subject, episode: Episode) -> some View {
        let context = model.sourceMatchContext(for: subject, episode: episode)
        let matcher = SourceTitleMatcher(context: context)
        let retained = controller.retainedMatches(for: rule, model: model, episode: episode)

        if !controller.works.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("匹配作品（\(controller.works.count)）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.58))
                    Spacer()
                    Text("点击查看线路")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .padding(.horizontal, 4)

                ForEach(controller.works, id: \.id) { work in
                    let confidence = matcher.identify(work.name, aliases: work.aliases ?? []).confidence
                    let doubt = retained.first(where: { $0.subject.id == work.id })?.doubt
                    MacSourceWorkRow(
                        work: work,
                        confidence: confidence,
                        doubt: doubt,
                        onSelect: {
                            controller.openWork(
                                work,
                                in: rule,
                                model: model,
                                subject: subject,
                                episode: episode,
                                currentSourceID: currentSourceIDValue
                            )
                        }
                    )
                }
            }
        } else if !controller.busy {
            VStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.42))
                Text("未找到匹配作品，可尝试上方建议搜索词或手动输入译名")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.62))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        }

        Button {
            controller.queryWorks(
                for: rule,
                model: model,
                subject: subject,
                episode: episode,
                forceSearch: true,
                keywordOverride: siteKeywordDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : siteKeywordDraft
            )
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(controller.works.isEmpty ? "重新搜索「\(rule.name)」" : "强制刷新搜索结果")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.86))
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
        .disabled(controller.busy)
        .accessibilityIdentifier("mac-source-force-research")
    }

    // MARK: - Actions & Helpers

    private func applyGlobalKeyword() {
        let trimmed = keywordDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onApplySearchKeyword(trimmed)
        showKeywordBar = false
    }

    private func submitSiteKeyword(rule: OnlineSourceRule, subject: Subject, episode: Episode) {
        let trimmed = siteKeywordDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        controller.queryWorks(
            for: rule,
            model: model,
            subject: subject,
            episode: episode,
            forceSearch: true,
            keywordOverride: trimmed
        )
    }

    private func resolveItem(
        _ item: OnlineSourceEpisode,
        rule: OnlineSourceRule,
        work: OnlineSourceSubject,
        subject: Subject,
        episode: Episode
    ) {
        controller.resolve(
            rule: rule,
            work: work,
            item: item,
            confirmedEpisodes: controller.episodes,
            model: model,
            subject: subject,
            episode: episode,
            currentSourceID: currentSourceIDValue,
            onResolveStarted: onResolveStarted,
            onResolveFailed: onResolveFailed,
            onResolved: onResolved
        )
    }

    private func isCurrentRule(_ rule: OnlineSourceRule) -> Bool {
        if currentSourceIsPlaying, let origin = activeOrigin {
            return origin.rule.id == rule.id
        }
        if let episode, let binding = model.sourceBindings[episode.id],
           !currentSourceIDValue.isEmpty {
            return binding.ruleID == rule.id && binding.episode.id == currentSourceIDValue
        }
        return !currentSourceIDValue.isEmpty && currentSourceIDValue == rule.id
    }

    private func isPlayingEpisode(_ item: OnlineSourceEpisode, rule: OnlineSourceRule, work: OnlineSourceSubject) -> Bool {
        guard currentSourceIsPlaying, !currentSourceIDValue.isEmpty, item.id == currentSourceIDValue else { return false }
        if let origin = activeOrigin {
            return origin.rule.id == rule.id && origin.episode == item && origin.candidate?.subject == work
        }
        if let episode, let binding = model.sourceBindings[episode.id] {
            return binding.ruleID == rule.id && binding.subject == work
        }
        return false
    }

    private static func bucket(for status: EpisodeSourceStatus, enabled: Bool) -> Int {
        guard enabled else { return 5 }
        if status.group == 0 { return 0 }
        if status == .checking { return 1 }
        if status == .untested { return 3 }
        if status.group == 1 { return 2 }
        return 4
    }
}

// MARK: - Source Drawer Row Components

private struct MacSourceDrawerRow: View {
    let rule: OnlineSourceRule
    let status: EpisodeSourceStatus
    let summary: String
    let resolutionBadge: String?
    let enabled: Bool
    let isCurrent: Bool
    let isSwitching: Bool
    let canDirectSwitch: Bool
    let canInspectDetail: Bool
    let onPrimaryAction: () -> Void
    let onInspectDetail: (() -> Void)?

    @State private var primaryHovered = false
    @State private var detailHovered = false

    private var indicatorColor: Color {
        if !enabled { return .white.opacity(0.25) }
        if isCurrent { return MacPlayerCinemaLogic.brandAccent }
        if status.group == 0 { return .green }
        if status == .checking { return .cyan }
        if status.group == 1 { return .orange }
        if status.group == 2 { return .red.opacity(0.75) }
        return .white.opacity(0.38)
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onPrimaryAction) {
                HStack(spacing: 10) {
                    if isSwitching || status == .checking {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.white)
                            .frame(width: 14, height: 14)
                    } else {
                        Circle()
                            .fill(indicatorColor)
                            .frame(width: 8, height: 8)
                            .frame(width: 14, height: 14)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(rule.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(enabled ? 0.94 : 0.45))
                                .lineLimit(1)
                            if isCurrent {
                                Text("当前")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(MacPlayerCinemaLogic.brandAccent, in: Capsule())
                            } else if let resolutionBadge {
                                Text(resolutionBadge)
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.84))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.white.opacity(0.12), in: Capsule())
                            }
                        }

                        Text(summary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(enabled ? 0.62 : 0.35))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if enabled && !isSwitching {
                        if canDirectSwitch {
                            Image(systemName: "play.circle")
                                .font(.system(size: 15))
                                .foregroundStyle(.white.opacity(primaryHovered ? 0.95 : 0.42))
                        } else if canInspectDetail {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(primaryHovered ? 0.90 : 0.38))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            isCurrent
                                ? MacPlayerCinemaLogic.brandAccent.opacity(0.15)
                                : Color.white.opacity(primaryHovered ? 0.11 : 0.05)
                        )
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            isCurrent ? MacPlayerCinemaLogic.brandAccent.opacity(0.55) : Color.white.opacity(primaryHovered ? 0.18 : 0.06),
                            lineWidth: 0.75
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!enabled || isSwitching)
            .onHover { primaryHovered = $0 }
            .accessibilityIdentifier("prep-rule-\(rule.id)")

            if canDirectSwitch, let onInspectDetail {
                Button(action: onInspectDetail) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(detailHovered ? 0.96 : 0.68))
                        .frame(width: 36)
                        .frame(maxHeight: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.white.opacity(detailHovered ? 0.14 : 0.06))
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.white.opacity(detailHovered ? 0.22 : 0.08), lineWidth: 0.75)
                        }
                }
                .buttonStyle(.plain)
                .disabled(isSwitching)
                .onHover { detailHovered = $0 }
                .help("查看「\(rule.name)」的全部作品、线路与分集")
                .accessibilityIdentifier("mac-source-detail-\(rule.id)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MacSourceWorkRow: View {
    let work: OnlineSourceSubject
    let confidence: SourceMatchConfidence
    let doubt: String?
    let onSelect: () -> Void

    @State private var hovered = false

    private var badge: (text: String, color: Color)? {
        switch confidence {
        case .definite: ("匹配", .green)
        case .probable: ("候选", .orange)
        case .conflict: ("需核对", .white.opacity(0.55))
        }
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(work.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.94))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let badge {
                            Text(badge.text)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(badge.color)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(badge.color.opacity(0.16), in: Capsule())
                        }
                    }
                    if let doubt, !doubt.isEmpty {
                        Text(doubt)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.56))
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(hovered ? 0.90 : 0.40))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(hovered ? 0.11 : 0.05))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(hovered ? 0.20 : 0.08), lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityIdentifier("mac-source-work-\(work.id)")
    }
}

private struct MacSourceQuickEpisodeRow: View {
    let title: String
    let isPlaying: Bool
    let isResolving: Bool
    let onSelect: () -> Void

    @State private var hovered = false

    var body: some View {
        Button {
            guard !isPlaying && !isResolving else { return }
            onSelect()
        } label: {
            HStack(spacing: 10) {
                if isResolving {
                    ProgressView().controlSize(.mini).tint(.white).frame(width: 14, height: 14)
                } else {
                    Image(systemName: isPlaying ? "waveform" : "play.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isPlaying ? MacPlayerCinemaLogic.brandAccent : .white.opacity(0.76))
                        .frame(width: 14, height: 14)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(isPlaying ? .white : .white.opacity(0.94))
                        .lineLimit(1)
                    Text(isResolving ? "正在解析播放地址…" : (isPlaying ? "当前正在播放" : "点击切换至此线路"))
                        .font(.system(size: 11))
                        .foregroundStyle(isPlaying ? MacPlayerCinemaLogic.brandAccent : .white.opacity(0.56))
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isPlaying
                            ? MacPlayerCinemaLogic.brandAccent.opacity(0.18)
                            : Color.white.opacity(hovered ? 0.11 : 0.05)
                    )
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isPlaying ? MacPlayerCinemaLogic.brandAccent.opacity(0.72) : Color.white.opacity(hovered ? 0.20 : 0.08),
                        lineWidth: 0.75
                    )
            }
        }
        .buttonStyle(.plain)
        .disabled(isResolving)
        .onHover { hovered = $0 }
    }
}

private struct MacSourceEpisodeGridCell: View {
    let title: String
    let isPlaying: Bool
    let isMatched: Bool
    let isResolving: Bool
    let onSelect: () -> Void

    @State private var hovered = false

    var body: some View {
        Button {
            guard !isPlaying && !isResolving else { return }
            onSelect()
        } label: {
            HStack(spacing: 4) {
                if isResolving {
                    ProgressView().controlSize(.mini).tint(.white).scaleEffect(0.75)
                } else if isPlaying {
                    Image(systemName: "waveform")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(MacPlayerCinemaLogic.brandAccent)
                } else if isMatched {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5, height: 5)
                }

                Text(title)
                    .font(.system(size: 11.5, weight: isPlaying || isMatched ? .semibold : .medium))
                    .foregroundStyle(isPlaying ? .white : .white.opacity(0.86))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isPlaying
                            ? MacPlayerCinemaLogic.brandAccent.opacity(0.24)
                            : (isMatched
                                ? Color.green.opacity(hovered ? 0.20 : 0.12)
                                : Color.white.opacity(hovered ? 0.13 : 0.06))
                    )
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isPlaying
                            ? MacPlayerCinemaLogic.brandAccent.opacity(0.78)
                            : (isMatched ? Color.green.opacity(0.45) : Color.white.opacity(hovered ? 0.22 : 0.09)),
                        lineWidth: 0.75
                    )
            }
        }
        .buttonStyle(.plain)
        .disabled(isResolving)
        .onHover { hovered = $0 }
        .help(title)
    }
}
#endif
