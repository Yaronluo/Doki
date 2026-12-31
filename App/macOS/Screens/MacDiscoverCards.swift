import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

enum MacDiscoverPalette {
    static let horizontalInset: CGFloat = MacDesignTokens.horizontalInset

    static func canvasBackground(for scheme: ColorScheme, pureBlackDark: Bool) -> Color {
        MacDesignTokens.canvas(for: scheme, pureBlack: pureBlackDark)
    }

    static func cardShadowColor(for scheme: ColorScheme, hovering: Bool) -> Color {
        MacDesignTokens.cardShadow(for: scheme, hovering: hovering)
    }

    static func cardStroke(for scheme: ColorScheme, hovering: Bool) -> Color {
        MacDesignTokens.hairline(for: scheme, hovering: hovering)
    }

    /// Luminous top-down specular rim for cinema poster and still cards on deep
    /// jewel-tone surfaces.
    static func specularRimGradient(hovering: Bool) -> LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(hovering ? 0.44 : 0.24),
                Color.white.opacity(hovering ? 0.16 : 0.05)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

struct MacShelfHeader<Trailing: View>: View {
    let title: String
    var badge: String? = nil
    var accentBadge: Bool = false
    var titleAccessibilityID: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.system(size: 21, weight: .bold))
                .tracking(-0.25)
                .foregroundStyle(.primary)
                .modifier(OptionalAccessibilityID(id: titleAccessibilityID))

            if let badge, !badge.isEmpty {
                if accentBadge {
                    let accent = MacDesignTokens.accent(for: scheme)
                    Text(badge)
                        .font(.caption2.weight(.black).monospacedDigit())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(accent.opacity(0.16), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 0.6)
                        }
                } else {
                    Text(badge)
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(MacDesignTokens.hairline(for: scheme), lineWidth: 0.5)
                        }
                }
            }

            Spacer(minLength: 12)

            trailing()
        }
        .padding(.horizontal, MacDiscoverPalette.horizontalInset)
    }
}

extension MacShelfHeader where Trailing == EmptyView {
    init(
        title: String,
        badge: String? = nil,
        accentBadge: Bool = false,
        titleAccessibilityID: String? = nil
    ) {
        self.init(
            title: title,
            badge: badge,
            accentBadge: accentBadge,
            titleAccessibilityID: titleAccessibilityID
        ) {
            EmptyView()
        }
    }
}

private struct OptionalAccessibilityID: ViewModifier {
    let id: String?
    func body(content: Content) -> some View {
        if let id {
            content.accessibilityIdentifier(id)
        } else {
            content
        }
    }
}

struct MacHorizontalRail<Content: View>: View {
    var horizontalMargin: CGFloat = MacDiscoverPalette.horizontalInset
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content()
        }
        .contentMargins(.horizontal, horizontalMargin, for: .scrollContent)
    }
}

struct MacCinemaCircleGlassModifier: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if !reduceTransparency, #available(macOS 26.0, *) {
            content
                .background(Color.black.opacity(0.24), in: Circle())
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6)
                }
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            content
                .background(Color.black.opacity(0.62), in: Circle())
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75)
                }
        }
    }
}

struct MacCinemaCapsuleGlassModifier: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if !reduceTransparency, #available(macOS 26.0, *) {
            content
                .background(Color.black.opacity(0.24), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6)
                }
                .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
                .background(Color.black.opacity(0.56), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75)
                }
        }
    }
}

struct MacShelfTrailingLabel: View {
    let title: String
    var compactArrowOnly: Bool = false
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            if !compactArrowOnly || hovering {
                Text(title)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .offset(x: hovering && !reduceMotion ? 3 : 0)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(hovering ? Color.primary : .secondary)
        .padding(.vertical, 4)
        .padding(.leading, 8)
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : MacMotion.micro, value: hovering)
        .onHover { hovering = $0 }
    }
}

/// Continue-watching card for macOS Discover: preserves the 16:9 episode still
/// contract with desktop hover elevation and centered frosted play affordance.
struct MacContinueStillCard: View {
    @Bindable var model: AppModel
    let item: ContinueWatchingItem
    var width: CGFloat = 268
    var cinemaStyle: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var hovering = false

    private var artHeight: CGFloat { (width * 9 / 16).rounded() }
    private var cornerRadius: CGFloat {
        cinemaStyle ? MacDesignTokens.discoverStillRadius : MacDesignTokens.stillRadius
    }

    private var stillURL: URL? {
        model.episodeStillURL(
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
                pixelLimit: DirectTMDBClient.episodeStillPixelLimit,
                animateTransition: true
            )
        } else {
            ZStack {
                LinearGradient(
                    colors: [
                        DokiTheme.accent(hex: item.subject.accentHex).opacity(0.58),
                        Color(dokiHex: "12141B")
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                HStack {
                    Spacer()
                    Text(String(format: "%02.0f", item.episode.sort))
                        .font(.system(size: 46, weight: .black, design: .rounded))
                        .foregroundStyle(.white.opacity(0.18))
                }
                .padding(.trailing, 14)
            }
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                ZStack(alignment: .bottom) {
                    artwork
                        .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)
                        .frame(width: width, height: artHeight)

                    if hovering {
                        Color.black.opacity(0.24)
                            .frame(width: width, height: artHeight)
                            .allowsHitTesting(false)
                            .transition(.opacity)

                        Image(systemName: "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 46, height: 46)
                            .background(Color.white.opacity(0.95), in: Circle())
                            .shadow(color: .black.opacity(0.32), radius: 10, y: 3)
                            .frame(width: width, height: artHeight)
                            .allowsHitTesting(false)
                            .transition(.opacity.combined(with: .scale(scale: 0.84)))
                    }

                    if let badge = item.statusBadge {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background {
                                if item.isNewEpisode {
                                    Capsule().fill(DokiTheme.accent)
                                } else if cinemaStyle && !reduceTransparency {
                                    Capsule()
                                        .fill(.ultraThinMaterial)
                                        .overlay(Capsule().fill(Color.black.opacity(0.36)))
                                } else {
                                    Capsule().fill(Color.black.opacity(0.62))
                                }
                            }
                            .overlay {
                                if cinemaStyle && !item.isNewEpisode {
                                    Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.5)
                                }
                            }
                            .padding(9)
                            .frame(width: width, height: artHeight, alignment: .topLeading)
                            .allowsHitTesting(false)
                    }

                    if showsProgress {
                        DokiEdgeProgressBar(
                            fraction: item.fraction,
                            tint: DokiTheme.accent,
                            height: cinemaStyle ? 3.5 : 3
                        )
                        .shadow(color: cinemaStyle ? DokiTheme.accent.opacity(0.55) : .clear, radius: 4, y: 0)
                    }
                }
                .frame(width: width, height: artHeight)
                .clipShape(shape)
                .overlay {
                    if cinemaStyle {
                        shape.strokeBorder(
                            MacDiscoverPalette.specularRimGradient(hovering: hovering),
                            lineWidth: hovering ? 1.2 : 0.75
                        )
                    } else {
                        shape.strokeBorder(
                            MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                            lineWidth: hovering ? 1.2 : 0.75
                        )
                    }
                }
                .shadow(
                    color: cinemaStyle ? .black.opacity(hovering ? 0.42 : 0.22) : .clear,
                    radius: hovering ? 16 : 8,
                    y: hovering ? 6 : 3
                )
                .scaleEffect(hovering && !reduceMotion ? 1.018 : 1.0)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(item.subject.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(subtitleLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let remaining = item.remainingText {
                            Text(remaining)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.98))
        .macDebouncedHover(isHovering: $hovering)
        .accessibilityIdentifier("continue-\(item.id)")
        .accessibilityLabel(Text("继续观看 \(item.subject.title)，\(item.episodeLine)"))
        .accessibilityValue(Text(item.accessibilityProgressValue))
        .contextMenu {
            Button(item.playTitle, systemImage: "play.fill", action: action)
            if !item.isNextEpisode {
                Button("从头播放本集", systemImage: "arrow.counterclockwise") {
                    model.presentPlayer(for: item.subject, episode: item.episode, startAt: 0)
                }
            }
            Button("标记本集已看", systemImage: "checkmark.circle") {
                model.markWatched(item.episode, watched: true)
            }
            Button("查看番剧详情", systemImage: "info.circle") {
                model.openSubjectFromAnyTab(item.subject.id)
            }
            Divider()
            Button("移出继续观看", systemImage: "eye.slash", role: .destructive) {
                model.hideFromContinueWatching(item)
            }
        }
    }
}

struct MacPosterCard: View {
    let subject: Subject
    var width: CGFloat = 152
    var height: CGFloat = 228
    var model: AppModel?
    var subtitle: String? = nil
    var isFollowed: Bool = false
    var airingStatus: (text: String, isAired: Bool)? = nil
    var showsRatingBadge: Bool = true
    var cinemaStyle: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var hovering = false

    private var cornerRadius: CGFloat {
        cinemaStyle ? MacDesignTokens.discoverPosterRadius : MacDesignTokens.posterRadius
    }

    private var computedSubtitle: String? {
        if let subtitle, !subtitle.isEmpty { return subtitle }
        var parts: [String] = []
        if !showsRatingBadge, let rating = subject.rating, rating > 0 {
            parts.append(String(format: "★ %.1f", rating))
        }
        if subject.year > 0 { parts.append(String(subject.year)) }
        if let firstGenre = subject.genres.first, !firstGenre.isEmpty {
            parts.append(firstGenre)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let cardContent = VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                DokiArtworkView(
                    assetName: subject.posterAsset,
                    title: subject.title,
                    accentHex: subject.accentHex,
                    remoteURL: subject.preferredCardPosterURL,
                    retainWhileLoading: true,
                    pixelLimit: MacDesignTokens.cardPosterPixelLimit,
                    animateTransition: true
                )
                .scaleEffect(hovering && !reduceMotion ? 1.03 : 1.0)
                .frame(width: width, height: height)

                if isFollowed || (showsRatingBadge && (subject.rating ?? 0) > 0) {
                    HStack(alignment: .top) {
                        if isFollowed {
                            Circle()
                                .fill(DokiTheme.accent)
                                .frame(width: 8, height: 8)
                                .overlay {
                                    Circle()
                                        .strokeBorder(.white.opacity(0.9), lineWidth: 1.25)
                                }
                                .padding(8)
                                .accessibilityLabel("在追")
                        }
                        Spacer(minLength: 0)
                        if showsRatingBadge, let rating = subject.rating, rating > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(MacDesignTokens.rating(for: .dark))
                                Text(String(format: "%.1f", rating))
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.68), in: Capsule())
                            .padding(7)
                        }
                    }
                }

                if hovering {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.62)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .frame(width: width, height: height)
            .clipShape(shape)
            .overlay {
                if cinemaStyle {
                    shape.strokeBorder(
                        MacDiscoverPalette.specularRimGradient(hovering: hovering),
                        lineWidth: hovering ? 1.25 : 0.75
                    )
                } else {
                    shape.strokeBorder(
                        MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                        lineWidth: hovering ? 1.25 : 0.75
                    )
                }
            }
            .shadow(
                color: cinemaStyle ? .black.opacity(hovering ? 0.44 : 0.24) : .clear,
                radius: hovering ? 16 : 8,
                y: hovering ? 6 : 3
            )
            .scaleEffect(hovering && !reduceMotion ? 1.025 : 1.0)

            VStack(alignment: .leading, spacing: 3) {
                if let airingStatus {
                    let statusColor: Color = airingStatus.isAired
                        ? Color(red: 0.16, green: 0.66, blue: 0.36)
                        : (airingStatus.text.hasPrefix("稍后") ? Color(red: 0.88, green: 0.50, blue: 0.10) : .secondary)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 6, height: 6)
                        Text(airingStatus.text)
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(statusColor)
                            .lineLimit(1)
                    }
                }
                Text(subject.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let meta = computedSubtitle {
                    Text(meta)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
        }

        return ZStack(alignment: .topTrailing) {
            if let model {
                Button {
                    model.pushMacSubject(subject.id)
                } label: {
                    cardContent
                        .contentShape(Rectangle())
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.976))
            } else {
                NavigationLink(value: AppRoute.subject(subject.id)) {
                    cardContent
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.976))
            }

            if hovering, let model {
                HStack(spacing: 7) {
                    let currentlyFollowed = model.hasCollection(for: subject)
                    Button {
                        if reduceMotion {
                            model.setFollowState(subject, state: currentlyFollowed ? .planned : .watching)
                        } else {
                            withAnimation(MacMotion.micro) {
                                model.setFollowState(subject, state: currentlyFollowed ? .planned : .watching)
                            }
                        }
                    } label: {
                        Image(systemName: currentlyFollowed ? "checkmark" : "plus")
                            .font(.system(size: 11, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .modifier(MacCinemaCircleGlassModifier(reduceTransparency: reduceTransparency))
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                    .help(currentlyFollowed ? "已加入追番" : "加入在看")

                    let playIntent = model.externalPlayIntent(for: subject)
                    if playIntent.isPlayable {
                        Button {
                            model.playSubjectExternally(subject)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 34, height: 34)
                                .background(Color.white.opacity(0.96), in: Circle())
                                .shadow(color: .black.opacity(0.32), radius: 6, y: 2)
                        }
                        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                        .help(playIntent.helpText)
                    }
                }
                .padding(9)
                .frame(width: width, height: height, alignment: .bottomTrailing)
                .transition(.opacity.combined(with: .scale(scale: 0.86)))
            }
        }
        .macDebouncedHover(animation: MacDesignTokens.hoverSpring, isHovering: $hovering)
        .onChange(of: hovering) { _, isHovering in
            if isHovering { model?.preheatHoverChapters(subjectID: subject.id) }
            else { model?.cancelHoverChapterPreheat(subjectID: subject.id) }
        }
        .contextMenu {
            macSubjectContextMenu(subject: subject, model: model)
        }
        .accessibilityIdentifier("poster-\(subject.id)")
    }
}

/// Netflix-inspired horizontal TOP 10 card with oversized stylized rank digit
/// stroked and filled with the active anime theme color, tucked behind the poster edge.
struct MacTopTenCard<NumberFill: View>: View {
    let rank: Int
    let subject: Subject
    let model: AppModel
    var posterWidth: CGFloat = 148
    var posterHeight: CGFloat = 222
    var showsRatingBadge: Bool = true
    var cinemaStyle: Bool = false
    @ViewBuilder var numberFill: () -> NumberFill

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var cornerRadius: CGFloat {
        cinemaStyle ? MacDesignTokens.discoverPosterRadius : MacDesignTokens.posterRadius
    }

    private var glyphGeometry: DokiTightGlyph.Geometry {
        DokiTightGlyph.geometry(
            for: "\(rank)",
            fontSize: 118,
            tracking: rank >= 10 ? -8 : 0
        )
    }

    private var numeralOverlap: CGFloat {
        rank >= 10 ? 6 : 10
    }

    private var rankBadge: some View {
        let glyph = glyphGeometry
        let isTopThree = rank <= 3
        let shape = DokiTightNumeralShape(geometry: glyph)
        let strokeGradient: LinearGradient = if scheme == .dark {
            if isTopThree {
                LinearGradient(
                    colors: [
                        MacDesignTokens.accent(for: .dark),
                        Color(red: 1.0, green: 0.72, blue: 0.79).opacity(0.72)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.84),
                        Color.white.opacity(0.36)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        } else {
            LinearGradient(
                colors: [
                    isTopThree ? MacDesignTokens.accent(for: .light) : Color.black.opacity(0.54),
                    isTopThree ? MacDesignTokens.accent(for: .light).opacity(0.60) : Color.black.opacity(0.28)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return ZStack {
            numberFill()
                .mask(shape)
            shape
                .stroke(strokeGradient, style: StrokeStyle(lineWidth: 3.0, lineJoin: .round))
        }
        .frame(width: glyph.size.width, height: glyph.size.height)
        .shadow(color: cinemaStyle ? .black.opacity(0.32) : .clear, radius: 10, y: 4)
        .offset(y: hovering && !reduceMotion ? -4 : 0)
        .accessibilityHidden(true)
    }

    private var subtitleMeta: String? {
        var parts: [String] = []
        if !showsRatingBadge, let rating = subject.rating, rating > 0 {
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
        let glyph = glyphGeometry
        let posterLeading = max(0, glyph.size.width - numeralOverlap)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomLeading) {
                rankBadge
                    .zIndex(0)

                ZStack(alignment: .topTrailing) {
                    Button {
                        model.pushMacSubject(subject.id)
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            DokiArtworkView(
                                assetName: subject.posterAsset,
                                title: subject.title,
                                accentHex: subject.accentHex,
                                remoteURL: subject.preferredCardPosterURL,
                                retainWhileLoading: true,
                                pixelLimit: MacDesignTokens.cardPosterPixelLimit,
                                animateTransition: true
                            )
                            .scaleEffect(hovering && !reduceMotion ? 1.032 : 1.0)
                            .frame(width: posterWidth, height: posterHeight)

                            if showsRatingBadge, let rating = subject.rating, rating > 0 {
                                HStack(spacing: 3) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(MacDesignTokens.rating(for: .dark))
                                    Text(String(format: "%.1f", rating))
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .foregroundStyle(.white)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.68), in: Capsule())
                                .padding(7)
                            }
                        }
                        .frame(width: posterWidth, height: posterHeight)
                        .clipShape(shape)
                        .overlay {
                            if cinemaStyle {
                                shape.strokeBorder(
                                    MacDiscoverPalette.specularRimGradient(hovering: hovering),
                                    lineWidth: hovering ? 1.25 : 0.75
                                )
                            } else {
                                shape.strokeBorder(
                                    MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                                    lineWidth: hovering ? 1.25 : 0.75
                                )
                            }
                        }
                        .shadow(
                            color: cinemaStyle ? .black.opacity(hovering ? 0.48 : 0.28) : .clear,
                            radius: hovering ? 18 : 10,
                            y: hovering ? 7 : 4
                        )
                        .scaleEffect(hovering && !reduceMotion ? 1.025 : 1.0)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.976))

                    if hovering {
                        let playIntent = model.externalPlayIntent(for: subject)
                        if playIntent.isPlayable {
                            Button {
                                model.playSubjectExternally(subject)
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.black)
                                    .frame(width: 34, height: 34)
                                    .background(Color.white.opacity(0.95), in: Circle())
                                    .shadow(color: .black.opacity(0.32), radius: 6, y: 2)
                            }
                            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                            .help(playIntent.helpText)
                            .padding(9)
                            .frame(width: posterWidth, height: posterHeight, alignment: .bottomTrailing)
                            .transition(.opacity.combined(with: .scale(scale: 0.86)))
                        }
                    }
                }
                .padding(.leading, posterLeading)
                .zIndex(1)
            }
            .frame(width: posterLeading + posterWidth, height: posterHeight, alignment: .bottomLeading)

            VStack(alignment: .leading, spacing: 2) {
                Text(subject.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if cinemaStyle, let subtitleMeta {
                    Text(subtitleMeta)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: posterWidth, alignment: .leading)
            .padding(.leading, posterLeading)
        }
        .macDebouncedHover(isHovering: $hovering)
        .onChange(of: hovering) { _, isHovering in
            if isHovering { model.preheatHoverChapters(subjectID: subject.id) }
            else { model.cancelHoverChapterPreheat(subjectID: subject.id) }
        }
        .contextMenu {
            macSubjectContextMenu(subject: subject, model: model)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("热播第 \(rank) 名，\(subject.title)"))
        .accessibilityIdentifier("top10-\(rank)-\(subject.id)")
    }
}

@MainActor
@ViewBuilder
func macSubjectContextMenu(subject: Subject, model: AppModel?) -> some View {
    if let model {
        let playIntent = model.externalPlayIntent(for: subject)
        Menu("追番状态") {
            FollowStatusChoices(model: model, subject: subject, accessibilityIDPrefix: "context-follow-state")
        }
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
