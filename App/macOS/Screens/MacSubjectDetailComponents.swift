import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore


struct MacDetailEpisodeGridCard: View {
    @Bindable var model: AppModel
    let subject: Subject
    let episode: Episode
    let isCurrentFocus: Bool
    let onDanmakuMatch: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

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
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        VStack(alignment: .leading, spacing: 7) {
            Button {
                model.presentPlayer(for: subject, episode: episode)
            } label: {
                ZStack {
                    MacEpisodeStillFrame(
                        model: model,
                        subject: subject,
                        episode: episode,
                        pixelLimit: DirectTMDBClient.episodeStillPixelLimit
                    )
                    .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)

                    Circle()
                        .fill(.black.opacity(0.62))
                        .frame(width: 40, height: 40)
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: 1)
                        }
                        .scaleEffect(hovering ? 1.0 : 0.84)
                        .opacity(hovering ? 1 : 0)

                    VStack {
                        HStack {
                            if isCurrentFocus {
                                Text("正在观看")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(DokiTheme.accent.opacity(0.92), in: Capsule())
                            }
                            Spacer()
                            if watched {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(.green)
                                    .background(Circle().fill(.black.opacity(0.45)).padding(1))
                            } else if downloaded {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(.green)
                                    .background(Circle().fill(.black.opacity(0.45)).padding(1))
                            }
                        }
                        .padding(7)

                        Spacer()

                        HStack {
                            Text(model.episodeBadge(for: episode, in: subject))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(.black.opacity(0.62), in: Capsule())
                            Spacer()
                            if episode.durationSeconds > 60 {
                                Text("\(Int((episode.durationSeconds / 60).rounded())) 分钟")
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(.black.opacity(0.56), in: Capsule())
                            }
                        }
                        .padding(7)
                    }

                    if let progressFraction {
                        VStack {
                            Spacer()
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(.white.opacity(0.24))
                                    Rectangle()
                                        .fill(DokiTheme.accent)
                                        .frame(width: geo.size.width * progressFraction)
                                }
                            }
                            .frame(height: 3.5)
                        }
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(
                        isCurrentFocus
                            ? DokiTheme.accent.opacity(0.9)
                            : MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                        lineWidth: isCurrentFocus ? 1.8 : (hovering ? 1.25 : 0.65)
                    )
                }
                .scaleEffect(hovering && !reduceMotion ? 1.018 : 1.0)
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.978))
            .accessibilityIdentifier("detail-episode-\(episode.id)")

            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    let baseEpTitle = model.displayEpisodeTitle(for: episode, subjectID: subject.id)
                    let baseEpSyn = model.displayEpisodeSynopsis(for: episode, subjectID: subject.id)
                    let translatedEpTitle = model.ai.displayedEpisodeTitle(
                        episodeID: episode.id,
                        originalTitle: baseEpTitle,
                        originalSynopsis: baseEpSyn.isEmpty ? nil : baseEpSyn
                    )
                    let episodeHeaderLine: String = {
                        if translatedEpTitle != baseEpTitle {
                            let prefix = model.episodeShortLabel(for: episode, in: subject)
                            return prefix.isEmpty ? translatedEpTitle : "\(prefix) · \(translatedEpTitle)"
                        }
                        return model.episodeFullLine(for: episode, in: subject)
                    }()
                    Text(episodeHeaderLine)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        if let progress, progress.positionSeconds > 1, !watched {
                            Text("已看 \(Int(progress.positionSeconds / 60)) 分钟")
                                .foregroundStyle(DokiTheme.accent)
                        } else if watched {
                            Text("已看完")
                        } else {
                            Text("点击播放")
                        }

                        if downloading {
                            Text("· 缓存 \(Int(dlProgress * 100))%")
                                .foregroundStyle(DokiTheme.accent)
                        } else if downloaded {
                            Text("· 已离线")
                                .foregroundStyle(.green)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                Spacer(minLength: 2)

                episodeActionMenu(
                    model: model,
                    subject: subject,
                    episode: episode,
                    watched: watched,
                    downloaded: downloaded,
                    onDanmakuMatch: onDanmakuMatch
                )
            }
        }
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

// MARK: - Frameless Hairline Episode Row Card

struct MacDetailEpisodeRowCard: View {
    @Bindable var model: AppModel
    let subject: Subject
    let episode: Episode
    let isCurrentFocus: Bool
    let hoverFill: Color
    let onDanmakuMatch: () -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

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

        HStack(spacing: 14) {
            Button {
                model.presentPlayer(for: subject, episode: episode)
            } label: {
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
                            .fill(.black.opacity(0.62))
                            .frame(width: 34, height: 34)
                            .overlay {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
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
                                            .fill(DokiTheme.accent)
                                            .frame(width: geo.size.width * progressFraction)
                                    }
                                }
                                .frame(height: 3)
                            }
                        }
                    }
                    .frame(width: 172, height: 97)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isCurrentFocus ? DokiTheme.accent.opacity(0.9) : .primary.opacity(0.10),
                                lineWidth: isCurrentFocus ? 1.6 : 0.6
                            )
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Text(model.episodeShortLabel(for: episode, in: subject))
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(isCurrentFocus ? DokiTheme.accent : .secondary)

                            if isCurrentFocus {
                                Text("正在观看")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(DokiTheme.accent, in: Capsule())
                            }

                            if watched {
                                Label("已看完", systemImage: "checkmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                            }
                            if downloaded {
                                Label("已离线", systemImage: "arrow.down.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                            } else if downloading {
                                Text("缓存 \(Int(dlProgress * 100))%")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(DokiTheme.accent)
                            }
                        }

                        let baseEpisodeTitle = model.displayEpisodeTitle(for: episode, subjectID: subject.id)
                        let baseEpisodeSynopsis = model.displayEpisodeSynopsis(for: episode, subjectID: subject.id)
                        let episodeTitle = model.ai.displayedEpisodeTitle(
                            episodeID: episode.id,
                            originalTitle: baseEpisodeTitle,
                            originalSynopsis: baseEpisodeSynopsis.isEmpty ? nil : baseEpisodeSynopsis
                        )
                        let episodeSynopsis: String = {
                            let rawSyn = baseEpisodeSynopsis.isEmpty ? nil : baseEpisodeSynopsis
                            if let cached = model.ai.cachedEpisodeTranslation(
                                episodeID: episode.id,
                                originalTitle: baseEpisodeTitle,
                                originalSynopsis: rawSyn
                            ),
                               let translatedSyn = cached.synopsis,
                               !translatedSyn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                               episodeTitle != baseEpisodeTitle {
                                return translatedSyn
                            }
                            return baseEpisodeSynopsis
                        }()
                        Text(EpisodeDisplayFormatter.subtitleOrShortLabel(
                            for: episode,
                            displayTitle: episodeTitle,
                            isMovie: EpisodeDisplayFormatter.isMovieSubject(subject)
                        ))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if !episodeSynopsis.isEmpty {
                            Text(episodeSynopsis)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        } else {
                            Text(
                                (progress?.positionSeconds ?? 0) > 1 && !watched
                                    ? "上次看到 \(Int((progress?.positionSeconds ?? 0) / 60)) 分钟"
                                    : (episode.durationSeconds > 60 ? "片长约 \(Int((episode.durationSeconds / 60).rounded())) 分钟" : "点击播放")
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .background(hovering ? hoverFill : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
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

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let remoteURL = model.episodeStillURL(subjectID: subject.id, episode: episode)
        ZStack {
            if remoteURL == nil {
                LinearGradient(
                    colors: scheme == .dark
                        ? [Color.white.opacity(0.10), Color.white.opacity(0.05)]
                        : [Color.black.opacity(0.065), Color.black.opacity(0.035)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay {
                    Text(model.episodeBadge(for: episode, in: subject))
                        .font(.system(size: 18, weight: .bold).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.20))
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
            .font(.body)
            .foregroundStyle(.secondary)
            .frame(width: 26, height: 26)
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

// MARK: - Frameless Circular Credit Item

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
            VStack(spacing: 8) {
                DokiPersonAvatarView(
                    title: credit.name,
                    remoteURL: avatarURL,
                    minimumShortEdge: 280,
                    pixelLimit: 400
                )
                .frame(width: 88, height: 88)
                .clipShape(Circle())
                .overlay {
                    Circle().strokeBorder(
                        hovering ? DokiTheme.accent.opacity(0.85) : .primary.opacity(0.12),
                        lineWidth: hovering ? 1.6 : 0.75
                    )
                }
                .scaleEffect(hovering && !reduceMotion ? 1.05 : 1.0)
                .animation(reduceMotion ? nil : MacMotion.micro, value: hovering)

                VStack(spacing: 2) {
                    Text(credit.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 96)
            .contentShape(Rectangle())
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.97))
        .onHover { hovering = $0 }
        .accessibilityIdentifier("detail-\(isCharacter ? "character" : "staff")-\(credit.id)")
    }
}

// MARK: - Shared Comment Card & Dedicated Auto-Paginating Comments Page

struct MacDetailCommentCard: View {
    let item: CatalogComment
    let avatarURL: URL?
    let isExpanded: Bool
    let fill: Color
    let stroke: Color
    let onToggleExpand: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SharedCommentAvatarView(comment: item, avatarURL: avatarURL, size: 24)
                Text(item.authorName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if let score = item.score {
                    HStack(spacing: 3) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10))
                        Text("\(score)")
                            .font(.caption.weight(.bold).monospacedDigit())
                    }
                    .foregroundStyle(.orange)
                }
            }

            Text(item.comment)
                .font(.callout)
                .lineSpacing(3.5)
                .foregroundStyle(.primary.opacity(0.84))
                .lineLimit(isExpanded ? nil : 4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if item.comment.count > 105 {
                Button(isExpanded ? "收起" : "全文") {
                    onToggleExpand()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(DokiTheme.accent)
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
        .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(stroke, lineWidth: 0.65)
        }
    }
}

struct MacSubjectCommentsView: View {
    @Bindable var model: AppModel
    let subject: Subject

    @Environment(\.colorScheme) private var scheme
    @State private var measuredWidth: CGFloat?
    @State private var expandedCommentIDs: Set<Int> = []

    private var effectiveWidth: CGFloat {
        measuredWidth ?? 1000
    }

    private var subtleFill: Color {
        scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.06)
    }

    private var subtleStroke: Color {
        scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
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
                    Text(countLabel)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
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
        }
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

struct MacDetailTagChip: View {
    let tag: String
    let compact: Bool
    let subtleFill: Color
    let reduceMotion: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 2.5) {
                Text("#")
                    .font((compact ? Font.caption2 : Font.caption).weight(.bold))
                    .foregroundStyle(hovering ? MacDesignTokens.accent(for: scheme) : .secondary)
                Text(tag)
                    .font((compact ? Font.caption2 : Font.caption).weight(.medium))
                    .foregroundStyle(.primary.opacity(hovering ? 1.0 : 0.84))
            }
            .padding(.horizontal, compact ? 9 : 10)
            .padding(.vertical, compact ? 3.5 : 4.5)
            .background(
                hovering
                    ? Color.primary.opacity(scheme == .dark ? 0.17 : 0.11)
                    : subtleFill,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    hovering
                        ? Color.primary.opacity(scheme == .dark ? 0.22 : 0.16)
                        : Color.primary.opacity(scheme == .dark ? 0.08 : 0.06),
                    lineWidth: 0.75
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

/// Isolates `isScrolledPastHeader` inside a leaf `ViewModifier` so crossing the
/// banner scroll threshold only updates the window toolbar title/background and
/// compact play CTA without re-evaluating `MacSubjectDetailView.body`.
struct MacSubjectDetailScrollChromeModifier<Trailing: View, StandaloneAI: View>: ViewModifier {
    let title: String
    let threshold: CGFloat
    let quickPlayLabel: String?
    let onQuickPlay: (() -> Void)?
    @ViewBuilder let aiButton: () -> StandaloneAI
    @ViewBuilder let trailingItems: () -> Trailing

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(MacAICompanionHostState.self) private var aiHost: MacAICompanionHostState?
    @State private var isScrolledPastHeader = false

    private var isAIDrawerVisible: Bool {
        aiHost?.isContextDrawerVisible ?? false
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geo in
                (geo.contentOffset.y + geo.contentInsets.top) > threshold
            } action: { _, scrolled in
                guard isScrolledPastHeader != scrolled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.20)) {
                    isScrolledPastHeader = scrolled
                }
            }
            .navigationTitle(isScrolledPastHeader ? title : "")
            .toolbarBackground(isScrolledPastHeader ? .visible : .hidden, for: .windowToolbar)
            .scrollEdgeEffectHidden(!isScrolledPastHeader, for: .top)
            .toolbar {
                if !isAIDrawerVisible {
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
            .overlay(alignment: .topTrailing) {
                if isAIDrawerVisible {
                    MacInColumnGlassActionBar {
                        if isScrolledPastHeader, let quickPlayLabel, let onQuickPlay {
                            Button(action: onQuickPlay) {
                                Label(quickPlayLabel, systemImage: "play.fill")
                            }
                            .labelStyle(.titleAndIcon)
                            .font(.caption.weight(.semibold))
                        }
                        trailingItems()
                        aiButton()
                    }
                    .padding(.top, 10)
                    .padding(.trailing, 14)
                    .ignoresSafeArea(.container, edges: .top)
                }
            }
    }
}
