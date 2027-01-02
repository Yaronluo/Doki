import SwiftUI
import DokiCore

// MARK: - Three-Platform Cinema Scale & Pure Formatting Helpers

/// Unified scale preset shared by iPhone (`.compact`), macOS (`.regular`),
/// and Apple TV 10-foot (`.tv`) so typography, spacing, and visual grammar
/// stay locked together without platform drift.
public enum DokiCinemaScale: Sendable, Equatable {
    case compact
    case regular
    case tv
}

/// Pure, unit-testable formatters shared across all three platforms.
public enum DokiCinemaMetadataFormatter {
    /// Accessibility / plain-text summary matching MacDiscoverMetrics.heroMetadataLine.
    public static func heroMetadataLine(for subject: Subject, maxGenres: Int = 3) -> String {
        var segments: [String] = []
        let genres = subject.genres.prefix(maxGenres).joined(separator: " / ")
        if !genres.isEmpty {
            segments.append(genres)
        }
        if subject.year > 0 {
            segments.append(String(subject.year))
        }
        if subject.totalEpisodes > 0 {
            segments.append("全 \(subject.totalEpisodes) 话")
        }
        return segments.joined(separator: " · ")
    }

    /// Formats watched playback position uniformly across all three platforms.
    /// Sub-minute playback displays seconds (`已看 35 秒`) instead of `已看 0 分钟`.
    public static func episodeWatchedText(
        seconds: Double,
        prefix: String = "已看"
    ) -> String {
        let secs = Int(seconds)
        if secs < 60 {
            return "\(prefix) \(max(1, secs)) 秒"
        }
        return "\(prefix) \(secs / 60) 分钟"
    }

    /// Percentage share for a single score bucket (1...10).
    public static func scoreSharePercentage(count: Int, total: Int) -> Double {
        guard count > 0, total > 0 else { return 0 }
        return (Double(count) / Double(total)) * 100.0
    }

    /// Episode range segments for long-running shows (`> segmentSize` episodes).
    public static func episodeSegments(totalCount: Int, segmentSize: Int = 24) -> [Range<Int>] {
        guard segmentSize > 0, totalCount > segmentSize else { return [] }
        var result: [Range<Int>] = []
        var start = 0
        while start < totalCount {
            let end = min(totalCount, start + segmentSize)
            result.append(start..<end)
            start = end
        }
        return result
    }
}

// MARK: - Shared Cinema Surface & Material Primitives

public enum DokiCinemaSurfaces {
    /// Luminous top-down specular rim for posters, stills, and curation cards on
    /// jewel-tone dark surfaces.
    public static func specularRimGradient(hovering: Bool = false) -> LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(hovering ? 0.44 : 0.24),
                Color.white.opacity(hovering ? 0.16 : 0.05)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Soft radial edge vignette that tames stark white portrait headshots
    /// against deep jewel-tone cinema backdrops.
    public static func avatarVignette(endRadius: CGFloat) -> RadialGradient {
        RadialGradient(
            stops: [
                .init(color: .clear, location: 0.56),
                .init(color: Color.black.opacity(0.18), location: 0.85),
                .init(color: Color.black.opacity(0.38), location: 1.00)
            ],
            center: .center,
            startRadius: 0,
            endRadius: endRadius
        )
    }
}

/// Dark frosted glass capsule used for schedule clocks, status tags, and wish alerts
/// across macOS, iOS, and tvOS.
public struct DokiCinemaDarkGlassCapsule: ViewModifier {
    let reduceTransparency: Bool
    var highlightedTint: Color? = nil
    var darkOpacity: Double = 0.36

    public init(
        reduceTransparency: Bool,
        highlightedTint: Color? = nil,
        darkOpacity: Double = 0.36
    ) {
        self.reduceTransparency = reduceTransparency
        self.highlightedTint = highlightedTint
        self.darkOpacity = darkOpacity
    }

    public func body(content: Content) -> some View {
        content
            .background {
                if let highlightedTint {
                    Capsule().fill(highlightedTint)
                } else if reduceTransparency {
                    Capsule().fill(Color.black.opacity(0.76))
                } else {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(Color.black.opacity(darkOpacity)))
                }
            }
            .overlay {
                if highlightedTint == nil {
                    Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.55)
                }
            }
    }
}

// MARK: - Discover Hero Badge Label

/// Glowing accent dot + bold tracked editorial badge (`● 全站热播 #1`).
public struct DokiHeroBadgeLabel: View {
    public let text: String
    public var scale: DokiCinemaScale
    public var accentColor: Color

    public init(
        text: String,
        scale: DokiCinemaScale = .regular,
        accentColor: Color = DokiTheme.accent
    ) {
        self.text = text
        self.scale = scale
        self.accentColor = accentColor
    }

    private var dotSize: CGFloat {
        switch scale {
        case .compact: 5.5
        case .regular: 6
        case .tv: 9
        }
    }

    private var fontSize: CGFloat {
        switch scale {
        case .compact: 11.5
        case .regular: 11.5
        case .tv: 18
        }
    }

    private var spacing: CGFloat {
        switch scale {
        case .compact: 5.5
        case .regular: 6
        case .tv: 8
        }
    }

    public var body: some View {
        HStack(spacing: spacing) {
            Circle()
                .fill(accentColor)
                .frame(width: dotSize, height: dotSize)
                .shadow(color: accentColor.opacity(0.82), radius: scale == .tv ? 6 : 4)
            Text(text)
                .font(.system(size: fontSize, weight: .bold))
                .tracking(scale == .tv ? 0.8 : 0.6)
                .foregroundStyle(.white.opacity(0.94))
        }
        .shadow(color: .black.opacity(0.42), radius: 6, y: 1)
    }
}

// MARK: - Editorial Cinema Metadata Row

/// Shared cinema metadata row: hairline rounded year/airDate badge + dot-spaced
/// genres (`·`) + subtle vertical divider + episode count + optional trailing items.
public struct DokiCinemaMetadataRow<Trailing: View>: View {
    public let subject: Subject
    public var scale: DokiCinemaScale
    public var maxGenres: Int
    public var preferFullAirDate: Bool
    public var airDateOverride: String?
    public var showOngoingFallback: Bool
    public var isFilm: Bool
    public var seasonBadge: String?
    public var accessibilityText: String?
    @ViewBuilder public var trailing: () -> Trailing

    public init(
        subject: Subject,
        scale: DokiCinemaScale = .regular,
        maxGenres: Int = 3,
        preferFullAirDate: Bool = false,
        airDateOverride: String? = nil,
        showOngoingFallback: Bool = false,
        isFilm: Bool = false,
        seasonBadge: String? = nil,
        accessibilityText: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.subject = subject
        self.scale = scale
        self.maxGenres = maxGenres
        self.preferFullAirDate = preferFullAirDate
        self.airDateOverride = airDateOverride
        self.showOngoingFallback = showOngoingFallback
        self.isFilm = isFilm
        self.seasonBadge = seasonBadge
        self.accessibilityText = accessibilityText
        self.trailing = trailing
    }

    private var dateBadgeText: String? {
        let resolvedAirDate = airDateOverride ?? subject.airDate
        if preferFullAirDate, let air = resolvedAirDate, !air.isEmpty {
            return air
        }
        if subject.year > 0 {
            return String(subject.year)
        }
        if let air = resolvedAirDate, !air.isEmpty {
            return String(air.prefix(4))
        }
        return nil
    }

    private var genres: [String] {
        Array(subject.genres.prefix(maxGenres))
    }

    private var episodeLabel: String? {
        if subject.totalEpisodes > 0 {
            return "全 \(subject.totalEpisodes) \(isFilm ? "部" : "话")"
        }
        guard showOngoingFallback else { return nil }
        return isFilm ? "正片" : "连载中"
    }

    private var rowSpacing: CGFloat {
        switch scale {
        case .compact: 7
        case .regular: 8
        case .tv: 12
        }
    }

    private var badgeFontSize: CGFloat {
        switch scale {
        case .compact: 11
        case .regular: 11
        case .tv: 17
        }
    }

    private var textFontSize: CGFloat {
        switch scale {
        case .compact: 12.5
        case .regular: 12.5
        case .tv: 20
        }
    }

    private var dividerHeight: CGFloat {
        switch scale {
        case .compact: 10
        case .regular: 10
        case .tv: 15
        }
    }

    public var body: some View {
        let hasLeading = dateBadgeText != nil || !genres.isEmpty
        let resolvedAccessibility = accessibilityText ?? DokiCinemaMetadataFormatter.heroMetadataLine(
            for: subject,
            maxGenres: maxGenres
        )

        HStack(spacing: rowSpacing) {
            if let dateBadgeText {
                Text(dateBadgeText)
                    .font(.system(size: badgeFontSize, weight: .semibold, design: .rounded).monospacedDigit())
                    .tracking(0.3)
                    .foregroundStyle(.white.opacity(0.94))
                    .padding(.horizontal, scale == .tv ? 10 : 6.5)
                    .padding(.vertical, scale == .tv ? 4 : 2)
                    .background(
                        RoundedRectangle(cornerRadius: scale == .tv ? 7 : 4.5, style: .continuous)
                            .fill(Color.white.opacity(0.12))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: scale == .tv ? 7 : 4.5, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.30), lineWidth: scale == .tv ? 0.9 : 0.65)
                    }
                    .fixedSize()
            }

            if !genres.isEmpty {
                HStack(spacing: scale == .tv ? 7 : 5) {
                    ForEach(Array(genres.enumerated()), id: \.offset) { idx, genre in
                        if idx > 0 {
                            Text("·")
                                .font(.system(size: textFontSize, weight: .bold))
                                .foregroundStyle(.white.opacity(0.38))
                        }
                        Text(genre)
                            .font(.system(size: textFontSize, weight: .medium))
                            .tracking(0.3)
                            .foregroundStyle(.white.opacity(0.90))
                    }
                }
                .lineLimit(1)
            }

            if let episodeLabel {
                if hasLeading {
                    Rectangle()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 1, height: dividerHeight)
                }
                Text(episodeLabel)
                    .font(.system(size: textFontSize, weight: .medium).monospacedDigit())
                    .tracking(0.2)
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
                    .fixedSize()
            }

            if let seasonBadge, !seasonBadge.isEmpty {
                Rectangle()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 1, height: dividerHeight)
                Text(seasonBadge)
                    .font(.system(size: textFontSize, weight: .medium))
                    .foregroundStyle(.white.opacity(0.84))
                    .lineLimit(1)
                    .fixedSize()
            }

            trailing()
        }
        .shadow(color: .black.opacity(0.36), radius: 6, y: 1.5)
        .modifier(OptionalMetadataAccessibilityModifier(label: resolvedAccessibility, isEnabled: Trailing.self == EmptyView.self))
    }
}

public extension DokiCinemaMetadataRow where Trailing == EmptyView {
    init(
        subject: Subject,
        scale: DokiCinemaScale = .regular,
        maxGenres: Int = 3,
        preferFullAirDate: Bool = false,
        airDateOverride: String? = nil,
        showOngoingFallback: Bool = false,
        isFilm: Bool = false,
        seasonBadge: String? = nil,
        accessibilityText: String? = nil
    ) {
        self.init(
            subject: subject,
            scale: scale,
            maxGenres: maxGenres,
            preferFullAirDate: preferFullAirDate,
            airDateOverride: airDateOverride,
            showOngoingFallback: showOngoingFallback,
            isFilm: isFilm,
            seasonBadge: seasonBadge,
            accessibilityText: accessibilityText
        ) {
            EmptyView()
        }
    }
}

private struct OptionalMetadataAccessibilityModifier: ViewModifier {
    let label: String
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled && !label.isEmpty {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
        } else {
            content
        }
    }
}

// MARK: - Discover Hero Reputation & Follow Status Capsule

/// Unified dark frosted capsule for Discover Hero:
/// `★ Bangumi 7.8 · 排名 #421 · ● 已看` (plus optional watching count for tvOS).
public struct DokiHeroReputationCapsule: View {
    public let subject: Subject
    public var badgeTint: Color
    public var hasCollection: Bool
    public var followState: Subject.FollowState
    public var scale: DokiCinemaScale
    public var showWatchingCount: Bool

    public init(
        subject: Subject,
        badgeTint: Color = DokiTheme.accent,
        hasCollection: Bool = false,
        followState: Subject.FollowState = .planned,
        scale: DokiCinemaScale = .regular,
        showWatchingCount: Bool = false
    ) {
        self.subject = subject
        self.badgeTint = badgeTint
        self.hasCollection = hasCollection
        self.followState = followState
        self.scale = scale
        self.showWatchingCount = showWatchingCount
    }

    private var rating: Double { subject.rating ?? 0 }
    private var rank: Int { subject.statistics?.rank ?? 0 }
    private var watching: Int? { showWatchingCount ? subject.statistics?.watching : nil }

    private var hasAnyItem: Bool {
        rating > 0 || rank > 0 || watching != nil || hasCollection
    }

    private var font: Font {
        switch scale {
        case .compact: .caption
        case .regular: .caption
        case .tv: .system(size: 19, weight: .semibold)
        }
    }

    private var starSize: CGFloat {
        switch scale {
        case .compact: 10
        case .regular: 10
        case .tv: 16
        }
    }

    private var hPadding: CGFloat {
        switch scale {
        case .compact: 11
        case .regular: 12
        case .tv: 18
        }
    }

    private var vPadding: CGFloat {
        switch scale {
        case .compact: 5.5
        case .regular: 6
        case .tv: 9
        }
    }

    private var spacing: CGFloat {
        switch scale {
        case .compact: 8
        case .regular: 10
        case .tv: 14
        }
    }

    private var dotColor: Color {
        followState == .watching
            ? DokiTheme.accent
            : Color(dokiHex: "34D399")
    }

    public var body: some View {
        if hasAnyItem {
            HStack(spacing: spacing) {
                if rating > 0 {
                    HStack(spacing: scale == .tv ? 6 : 4) {
                        Image(systemName: "star.fill")
                            .font(.system(size: starSize, weight: .bold))
                            .foregroundStyle(DokiTheme.ratingColor(for: .dark))
                        Text("Bangumi")
                            .font(font.weight(.bold))
                            .foregroundStyle(badgeTint)
                        Text(String(format: "%.1f", rating))
                            .font(font.weight(.heavy).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                }

                if rank > 0 {
                    if rating > 0 { separatorDot }
                    Text("排名 #\(rank)")
                        .font(font.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.86))
                }

                if let watching, watching > 0 {
                    if rating > 0 || rank > 0 { separatorDot }
                    Label("\(watching.formatted()) 人在追", systemImage: "person.2.fill")
                        .font(font.weight(.medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.84))
                        .accessibilityIdentifier("hero-watching")
                }

                if hasCollection {
                    if rating > 0 || rank > 0 || (watching ?? 0) > 0 { separatorDot }
                    HStack(spacing: scale == .tv ? 6 : 4) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: scale == .tv ? 8 : 6, height: scale == .tv ? 8 : 6)
                        Text(followState.title)
                            .font(font.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.92))
                    }
                }
            }
            .lineLimit(1)
            .padding(.horizontal, hPadding)
            .padding(.vertical, vPadding)
            .background(Color.black.opacity(0.46), in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: scale == .tv ? 0.9 : 0.6)
            }
        }
    }

    private var separatorDot: some View {
        Circle()
            .fill(.white.opacity(0.28))
            .frame(width: scale == .tv ? 4 : 3, height: scale == .tv ? 4 : 3)
    }
}

// MARK: - Subject Detail Reputation Strip

/// Unified frameless BGM reputation strip for Subject Detail Hero:
/// Solid `badgeTint` black-text `BGM` badge + `★ 7.8` + `#421` + `xxx 人评分` + tappable `★ 我评 X`.
public struct DokiDetailReputationStrip: View {
    public let subject: Subject
    public var badgeTint: Color
    public var myRate: Int
    public var scale: DokiCinemaScale
    public var onEditRate: (() -> Void)?

    public init(
        subject: Subject,
        badgeTint: Color = DokiTheme.accent,
        myRate: Int = 0,
        scale: DokiCinemaScale = .regular,
        onEditRate: (() -> Void)? = nil
    ) {
        self.subject = subject
        self.badgeTint = badgeTint
        self.myRate = myRate
        self.scale = scale
        self.onEditRate = onEditRate
    }

    private var rating: Double { subject.rating ?? 0 }
    private var rank: Int { subject.statistics?.rank ?? 0 }
    private var ratingCount: Int { subject.statistics?.ratingCount ?? 0 }

    public var body: some View {
        if rating > 0 || myRate > 0 || rank > 0 {
            HStack(spacing: scale == .tv ? 14 : 9) {
                if rating > 0 {
                    HStack(spacing: scale == .tv ? 7 : 5) {
                        Text("BGM")
                            .font(.system(size: scale == .tv ? 14 : 9.5, weight: .black, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, scale == .tv ? 8 : 5)
                            .padding(.vertical, scale == .tv ? 3 : 2)
                            .background(badgeTint, in: RoundedRectangle(cornerRadius: scale == .tv ? 6 : 4, style: .continuous))

                        Image(systemName: "star.fill")
                            .font(.system(size: scale == .tv ? 17 : 11, weight: .bold))
                            .foregroundStyle(DokiTheme.ratingColor(for: .dark))

                        Text(String(format: "%.1f", rating))
                            .font(.system(size: scale == .tv ? 22 : 14, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                }

                if rank > 0 {
                    Text("#\(rank.formatted())")
                        .font(.system(size: scale == .tv ? 19 : 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.76))
                }

                if ratingCount > 0 {
                    Text("\(ratingCount.formatted()) 人评分")
                        .font(.system(size: scale == .tv ? 18 : 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.58))
                }

                if myRate > 0 {
                    myRatePill
                }
            }
            .lineLimit(1)
            .shadow(color: .black.opacity(0.32), radius: 6, y: 1.5)
        }
    }

    @ViewBuilder
    private var myRatePill: some View {
        let label = HStack(spacing: scale == .tv ? 5 : 3.5) {
            Image(systemName: "star.fill")
                .font(.system(size: scale == .tv ? 14 : 9.5, weight: .bold))
            Text("我评 \(myRate)")
                .font(.system(size: scale == .tv ? 17 : 11.5, weight: .bold).monospacedDigit())
        }
        .foregroundStyle(DokiTheme.ratingColor(for: .dark))
        .padding(.horizontal, scale == .tv ? 12 : 8)
        .padding(.vertical, scale == .tv ? 4 : 3)
        .background(DokiTheme.ratingColor(for: .dark).opacity(0.16), in: Capsule())
        .overlay {
            Capsule().strokeBorder(DokiTheme.ratingColor(for: .dark).opacity(0.36), lineWidth: 0.65)
        }

        if let onEditRate {
            Button(action: onEditRate) { label }
                .buttonStyle(.plain)
        } else {
            label
        }
    }
}

// MARK: - Unified Shelf Header Badge Pill

/// Unified rounded capsule badge for shelf headers (`TOP 10`, `3 部可关注`)
/// across macOS, iOS, and tvOS.
public struct DokiShelfBadgePill: View {
    public let text: String
    public var accent: Color
    public var scale: DokiCinemaScale

    public init(
        text: String,
        accent: Color = DokiTheme.accent,
        scale: DokiCinemaScale = .regular
    ) {
        self.text = text
        self.accent = accent
        self.scale = scale
    }

    public var body: some View {
        Text(text)
            .font(scale == .tv ? .system(size: 16, weight: .black).monospacedDigit() : .caption2.weight(.black).monospacedDigit())
            .foregroundStyle(accent)
            .padding(.horizontal, scale == .tv ? 12 : 8)
            .padding(.vertical, scale == .tv ? 4.5 : 3)
            .background(accent.opacity(0.16), in: Capsule())
            .overlay {
                Capsule().strokeBorder(accent.opacity(0.32), lineWidth: scale == .tv ? 0.9 : 0.6)
            }
    }
}

// MARK: - Unified Foreground Embossed TOP 10 Rank Numeral

/// Crisp CoreText vector-stroked foreground rank numeral shared by macOS, iOS,
/// and tvOS TOP 10 cards. Draws stroke beneath the masked theme-color fill so
/// only the clean outer half is visible, with an embossed drop shadow.
public struct DokiTopTenRankBadge<NumberFill: View>: View {
    public let rank: Int
    public var fontSize: CGFloat
    public var strokeWidth: CGFloat
    public var strokeColor: Color
    public var shadowOpacity: Double
    public var shadowRadius: CGFloat
    public var doubleDigitScaleX: CGFloat
    @ViewBuilder public var numberFill: () -> NumberFill

    public init(
        rank: Int,
        fontSize: CGFloat,
        strokeWidth: CGFloat,
        strokeColor: Color = .white.opacity(0.68),
        shadowOpacity: Double = 0.55,
        shadowRadius: CGFloat = 8,
        doubleDigitScaleX: CGFloat = 0.86,
        @ViewBuilder numberFill: @escaping () -> NumberFill
    ) {
        self.rank = rank
        self.fontSize = fontSize
        self.strokeWidth = strokeWidth
        self.strokeColor = strokeColor
        self.shadowOpacity = shadowOpacity
        self.shadowRadius = shadowRadius
        self.doubleDigitScaleX = doubleDigitScaleX
        self.numberFill = numberFill
    }

    private var glyphGeometry: DokiTightGlyph.Geometry {
        let tracking: CGFloat = rank >= 10 ? -(fontSize * 0.068) : 0
        return DokiTightGlyph.geometry(
            for: "\(rank)",
            fontSize: fontSize,
            tracking: tracking
        )
    }

    public var body: some View {
        let glyph = glyphGeometry
        let shape = DokiTightNumeralShape(geometry: glyph)

        ZStack {
            shape
                .stroke(strokeColor, style: StrokeStyle(lineWidth: strokeWidth, lineJoin: .round))
            numberFill()
                .mask(shape)
        }
        .frame(width: glyph.size.width, height: glyph.size.height)
        .compositingGroup()
        .shadow(
            color: .black.opacity(shadowOpacity),
            radius: shadowRadius,
            x: shadowRadius * 0.3,
            y: shadowRadius * 0.3
        )
        .scaleEffect(x: rank >= 10 ? doubleDigitScaleX : 1.0, anchor: .leading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Interactive 1-10 Score Distribution Chart

/// Shared 1–10 Bangumi score distribution histogram:
/// - macOS: hover any bar to inspect exact count & percentage
/// - iOS: tap or drag across bars to inspect exact count & percentage
/// - tvOS: crisp 1–10 labeled gold gradient bars with peak highlight
public struct DokiInteractiveRatingChart: View {
    public let distribution: [String: Int]
    public var totalCount: Int?
    public var barHeight: CGFloat
    public var scale: DokiCinemaScale
    public var ratingGold: Color
    @Binding public var selectedScore: Int?

    @Environment(\.dokiReduceMotion) private var reduceMotion

    public init(
        distribution: [String: Int],
        totalCount: Int? = nil,
        barHeight: CGFloat = 78,
        scale: DokiCinemaScale = .regular,
        ratingGold: Color = DokiTheme.ratingColor(for: .dark),
        selectedScore: Binding<Int?>
    ) {
        self.distribution = distribution
        self.totalCount = totalCount
        self.barHeight = barHeight
        self.scale = scale
        self.ratingGold = ratingGold
        self._selectedScore = selectedScore
    }

    private var pairs: [(score: Int, count: Int)] {
        (1...10).map { score in (score: score, count: max(0, distribution[String(score)] ?? 0)) }
    }

    public var resolvedTotal: Int {
        max(totalCount ?? 0, pairs.reduce(0) { $0 + $1.count })
    }

    public var body: some View {
        let items = pairs
        let maxVal = max(1, items.map(\.count).max() ?? 1)
        let spacing: CGFloat = scale == .tv ? 8 : 5

        HStack(alignment: .bottom, spacing: spacing) {
            ForEach(items, id: \.score) { item in
                let ratio = CGFloat(item.count) / CGFloat(maxVal)
                let isPeak = item.count == maxVal && item.count > 0
                let isSelected = selectedScore == item.score
                let dimmed = selectedScore != nil && !isSelected

                VStack(spacing: scale == .tv ? 6 : 5) {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: scale == .tv ? 6 : 4, style: .continuous)
                            .fill(Color.white.opacity(isSelected ? 0.14 : 0.07))
                            .frame(height: barHeight)

                        if item.count > 0 {
                            RoundedRectangle(cornerRadius: scale == .tv ? 6 : 4, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: isSelected || isPeak
                                            ? [ratingGold, ratingGold.opacity(0.75)]
                                            : [
                                                ratingGold.opacity(item.score >= 8 ? 0.78 : 0.48),
                                                ratingGold.opacity(item.score >= 8 ? 0.45 : 0.25)
                                            ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(height: max(4, barHeight * ratio))
                                .shadow(
                                    color: isSelected ? ratingGold.opacity(0.50) : .clear,
                                    radius: 6
                                )
                        }
                    }
                    .opacity(dimmed ? 0.55 : 1.0)
                    .scaleEffect(y: isSelected && !reduceMotion ? 1.04 : 1.0, anchor: .bottom)

                    Text("\(item.score)")
                        .font(.system(
                            size: scale == .tv ? 13 : 10,
                            weight: isSelected || isPeak ? .bold : .medium
                        ).monospacedDigit())
                        .foregroundStyle(isSelected ? .white : .white.opacity(isPeak ? 0.86 : 0.52))
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                #if os(macOS)
                .onHover { inside in
                    if inside {
                        selectedScore = item.score
                    } else if selectedScore == item.score {
                        selectedScore = nil
                    }
                }
                #elseif os(iOS)
                .onTapGesture {
                    selectedScore = (selectedScore == item.score) ? nil : item.score
                }
                #endif
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.score) 分，\(item.count) 人")
            }
        }
        #if os(iOS)
        .overlay {
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                let width = max(1, geo.size.width)
                                let fraction = min(max(value.location.x / width, 0), 0.999)
                                let bucket = Int(fraction * 10) + 1
                                if selectedScore != bucket {
                                    selectedScore = bucket
                                }
                            }
                    )
            }
        }
        #endif
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selectedScore)
        .accessibilityIdentifier("detail-rating-distribution")
    }
}

// MARK: - Blu-ray Collector Vertical Poster Viewer (All Three Platforms)

/// Shared high-resolution collector vertical cover artwork viewer for macOS,
/// iOS, and tvOS.
public struct DokiSubjectPosterViewer: View {
    public let subject: Subject

    @Environment(\.dismiss) private var dismiss

    public init(subject: Subject) {
        self.subject = subject
    }

    public var body: some View {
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
                            .font(.system(size: headerTitleSize, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if !subject.originalTitle.isEmpty && subject.originalTitle != subject.title {
                            Text(subject.originalTitle)
                                .font(headerSubtitleFont)
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    closeButton
                }

                GeometryReader { geo in
                    let maxH = max(220, geo.size.height)
                    let maxW = max(140, geo.size.width)
                    let posterH = min(maxH, maxW * 1.5)
                    let posterW = posterH / 1.5
                    let shape = RoundedRectangle(cornerRadius: posterCornerRadius, style: .continuous)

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
                            DokiCinemaSurfaces.specularRimGradient(hovering: true),
                            lineWidth: 1.0
                        )
                    }
                    .shadow(color: .black.opacity(0.60), radius: 34, y: 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                Text(footerHint)
                    .font(.system(size: footerFontSize, weight: .medium))
                    .foregroundStyle(.white.opacity(0.46))
            }
            .padding(outerPadding)
        }
        .environment(\.colorScheme, .dark)
        #if os(macOS)
        .frame(minWidth: 640, idealWidth: 780, minHeight: 580, idealHeight: 720)
        #endif
        .accessibilityIdentifier("detail-poster-viewer")
    }

    private var headerTitleSize: CGFloat {
        #if os(tvOS)
        32
        #else
        16
        #endif
    }

    private var headerSubtitleFont: Font {
        #if os(tvOS)
        .system(size: 20)
        #else
        .caption
        #endif
    }

    private var posterCornerRadius: CGFloat {
        #if os(tvOS)
        24
        #else
        16
        #endif
    }

    private var footerFontSize: CGFloat {
        #if os(tvOS)
        18
        #else
        11
        #endif
    }

    private var outerPadding: CGFloat {
        #if os(tvOS)
        48
        #else
        24
        #endif
    }

    private var footerHint: String {
        #if os(macOS)
        "典藏竖版封面 · Esc 关闭"
        #elseif os(tvOS)
        "典藏竖版封面 · 按返回键关闭"
        #else
        "典藏竖版封面 · 点击右上角或下滑关闭"
        #endif
    }

    @ViewBuilder
    private var closeButton: some View {
        #if os(tvOS)
        Button("关闭") {
            dismiss()
        }
        .accessibilityLabel("关闭封面赏析")
        #else
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.14), in: Circle())
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.6)
                }
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .keyboardShortcut(.cancelAction)
        #endif
        .accessibilityLabel("关闭封面赏析")
        #endif
    }
}

// MARK: - Shared Person / Character Stage Policy & Portrait Viewer

public enum DokiCreditStagePolicy {
    /// Few-work credits (typically anime characters with 1–3 appearances) look
    /// repetitive as a 12-tile poster wall; route them to the representative
    /// work's 16:9 widescreen still stage (with a 3-frame collector fallback).
    public static func usesWideStillStage(workCount: Int) -> Bool {
        workCount > 0 && workCount < 4
    }
}

/// Shared high-resolution collector portrait artwork viewer for Person and
/// Character monographs across macOS, iOS, and tvOS.
public struct DokiCreditPortraitViewer: View {
    public let title: String
    public let roleLabel: String
    public let remoteURL: URL?
    public var themeSubject: Subject?

    @Environment(\.dismiss) private var dismiss

    public init(
        title: String,
        roleLabel: String,
        remoteURL: URL?,
        themeSubject: Subject? = nil
    ) {
        self.title = title
        self.roleLabel = roleLabel
        self.remoteURL = remoteURL
        self.themeSubject = themeSubject
    }

    public var body: some View {
        ZStack {
            Color(dokiHex: "0B0C0E").ignoresSafeArea()

            if let themeSubject {
                DokiBlurredArtworkView(
                    assetName: themeSubject.posterAsset,
                    title: themeSubject.title,
                    accentHex: themeSubject.accentHex,
                    remoteURL: themeSubject.preferredHeroPosterURL ?? themeSubject.preferredCardPosterURL,
                    pixelLimit: 180,
                    blurRadius: 48
                )
                .scaleEffect(1.24)
                .opacity(0.56)
                .ignoresSafeArea()
            }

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
                        Text(title)
                            .font(.system(size: headerTitleSize, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(roleLabel)
                            .font(headerSubtitleFont)
                            .foregroundStyle(.white.opacity(0.56))
                            .lineLimit(1)
                    }
                    Spacer()
                    closeButton
                }

                GeometryReader { geo in
                    let maxH = max(220, geo.size.height)
                    let maxW = max(160, geo.size.width)
                    let portraitH = min(maxH, maxW * 1.36)
                    let portraitW = portraitH / 1.36
                    let shape = RoundedRectangle(cornerRadius: portraitCornerRadius, style: .continuous)

                    ZStack {
                        Color(dokiHex: "191E28")
                        DokiPersonAvatarView(
                            title: title,
                            remoteURL: remoteURL,
                            minimumShortEdge: 720,
                            pixelLimit: 1_280
                        )
                    }
                    .frame(width: portraitW, height: portraitH)
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(
                            DokiCinemaSurfaces.specularRimGradient(hovering: true),
                            lineWidth: 1.0
                        )
                    }
                    .shadow(color: .black.opacity(0.60), radius: 34, y: 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                Text(footerHint)
                    .font(.system(size: footerFontSize, weight: .medium))
                    .foregroundStyle(.white.opacity(0.46))
            }
            .padding(outerPadding)
        }
        .environment(\.colorScheme, .dark)
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 680, minHeight: 540, idealHeight: 680)
        #endif
        .accessibilityIdentifier("credit-portrait-viewer")
    }

    private var headerTitleSize: CGFloat {
        #if os(tvOS)
        32
        #else
        16
        #endif
    }

    private var headerSubtitleFont: Font {
        #if os(tvOS)
        .system(size: 20)
        #else
        .caption
        #endif
    }

    private var portraitCornerRadius: CGFloat {
        #if os(tvOS)
        24
        #else
        20
        #endif
    }

    private var footerFontSize: CGFloat {
        #if os(tvOS)
        18
        #else
        11
        #endif
    }

    private var outerPadding: CGFloat {
        #if os(tvOS)
        48
        #else
        24
        #endif
    }

    private var footerHint: String {
        #if os(macOS)
        "高清人物肖像赏析 · 按 Esc 关闭"
        #elseif os(tvOS)
        "高清人物肖像赏析 · 按返回键关闭"
        #else
        "高清人物肖像赏析 · 点击右上角或下滑关闭"
        #endif
    }

    @ViewBuilder
    private var closeButton: some View {
        #if os(tvOS)
        Button("关闭") {
            dismiss()
        }
        .accessibilityLabel("关闭肖像赏析")
        #else
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.14), in: Circle())
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.6)
                }
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .keyboardShortcut(.cancelAction)
        #endif
        .accessibilityLabel("关闭肖像赏析")
        #endif
    }
}
