import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Netflix-inspired TOP 10 card: exact ink-tight vector numeral aligned dead-flush
/// with the bottom edge of a crisp 2:3 poster, with wide layout for rank 10 so
/// double digits are never occluded behind the poster.
struct TVTopTenCard: View {
    let rank: Int
    let subject: Subject
    let focused: Bool

    static let posterWidth: CGFloat = 218
    static let posterHeight: CGFloat = 327
    static let cardHeight: CGFloat = 398
    static let size = CGSize(width: 294, height: cardHeight)

    static func cardWidth(for rank: Int) -> CGFloat {
        let glyph = glyphGeometry(for: rank)
        let overlap: CGFloat = rank >= 10 ? 2 : 8
        let leading = max(rank >= 10 ? 128 : 74, ceil(glyph.size.width) - overlap + (rank >= 10 ? 8 : 6))
        return leading + posterWidth
    }

    private static func glyphGeometry(for rank: Int) -> DokiTightGlyph.Geometry {
        DokiTightGlyph.geometry(
            for: "\(rank)",
            fontSize: 144,
            tracking: rank >= 10 ? -10 : 0
        )
    }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiVisualEffectsLevel) private var visualEffects

    private var ring: Color { TVDesignTokens.focusRing(for: scheme) }
    private var isTopThree: Bool { rank <= 3 }

    private var numeralFill: LinearGradient {
        if isTopThree {
            return scheme == .dark
                ? LinearGradient(
                    colors: [Color.white, Color(dokiHex: "FFB340").opacity(0.92), Color(dokiHex: "FB7299").opacity(0.80)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                : LinearGradient(
                    colors: [Color(dokiHex: "1D1D1F"), Color(dokiHex: "D94170").opacity(0.90)],
                    startPoint: .top,
                    endPoint: .bottom
                )
        }
        return scheme == .dark
            ? LinearGradient(
                colors: [Color.white.opacity(0.84), Color.white.opacity(0.30)],
                startPoint: .top,
                endPoint: .bottom
            )
            : LinearGradient(
                colors: [Color(dokiHex: "1D1D1F").opacity(0.74), Color(dokiHex: "1D1D1F").opacity(0.24)],
                startPoint: .top,
                endPoint: .bottom
            )
    }

    var body: some View {
        let glyph = Self.glyphGeometry(for: rank)
        let totalWidth = Self.cardWidth(for: rank)
        let posterLeading = totalWidth - Self.posterWidth

        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomLeading) {
                // Vector glyph has exact tight ink bounds, so `.bottomLeading` aligns
                // the numeral's bottom pixel dead-flush with the poster's bottom edge.
                DokiTightNumeralShape(geometry: glyph)
                    .fill(numeralFill)
                    .frame(width: glyph.size.width, height: glyph.size.height)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.65 : 0.14), radius: 14, y: 6)
                    .padding(.leading, max(0, posterLeading - glyph.size.width + (rank >= 10 ? 2 : 8)))
                    .accessibilityHidden(true)

                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        remoteURL: subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: DokiArtworkView.cardPosterPixelLimit
                    )
                    .frame(width: Self.posterWidth, height: Self.posterHeight)
                    .clipShape(RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if let rating = subject.rating, rating > 0 {
                            HStack(spacing: 4) {
                                Text("★")
                                    .foregroundStyle(TVDesignTokens.rating(for: .dark))
                                Text(String(format: "%.1f", rating))
                                    .foregroundStyle(.white)
                            }
                            .font(.system(size: 16, weight: .bold))
                            .monospacedDigit()
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.76), in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                            .padding(10)
                        }
                    }
                    .overlay {
                        if focused {
                            RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous)
                                .strokeBorder(ring, lineWidth: 3.5)
                        } else {
                            RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous)
                                .strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                        }
                    }
                    .shadow(
                        color: visualEffects.disablesShadows ? .clear : TVDesignTokens.focusShadow(for: scheme, focused: focused),
                        radius: focused ? 24 : 10,
                        y: focused ? 11 : 5
                    )
                }
            }
            .frame(width: totalWidth, height: Self.posterHeight, alignment: .bottomLeading)

            Text(subject.title)
                .font(DokiType.cardTitle)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .frame(width: Self.posterWidth, height: 56, alignment: .topLeading)
                .padding(.leading, posterLeading)
        }
        .frame(width: totalWidth, height: Self.cardHeight, alignment: .topLeading)
    }
}

struct TVScheduleCard: View {
    let item: DiscoveryScheduleItem
    let focused: Bool
    static let size = CGSize(width: 230, height: 411)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiVisualEffectsLevel) private var visualEffects

    private var ring: Color {
        if item.isNext { return TVDesignTokens.accent(for: scheme) }
        return TVDesignTokens.focusRing(for: scheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                DokiArtworkView(
                    assetName: item.subject.posterAsset,
                    title: item.subject.title,
                    accentHex: item.subject.accentHex,
                    remoteURL: item.subject.preferredCardPosterURL,
                    retainWhileLoading: true,
                    pixelLimit: DokiArtworkView.cardPosterPixelLimit
                )
                .frame(width: 230, height: 345)
                .clipShape(RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous))

                LinearGradient(
                    colors: [.black.opacity(0.32), .clear, .clear, .black.opacity(0.50)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous))

                VStack {
                    HStack {
                        HStack(spacing: 6) {
                            if item.isNext {
                                Circle().fill(TVDesignTokens.accent(for: .dark)).frame(width: 8, height: 8)
                            }
                            Text(item.timeLabel)
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                .monospacedDigit()
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                        Spacer()
                    }
                    Spacer()
                    HStack {
                        Text(item.statusLabel)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(
                                item.isNext ? TVDesignTokens.accent(for: .dark).opacity(0.94) : Color.black.opacity(0.72),
                                in: Capsule()
                            )
                            .overlay(Capsule().strokeBorder(.white.opacity(item.isNext ? 0.25 : 0.14), lineWidth: 1))
                        Spacer()
                    }
                }
                .padding(10)
            }
            .frame(width: 230, height: 345)
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous)
                        .strokeBorder(ring, lineWidth: 3.5)
                } else if item.isNext {
                    RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous)
                        .strokeBorder(TVDesignTokens.accent(for: scheme).opacity(0.78), lineWidth: 2)
                } else {
                    RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous)
                        .strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                }
            }
            .shadow(
                color: visualEffects.disablesShadows ? .clear : TVDesignTokens.focusShadow(for: scheme, focused: focused),
                radius: focused ? 22 : 10,
                y: focused ? 10 : 5
            )

            Text(item.subject.title)
                .font(DokiType.cardTitle)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .frame(width: 228, height: 56, alignment: .topLeading)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}

struct TVDarkHorseCard: View {
    let subject: Subject
    let model: AppModel
    let focused: Bool
    static let size = CGSize(width: 420, height: 318)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiVisualEffectsLevel) private var visualEffects

    private var ring: Color { TVDesignTokens.focusRing(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DokiLandscapeArtwork(subject: subject, wideState: model.wideArtworkState(for: subject))
                .frame(width: 420, height: 236)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if let rating = subject.rating, rating > 0 {
                        HStack(spacing: 5) {
                            Text("★").foregroundStyle(TVDesignTokens.rating(for: .dark))
                            Text(String(format: "%.1f", rating)).foregroundStyle(.white)
                        }
                        .font(.system(size: 18, weight: .bold))
                        .monospacedDigit()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                        .padding(12)
                    }
                }
                .overlay {
                    if focused {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(ring, lineWidth: 3.5)
                    } else {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                    }
                }
                .shadow(
                    color: visualEffects.disablesShadows ? .clear : TVDesignTokens.focusShadow(for: scheme, focused: focused),
                    radius: focused ? 24 : 10,
                    y: focused ? 10 : 5
                )

            Text(subject.title)
                .font(DokiType.cardTitle)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(width: 416, alignment: .leading)

            let meta = [
                subject.genres.prefix(2).joined(separator: " / "),
                subject.year > 0 ? String(subject.year) : nil
            ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            Text(meta.isEmpty ? "口碑黑马" : meta)
                .font(DokiType.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 416, alignment: .leading)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .task(id: [subject.id, model.hubURLString, model.wideArtworkTriggerKey(for: subject.id)]) {
            await model.prepareWideArtwork(subject.id)
        }
    }
}

struct TVEditorialCollectionCard: View {
    let collection: DiscoveryEditorialCollection
    let subjects: [Subject]
    var coverSubject: Subject? = nil
    let focused: Bool
    let model: AppModel
    static let size = CGSize(width: 520, height: 340)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiVisualEffectsLevel) private var visualEffects

    private var ring: Color {
        scheme == .dark ? .white : Color.primary.opacity(0.85)
    }

    var body: some View {
        let lead = coverSubject ?? subjects.first
        let tint = Color(dokiHex: collection.accentHex)

        ZStack(alignment: .bottomLeading) {
            if let lead {
                DokiLandscapeArtwork(subject: lead, wideState: model.wideArtworkState(for: lead))
            } else {
                // No preview entries (still loading or offline): keep an
                // editorial texture instead of a flat color block.
                ZStack {
                    LinearGradient(
                        colors: [tint.opacity(0.72), tint.opacity(0.30), Color.black.opacity(0.62)],
                        startPoint: .topTrailing,
                        endPoint: .bottomLeading
                    )
                    RadialGradient(
                        colors: [.white.opacity(0.16), .clear],
                        center: .topTrailing,
                        startRadius: 6,
                        endRadius: 300
                    )
                    Image(systemName: "sparkles")
                        .font(.system(size: 128, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.16))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, 16)
                        .padding(.trailing, 30)
                        .accessibilityHidden(true)
                }
            }

            LinearGradient(
                colors: [.black.opacity(0.35), tint.opacity(0.75), Color.black.opacity(0.88)],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )

            HStack(alignment: .bottom, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "laurel.leading")
                        Text(collection.badge)
                            .font(.system(size: 18, weight: .bold))
                        Image(systemName: "laurel.trailing")
                    }
                    .foregroundStyle(.white.opacity(0.92))

                    Text(collection.title)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    Text(collection.subtitle)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: -18) {
                    ForEach(Array(subjects.prefix(3).enumerated()), id: \.element.id) { idx, item in
                        DokiArtworkView(
                            assetName: item.posterAsset,
                            title: item.title,
                            accentHex: item.accentHex,
                            remoteURL: item.preferredCardPosterURL,
                            retainWhileLoading: true,
                            pixelLimit: 320
                        )
                        .frame(width: 96, height: 144)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(.white.opacity(0.28), lineWidth: 1)
                        }
                        .rotationEffect(.degrees(Double(idx - 1) * 4))
                        .zIndex(Double(3 - idx))
                    }
                }
            }
            .padding(26)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(focused ? ring : .white.opacity(0.16), lineWidth: focused ? 4 : 1)
        }
        .shadow(
            color: visualEffects.disablesShadows ? .clear : .black.opacity(focused ? 0.48 : 0.2),
            radius: focused ? 24 : 10,
            y: focused ? 10 : 5
        )
        .task(id: lead.map { "\($0.id)|\(model.wideArtworkTriggerKey(for: $0.id))" } ?? "") {
            guard let lead, lead.isRealCatalog else { return }
            await model.prepareWideArtwork(lead.id)
        }
    }
}

struct TVStudioBrandCard: View {
    let studio: DiscoveryStudio
    let subjects: [Subject]
    let focused: Bool
    static let size = CGSize(width: 420, height: 200)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiVisualEffectsLevel) private var visualEffects

    private var ring: Color {
        scheme == .dark ? .white : Color.primary.opacity(0.85)
    }

    var body: some View {
        let tint = Color(dokiHex: studio.accentHex)

        ZStack(alignment: .trailing) {
            LinearGradient(
                colors: [Color(white: 0.10), tint.opacity(0.46)],
                startPoint: .leading,
                endPoint: .trailing
            )

            HStack(spacing: 10) {
                ForEach(Array(subjects.prefix(4))) { item in
                    DokiArtworkView(
                        assetName: item.posterAsset,
                        title: item.title,
                        accentHex: item.accentHex,
                        remoteURL: item.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 320
                    )
                    .frame(width: 82, height: 124)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(.white.opacity(0.20), lineWidth: 0.75)
                    }
                }
            }
            .rotationEffect(.degrees(16))
            .offset(x: 56, y: 18)

            LinearGradient(
                colors: [Color.black.opacity(0.88), Color.black.opacity(0.56), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(studio.name)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
                Text(studio.englishName)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                Spacer(minLength: 4)
                Text(studio.tagline)
                    .font(.system(size: 18))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(2)
            }
            .padding(22)
            .frame(maxWidth: 250, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(focused ? ring : .white.opacity(0.16), lineWidth: focused ? 4 : 1)
        }
        .shadow(
            color: visualEffects.disablesShadows ? .clear : .black.opacity(focused ? 0.45 : 0.18),
            radius: focused ? 22 : 10,
            y: focused ? 10 : 4
        )
    }
}

struct TVRankingMosaicCard: View {
    let ranking: DiscoveryRanking
    let subjects: [Subject]
    let focused: Bool
    static let size = CGSize(width: 380, height: 380)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiVisualEffectsLevel) private var visualEffects

    private var ring: Color {
        scheme == .dark ? .white : Color.primary.opacity(0.85)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(white: 0.1)

            HStack(alignment: .top, spacing: 8) {
                ForEach(0..<5, id: \.self) { column in
                    VStack(spacing: 8) {
                        ForEach(0..<3, id: \.self) { row in
                            let idx = column * 3 + row
                            if !subjects.isEmpty {
                                let item = subjects[idx % subjects.count]
                                DokiArtworkView(
                                    assetName: item.posterAsset,
                                    title: item.title,
                                    accentHex: item.accentHex,
                                    remoteURL: item.preferredCardPosterURL,
                                    retainWhileLoading: true,
                                    pixelLimit: 240
                                )
                                .frame(width: 82, height: 122)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                        }
                    }
                    .offset(y: column.isMultiple(of: 2) ? -18 : -44)
                }
            }
            .frame(width: 380, height: 380, alignment: .top)

            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.30),
                    .init(color: .black.opacity(0.90), location: 0.86)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(ranking.badge)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Color(dokiHex: ranking.accentHex))
                Text(ranking.title)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
                Text(ranking.subtitle)
                    .font(.system(size: 18))
                    .foregroundStyle(.white.opacity(0.80))
                    .lineLimit(1)
            }
            .padding(24)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(focused ? ring : .white.opacity(0.14), lineWidth: focused ? 4 : 1)
        }
        .shadow(
            color: visualEffects.disablesShadows ? .clear : .black.opacity(focused ? 0.45 : 0.18),
            radius: focused ? 22 : 10,
            y: focused ? 10 : 4
        )
    }
}

struct TVGenreFanCard: View {
    let genre: DiscoveryGenreEntry
    let posters: [URL]
    let focused: Bool
    static let size = CGSize(width: 300, height: 140)

    @Environment(\.colorScheme) private var scheme

    private var ring: Color {
        scheme == .dark ? .white : Color.primary.opacity(0.85)
    }

    var body: some View {
        let tint = Color(dokiHex: genre.accentHex)

        HStack(spacing: 18) {
            ZStack {
                if posters.isEmpty {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.opacity(0.28))
                        .frame(width: 62, height: 92)
                        .overlay {
                            Image(systemName: "sparkles")
                                .font(.title2)
                                .foregroundStyle(tint)
                        }
                } else {
                    ForEach(Array(posters.prefix(3).enumerated()), id: \.offset) { idx, url in
                        DokiArtworkView(
                            assetName: nil,
                            title: genre.title,
                            accentHex: genre.accentHex,
                            remoteURL: url,
                            retainWhileLoading: true,
                            pixelLimit: 240
                        )
                        .frame(width: 58, height: 86)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(.white.opacity(0.24), lineWidth: 0.75)
                        }
                        .rotationEffect(.degrees(Double(idx - 1) * 8))
                        .offset(x: CGFloat(idx - 1) * 11, y: CGFloat(abs(idx - 1)) * 3)
                    }
                }
            }
            .frame(width: 96, height: 100)

            VStack(alignment: .leading, spacing: 4) {
                Text(genre.title)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.primary)
                Text(genre.blurb)
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(TVDesignTokens.surface1(for: scheme))
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(scheme == .dark ? 0.24 : 0.12), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(focused ? TVDesignTokens.focusRing(for: scheme) : tint.opacity(scheme == .dark ? 0.36 : 0.26), lineWidth: focused ? 3.5 : 1)
        }
        .shadow(
            color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
            radius: focused ? 20 : 8,
            y: focused ? 9 : 4
        )
    }
}

struct TVCreatorCircleCard: View {
    let creator: DiscoveryCreator
    let avatarURL: URL?
    let focused: Bool
    static let size = CGSize(width: 200, height: 278)

    @Environment(\.colorScheme) private var scheme

    private var ring: Color {
        scheme == .dark ? .white : Color.primary.opacity(0.85)
    }

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if let avatarURL {
                    DokiArtworkView(
                        assetName: nil,
                        title: creator.name,
                        accentHex: "FB7299",
                        remoteURL: avatarURL,
                        retainWhileLoading: true,
                        imageAlignment: .top,
                        pixelLimit: 400
                    )
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [Color(dokiHex: "2D2E38"), Color(dokiHex: "1C1D24")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Text(String(creator.name.prefix(1)))
                            .font(.system(size: 48, weight: .bold))
                            .foregroundStyle(.white.opacity(0.86))
                    }
                }
            }
            .frame(width: 200, height: 200)
            .clipShape(Circle())
            .overlay {
                Circle().strokeBorder(focused ? ring : Color.primary.opacity(0.16), lineWidth: focused ? 4 : 1)
            }
            .shadow(color: .black.opacity(focused ? 0.42 : 0), radius: 18, y: 8)

            VStack(spacing: 2) {
                Text(creator.name)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(creator.role) · \(creator.signature)")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
    }
}

struct TVRandomBoxSheet: View {
    let model: AppModel
    let onOpenSubject: (Subject) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var currentPick: DiscoveryRandomPick?

    init(model: AppModel, initialPick: DiscoveryRandomPick?, onOpenSubject: @escaping (Subject) -> Void) {
        self.model = model
        self.onOpenSubject = onOpenSubject
        _currentPick = State(initialValue: initialPick)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("手气不错 · 随机推荐")
                .font(.title2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("random-box-heading")

            if let pick = currentPick {
                HStack(spacing: 44) {
                    DokiArtworkView(
                        assetName: pick.subject.posterAsset,
                        title: pick.subject.title,
                        accentHex: pick.subject.accentHex,
                        remoteURL: pick.subject.preferredCardPosterURL,
                        pixelLimit: 600
                    )
                    .id(pick.subject.id)
                    .frame(width: 240, height: 360)
                    .clipShape(RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous))
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 16) {
                        Text(pick.subject.title)
                            .font(.system(size: 40, weight: .bold))
                            .lineLimit(3)
                            .minimumScaleFactor(0.8)
                            .accessibilityIdentifier("random-box-title-\(pick.subject.id)")

                        Text(pick.reason)
                            .font(.system(size: 25, weight: .medium))
                            .foregroundStyle(.secondary)

                        Group {
                            if model.isSynopsisResolving(for: pick.subject) {
                                DokiSynopsisSkeleton()
                                    .frame(width: 320, alignment: .leading)
                                    .transition(.opacity)
                            } else {
                                let synopsis = model.displaySynopsis(for: pick.subject)
                                if !synopsis.isEmpty {
                                    Text(synopsis)
                                        .font(.system(size: 24))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(5)
                                        .transition(.opacity)
                                }
                            }
                        }
                        .animation(.easeOut(duration: 0.2), value: model.isSynopsisResolving(for: pick.subject))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("暂无可抽取番剧")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 180, alignment: .center)
            }

            HStack(spacing: 24) {
                if let pick = currentPick {
                    Button("查看详情") {
                        onOpenSubject(pick.subject)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("random-box-open")
                }

                Button(currentPick == nil ? "重试" : "换一部") {
                    if let replacement = model.pickDiscoveryRandomBox(excluding: currentPick?.subject.id) {
                        currentPick = replacement
                    }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("random-box-reroll")

                Button("关闭") { dismiss() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("random-box-close")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .tint(nil)
        }
        .frame(width: 960)
        .padding(48)
        .presentationSizing(.fitted)
        .task(id: "\(currentPick?.subject.id ?? "")|\(model.tmdbLanguage)|\(model.serviceConfigurationRevision)") {
            guard let pick = currentPick, model.needsChineseSynopsis(for: pick.subject) else { return }
            await model.enrichSubjectMetadataIfNeeded(pick.subject.id)
        }
    }
}

struct TVDiscoverLayoutSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(DiscoverySectionID.allCases) { section in
                    let visible = model.discoverySectionLayout.isVisible(section)
                    Button {
                        model.setDiscoverySectionVisible(section, !visible)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(section.title)
                                    .font(.headline)
                                Text(section.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: visible ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(visible ? DokiTheme.accent : .secondary)
                        }
                    }
                    .accessibilityIdentifier("layout-toggle-\(section.rawValue)")
                }
                Section {
                    Button("恢复默认布局") {
                        model.resetDiscoveryLayout()
                    }
                    .accessibilityIdentifier("layout-reset-button")
                }
            }
            .navigationTitle("自定义首页栏目")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("layout-done-button")
                }
            }
        }
    }
}
