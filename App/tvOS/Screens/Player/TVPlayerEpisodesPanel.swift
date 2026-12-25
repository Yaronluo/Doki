#if os(tvOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Data for the Apple TV player's info-panel 选集 tab.
@MainActor
struct TVPlayerEpisodesPanelData {
    let model: AppModel
    let subject: Subject
    let episodes: [Episode]
    let currentEpisodeID: String
    let previousEpisode: Episode?
    let nextEpisode: Episode?
    let onSelectEpisode: (Episode) -> Void
}

/// Hosts the episodes strip inside AVKit's info panel with a stable,
/// bottom-anchored frame shared with the other Info-panel tabs.
final class TVPlayerEpisodesPanelHost: TVPlayerInfoPanelBaseHost<TVPlayerEpisodesPanel> {}

/// Apple TV player's native info-panel 选集 tab (swipe down).
///
/// Mirrors 映匣's compact strip: a single horizontal rail of 16:9 stills over a
/// 32pt Liquid Glass strip, range capsule plates for long series, current
/// episode centered and focused, and no full-screen drawer or modal card.
struct TVPlayerEpisodesPanel: View {
    let data: TVPlayerEpisodesPanelData

    @FocusState private var focusedEpisodeID: String?
    @State private var selectedChunkIndex = 0

    private let chunkSize = 24

    private var chunks: [Range<Int>] {
        guard data.episodes.count > chunkSize else { return [0..<data.episodes.count] }
        var ranges: [Range<Int>] = []
        var start = 0
        while start < data.episodes.count {
            ranges.append(start..<min(start + chunkSize, data.episodes.count))
            start += chunkSize
        }
        return ranges
    }

    private var visibleEpisodes: [Episode] {
        guard chunks.indices.contains(selectedChunkIndex) else { return data.episodes }
        return Array(data.episodes[chunks[selectedChunkIndex]])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            headerBar

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 26) {
                        ForEach(visibleEpisodes) { item in
                            episodeCard(item)
                                .id(item.id)
                                .focused($focusedEpisodeID, equals: item.id)
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 3)
                }
                .frame(height: 236)
                .focusSection()
                .onAppear {
                    alignChunkToCurrentEpisode()
                    focusedEpisodeID = data.currentEpisodeID
                    DispatchQueue.main.async {
                        proxy.scrollTo(data.currentEpisodeID, anchor: .center)
                    }
                }
                .onChange(of: selectedChunkIndex) { _, _ in
                    guard let first = visibleEpisodes.first else { return }
                    if visibleEpisodes.contains(where: { $0.id == data.currentEpisodeID }) {
                        proxy.scrollTo(data.currentEpisodeID, anchor: .center)
                    } else {
                        proxy.scrollTo(first.id, anchor: .leading)
                    }
                }
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(width: 1_600, height: 298, alignment: .topLeading)
        .tvPlayerInfoCard()
        .tvPlayerInfoPanelSlot()
        .environment(\.colorScheme, .dark)
        .defaultFocus($focusedEpisodeID, data.currentEpisodeID)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.episodes.panel")
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 14) {
            Text("共 \(data.episodes.count) 话")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .fixedSize()

            if chunks.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(chunks.enumerated()), id: \.offset) { idx, range in
                            let firstLabel = EpisodeDisplayFormatter.shortLabel(for: data.episodes[range.lowerBound])
                            let lastLabel = EpisodeDisplayFormatter.shortLabel(for: data.episodes[range.upperBound - 1])
                            Button {
                                selectedChunkIndex = idx
                            } label: {
                                Text(firstLabel == lastLabel ? firstLabel : "\(firstLabel) – \(lastLabel)")
                                    .lineLimit(1)
                            }
                            .buttonStyle(TVPlayerEpisodePlateStyle(selected: selectedChunkIndex == idx, capsule: true))
                            .accessibilityIdentifier("tv-episodes-chunk-\(idx)")
                        }
                    }
                    .padding(.vertical, 6)
                }
                .scrollClipDisabled()
                .focusSection()
            }

            Spacer(minLength: 12)

            HStack(spacing: 10) {
                if let previous = data.previousEpisode {
                    Button {
                        data.onSelectEpisode(previous)
                    } label: {
                        Label("上一集", systemImage: "backward.end.fill")
                            .lineLimit(1)
                    }
                    .buttonStyle(TVPlayerEpisodePlateStyle(selected: false, capsule: true))
                    .accessibilityIdentifier("tv-episodes-prev")
                }
                if let next = data.nextEpisode {
                    Button {
                        data.onSelectEpisode(next)
                    } label: {
                        Label("下一集", systemImage: "forward.end.fill")
                            .lineLimit(1)
                    }
                    .buttonStyle(TVPlayerEpisodePlateStyle(selected: false, capsule: true))
                    .accessibilityIdentifier("tv-episodes-next")
                }
            }
            .focusSection()
        }
        .padding(.horizontal, 32)
    }

    private func episodeCard(_ item: Episode) -> some View {
        let isCurrent = item.id == data.currentEpisodeID
        let watched = data.model.isWatched(item)
        let ratio = data.model.fraction(for: item) ?? 0
        let stillURL = data.model.episodeStillURL(subjectID: data.subject.id, episode: item)
        let displayTitle = data.model.displayEpisodeTitle(for: item, subjectID: data.subject.id)

        return Button {
            data.onSelectEpisode(item)
        } label: {
            TVPlayerEpisodeCardContent(
                episode: item,
                displayTitle: displayTitle,
                stillURL: stillURL,
                accentHex: data.subject.accentHex,
                isCurrent: isCurrent,
                isWatched: watched,
                progressRatio: ratio
            )
        }
        .buttonStyle(TVPlayerEpisodeCardButtonStyle(isCurrent: isCurrent))
        .accessibilityLabel("\(EpisodeDisplayFormatter.shortLabel(for: item)) \(displayTitle)\(isCurrent ? "，正在播放" : "")")
        .accessibilityIdentifier("tv-episode-card-\(item.id)")
    }

    private func alignChunkToCurrentEpisode() {
        guard let idx = data.episodes.firstIndex(where: { $0.id == data.currentEpisodeID }) else { return }
        selectedChunkIndex = idx / chunkSize
    }
}

/// Quiet plate style from 映匣's player: white plate on focus with black text,
/// slight scale lift; unselected plates sit at 12-32% white.
private struct TVPlayerEpisodePlateStyle: ButtonStyle {
    let selected: Bool
    let capsule: Bool
    func makeBody(configuration: Configuration) -> some View {
        Plate(configuration: configuration, selected: selected, capsule: capsule)
    }

    private struct Plate: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let capsule: Bool
        @Environment(\.isFocused) private var focused

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: capsule ? 40 : 16, style: .continuous)
            configuration.label
                .font(capsule ? .system(size: 22, weight: .medium) : .system(size: 20, weight: .medium))
                .foregroundStyle(focused ? Color.black : Color.white)
                .padding(.horizontal, capsule ? 24 : 18)
                .padding(.vertical, 7)
                .background {
                    shape.fill(focused ? Color.white : Color.white.opacity(selected ? 0.32 : 0.12))
                }
                .scaleEffect(focused ? (configuration.isPressed ? 1.02 : 1.07) : 1)
                .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 14, y: 8)
        }
    }
}

private struct TVPlayerEpisodeCardContent: View {
    let episode: Episode
    let displayTitle: String
    let stillURL: URL?
    let accentHex: String
    let isCurrent: Bool
    let isWatched: Bool
    let progressRatio: Double

    @Environment(\.isFocused) private var focused

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                if let stillURL {
                    DokiArtworkView(
                        assetName: nil,
                        title: EpisodeDisplayFormatter.shortLabel(for: episode),
                        accentHex: accentHex,
                        contentMode: .fill,
                        remoteURL: stillURL,
                        pixelLimit: 640
                    )
                } else {
                    LinearGradient(
                        colors: [
                            Color(dokiHex: accentHex).opacity(0.32),
                            Color(red: 0.12, green: 0.13, blue: 0.18),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Text(EpisodeDisplayFormatter.badge(for: episode))
                        .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.82))
                }
            }
            .frame(width: 288, height: 162)
            .overlay(alignment: .topTrailing) {
                if isCurrent {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform")
                            .font(.system(size: 12, weight: .bold))
                        Text("正在播放")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(DokiTheme.accent, in: Capsule())
                    .padding(10)
                } else if isWatched {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(Color(dokiHex: "30D158"))
                        .background(Circle().fill(Color.black.opacity(0.60)).padding(2))
                        .padding(10)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if progressRatio > 0.02 || isCurrent {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.24))
                            Rectangle()
                                .fill(DokiTheme.accent)
                                .frame(width: geo.size.width * (isCurrent ? max(progressRatio, 0.12) : progressRatio))
                        }
                    }
                    .frame(height: 4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        focused ? Color.white : (isCurrent ? DokiTheme.accent.opacity(0.85) : Color.white.opacity(0.14)),
                        lineWidth: focused ? 3.5 : (isCurrent ? 2 : 1)
                    )
            }
            .shadow(color: focused ? .black.opacity(0.55) : .black.opacity(0.25), radius: focused ? 18 : 8, y: focused ? 10 : 4)

            VStack(alignment: .leading, spacing: 2) {
                Text(EpisodeDisplayFormatter.shortLabel(for: episode))
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(focused ? .white : (isCurrent ? DokiTheme.accent : .white.opacity(0.70)))
                    .lineLimit(1)
                Text(EpisodeDisplayFormatter.subtitleOrShortLabel(for: episode, displayTitle: displayTitle))
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(focused ? .white : .white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 4)
        }
        .frame(width: 288, alignment: .leading)
    }
}

private struct TVPlayerEpisodeCardButtonStyle: ButtonStyle {
    let isCurrent: Bool
    @Environment(\.isFocused) private var focused
    @Environment(\.dokiReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(focused ? 1.05 : (configuration.isPressed ? 0.98 : 1.0))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: focused)
    }
}
#endif
