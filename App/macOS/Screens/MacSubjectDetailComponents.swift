import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

// MARK: - Cinema Episode Card (Horizontal Rail & All-Episodes Grid)

struct MacDetailEpisodeRailCard: View {
    @Bindable var model: AppModel
    let subject: Subject
    let episode: Episode
    let isCurrentFocus: Bool
    var fixedWidth: CGFloat? = 260
    let onPlay: () -> Void
    let onDanmakuMatch: () -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var hovering = false

    private func progressText(for positionSeconds: Double) -> String {
        let secs = Int(positionSeconds)
        if secs < 60 {
            return "已看 \(max(1, secs)) 秒"
        }
        return "已看 \(secs / 60) 分钟"
    }

    var body: some View {
        let watched = model.isWatched(episode)
        let downloaded = model.isEpisodeOfflineDownloaded(episode.id)
        let downloading = model.activeOfflineDownloads.contains(episode.id)
        let dlProgress = model.offlineDownloadProgress[episode.id] ?? 0
        let progress = model.progress(for: episode.id)
        let progressFraction = MacSubjectDetailLogic.episodeProgressFraction(
            positionSeconds: progress?.positionSeconds ?? 0,
            durationSeconds: episode.durationSeconds,
            watched: watched
        )
        let episodeSynopsis = model.displayEpisodeSynopsis(for: episode, subjectID: subject.id)
        let mins = Int((episode.durationSeconds / 60).rounded())
        let shape = RoundedRectangle(cornerRadius: MacDesignTokens.discoverStillRadius, style: .continuous)

        VStack(alignment: .leading, spacing: 9) {
            Button(action: onPlay) {
                ZStack {
                    MacEpisodeStillFrame(
                        model: model,
                        subject: subject,
                        episode: episode,
                        pixelLimit: DirectTMDBClient.episodeStillPixelLimit
                    )
                    .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)

                    if hovering {
                        Color.black.opacity(0.20)
                            .allowsHitTesting(false)
                            .transition(.opacity)

                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.black)
                            .offset(x: 1)
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.94), in: Circle())
                            .shadow(color: .black.opacity(0.36), radius: 12, y: 4)
                            .allowsHitTesting(false)
                            .transition(.opacity.combined(with: .scale(scale: 0.86)))
                    }

                    // Minimal corner status only when relevant (no redundant EP/watching stickers)
                    VStack {
                        HStack {
                            Spacer()
                            if downloading {
                                ProgressView(value: max(0.05, dlProgress))
                                    .progressViewStyle(.circular)
                                    .controlSize(.mini)
                                    .tint(.white)
                                    .padding(5)
                                    .background(.black.opacity(0.54), in: Circle())
                            } else if downloaded {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.green)
                                    .padding(3)
                                    .background(.black.opacity(0.48), in: Circle())
                                    .accessibilityLabel("已离线")
                            } else if watched {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(3)
                                    .background(.black.opacity(0.44), in: Circle())
                                    .accessibilityLabel("已看完")
                            }
                        }
                        .padding(8)

                        Spacer()

                        HStack {
                            Spacer()
                            if mins > 0 {
                                Text("\(mins) 分钟")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.90))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(.black.opacity(0.48), in: Capsule())
                            }
                        }
                        .padding(8)
                    }
                    .allowsHitTesting(false)

                    if let progressFraction {
                        VStack {
                            Spacer()
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(.white.opacity(0.24))
                                    Rectangle()
                                        .fill(MacDesignTokens.accent(for: .dark))
                                        .frame(width: geo.size.width * progressFraction)
                                        .shadow(color: MacDesignTokens.accent(for: .dark).opacity(0.7), radius: 4)
                                }
                            }
                            .frame(height: 3.5)
                        }
                        .allowsHitTesting(false)
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(shape)
                .overlay {
                    if isCurrentFocus {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    MacDesignTokens.accent(for: .dark).opacity(0.70),
                                    Color.white.opacity(0.28)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.2
                        )
                    } else {
                        shape.strokeBorder(
                            MacDiscoverPalette.specularRimGradient(hovering: hovering),
                            lineWidth: hovering ? 1.15 : 0.75
                        )
                    }
                }
                .shadow(
                    color: .black.opacity(hovering ? 0.42 : 0.24),
                    radius: hovering ? 16 : 8,
                    y: hovering ? 8 : 4
                )
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.978))
            .accessibilityIdentifier("detail-episode-\(episode.id)")

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    if isCurrentFocus {
                        Circle()
                            .fill(MacDesignTokens.accent(for: .dark))
                            .frame(width: 6, height: 6)
                            .shadow(color: MacDesignTokens.accent(for: .dark).opacity(0.8), radius: 4)
                    }

                    Text(model.episodeFullLine(for: episode, in: subject))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    episodeActionMenu(
                        model: model,
                        subject: subject,
                        episode: episode,
                        watched: watched,
                        downloaded: downloaded,
                        onDanmakuMatch: onDanmakuMatch
                    )
                    .opacity(hovering ? 1.0 : 0.001)
                }

                if let progress, progress.positionSeconds > 1, !watched {
                    HStack(spacing: 5) {
                        Text(progressText(for: progress.positionSeconds))
                            .foregroundStyle(MacDesignTokens.accent(for: .dark))
                            .fontWeight(.medium)
                        if downloading {
                            Text("· 缓存 \(Int(dlProgress * 100))%")
                                .foregroundStyle(.white.opacity(0.68))
                        } else if downloaded {
                            Text("· 已离线")
                                .foregroundStyle(.green)
                        }
                    }
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                } else if !episodeSynopsis.isEmpty {
                    Text(episodeSynopsis)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineSpacing(2)
                        .lineLimit(2)
                } else {
                    HStack(spacing: 5) {
                        Text(watched ? "已看完" : "点击播放")
                            .foregroundStyle(.white.opacity(0.52))
                        if downloading {
                            Text("· 缓存 \(Int(dlProgress * 100))%")
                                .foregroundStyle(MacDesignTokens.accent(for: .dark))
                        } else if downloaded {
                            Text("· 已离线")
                                .foregroundStyle(.green)
                        }
                    }
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(width: fixedWidth, alignment: .leading)
        .macDebouncedHover(delayMilliseconds: 40, animation: MacMotion.micro, isHovering: $hovering)
        .contextMenu {
            episodeContextMenuItems(
                model: model,
                subject: subject,
                episode: episode,
                watched: watched,
                downloaded: downloaded,
                onDanmakuMatch: onDanmakuMatch
            )
        }
    }
}

// MARK: - Cinema Hairline Episode Row Card (All-Episodes List View)

struct MacDetailEpisodeRowCard: View {
    @Bindable var model: AppModel
    let subject: Subject
    let episode: Episode
    let isCurrentFocus: Bool
    let hoverFill: Color
    let onPlay: () -> Void
    let onDanmakuMatch: () -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private func progressText(for positionSeconds: Double) -> String {
        let secs = Int(positionSeconds)
        if secs < 60 {
            return "上次看到 \(max(1, secs)) 秒"
        }
        return "上次看到 \(secs / 60) 分钟"
    }

    var body: some View {
        let watched = model.isWatched(episode)
        let downloaded = model.isEpisodeOfflineDownloaded(episode.id)
        let downloading = model.activeOfflineDownloads.contains(episode.id)
        let dlProgress = model.offlineDownloadProgress[episode.id] ?? 0
        let progress = model.progress(for: episode.id)
        let progressFraction = MacSubjectDetailLogic.episodeProgressFraction(
            positionSeconds: progress?.positionSeconds ?? 0,
            durationSeconds: episode.durationSeconds,
            watched: watched
        )
        let thumbShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        HStack(spacing: 14) {
            Button(action: onPlay) {
                HStack(spacing: 14) {
                    ZStack {
                        MacEpisodeStillFrame(
                            model: model,
                            subject: subject,
                            episode: episode,
                            pixelLimit: DirectTMDBClient.episodeStillPixelLimit
                        )
                        .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)

                        Circle()
                            .fill(Color.white.opacity(0.92))
                            .frame(width: 34, height: 34)
                            .overlay {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.black)
                                    .offset(x: 1)
                            }
                            .scaleEffect(hovering ? 1.0 : 0.84)
                            .opacity(hovering ? 1 : 0)
                            .animation(reduceMotion ? nil : MacMotion.micro, value: hovering)

                        if let progressFraction {
                            VStack {
                                Spacer()
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Rectangle().fill(.white.opacity(0.24))
                                        Rectangle()
                                            .fill(MacDesignTokens.accent(for: .dark))
                                            .frame(width: geo.size.width * progressFraction)
                                    }
                                }
                                .frame(height: 3)
                            }
                        }
                    }
                    .frame(width: 176, height: 99)
                    .clipShape(thumbShape)
                    .overlay {
                        thumbShape.strokeBorder(
                            isCurrentFocus
                                ? MacDesignTokens.accent(for: .dark).opacity(0.9)
                                : Color.white.opacity(0.14),
                            lineWidth: isCurrentFocus ? 1.5 : 0.65
                        )
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            if isCurrentFocus {
                                Circle()
                                    .fill(MacDesignTokens.accent(for: .dark))
                                    .frame(width: 6, height: 6)
                            }

                            Text(model.episodeShortLabel(for: episode, in: subject))
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(isCurrentFocus ? MacDesignTokens.accent(for: .dark) : .white.opacity(0.62))

                            if watched {
                                Label("已看完", systemImage: "checkmark.circle.fill")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.72))
                            }
                            if downloaded {
                                Label("已离线", systemImage: "arrow.down.circle.fill")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.green)
                            } else if downloading {
                                Text("缓存 \(Int(dlProgress * 100))%")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(MacDesignTokens.accent(for: .dark))
                            }
                        }

                        let episodeTitle = model.displayEpisodeTitle(for: episode, subjectID: subject.id)
                        let episodeSynopsis = model.displayEpisodeSynopsis(for: episode, subjectID: subject.id)
                        Text(EpisodeDisplayFormatter.subtitleOrShortLabel(
                            for: episode,
                            displayTitle: episodeTitle,
                            isMovie: EpisodeDisplayFormatter.isMovieSubject(subject)
                        ))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.94))
                        .lineLimit(1)

                        if !episodeSynopsis.isEmpty {
                            Text(episodeSynopsis)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.62))
                                .lineLimit(2)
                        } else if let progress, progress.positionSeconds > 1, !watched {
                            Text(progressText(for: progress.positionSeconds))
                                .font(.caption)
                                .foregroundStyle(MacDesignTokens.accent(for: .dark))
                        } else {
                            Text(
                                episode.durationSeconds > 60
                                    ? "片长约 \(Int((episode.durationSeconds / 60).rounded())) 分钟"
                                    : "点击播放"
                            )
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                        }
                    }

                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detail-episode-\(episode.id)")

            episodeActionMenu(
                model: model,
                subject: subject,
                episode: episode,
                watched: watched,
                downloaded: downloaded,
                onDanmakuMatch: onDanmakuMatch
            )
            .opacity(hovering ? 1.0 : 0.45)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(hovering ? hoverFill : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .macDebouncedHover(delayMilliseconds: 40, animation: MacMotion.micro, isHovering: $hovering)
        .contextMenu {
            episodeContextMenuItems(
                model: model,
                subject: subject,
                episode: episode,
                watched: watched,
                downloaded: downloaded,
                onDanmakuMatch: onDanmakuMatch
            )
        }
    }
}

struct MacEpisodeStillFrame: View {
    let model: AppModel
    let subject: Subject
    let episode: Episode
    let pixelLimit: Int

    @Environment(\.dokiPureBlackDark) private var pureBlack
    @State private var extractor = SubjectPosterColorExtractor.shared

    var body: some View {
        let remoteURL = model.episodeStillURL(subjectID: subject.id, episode: episode)
        let palette = extractor.themePalette(for: subject, scheme: .dark, pureBlack: pureBlack)
        ZStack {
            if remoteURL == nil {
                LinearGradient(
                    colors: [
                        palette.heroMelt.opacity(0.95),
                        palette.pageDeep.opacity(0.96)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay {
                    LinearGradient(
                        colors: [.white.opacity(0.08), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .overlay(alignment: .topTrailing) {
                    Text(String(format: "%02.0f", episode.sort))
                        .font(.system(size: 48, weight: .black, design: .rounded))
                        .foregroundStyle(.white.opacity(0.14))
                        .padding(.trailing, 14)
                        .padding(.top, 4)
                }
                .overlay(alignment: .bottomLeading) {
                    Text(model.episodeBadge(for: episode, in: subject))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.leading, 12)
                        .padding(.bottom, 10)
                }
            } else {
                DokiArtworkView(
                    assetName: nil,
                    title: model.episodeShortLabel(for: episode, in: subject),
                    accentHex: subject.accentHex,
                    remoteURL: remoteURL,
                    retainWhileLoading: true,
                    pixelLimit: pixelLimit
                )
            }
        }
        .accessibilityHidden(true)
    }
}

@MainActor
func episodeActionMenu(
    model: AppModel,
    subject: Subject,
    episode: Episode,
    watched: Bool,
    downloaded: Bool,
    onDanmakuMatch: @escaping () -> Void
) -> some View {
    Menu {
        episodeContextMenuItems(
            model: model,
            subject: subject,
            episode: episode,
            watched: watched,
            downloaded: downloaded,
            onDanmakuMatch: onDanmakuMatch
        )
    } label: {
        Image(systemName: "ellipsis.circle")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.white.opacity(0.68))
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
}

@MainActor
@ViewBuilder
func episodeContextMenuItems(
    model: AppModel,
    subject: Subject,
    episode: Episode,
    watched: Bool,
    downloaded: Bool,
    onDanmakuMatch: @escaping () -> Void
) -> some View {
    Button(watched ? "标为未看" : "标为已看") {
        model.markWatched(episode, watched: !watched)
    }
    Button("手动选源播放") {
        model.sourceSelection = DirectSourceSelection(
            subject: subject,
            episode: episode,
            startAt: nil,
            autoStart: false
        )
    }
    Button(downloaded ? "重新缓存离线" : "离线缓存本集") {
        Task { await model.downloadEpisodeOfflinePack(subject: subject, episode: episode) }
    }
    Button("弹幕库匹配") {
        onDanmakuMatch()
    }
}

// MARK: - Dedicated Cinema "全部选集" Sheet

struct MacDetailAllEpisodesSheet: View {
    @Bindable var model: AppModel
    let subject: Subject
    let episodes: [Episode]
    let focusEpisodeID: String?
    let onSelectDanmaku: (Episode) -> Void

    @AppStorage("doki.mac.detail.episodeListMode") private var episodeListMode = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiPureBlackDark) private var pureBlack

    @State private var episodesReversed = false
    @State private var selectedSegmentStart: Int?
    @State private var sheetWidth: CGFloat = 960
    @State private var didInitialScroll = false

    private var sortedEpisodes: [Episode] {
        MacSubjectDetailLogic.sortedEpisodes(episodes, reversed: episodesReversed)
    }

    var body: some View {
        let allEpisodes = sortedEpisodes
        let watchedCount = allEpisodes.filter { model.isWatched($0) }.count
        let segments = MacSubjectDetailLogic.episodeSegments(totalCount: allEpisodes.count)
        let activeSegment: Range<Int>? = {
            guard !segments.isEmpty else { return nil }
            if let selectedSegmentStart,
               let matched = segments.first(where: { $0.lowerBound == selectedSegmentStart }) {
                return matched
            }
            return segments.first
        }()
        let displayedEpisodes: [Episode] = activeSegment.map { Array(allEpisodes[$0]) } ?? allEpisodes
        let cols = MacSubjectDetailLogic.episodeGridColumns(for: sheetWidth - 48)
        let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: cols)

        ZStack {
            SharedFullPageThemeBackground(
                subject: subject,
                preferBackdrop: true,
                wideURL: model.wideArtworkState(for: subject).previewURL,
                allowLegacyBackdrop: false
            )
            .environment(\.colorScheme, .dark)

            VStack(alignment: .leading, spacing: 0) {
                // Header
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(subject.title)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            Text(watchedCount > 0 ? "已看 \(watchedCount) / \(allEpisodes.count) 话" : "共 \(allEpisodes.count) 话")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.68))
                            if let rangeText = EpisodeDisplayFormatter.rangeSummary(for: allEpisodes),
                               SeasonNumberingSpan.from(episodes: allEpisodes, declaredTotalEpisodes: subject.totalEpisodes)?.isContinuationSeason == true {
                                Text("· \(rangeText)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                    }

                    Spacer(minLength: 12)

                    if !allEpisodes.isEmpty {
                        SharedAISeasonEpisodesTranslatePill(
                            ai: model.ai,
                            subject: subject,
                            episodes: allEpisodes,
                            glossary: AITranslationGlossaryBuilder.forSubject(subject),
                            episodeNumberLabel: { ep in model.episodeShortLabel(for: ep, in: subject) },
                            localizedTitle: { ep in model.rawDisplayEpisodeTitle(for: ep, subjectID: subject.id) },
                            localizedSynopsis: { ep in
                                let syn = model.rawDisplayEpisodeSynopsis(for: ep, subjectID: subject.id)
                                return syn.isEmpty ? nil : syn
                            }
                        )
                    }

                    Button {
                        if reduceMotion {
                            episodesReversed.toggle()
                            selectedSegmentStart = nil
                        } else {
                            withAnimation(MacMotion.snappy) {
                                episodesReversed.toggle()
                                selectedSegmentStart = nil
                            }
                        }
                    } label: {
                        Label(episodesReversed ? "倒序" : "正序", systemImage: "arrow.up.arrow.down")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.88))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(.white.opacity(0.10), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))

                    HStack(spacing: 2) {
                        viewModeToggleButton(icon: "square.grid.2x2", label: "剧照网格", selected: !episodeListMode) {
                            episodeListMode = false
                        }
                        viewModeToggleButton(icon: "list.bullet.below.rectangle", label: "宽行列表", selected: episodeListMode) {
                            episodeListMode = true
                        }
                    }
                    .padding(3)
                    .background(.white.opacity(0.08), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.6)
                    }

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.90))
                            .frame(width: 30, height: 30)
                            .background(.white.opacity(0.10), in: Circle())
                            .overlay {
                                Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("关闭全部选集")
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 14)

                if !segments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(segments, id: \.lowerBound) { range in
                                let selected = activeSegment?.lowerBound == range.lowerBound
                                Button {
                                    if reduceMotion {
                                        selectedSegmentStart = range.lowerBound
                                    } else {
                                        withAnimation(MacMotion.snappy) {
                                            selectedSegmentStart = range.lowerBound
                                        }
                                    }
                                } label: {
                                    Text(MacSubjectDetailLogic.segmentTitle(for: range, in: allEpisodes))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(selected ? .black : .white.opacity(0.80))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 5)
                                        .background(
                                            selected ? Color.white : Color.white.opacity(0.10),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
                            }
                        }
                        .padding(.horizontal, 24)
                    }
                    .padding(.bottom, 12)
                }

                Divider().overlay(Color.white.opacity(0.10))

                ScrollViewReader { proxy in
                    ScrollView {
                        Group {
                            if episodeListMode {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(displayedEpisodes.enumerated()), id: \.element.id) { idx, episode in
                                        MacDetailEpisodeRowCard(
                                            model: model,
                                            subject: subject,
                                            episode: episode,
                                            isCurrentFocus: episode.id == focusEpisodeID,
                                            hoverFill: Color.white.opacity(0.08),
                                            onPlay: {
                                                dismiss()
                                                model.presentPlayer(for: subject, episode: episode)
                                            },
                                            onDanmakuMatch: { onSelectDanmaku(episode) }
                                        )
                                        .id(episode.id)

                                        if idx < displayedEpisodes.count - 1 {
                                            Divider()
                                                .overlay(Color.white.opacity(0.08))
                                                .padding(.leading, 196)
                                        }
                                    }
                                }
                            } else {
                                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 20) {
                                    ForEach(displayedEpisodes) { episode in
                                        MacDetailEpisodeRailCard(
                                            model: model,
                                            subject: subject,
                                            episode: episode,
                                            isCurrentFocus: episode.id == focusEpisodeID,
                                            fixedWidth: nil,
                                            onPlay: {
                                                dismiss()
                                                model.presentPlayer(for: subject, episode: episode)
                                            },
                                            onDanmakuMatch: { onSelectDanmaku(episode) }
                                        )
                                        .id(episode.id)
                                    }
                                }
                            }
                        }
                        .padding(24)
                    }
                    .onAppear {
                        guard !didInitialScroll, let focusEpisodeID else { return }
                        didInitialScroll = true
                        if !segments.isEmpty,
                           let idx = allEpisodes.firstIndex(where: { $0.id == focusEpisodeID }),
                           let range = segments.first(where: { $0.contains(idx) }) {
                            selectedSegmentStart = range.lowerBound
                        }
                        DispatchQueue.main.async {
                            proxy.scrollTo(focusEpisodeID, anchor: .center)
                        }
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 820, idealWidth: 1020, minHeight: 560, idealHeight: 720)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
            if newWidth > 300, abs(newWidth - sheetWidth) > 8 {
                sheetWidth = newWidth
            }
        }
        .accessibilityIdentifier("detail-all-episodes-sheet")
    }

    private func viewModeToggleButton(
        icon: String,
        label: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            if reduceMotion {
                action()
            } else {
                withAnimation(MacMotion.snappy) { action() }
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? .black : .white.opacity(0.75))
                .frame(width: 28, height: 22)
                .background(selected ? Color.white : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Dual-Card Dark-Glass Bento Archive & Interactive Reputation Board

struct MacDetailBentoArchiveSection: View {
    @Bindable var model: AppModel
    let subject: Subject
    let primaryEpisode: Episode?
    let sideBySide: Bool
    let onInspectPoster: () -> Void
    let onEditReview: () -> Void
    let onDanmakuMatch: (Episode) -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var posterHovering = false
    @State private var hoveredScore: Int?

    private var cardFill: Color {
        reduceTransparency ? Color(white: 0.13) : Color.white.opacity(0.065)
    }

    private var subtleFill: Color {
        Color.white.opacity(0.09)
    }

    var body: some View {
        let distribution = subject.statistics?.distribution ?? [:]
        let hasReputation = !distribution.isEmpty || (subject.rating ?? 0) > 0
        let danmakuTitle = primaryEpisode.flatMap { model.danmakuMappings[$0.id]?.title }
        let facts = MacSubjectDetailLogic.metadataFacts(for: subject, danmakuTitle: danmakuTitle)
        let primaryStudio = model.subjectStudios(for: subject.id).first

        VStack(alignment: .leading, spacing: 14) {
            MacShelfHeader(title: "典藏档案与口碑")

            Group {
                if sideBySide && hasReputation {
                    HStack(alignment: .top, spacing: 18) {
                        archiveBentoCard(
                            primaryStudio: primaryStudio,
                            facts: facts
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                        reputationBentoCard(distribution: distribution)
                            .frame(width: 390, alignment: .topLeading)
                            .frame(maxHeight: .infinity, alignment: .topLeading)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        archiveBentoCard(
                            primaryStudio: primaryStudio,
                            facts: facts
                        )
                        if hasReputation {
                            reputationBentoCard(distribution: distribution)
                        }
                    }
                }
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)
        }
        .accessibilityIdentifier("detail-bento-archive-section")
    }

    @ViewBuilder
    private func archiveBentoCard(
        primaryStudio: SubjectStudioEntry?,
        facts: [(label: String, value: String, interactiveDanmaku: Bool)]
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let factCols = [
            GridItem(.flexible(minimum: 120), spacing: 16, alignment: .topLeading),
            GridItem(.flexible(minimum: 120), spacing: 16, alignment: .topLeading)
        ]

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 20) {
                // Clickable Blu-ray collector vertical cover artwork
                Button(action: onInspectPoster) {
                    let coverShape = RoundedRectangle(cornerRadius: 11, style: .continuous)
                    ZStack(alignment: .bottomTrailing) {
                        DokiArtworkView(
                            assetName: subject.posterAsset,
                            title: subject.title,
                            accentHex: subject.accentHex,
                            remoteURL: subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL,
                            retainWhileLoading: true,
                            pixelLimit: 540
                        )
                        .frame(width: 108, height: 162)
                        .scaleEffect(posterHovering && !reduceMotion ? 1.03 : 1.0)

                        if posterHovering {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(.black.opacity(0.62), in: Circle())
                                .overlay {
                                    Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.6)
                                }
                                .padding(7)
                                .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        }
                    }
                    .clipShape(coverShape)
                    .overlay {
                        coverShape.strokeBorder(
                            MacDiscoverPalette.specularRimGradient(hovering: posterHovering),
                            lineWidth: posterHovering ? 1.2 : 0.8
                        )
                    }
                    .shadow(
                        color: .black.opacity(posterHovering ? 0.55 : 0.36),
                        radius: posterHovering ? 16 : 10,
                        y: posterHovering ? 8 : 5
                    )
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.97))
                .onHover { inside in
                    if reduceMotion {
                        posterHovering = inside
                    } else {
                        withAnimation(MacMotion.micro) { posterHovering = inside }
                    }
                }
                .help("查看典藏竖版封面")
                .accessibilityLabel("查看典藏竖版封面")
                .accessibilityIdentifier("detail-bento-poster-button")

                VStack(alignment: .leading, spacing: 12) {
                    Text("作品档案")
                        .font(.caption.weight(.semibold))
                        .tracking(0.4)
                        .foregroundStyle(.white.opacity(0.55))

                    LazyVGrid(columns: factCols, alignment: .leading, spacing: 12) {
                        if let primaryStudio {
                            if let route = model.studioRoute(for: primaryStudio) {
                                NavigationLink(value: route) {
                                    bentoFactItem(
                                        label: primaryStudio.isPrimaryProduction ? "动画制作" : "出品方",
                                        value: primaryStudio.displayName,
                                        interactive: true
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("detail-sidebar-primary-studio")
                            } else {
                                bentoFactItem(
                                    label: primaryStudio.isPrimaryProduction ? "动画制作" : "出品方",
                                    value: primaryStudio.displayName,
                                    interactive: false
                                )
                            }
                        }

                        ForEach(facts, id: \.label) { item in
                            if item.interactiveDanmaku, let ep = primaryEpisode {
                                Button {
                                    onDanmakuMatch(ep)
                                } label: {
                                    bentoFactItem(label: item.label, value: item.value, interactive: true)
                                }
                                .buttonStyle(.plain)
                            } else {
                                bentoFactItem(label: item.label, value: item.value, interactive: false)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !subject.genres.isEmpty {
                Divider().overlay(Color.white.opacity(0.10))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(subject.genres.prefix(12), id: \.self) { tag in
                            MacDetailTagChip(
                                tag: tag,
                                compact: false,
                                subtleFill: subtleFill,
                                reduceMotion: reduceMotion
                            ) {
                                model.openTagSearch(tag)
                            }
                        }
                    }
                }
                .accessibilityIdentifier("detail-tag-row")
            }
        }
        .padding(20)
        .background(cardFill, in: shape)
        .overlay {
            shape.strokeBorder(MacDiscoverPalette.specularRimGradient(hovering: false), lineWidth: 0.75)
        }
    }

    private func bentoFactItem(label: String, value: String, interactive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.50))
            HStack(spacing: 3) {
                Text(value)
                    .font(.system(size: 13, weight: interactive ? .semibold : .medium))
                    .foregroundStyle(interactive ? .white : .white.opacity(0.90))
                    .lineLimit(2)
                if interactive {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func reputationBentoCard(distribution: [String: Int]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let rating = subject.rating ?? 0
        let totalCount = subject.statistics?.ratingCount
        let rank = subject.statistics?.rank
        let myRate = model.accountCollectionRates[subject.id] ?? 0
        let pairs = (1...10).map { score in
            (score: score, count: max(0, distribution[String(score)] ?? 0))
        }
        let distributionTotal = max(totalCount ?? 0, pairs.reduce(0) { $0 + $1.count })
        let maxVal = max(1, pairs.map(\.count).max() ?? 1)
        let hoveredItem = hoveredScore.flatMap { score in pairs.first(where: { $0.score == score }) }

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Bangumi 口碑")
                    .font(.caption.weight(.semibold))
                    .tracking(0.4)
                    .foregroundStyle(.white.opacity(0.55))

                Spacer(minLength: 8)

                if let hoveredItem {
                    let pct = MacSubjectDetailLogic.scoreSharePercentage(
                        count: hoveredItem.count,
                        total: distributionTotal
                    )
                    Text(String(format: "%d 分 · %@ 人 (%.1f%%)", hoveredItem.score, hoveredItem.count.formatted(), pct))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(MacDesignTokens.rating(for: .dark))
                        .transition(.opacity)
                } else if let rank, rank > 0 {
                    Text("排名 #\(rank.formatted())")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.74))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredScore)

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if rating > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(MacDesignTokens.rating(for: .dark))
                        Text(String(format: "%.1f", rating))
                            .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                    if distributionTotal > 0 {
                        Text("\(distributionTotal.formatted()) 人评分")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.58))
                    }
                }

                Spacer(minLength: 6)

                Button(action: onEditReview) {
                    HStack(spacing: 4) {
                        Image(systemName: myRate > 0 ? "star.fill" : "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(myRate > 0 ? MacDesignTokens.rating(for: .dark) : .white.opacity(0.85))
                        Text(myRate > 0 ? "我评 \(myRate)" : "写短评")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.11), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.6)
                    }
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
            }

            if !distribution.isEmpty {
                let barHeight: CGFloat = 78
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(pairs, id: \.score) { item in
                        let ratio = CGFloat(item.count) / CGFloat(maxVal)
                        let isPeak = item.count == maxVal && item.count > 0
                        let isHovered = hoveredScore == item.score
                        let dimmed = hoveredScore != nil && !isHovered

                        VStack(spacing: 5) {
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Color.white.opacity(isHovered ? 0.14 : 0.07))
                                    .frame(height: barHeight)

                                if item.count > 0 {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: isHovered || isPeak
                                                    ? [MacDesignTokens.rating(for: .dark), MacDesignTokens.rating(for: .dark).opacity(0.75)]
                                                    : [MacDesignTokens.rating(for: .dark).opacity(item.score >= 8 ? 0.78 : 0.48),
                                                       MacDesignTokens.rating(for: .dark).opacity(item.score >= 8 ? 0.45 : 0.25)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        )
                                        .frame(height: max(4, barHeight * ratio))
                                        .shadow(
                                            color: isHovered ? MacDesignTokens.rating(for: .dark).opacity(0.5) : .clear,
                                            radius: 6
                                        )
                                }
                            }
                            .opacity(dimmed ? 0.55 : 1.0)
                            .scaleEffect(y: isHovered && !reduceMotion ? 1.04 : 1.0, anchor: .bottom)

                            Text("\(item.score)")
                                .font(.system(size: 10, weight: isHovered || isPeak ? .bold : .medium).monospacedDigit())
                                .foregroundStyle(isHovered ? .white : .white.opacity(isPeak ? 0.86 : 0.52))
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside {
                                hoveredScore = item.score
                            } else if hoveredScore == item.score {
                                hoveredScore = nil
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(item.score) 分，\(item.count) 人")
                    }
                }
                .animation(reduceMotion ? nil : MacMotion.micro, value: hoveredScore)
                .accessibilityIdentifier("detail-rating-distribution")
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .background(cardFill, in: shape)
        .overlay {
            shape.strokeBorder(MacDiscoverPalette.specularRimGradient(hovering: false), lineWidth: 0.75)
        }
    }
}

// MARK: - Blu-ray Collector Vertical Poster Viewer Sheet

struct MacSubjectPosterViewer: View {
    let subject: Subject

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            Color(dokiHex: "0B0C0E").ignoresSafeArea()

            DokiBlurredArtworkView(
                assetName: subject.posterAsset,
                title: subject.title,
                accentHex: subject.accentHex,
                remoteURL: subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL,
                pixelLimit: 180,
                blurRadius: 48
            )
            .scaleEffect(1.24)
            .opacity(0.62)
            .ignoresSafeArea()

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.32), location: 0),
                    .init(color: .black.opacity(0.60), location: 0.55),
                    .init(color: .black.opacity(0.86), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(subject.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if !subject.originalTitle.isEmpty && subject.originalTitle != subject.title {
                            Text(subject.originalTitle)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(.white.opacity(0.12), in: Circle())
                            .overlay {
                                Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("关闭封面赏析")
                }

                GeometryReader { geo in
                    let maxH = max(240, geo.size.height)
                    let maxW = max(160, geo.size.width)
                    let posterH = min(maxH, maxW * 1.5)
                    let posterW = posterH / 1.5
                    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        remoteURL: subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 1_440
                    )
                    .frame(width: posterW, height: posterH)
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(
                            MacDiscoverPalette.specularRimGradient(hovering: true),
                            lineWidth: 1.0
                        )
                    }
                    .shadow(color: .black.opacity(0.60), radius: 34, y: 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                Text("典藏竖版封面 · Esc 关闭")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.46))
            }
            .padding(24)
        }
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 640, idealWidth: 780, minHeight: 580, idealHeight: 720)
        .accessibilityIdentifier("detail-poster-viewer")
    }
}

// MARK: - Frameless Circular Credit Item (Cinema Dark Surface)

struct MacDetailCreditItem: View {
    let credit: CatalogCredit
    let avatarURL: URL?
    let isCharacter: Bool

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var characterActorSubtitle: String {
        let names = credit.actors?.map(\.name) ?? []
        guard !names.isEmpty else { return credit.relation ?? "" }
        let shown = names.prefix(2).joined(separator: " / ")
        return names.count > 2 ? shown + " 等" : shown
    }

    var body: some View {
        let subtitle = isCharacter ? characterActorSubtitle : (credit.actors?.first?.name ?? credit.relation ?? "")
        NavigationLink(value: AppRoute.credit(credit.id, isCharacter)) {
            VStack(spacing: 9) {
                DokiPersonAvatarView(
                    title: credit.name,
                    remoteURL: avatarURL,
                    minimumShortEdge: 280,
                    pixelLimit: 400
                )
                .frame(width: 90, height: 90)
                .clipShape(Circle())
                .overlay {
                    Circle().strokeBorder(
                        hovering ? Color.white.opacity(0.55) : Color.white.opacity(0.16),
                        lineWidth: hovering ? 1.5 : 0.75
                    )
                }
                .shadow(color: .black.opacity(hovering ? 0.42 : 0.22), radius: hovering ? 12 : 6, y: 4)
                .scaleEffect(hovering && !reduceMotion ? 1.05 : 1.0)
                .animation(reduceMotion ? nil : MacMotion.micro, value: hovering)

                VStack(spacing: 2) {
                    Text(credit.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.56))
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 98)
            .contentShape(Rectangle())
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.97))
        .onHover { hovering = $0 }
        .accessibilityIdentifier("detail-\(isCharacter ? "character" : "staff")-\(credit.id)")
    }
}

// MARK: - Cinema Comment Card & Dedicated Auto-Paginating Comments Page

struct MacDetailCommentCard: View {
    let item: CatalogComment
    let avatarURL: URL?
    let isExpanded: Bool
    let fill: Color
    let stroke: Color
    let onToggleExpand: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                SharedCommentAvatarView(comment: item, avatarURL: avatarURL, size: 24)
                Text(item.authorName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(1)
                Spacer()
                if let score = item.score {
                    HStack(spacing: 3) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10))
                        Text("\(score)")
                            .font(.caption.weight(.bold).monospacedDigit())
                    }
                    .foregroundStyle(MacDesignTokens.rating(for: .dark))
                }
            }

            Text(item.comment)
                .font(.callout)
                .lineSpacing(4)
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(isExpanded ? nil : 4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if item.comment.count > 105 {
                Button(isExpanded ? "收起" : "全文") {
                    onToggleExpand()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.76))
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(fill, in: shape)
        .overlay {
            shape.strokeBorder(stroke, lineWidth: 0.7)
        }
    }
}

struct MacSubjectCommentsView: View {
    @Bindable var model: AppModel
    let subject: Subject

    @State private var measuredWidth: CGFloat?
    @State private var expandedCommentIDs: Set<Int> = []

    private var effectiveWidth: CGFloat {
        measuredWidth ?? 1000
    }

    private var subtleFill: Color {
        Color.white.opacity(0.068)
    }

    private var subtleStroke: Color {
        Color.white.opacity(0.14)
    }

    private var comments: [CatalogComment] {
        model.comments(for: subject.id)
    }

    private var isLoading: Bool {
        model.loadingComments.contains(subject.id)
    }

    private var hasMore: Bool {
        model.subjectComments[subject.id]?.hasMore ?? false
    }

    private var commentError: String? {
        model.commentErrors[subject.id]
    }

    var body: some View {
        let cols = MacSubjectDetailLogic.commentColumns(for: effectiveWidth)
        let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: cols)
        let totalCount = model.subjectComments[subject.id]?.total
        let countLabel = totalCount.map { "共 \($0.formatted()) 条短评" } ?? "已加载 \(comments.count) 条短评"

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Bangumi 吐槽箱")
                        .font(.system(size: 24, weight: .bold))
                        .tracking(-0.3)
                        .foregroundStyle(.white)
                    Text(countLabel)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.62))
                    Spacer()
                }

                if comments.isEmpty && isLoading {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在加载短评…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 48)
                } else if comments.isEmpty, let commentError {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(commentError)
                            .font(.subheadline)
                        Spacer()
                        Button("重试") {
                            Task { await model.loadComments(subject.id, more: true) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(16)
                    .background(subtleFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else if comments.isEmpty {
                    Text("暂无短评")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 48)
                } else {
                    LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 14) {
                        ForEach(Array(comments.enumerated()), id: \.element.id) { index, item in
                            MacDetailCommentCard(
                                item: item,
                                avatarURL: SharedCommentAvatarView.resolvedURL(for: item, in: model),
                                isExpanded: expandedCommentIDs.contains(item.id),
                                fill: subtleFill,
                                stroke: subtleStroke,
                                onToggleExpand: {
                                    if expandedCommentIDs.contains(item.id) {
                                        expandedCommentIDs.remove(item.id)
                                    } else {
                                        expandedCommentIDs.insert(item.id)
                                    }
                                }
                            )
                            .onAppear {
                                if index >= comments.count - 4 {
                                    triggerAutoLoadMore()
                                }
                            }
                        }
                    }

                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在加载更多短评…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 14)
                    } else if let commentError {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(commentError)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("重试") {
                                Task { await model.loadComments(subject.id, more: true) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                    } else if hasMore {
                        Color.clear
                            .frame(height: 1)
                            .accessibilityHidden(true)
                            .onAppear { triggerAutoLoadMore() }
                    } else {
                        Text("已显示全部短评")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 10)
                    }
                }
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            .padding(.top, 20)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { geo in
            geo.size.width
        } action: { newWidth in
            if newWidth > 100, abs(newWidth - (measuredWidth ?? 0)) > 1 {
                measuredWidth = newWidth
            }
        }
        .background {
            SharedFullPageThemeBackground(
                subject: subject,
                preferBackdrop: true,
                wideURL: model.wideArtworkState(for: subject).previewURL,
                allowLegacyBackdrop: false
            )
            .environment(\.colorScheme, .dark)
            .modifier(MacDetailBackgroundExtensionModifier())
        }
        .environment(\.colorScheme, .dark)
        .navigationTitle("\(subject.title) · 吐槽箱")
        .accessibilityIdentifier("mac-subject-comments-root")
        .task(id: subject.id) {
            await model.loadComments(subject.id)
        }
        .task(id: [subject.id, model.wideArtworkTriggerKey(for: subject.id)]) {
            await model.prepareWideArtwork(subject.id)
        }
    }

    private func triggerAutoLoadMore() {
        guard hasMore, !isLoading, commentError == nil else { return }
        Task { await model.loadComments(subject.id, more: true) }
    }
}

// MARK: - Tag Chip & Cinema Chrome Helpers

struct MacDetailTagChip: View {
    let tag: String
    let compact: Bool
    let subtleFill: Color
    let reduceMotion: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 2.5) {
                Text("#")
                    .font((compact ? Font.caption2 : Font.caption).weight(.bold))
                    .foregroundStyle(hovering ? Color.white : .white.opacity(0.46))
                Text(tag)
                    .font((compact ? Font.caption2 : Font.caption).weight(.medium))
                    .foregroundStyle(.white.opacity(hovering ? 1.0 : 0.84))
            }
            .padding(.horizontal, compact ? 9 : 11)
            .padding(.vertical, compact ? 3.5 : 5)
            .background(
                hovering ? Color.white.opacity(0.18) : subtleFill,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    hovering ? Color.white.opacity(0.28) : Color.white.opacity(0.11),
                    lineWidth: 0.7
                )
            )
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
        .help("浏览「#\(tag)」标签专题")
        .accessibilityLabel("标签 \(tag)")
        .accessibilityIdentifier("detail-tag-\(tag)")
    }
}

struct MacDetailBackgroundExtensionModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.backgroundExtensionEffect()
        } else {
            content
        }
    }
}

/// Soft jewel-tone top edge veil that fades in only once scrolled past the Hero
/// so scrolling content dissolves cleanly beneath the floating Liquid Glass
/// toolbar without an opaque white bar in Light Mode.
struct MacDetailScrolledTopFade: View {
    let subject: Subject
    let visible: Bool

    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = SubjectPosterColorExtractor.shared

    var body: some View {
        let melt = extractor.themePalette(for: subject, scheme: .dark, pureBlack: pureBlack).heroMelt

        LinearGradient(
            stops: [
                .init(color: melt.opacity(0.94), location: 0.00),
                .init(color: melt.opacity(0.76), location: 0.44),
                .init(color: melt.opacity(0.26), location: 0.80),
                .init(color: .clear, location: 1.00)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 76)
        .ignoresSafeArea(edges: .top)
        .opacity(visible ? 1.0 : 0.0)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: visible)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: melt)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Always-transparent cinema toolbar chrome for Subject Detail: isolates
/// `isScrolledPastHeader` inside a leaf `ViewModifier`, avoids an opaque white
/// toolbar slab in Light Mode, and reveals title + quick play CTA cleanly on scroll.
struct MacSubjectDetailScrollChromeModifier<Trailing: View, StandaloneAI: View>: ViewModifier {
    let subject: Subject
    let title: String
    let threshold: CGFloat
    let quickPlayLabel: String?
    let onQuickPlay: (() -> Void)?
    @ViewBuilder let aiButton: () -> StandaloneAI
    @ViewBuilder let trailingItems: () -> Trailing

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var isScrolledPastHeader = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                MacDetailScrolledTopFade(subject: subject, visible: isScrolledPastHeader)
            }
            .onScrollGeometryChange(for: Bool.self) { geo in
                (geo.contentOffset.y + geo.contentInsets.top) > threshold
            } action: { _, scrolled in
                guard isScrolledPastHeader != scrolled else { return }
                DispatchQueue.main.async {
                    guard isScrolledPastHeader != scrolled else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.20)) {
                        isScrolledPastHeader = scrolled
                    }
                }
            }
            .navigationTitle(isScrolledPastHeader ? title : "")
            .toolbarBackground(.hidden, for: .windowToolbar)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollEdgeEffectHidden(!isScrolledPastHeader, for: .top)
            .toolbar {
                ToolbarSpacer(.flexible)
                ToolbarItemGroup(placement: .primaryAction) {
                    if isScrolledPastHeader, let quickPlayLabel, let onQuickPlay {
                        Button(action: onQuickPlay) {
                            Label(quickPlayLabel, systemImage: "play.fill")
                        }
                    }
                    trailingItems()
                }
                ToolbarItem(placement: .primaryAction) {
                    aiButton()
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}
