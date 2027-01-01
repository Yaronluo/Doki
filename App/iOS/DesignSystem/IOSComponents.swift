#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

@Observable @MainActor
final class IOSZoomCoordinator {
    private struct Entry {
        let sourceID: String
        let registeredAt: TimeInterval
    }

    private var entriesBySubjectID: [String: Entry] = [:]
    private let ttl: TimeInterval
    private let now: () -> TimeInterval

    init(ttl: TimeInterval = 1.5, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.ttl = max(0.05, ttl)
        self.now = now
    }

    func register(sourceID: String, for subjectID: String) {
        let current = now()
        pruneExpired(at: current)
        entriesBySubjectID[subjectID] = Entry(sourceID: sourceID, registeredAt: current)
    }

    func sourceID(for subjectID: String) -> String? {
        guard let entry = entriesBySubjectID[subjectID] else { return nil }
        guard now() - entry.registeredAt <= ttl else { return nil }
        return entry.sourceID
    }

    func clear(for subjectID: String) {
        entriesBySubjectID.removeValue(forKey: subjectID)
    }

    func clear() {
        entriesBySubjectID.removeAll()
    }

    private func pruneExpired(at current: TimeInterval) {
        entriesBySubjectID = entriesBySubjectID.filter { current - $0.value.registeredAt <= ttl }
    }
}

struct IOSCleanPosterCard: View {
    let subject: Subject
    var width: CGFloat
    var height: CGFloat
    var posterRadius: CGFloat = IOSMetrics.posterRadius
    var subtitle: String? = nil
    var ratingScore: Double? = nil
    var ratingTail: String? = nil
    var overlayBadge: String? = nil
    var topTrailingDotColor: Color? = nil
    var topTrailingBadge: String? = nil
    var progressFraction: Double? = nil
    var model: AppModel? = nil
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil
    var sourceID: String? = nil
    /// Reserves two title lines even for short titles. Horizontal shelves need
    /// this so their viewport height has one deterministic value: otherwise a
    /// long CJK title reflows to a second line after the shelf measured itself
    /// and the year line below gets clipped.
    var reservesTitleHeight = false
    /// Reserves one caption2 line even when this card has no subtitle/year, so
    /// mixed rails keep uniform card heights from the first measured item.
    var reservesSubtitleHeight = false

    @Environment(\.colorScheme) private var scheme

    private var resolvedSourceID: String {
        sourceID ?? "poster-\(subject.id)"
    }

    var body: some View {
        NavigationLink(value: AppRoute.subject(subject.id)) {
            cardContent
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            TapGesture().onEnded {
                if let zoomCoordinator {
                    zoomCoordinator.register(sourceID: resolvedSourceID, for: subject.id)
                }
            }
        )
        .contextMenu {
            if let model {
                Menu("追番状态") {
                    FollowStatusChoices(model: model, subject: subject, accessibilityIDPrefix: "context-follow-state")
                }
                let playIntent = model.externalPlayIntent(for: subject)
                if playIntent.isPlayable {
                    Button {
                        model.playSubjectExternally(subject)
                    } label: {
                        Label(playIntent.buttonTitle, systemImage: "play.fill")
                    }
                }
                Button {
                    model.openSubjectFromAnyTab(subject.id)
                } label: {
                    Label("查看详情", systemImage: "info.circle")
                }
            }
        }
        .accessibilityIdentifier("poster-\(subject.id)")
    }

    @ViewBuilder
    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            posterImage
                .modifier(OptionalZoomSourceModifier(sourceID: resolvedSourceID, namespace: zoomNamespace))

            Self.titleLabel(subject.title, width: width, reservesSpace: reservesTitleHeight)

            if ratingScore != nil || ratingTail != nil {
                ratingSubtitleLine
            } else if let subtitle, !subtitle.isEmpty {
                Self.subtitleLabel(subtitle, width: width)
            } else if reservesSubtitleHeight {
                Self.subtitlePlaceholder(width: width)
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    static func titleLabel(_ title: String, width: CGFloat, reservesSpace: Bool) -> some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(2, reservesSpace: reservesSpace)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
    }

    static func subtitleLabel(_ subtitle: String, width: CGFloat) -> some View {
        Text(subtitle)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
    }

    static func subtitlePlaceholder(width: CGFloat) -> some View {
        Text("2024")
            .font(.caption2)
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
            .hidden()
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var ratingSubtitleLine: some View {
        let validScore = ratingScore.flatMap { $0 > 0 ? $0 : nil }
        let validTail = ratingTail.flatMap { $0.isEmpty ? nil : $0 }
        if validScore != nil || validTail != nil {
            HStack(spacing: 3) {
                if let score = validScore {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(IOSPalette.ratingGold)
                    Text(String(format: "%.1f", score))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.86))
                }
                if let tail = validTail {
                    Text(validScore != nil ? "· \(tail)" : tail)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
        } else if reservesSubtitleHeight {
            Self.subtitlePlaceholder(width: width)
        }
    }

    @ViewBuilder
    private var posterImage: some View {
        ZStack(alignment: .bottomLeading) {
            DokiArtworkView(
                assetName: subject.posterAsset,
                title: subject.title,
                accentHex: subject.accentHex,
                remoteURL: subject.preferredCardPosterURL,
                retainWhileLoading: true,
                pixelLimit: 480
            )
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: posterRadius, style: .continuous))
            .overlay {
                if scheme == .dark {
                    RoundedRectangle(cornerRadius: posterRadius, style: .continuous)
                        .strokeBorder(DokiCinemaSurfaces.specularRimGradient(hovering: false), lineWidth: 0.7)
                } else {
                    RoundedRectangle(cornerRadius: posterRadius, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.55)
                }
            }
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.28 : 0.08),
                radius: scheme == .dark ? 6 : 4,
                y: 2
            )

            if let topTrailingDotColor {
                VStack {
                    HStack {
                        Spacer()
                        Circle()
                            .fill(topTrailingDotColor)
                            .frame(width: 7, height: 7)
                            .overlay {
                                Circle()
                                    .strokeBorder(
                                        scheme == .dark ? Color.black.opacity(0.65) : Color.white.opacity(0.85),
                                        lineWidth: 1.5
                                    )
                            }
                            .padding(6)
                    }
                    Spacer()
                }
            } else if let topTrailingBadge, !topTrailingBadge.isEmpty {
                VStack {
                    HStack {
                        Spacer()
                        Text(topTrailingBadge)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.95))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(.black.opacity(0.54), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.5)
                            }
                            .padding(6)
                    }
                    Spacer()
                }
            }

            if let overlayBadge, !overlayBadge.isEmpty {
                Text(overlayBadge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.82), in: Capsule())
                    .padding(6)
            }

            if let progressFraction, progressFraction > 0 {
                VStack {
                    Spacer()
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.24))
                        Rectangle()
                            .fill(IOSPalette.accent)
                            .frame(width: width * min(1, max(0, progressFraction)))
                    }
                    .frame(width: width, height: 3)
                }
                .clipShape(RoundedRectangle(cornerRadius: posterRadius, style: .continuous))
            }
        }
        .frame(width: width, height: height)
    }
}

/// Measures the exact non-lazy card height under current Dynamic Type and CJK
/// font metrics so horizontal `LazyHStack` rails never lock to a 1-line or
/// no-subtitle height and clip the bottom year line.
struct IOSHorizontalPosterViewport<Content: View>: View {
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let includesSubtitle: Bool
    var verticalPadding: CGFloat = 0
    @ViewBuilder let content: () -> Content

    @ScaledMetric(relativeTo: .caption) private var fallbackTitleOnlyTextHeight: CGFloat = 42
    @ScaledMetric(relativeTo: .caption) private var fallbackWithSubtitleTextHeight: CGFloat = 64
    @State private var measuredHeightBySubtitle: [Bool: CGFloat] = [:]

    private var viewportMinHeight: CGFloat {
        let base = measuredHeightBySubtitle[includesSubtitle]
            ?? (cardHeight + (includesSubtitle ? fallbackWithSubtitleTextHeight : fallbackTitleOnlyTextHeight))
        return base + verticalPadding * 2
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .frame(width: cardWidth, height: cardHeight)
                IOSCleanPosterCard.titleLabel("番剧标题占位\n第二行占位", width: cardWidth, reservesSpace: true)
                if includesSubtitle {
                    IOSCleanPosterCard.subtitlePlaceholder(width: cardWidth)
                }
            }
            .frame(width: cardWidth, alignment: .topLeading)
            .hidden()
            .accessibilityHidden(true)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                let rounded = ceil(height)
                if abs((measuredHeightBySubtitle[includesSubtitle] ?? 0) - rounded) > 0.5 {
                    measuredHeightBySubtitle[includesSubtitle] = rounded
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                content()
                    .padding(.vertical, verticalPadding)
            }
            .frame(minHeight: viewportMinHeight, alignment: .top)
        }
    }
}

struct IOSPosterGrid: View {
    let subjects: [Subject]
    var columns: Int = IOSMetrics.gridColumns
    var cardWidth: CGFloat = IOSMetrics.gridCardWidth
    var cardHeight: CGFloat = IOSMetrics.gridCardHeight
    var posterRadius: CGFloat = IOSMetrics.posterRadius
    var model: AppModel? = nil
    var subtitle: ((Subject) -> String?)? = nil
    var ratingMeta: ((Subject) -> (score: Double?, tail: String?))? = nil
    var overlayBadge: ((Subject) -> String?)? = nil
    var topTrailingDotColor: ((Subject) -> Color?)? = nil
    var topTrailingBadge: ((Subject) -> String?)? = nil
    var progressFraction: ((Subject) -> Double?)? = nil
    var sourcePrefix: String = "grid"
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil
    var tracksScrollPosition = false
    var hasMore = false
    var showsLoadingSkeletonRow = false
    var onNearEnd: (() -> Void)? = nil
    var enrichmentTick = 0
    var needsEnrichment: ((Subject) -> Bool)? = nil
    var onNeedsEnrichment: (() -> Void)? = nil

    private var gridItems: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: IOSMetrics.gridSpacing, alignment: .top), count: max(1, columns))
    }

    var body: some View {
        let visibleSubjects = GridRowAlignment.visibleItems(
            subjects,
            columns: columns,
            hasMore: hasMore
        )
        let nearEndIDs = GridRowAlignment.nearEndIDs(
            in: visibleSubjects,
            columns: columns,
            preloadRows: 2
        )
        LazyVGrid(columns: gridItems, alignment: .leading, spacing: 14) {
            ForEach(visibleSubjects) { subject in
                let meta = ratingMeta?(subject)
                let needsMetadata = needsEnrichment?(subject) ?? false
                IOSCleanPosterCard(
                    subject: subject,
                    width: cardWidth,
                    height: cardHeight,
                    posterRadius: posterRadius,
                    subtitle: subtitle?(subject),
                    ratingScore: meta?.score,
                    ratingTail: meta?.tail,
                    overlayBadge: overlayBadge?(subject),
                    topTrailingDotColor: topTrailingDotColor?(subject),
                    topTrailingBadge: topTrailingBadge?(subject),
                    progressFraction: progressFraction?(subject),
                    model: model,
                    zoomNamespace: zoomNamespace,
                    zoomCoordinator: zoomCoordinator,
                    sourceID: "\(sourcePrefix)-\(subject.id)"
                )
                .frame(maxHeight: .infinity, alignment: .top)
                .onAppear {
                    if nearEndIDs.contains(subject.id) {
                        onNearEnd?()
                    }
                    if needsMetadata {
                        onNeedsEnrichment?()
                    }
                }
                .task(id: needsMetadata ? enrichmentTick : -1) {
                    if needsMetadata {
                        onNeedsEnrichment?()
                    }
                }
            }

            if showsLoadingSkeletonRow {
                ForEach(0..<max(1, columns), id: \.self) { index in
                    IOSPosterSkeletonCard(
                        width: cardWidth,
                        height: cardHeight,
                        posterRadius: posterRadius
                    )
                    .accessibilityIdentifier(index == 0 ? "grid-loading-skeleton-row" : "grid-loading-skeleton-\(index)")
                }
            }
        }
        .scrollTargetLayout(isEnabled: tracksScrollPosition)
    }
}

private struct IOSPosterSkeletonCard: View {
    let width: CGFloat
    let height: CGFloat
    let posterRadius: CGFloat

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DokiCelShimmerSurface()
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: posterRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: posterRadius, style: .continuous)
                        .strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
                }

            DokiCelShimmerSurface()
                .frame(width: width * 0.80, height: 11)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

            DokiCelShimmerSurface()
                .frame(width: width * 0.50, height: 10)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .frame(width: width, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载更多番剧")
    }
}

struct IOSTopTenPosterCard<NumberFill: View>: View {
    let rank: Int
    let subject: Subject
    var model: AppModel?
    var zoomNamespace: Namespace.ID?
    var zoomCoordinator: IOSZoomCoordinator?
    @ViewBuilder let numberFill: () -> NumberFill

    @Environment(\.colorScheme) private var scheme

    private var sourceID: String { "top10-\(subject.id)" }
    private var posterLeading: CGFloat { rank >= 10 ? 44 : 30 }

    private var subtitleMeta: String? {
        var parts: [String] = []
        if let rating = subject.rating, rating > 0 {
            parts.append(String(format: "★ %.1f", rating))
        }
        if subject.year > 0 {
            parts.append(String(subject.year))
        }
        if let genre = subject.genres.first, !genre.isEmpty {
            parts.append(genre)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationLink(value: AppRoute.subject(subject.id)) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        remoteURL: subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 480
                    )
                    .frame(width: 108, height: 162)
                    .clipShape(RoundedRectangle(cornerRadius: IOSMetrics.posterRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: IOSMetrics.posterRadius, style: .continuous)
                            .strokeBorder(
                                scheme == .dark
                                    ? AnyShapeStyle(DokiCinemaSurfaces.specularRimGradient(hovering: false))
                                    : AnyShapeStyle(IOSPalette.hairline(for: scheme)),
                                lineWidth: scheme == .dark ? 0.75 : 0.5
                            )
                    }
                    .shadow(color: .black.opacity(scheme == .dark ? 0.30 : 0.08), radius: 8, y: 3)
                    .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))
                    .padding(.leading, posterLeading)
                    .zIndex(0)

                    rankBadge
                        .offset(x: -2, y: 4)
                        .zIndex(1)
                }
                .frame(width: posterLeading + 108, height: 164, alignment: .bottomLeading)

                VStack(alignment: .leading, spacing: 2) {
                    Text(subject.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitleMeta {
                        Text(subtitleMeta)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(width: 108, alignment: .leading)
                .padding(.leading, posterLeading)
            }
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            TapGesture().onEnded {
                zoomCoordinator?.register(sourceID: sourceID, for: subject.id)
            }
        )
        .contextMenu {
            if let model {
                let playIntent = model.externalPlayIntent(for: subject)
                if playIntent.isPlayable {
                    Button {
                        model.playSubjectExternally(subject)
                    } label: {
                        Label(playIntent.buttonTitle, systemImage: "play.fill")
                    }
                }
                Button {
                    model.openSubjectFromAnyTab(subject.id)
                } label: {
                    Label("查看详情", systemImage: "info.circle")
                }
            }
        }
        .accessibilityIdentifier("top10-poster-\(subject.id)")
    }

    private var rankBadge: some View {
        let strokeColor: Color = scheme == .dark ? .white.opacity(0.68) : .black.opacity(0.36)
        return DokiTopTenRankBadge(
            rank: rank,
            fontSize: 82,
            strokeWidth: 2.8,
            strokeColor: strokeColor,
            shadowOpacity: scheme == .dark ? 0.55 : 0.14,
            shadowRadius: 6,
            numberFill: numberFill
        )
    }
}

struct IOSPressScaleButtonStyle: ButtonStyle {
    @Environment(\.dokiReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.97 : 1.0))
            .opacity(reduceMotion && configuration.isPressed ? 0.82 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.9), value: configuration.isPressed)
    }
}

struct IOSContinueWatchingCard: View {
    let item: ContinueWatchingItem
    var model: AppModel? = nil
    var zoomNamespace: Namespace.ID?
    var zoomCoordinator: IOSZoomCoordinator?
    var onPlay: () -> Void
    var onRestart: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private static let cardWidth: CGFloat = 232
    private static let artworkHeight: CGFloat = 130
    private static let artworkRadius: CGFloat = 12

    private var sourceID: String { "continue-\(item.subject.id)" }

    /// This episode's 16:9 still. Shelves warm it without opening detail first;
    /// missing artwork stays a landscape placeholder instead of cropping the
    /// vertical cover into a fake still.
    private var stillURL: URL? {
        model?.episodeStillURL(
            subjectID: item.subject.id,
            episodeID: item.episode.bgmEpisodeId
        )
    }

    private var showsProgress: Bool {
        item.showsProgressBar
    }

    private var subtitleLine: String {
        item.statusBadge != nil ? item.rawEpisodeLine : item.episodeLine
    }

    @ViewBuilder
    private var artwork: some View {
        if let stillURL {
            DokiArtworkView(
                assetName: nil,
                title: item.episodeLine,
                accentHex: item.subject.accentHex,
                remoteURL: stillURL,
                retainWhileLoading: true,
                pixelLimit: DirectTMDBClient.episodeStillPixelLimit
            )
        } else {
            ZStack {
                LinearGradient(
                    colors: [
                        DokiTheme.accent(hex: item.subject.accentHex).opacity(0.55),
                        Color(dokiHex: "101014")
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                HStack {
                    Spacer()
                    Text(String(format: "%02.0f", item.episode.sort))
                        .font(.system(size: 46, weight: .black, design: .rounded))
                        .foregroundStyle(.white.opacity(0.16))
                }
                .padding(.trailing, 14)
            }
        }
    }

    private var episodeText: some View {
        Text(subtitleLine)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .layoutPriority(0)
    }

    private func timeText(_ value: String) -> some View {
        Text(value)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .layoutPriority(1)
    }

    @ViewBuilder
    private var metadata: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.subject.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    episodeText
                    if let remaining = item.remainingText {
                        timeText(remaining)
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    episodeText
                    Spacer(minLength: 4)
                    if let remaining = item.remainingText {
                        timeText(remaining)
                    }
                }
            }
        }
        .frame(width: Self.cardWidth, alignment: .leading)
    }

    var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottom) {
                    artwork
                        .frame(width: Self.cardWidth, height: Self.artworkHeight)
                    if let badge = item.statusBadge {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .modifier(DokiCinemaDarkGlassCapsule(
                                reduceTransparency: reduceTransparency,
                                highlightedTint: item.isNewEpisode ? IOSPalette.accent : nil
                            ))
                            .padding(8)
                            .frame(width: Self.cardWidth, height: Self.artworkHeight, alignment: .topLeading)
                            .allowsHitTesting(false)
                    }
                    if showsProgress {
                        DokiEdgeProgressBar(
                            fraction: item.fraction,
                            tint: IOSPalette.accent,
                            height: 3.5
                        )
                        .shadow(color: IOSPalette.accent.opacity(0.55), radius: 4, y: 0)
                    }
                }
                .frame(width: Self.cardWidth, height: Self.artworkHeight)
                .clipShape(RoundedRectangle(cornerRadius: Self.artworkRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Self.artworkRadius, style: .continuous)
                        .strokeBorder(
                            scheme == .dark
                                ? AnyShapeStyle(DokiCinemaSurfaces.specularRimGradient(hovering: false))
                                : AnyShapeStyle(IOSPalette.hairline(for: scheme)),
                            lineWidth: scheme == .dark ? 0.75 : 0.5
                        )
                }
                .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))

                metadata
            }
            .frame(width: Self.cardWidth, alignment: .topLeading)
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .contextMenu {
            Button {
                onPlay()
            } label: {
                Label(item.playTitle, systemImage: "play.fill")
            }
            if let onRestart, !item.isNextEpisode {
                Button {
                    onRestart()
                } label: {
                    Label("从头播放本集", systemImage: "arrow.counterclockwise")
                }
            }
            if let model {
                Button { model.markWatched(item.episode, watched: true) } label: {
                    Label("标记本集已看", systemImage: "checkmark.circle")
                }
                Button {
                    zoomCoordinator?.register(sourceID: sourceID, for: item.subject.id)
                    model.openSubjectFromAnyTab(item.subject.id)
                } label: {
                    Label("查看详情", systemImage: "info.circle")
                }
                Menu("追番状态") {
                    FollowStatusChoices(model: model, subject: item.subject, accessibilityIDPrefix: "context-follow-state")
                }
                Divider()
                Button(role: .destructive) { model.hideFromContinueWatching(item) } label: {
                    Label("移出继续观看", systemImage: "eye.slash")
                }
            }
        }
        .accessibilityIdentifier("continue-\(item.id)")
        .accessibilityLabel(Text("继续观看 \(item.subject.title)，\(item.episodeLine)"))
        .accessibilityValue(Text(item.accessibilityProgressValue))
    }
}

struct OptionalZoomSourceModifier: ViewModifier {
    let sourceID: String
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.matchedTransitionSource(id: sourceID, in: namespace)
        } else {
            content
        }
    }
}

struct OptionalZoomDestinationModifier: ViewModifier {
    let subjectID: String
    let namespace: Namespace.ID?
    let coordinator: IOSZoomCoordinator?
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var didLockSource: Bool
    @State private var activeSourceID: String?

    init(subjectID: String, namespace: Namespace.ID?, coordinator: IOSZoomCoordinator?) {
        self.subjectID = subjectID
        self.namespace = namespace
        self.coordinator = coordinator
        // Capture any already-registered source synchronously at creation so the
        // zoom transition style is present on frame 0 and never flips branches mid-push.
        let initial = coordinator?.sourceID(for: subjectID)
        _activeSourceID = State(initialValue: initial)
        _didLockSource = State(initialValue: initial != nil)
    }

    private var sourceID: String? {
        didLockSource ? activeSourceID : coordinator?.sourceID(for: subjectID)
    }

    func body(content: Content) -> some View {
        let target = sourceID
        destination(content, sourceID: target)
            .onAppear {
                if !didLockSource {
                    activeSourceID = target
                    didLockSource = true
                }
                coordinator?.clear(for: subjectID)
            }
    }

    @ViewBuilder
    private func destination(_ content: Content, sourceID: String?) -> some View {
        if !reduceMotion, let sourceID, let namespace {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }
}

enum IOSRichCardHelpers {
    static func starSymbol(forRating rating: Double, at index: Int) -> String {
        let scaled = rating / 2.0
        if scaled >= Double(index + 1) {
            return "star.fill"
        }
        if scaled >= Double(index) + 0.5 {
            return "star.leadinghalf.filled"
        }
        return "star"
    }

    static func metadataLine(for subject: Subject) -> String {
        var parts: [String] = []
        if subject.year > 0 {
            parts.append(String(subject.year))
        }
        if subject.totalEpisodes > 0 {
            parts.append("\(subject.totalEpisodes) 话")
        }
        for genre in subject.genres.prefix(2) where !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(genre)
        }
        return parts.joined(separator: " · ")
    }
}

struct IOSRichSubjectCard: View {
    let subject: Subject
    var model: AppModel
    var sourceID: String
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil
    var rank: Int? = nil
    var isFollowed: Bool = false
    var followBadgeTitle: String? = nil
    var synopsis: String? = nil
    var titleLineLimit: Int = 2
    var fixedWidth: CGFloat? = nil
    var fixedHeight: CGFloat? = nil
    var accessibilityID: String? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private var cardSurface: Color {
        if reduceTransparency {
            return IOSPalette.surface(for: scheme)
        }
        return scheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.76)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let metadata = IOSRichCardHelpers.metadataLine(for: subject)

        NavigationLink(value: AppRoute.subject(subject.id)) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        remoteURL: subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 480
                    )
                    .frame(width: 76, height: 114)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
                    }
                    .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))

                    if let rank, rank > 0 {
                        VStack {
                            HStack {
                                Text("#\(rank)")
                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                                    .foregroundStyle(rank == 1 ? Color.black.opacity(0.88) : .white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        rank == 1 ? IOSPalette.ratingGold : Color.black.opacity(0.76),
                                        in: Capsule()
                                    )
                                    .padding(5)
                                Spacer()
                            }
                            Spacer()
                        }
                    }

                    if isFollowed {
                        VStack {
                            HStack {
                                Spacer()
                                Circle()
                                    .fill(IOSPalette.accent)
                                    .frame(width: 7, height: 7)
                                    .overlay {
                                        Circle()
                                            .strokeBorder(
                                                scheme == .dark ? Color.black.opacity(0.65) : Color.white.opacity(0.85),
                                                lineWidth: 1.5
                                            )
                                    }
                                    .padding(5)
                            }
                            Spacer()
                        }
                    }
                }
                .frame(width: 76, height: 114)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(subject.title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(titleLineLimit)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 0)

                        if let followBadgeTitle, !followBadgeTitle.isEmpty {
                            Text(followBadgeTitle)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(isFollowed ? IOSPalette.accent : .secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    (isFollowed ? IOSPalette.accent : Color.secondary).opacity(0.14),
                                    in: Capsule()
                                )
                        }
                    }

                    if !metadata.isEmpty {
                        Text(metadata)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if let rating = subject.rating, rating > 0 {
                        HStack(spacing: 5) {
                            HStack(spacing: 1.5) {
                                ForEach(0..<5, id: \.self) { starIndex in
                                    let symbol = IOSRichCardHelpers.starSymbol(forRating: rating, at: starIndex)
                                    Image(systemName: symbol)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(
                                            symbol == "star" ? Color.secondary.opacity(0.45) : IOSPalette.ratingGold
                                        )
                                }
                            }
                            Text(String(format: "%.1f", rating))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(IOSPalette.ratingGold)
                        }
                    }

                    Group {
                        if model.isSynopsisResolving(for: subject) {
                            DokiSynopsisSkeleton()
                                .transition(.opacity)
                        } else if let synopsis, !synopsis.isEmpty {
                            Text(synopsis)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .lineSpacing(1.5)
                                .multilineTextAlignment(.leading)
                                .transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.isSynopsisResolving(for: subject))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .frame(width: fixedWidth, height: fixedHeight, alignment: .leading)
            .frame(maxWidth: fixedWidth == nil ? .infinity : nil, alignment: .leading)
            .background(cardSurface, in: shape)
            .overlay {
                shape.strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
            }
            .contentShape(shape)
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .simultaneousGesture(
            TapGesture().onEnded {
                zoomCoordinator?.register(sourceID: sourceID, for: subject.id)
            }
        )
        .contextMenu {
            Menu("追番状态") {
                FollowStatusChoices(model: model, subject: subject, accessibilityIDPrefix: "context-follow-state")
            }
            let playIntent = model.externalPlayIntent(for: subject)
            if playIntent.isPlayable {
                Button {
                    model.playSubjectExternally(subject)
                } label: {
                    Label(playIntent.buttonTitle, systemImage: "play.fill")
                }
            }
            Button {
                model.openSubjectFromAnyTab(subject.id)
            } label: {
                Label("查看详情", systemImage: "info.circle")
            }
        }
        .accessibilityIdentifier(accessibilityID ?? "poster-\(subject.id)")
        .task(id: "\(subject.id)|\(model.tmdbLanguage)") {
            guard model.needsChineseSynopsis(for: subject) else { return }
            await model.enrichSubjectMetadataIfNeeded(subject.id)
        }
    }
}
#endif
