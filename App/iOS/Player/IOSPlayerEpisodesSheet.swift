#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Episode list for the iPhone player:
/// - Portrait: native `.sheet(.medium, .large)` (`IOSPlayerEpisodesSheet`) leaving the upper video area visible.
/// - Landscape: floating right-docked dark Liquid Glass drawer (`IOSPlayerEpisodesDrawer`) leaving ~58% of the video unobstructed.
struct IOSPlayerEpisodesSheet: View {
    @Bindable var model: AppModel
    let subject: Subject
    let episodes: [Episode]
    let currentEpisodeID: String
    let onSelectEpisode: (Episode) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var reversed = false

    private var displayedEpisodes: [Episode] {
        reversed ? Array(episodes.reversed()) : episodes
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(displayedEpisodes) { episode in
                            IOSPlayerEpisodeRow(
                                model: model,
                                subject: subject,
                                episode: episode,
                                isCurrent: episode.id == currentEpisodeID,
                                stillWidth: 104
                            ) {
                                if episode.id != currentEpisodeID {
                                    onSelectEpisode(episode)
                                }
                                dismiss()
                            }
                            .id(episode.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                }
                .onAppear {
                    guard let index = episodes.firstIndex(where: { $0.id == currentEpisodeID }),
                          index >= 2 else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo(currentEpisodeID, anchor: .center)
                    }
                }
            }
            .background(Color(dokiHex: "111114").ignoresSafeArea())
            .navigationTitle("选集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Text(subject.title)
                            .font(.headline)
                            .lineLimit(1)
                        if !dynamicTypeSize.isAccessibilitySize {
                            Text("· \(episodes.count) 话")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }

                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("排序", selection: $reversed) {
                            Text("正序").tag(false)
                            Text("倒序").tag(true)
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Text("排序")
                    }
                    .accessibilityLabel(reversed ? "排序，当前倒序" : "排序，当前正序")
                    .accessibilityIdentifier("ios-player-episodes-sort")
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("ios-player-episodes-done")
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios-player-episodes-sheet")
    }
}

/// Floating right-docked dark Liquid Glass episode drawer for landscape iPhone playback,
/// keeping the left ~58% of the playing video visible while browsing episodes.
struct IOSPlayerEpisodesDrawer: View {
    @Bindable var model: AppModel
    let subject: Subject
    let episodes: [Episode]
    let currentEpisodeID: String
    let containerWidth: CGFloat
    let trailingSafeInset: CGFloat
    let onSelectEpisode: (Episode) -> Void
    let onDismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var reversed = false
    @State private var dragOffset: CGFloat = 0

    private var displayedEpisodes: [Episode] {
        reversed ? Array(episodes.reversed()) : episodes
    }

    private var drawerWidth: CGFloat {
        min(368, max(312, containerWidth * 0.43))
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)
                .accessibilityHidden(true)

            drawerCard
                .frame(width: drawerWidth)
                .padding(.top, 10)
                .padding(.bottom, 10)
                .padding(.trailing, max(10, trailingSafeInset))
                .offset(x: dragOffset)
                .gesture(
                    DragGesture(minimumDistance: 16, coordinateSpace: .local)
                        .onChanged { value in
                            guard value.translation.width > 0,
                                  abs(value.translation.width) > abs(value.translation.height) else { return }
                            dragOffset = value.translation.width
                        }
                        .onEnded { value in
                            if dragOffset > 80 || (dragOffset > 0 && value.predictedEndTranslation.width > 220) {
                                onDismiss()
                            } else if reduceMotion {
                                dragOffset = 0
                            } else {
                                withAnimation(.snappy(duration: 0.22)) {
                                    dragOffset = 0
                                }
                            }
                        }
                )
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios-player-episodes-sheet")
    }

    private var drawerCard: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return VStack(spacing: 0) {
            drawerHeader
            Rectangle()
                .fill(.white.opacity(0.10))
                .frame(height: 0.5)
            episodeList
        }
        .clipShape(shape)
        .background {
            shape
                .fill(.clear)
                .iosPlayerGlassSurface(in: shape, interactive: false, reduceTransparency: reduceTransparency)
        }
        .overlay {
            shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.32), radius: 20, y: 8)
    }

    private var drawerHeader: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("排序", selection: $reversed) {
                    Text("正序").tag(false)
                    Text("倒序").tag(true)
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 12, weight: .semibold))
                    Text("排序")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.white.opacity(0.12), in: Capsule())
            }
            .tint(.white)
            .accessibilityLabel(reversed ? "排序，当前倒序" : "排序，当前正序")
            .accessibilityIdentifier("ios-player-episodes-sort")

            HStack(spacing: 4) {
                Text(subject.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !dynamicTypeSize.isAccessibilitySize {
                    Text("· \(episodes.count) 话")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("完成")
            .accessibilityIdentifier("ios-player-episodes-done")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var episodeList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(displayedEpisodes) { episode in
                        IOSPlayerEpisodeRow(
                            model: model,
                            subject: subject,
                            episode: episode,
                            isCurrent: episode.id == currentEpisodeID,
                            stillWidth: dynamicTypeSize.isAccessibilitySize ? 84 : 96
                        ) {
                            if episode.id != currentEpisodeID {
                                onSelectEpisode(episode)
                            }
                            onDismiss()
                        }
                        .id(episode.id)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .onAppear {
                guard let index = episodes.firstIndex(where: { $0.id == currentEpisodeID }),
                      index >= 2 else { return }
                DispatchQueue.main.async {
                    proxy.scrollTo(currentEpisodeID, anchor: .center)
                }
            }
        }
    }
}

private struct IOSPlayerEpisodeRow: View {
    @Bindable var model: AppModel
    let subject: Subject
    let episode: Episode
    let isCurrent: Bool
    let stillWidth: CGFloat
    let onTap: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let watched = model.isWatched(episode)
        let position = model.progress(for: episode.id)
        let chapter = model.episodeShortLabel(for: episode, in: subject)
        let episodeTitle = model.displayEpisodeTitle(for: episode, subjectID: subject.id)
        let title = EpisodeDisplayFormatter.subtitleOrShortLabel(
            for: episode,
            displayTitle: episodeTitle,
            isMovie: EpisodeDisplayFormatter.isMovieSubject(subject)
        )

        Button(action: onTap) {
            HStack(spacing: 10) {
                episodeStill(width: stillWidth)

                VStack(alignment: .leading, spacing: 3) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            episodeNumber(chapter)
                            episodeStatus(watched: watched)
                        }
                        .fixedSize(horizontal: true, vertical: false)

                        VStack(alignment: .leading, spacing: 2) {
                            episodeNumber(chapter)
                            episodeStatus(watched: watched)
                        }
                    }

                    Text(title)
                        .font(.subheadline.weight(isCurrent ? .semibold : .medium))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.white)

                    if let position, position.positionSeconds > 1, position.durationSeconds > 0, !watched {
                        ProgressView(value: min(1, max(0, position.fraction)))
                            .tint(IOSPalette.accent)
                            .frame(maxWidth: 120)
                            .padding(.top, 2)
                            .accessibilityLabel("观看进度")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isCurrent {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.white.opacity(0.12))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(isCurrent ? "返回播放器" : "播放这一话")
        .accessibilityIdentifier("ios-player-ep-\(episode.id)")
    }

    private func episodeNumber(_ chapter: String) -> some View {
        Text(chapter)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.68))
    }

    @ViewBuilder
    private func episodeStatus(watched: Bool) -> some View {
        if isCurrent {
            Text("当前集")
                .font(.caption.weight(.semibold))
                .foregroundStyle(IOSPalette.accent)
        } else if watched {
            Image(systemName: "checkmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
                .accessibilityLabel("已看")
        }
    }

    private func episodeStill(width: CGFloat) -> some View {
        let stillURL = model.episodeStillURL(subjectID: subject.id, episodeID: episode.bgmEpisodeId)
        return ZStack {
            if let stillURL {
                DokiArtworkView(
                    assetName: nil,
                    title: "",
                    accentHex: "63636B",
                    remoteURL: stillURL,
                    retainWhileLoading: true,
                    pixelLimit: DirectTMDBClient.episodeStillPixelLimit
                )
            } else {
                Color.white.opacity(0.06)
                Image(systemName: "film")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.32))
            }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }
}
#endif
