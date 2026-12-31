import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore
#if os(macOS)
import AppKit
#endif

struct SharedScheduleStripCard: View {
    let item: DiscoveryScheduleItem
    var width: CGFloat = 128
    var height: CGFloat = 192
    #if os(macOS)
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var hovering = false
    #endif

    var body: some View {
        NavigationLink(value: AppRoute.subject(item.subject.id)) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    DokiArtworkView(
                        assetName: item.subject.posterAsset,
                        title: item.subject.title,
                        accentHex: item.subject.accentHex,
                        remoteURL: item.subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 480,
                        animateTransition: true
                    )
                    #if os(macOS)
                    .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)
                    .frame(width: width, height: height)
                    #else
                    .frame(width: width, height: height)
                    #endif

                    #if os(macOS)
                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.48)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 52)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
                    #endif

                    VStack {
                        if item.hasDistinctTimeBadge {
                            HStack(spacing: 4) {
                                HStack(spacing: 4) {
                                    if item.isNext {
                                        Circle()
                                            .fill(DokiTheme.accent)
                                            .frame(width: 6, height: 6)
                                    }
                                    Text(item.timeLabel)
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                #if os(macOS)
                                .background {
                                    if reduceTransparency {
                                        Capsule().fill(Color.black.opacity(item.isNext ? 0.84 : 0.68))
                                    } else {
                                        Capsule()
                                            .fill(.ultraThinMaterial)
                                            .overlay(Capsule().fill(Color.black.opacity(item.isNext ? 0.44 : 0.34)))
                                    }
                                }
                                .overlay {
                                    Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                                }
                                #else
                                .background(item.isNext ? Color.black.opacity(0.84) : Color.black.opacity(0.65), in: Capsule())
                                #endif
                                Spacer()
                            }
                        }
                        Spacer()
                        HStack {
                            Text(item.statusLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                #if os(macOS)
                                .background {
                                    if item.isNext {
                                        Capsule().fill(DokiTheme.accent.opacity(0.92))
                                    } else if reduceTransparency {
                                        Capsule().fill(Color.black.opacity(0.68))
                                    } else {
                                        Capsule()
                                            .fill(.ultraThinMaterial)
                                            .overlay(Capsule().fill(Color.black.opacity(0.36)))
                                    }
                                }
                                .overlay {
                                    if !item.isNext {
                                        Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                                    }
                                }
                                #else
                                .background(item.isNext ? DokiTheme.accent.opacity(0.9) : Color.black.opacity(0.62), in: Capsule())
                                #endif
                            Spacer()
                        }
                    }
                    .padding(7)
                }
                .frame(width: width, height: height)
                #if os(macOS)
                .clipShape(RoundedRectangle(cornerRadius: MacDesignTokens.discoverPosterRadius, style: .continuous))
                #else
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                #endif
                .overlay {
                    #if os(macOS)
                    RoundedRectangle(cornerRadius: MacDesignTokens.discoverPosterRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(hovering ? 0.42 : 0.22),
                                    Color.white.opacity(hovering ? 0.14 : 0.05)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: hovering ? 1.15 : 0.65
                        )
                    #else
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                    #endif
                }
                #if os(macOS)
                .shadow(
                    color: .black.opacity(hovering ? 0.42 : 0.24),
                    radius: hovering ? 16 : 8,
                    y: hovering ? 6 : 3
                )
                .scaleEffect(hovering && !reduceMotion ? 1.02 : 1.0)
                #endif

                Text(item.subject.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(width: width, alignment: .leading)
            }
        }
        #if os(macOS)
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.976))
        .macDebouncedHover(isHovering: $hovering)
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityIdentifier("schedule-\(item.subject.id)")
    }
}

struct SharedWishAlertCard: View {
    let alert: DiscoveryWishAlert
    var width: CGFloat = 124
    var height: CGFloat = 186
    #if os(macOS)
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var hovering = false
    #endif

    var body: some View {
        NavigationLink(value: AppRoute.subject(alert.subject.id)) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    DokiArtworkView(
                        assetName: alert.subject.posterAsset,
                        title: alert.subject.title,
                        accentHex: alert.subject.accentHex,
                        remoteURL: alert.subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 480,
                        animateTransition: true
                    )
                    #if os(macOS)
                    .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)
                    .frame(width: width, height: height)
                    #else
                    .frame(width: width, height: height)
                    #endif

                    #if os(macOS)
                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.48)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 52)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
                    #endif

                    Text(alert.badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        #if os(macOS)
                        .background {
                            if reduceTransparency {
                                Capsule().fill(Color.black.opacity(0.72))
                            } else {
                                Capsule()
                                    .fill(.ultraThinMaterial)
                                    .overlay(Capsule().fill(Color.black.opacity(0.36)))
                            }
                        }
                        .overlay {
                            Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                        }
                        .padding(7)
                        #else
                        .background(.black.opacity(0.76), in: Capsule())
                        .padding(6)
                        #endif
                }
                .frame(width: width, height: height)
                #if os(macOS)
                .clipShape(RoundedRectangle(cornerRadius: MacDesignTokens.discoverPosterRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: MacDesignTokens.discoverPosterRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(hovering ? 0.40 : 0.20),
                                    Color.white.opacity(hovering ? 0.12 : 0.04)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: hovering ? 1.1 : 0.65
                        )
                }
                .shadow(
                    color: .black.opacity(hovering ? 0.42 : 0.24),
                    radius: hovering ? 16 : 8,
                    y: hovering ? 6 : 3
                )
                .scaleEffect(hovering && !reduceMotion ? 1.02 : 1.0)
                #else
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                #endif

                Text(alert.subject.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(width: width, alignment: .leading)
            }
        }
        #if os(macOS)
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.976))
        .macDebouncedHover(isHovering: $hovering)
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityIdentifier("wish-alert-\(alert.subject.id)")
    }
}

struct SharedDarkHorseCard: View {
    let subject: Subject
    let model: AppModel
    static let width: CGFloat = 280
    static let height = width * 9 / 16
    #if os(macOS)
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false
    #endif

    var body: some View {
        NavigationLink(value: AppRoute.subject(subject.id)) {
            VStack(alignment: .leading, spacing: 6) {
                DokiLandscapeArtwork(subject: subject, wideState: model.wideArtworkState(for: subject))
                    #if os(macOS)
                    .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)
                    #endif
                    .frame(width: Self.width, height: Self.height)
                    #if os(macOS)
                    .clipShape(RoundedRectangle(cornerRadius: MacDesignTokens.discoverStillRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: MacDesignTokens.discoverStillRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(hovering ? 0.40 : 0.22),
                                        Color.white.opacity(hovering ? 0.14 : 0.05)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: hovering ? 1.15 : 0.65
                            )
                    }
                    .scaleEffect(hovering && !reduceMotion ? 1.018 : 1.0)
                    #else
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if let rating = subject.rating, rating > 0 {
                            Label(String(format: "%.1f", rating), systemImage: "star.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.72), in: Capsule())
                                .padding(8)
                        }
                    }
                    #endif

                Text(subject.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(width: Self.width, alignment: .leading)

                let metaParts: [String] = {
                    var parts: [String] = []
                    #if os(macOS)
                    if let rating = subject.rating, rating > 0 {
                        parts.append(String(format: "★ %.1f", rating))
                    }
                    #endif
                    let genres = subject.genres.prefix(2).joined(separator: " / ")
                    if !genres.isEmpty { parts.append(genres) }
                    if subject.year > 0 { parts.append(String(subject.year)) }
                    return parts
                }()
                let meta = metaParts.joined(separator: " · ")
                if !meta.isEmpty {
                    Text(meta)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: Self.width, alignment: .leading)
                }
            }
            .contentShape(Rectangle())
        }
        #if os(macOS)
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.98))
        .macDebouncedHover(isHovering: $hovering)
        #else
        .buttonStyle(.plain)
        #endif
        .task(id: [subject.id, model.wideArtworkTriggerKey(for: subject.id)]) {
            await model.prepareWideArtwork(subject.id)
        }
        .accessibilityIdentifier("dark-horse-\(subject.id)")
    }
}

struct SharedEditorialCollectionCard: View {
    let collection: DiscoveryEditorialCollection
    let subjects: [Subject]
    var coverSubject: Subject? = nil
    var width: CGFloat = 340
    var model: AppModel? = nil
    #if os(macOS)
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false
    #endif

    var body: some View {
        let lead = coverSubject ?? subjects.first
        let wideState: WideArtworkState? = if let lead, let model {
            model.wideArtworkState(for: lead)
        } else {
            nil
        }
        let tint = Color(dokiHex: collection.accentHex)
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: AppRoute.discoveryCollection(collection.id)) {
                ZStack(alignment: .bottom) {
                    if let lead {
                        Group {
                            if let wideState {
                                DokiLandscapeArtwork(subject: lead, wideState: wideState)
                            } else {
                                DokiArtworkView(
                                    assetName: lead.backdropAsset ?? lead.posterAsset,
                                    title: lead.title,
                                    accentHex: collection.accentHex,
                                    remoteURL: lead.backdropURL ?? lead.preferredCardPosterURL,
                                    retainWhileLoading: true,
                                    pixelLimit: 780,
                                    animateTransition: true
                                )
                            }
                        }
                        #if os(macOS)
                        .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)
                        #endif
                    } else {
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
                                endRadius: 260
                            )
                            Image(systemName: "sparkles")
                                .font(.system(size: 104, weight: .ultraLight))
                                .foregroundStyle(.white.opacity(0.16))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                .padding(.top, 12)
                                .padding(.trailing, 22)
                                .accessibilityHidden(true)
                        }
                    }
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.45), tint.opacity(0.92)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    VStack(spacing: 6) {
                        HStack(spacing: 10) {
                            Image(systemName: "laurel.leading")
                                .font(.system(size: 26, weight: .semibold))
                            VStack(spacing: 3) {
                                Text(collection.badge)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white.opacity(0.88))
                                Text(collection.title)
                                    .font(.title3.weight(.bold))
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                            }
                            Image(systemName: "laurel.trailing")
                                .font(.system(size: 26, weight: .semibold))
                        }
                        .foregroundStyle(.white)

                        Text(collection.subtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.86))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
                .frame(width: width, height: 184)
                .clipped()
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                if subjects.isEmpty {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.white.opacity(0.14))
                            .frame(width: (width - 48) / 3, height: 106)
                            .overlay {
                                Image(systemName: "photo")
                                    .font(.system(size: 20, weight: .light))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                            .accessibilityHidden(true)
                    }
                }
                ForEach(Array(subjects.prefix(3))) { item in
                    NavigationLink(value: AppRoute.subject(item.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            DokiArtworkView(
                                assetName: item.posterAsset,
                                title: item.title,
                                accentHex: item.accentHex,
                                remoteURL: item.preferredCardPosterURL,
                                retainWhileLoading: true,
                                pixelLimit: 400
                            )
                            .frame(width: (width - 48) / 3, height: 106)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                            Text(item.title)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.94))
                                .lineLimit(1)
                                .frame(width: (width - 48) / 3, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .frame(width: width, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [tint.opacity(0.92), tint.opacity(0.68)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        .frame(width: width)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            #if os(macOS)
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(hovering ? 0.34 : 0.14), lineWidth: hovering ? 1.15 : 0.75)
            #else
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
            #endif
        }
        #if os(macOS)
        .scaleEffect(hovering && !reduceMotion ? 1.016 : 1.0)
        .macDebouncedHover(isHovering: $hovering)
        #endif
        .task(id: lead.map { "\($0.id)|\(model?.wideArtworkTriggerKey(for: $0.id) ?? "")" } ?? "") {
            guard let model, let lead, lead.isRealCatalog else { return }
            await model.prepareWideArtwork(lead.id)
        }
        .accessibilityIdentifier("editorial-collection-\(collection.id)")
    }
}

struct SharedStudioBrandCard: View {
    let studio: DiscoveryStudio
    let subjects: [Subject]
    var width: CGFloat = 296
    var height: CGFloat = 138
    #if os(macOS)
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false
    #endif

    var body: some View {
        let tint = Color(dokiHex: studio.accentHex)
        NavigationLink(value: AppRoute.discoveryStudio(studio.id)) {
            ZStack(alignment: .trailing) {
                LinearGradient(
                    colors: [Color(white: 0.10), tint.opacity(0.42)],
                    startPoint: .leading,
                    endPoint: .trailing
                )

                HStack(spacing: 8) {
                    ForEach(Array(subjects.prefix(4))) { item in
                        DokiArtworkView(
                            assetName: item.posterAsset,
                            title: item.title,
                            accentHex: item.accentHex,
                            remoteURL: item.preferredCardPosterURL,
                            retainWhileLoading: true,
                            pixelLimit: 320,
                            animateTransition: true
                        )
                        .frame(width: 58, height: 88)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                        }
                    }
                }
                #if os(macOS)
                .rotationEffect(.degrees(hovering && !reduceMotion ? 11.5 : 16))
                .offset(
                    x: hovering && !reduceMotion ? 32 : 42,
                    y: hovering && !reduceMotion ? 8 : 12
                )
                #else
                .rotationEffect(.degrees(16))
                .offset(x: 42, y: 12)
                #endif

                LinearGradient(
                    colors: [Color.black.opacity(0.84), Color.black.opacity(0.55), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(studio.name)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text(studio.englishName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer(minLength: 4)
                    Text(studio.tagline)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2)
                }
                .padding(14)
                .frame(maxWidth: width * 0.56, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                #if os(macOS)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(hovering ? 0.34 : 0.14), lineWidth: hovering ? 1.15 : 0.75)
                #else
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
                #endif
            }
            #if os(macOS)
            .scaleEffect(hovering && !reduceMotion ? 1.018 : 1.0)
            #endif
        }
        #if os(macOS)
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.98))
        .macDebouncedHover(isHovering: $hovering)
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityIdentifier("studio-card-\(studio.id)")
    }
}

struct SharedRankingMosaicCard: View {
    let ranking: DiscoveryRanking
    let subjects: [Subject]
    var size: CGFloat = 248
    #if os(macOS)
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false
    #endif

    var body: some View {
        NavigationLink(value: AppRoute.discoveryRanking(ranking.id)) {
            ZStack(alignment: .bottomLeading) {
                Color(white: 0.1)

                HStack(alignment: .top, spacing: 6) {
                    ForEach(0..<3, id: \.self) { column in
                        VStack(spacing: 6) {
                            ForEach(0..<2, id: \.self) { row in
                                let idx = column * 2 + row
                                if !subjects.isEmpty {
                                    let item = subjects[idx % subjects.count]
                                    DokiArtworkView(
                                        assetName: item.posterAsset,
                                        title: item.title,
                                        accentHex: item.accentHex,
                                        remoteURL: item.preferredCardPosterURL,
                                        retainWhileLoading: true,
                                        pixelLimit: 240,
                                        animateTransition: true
                                    )
                                    .frame(width: size * 0.34, height: size * 0.50)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                            }
                        }
                        #if os(macOS)
                        .offset(
                            y: column.isMultiple(of: 2)
                                ? (hovering && !reduceMotion ? -15 : -10)
                                : (hovering && !reduceMotion ? -22 : -28)
                        )
                        #else
                        .offset(y: column.isMultiple(of: 2) ? -10 : -28)
                        #endif
                    }
                }
                #if os(macOS)
                .scaleEffect(hovering && !reduceMotion ? 1.04 : 1.0)
                #endif
                .frame(width: size, height: size, alignment: .top)

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.28),
                        .init(color: .black.opacity(0.88), location: 0.86)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(ranking.badge)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color(dokiHex: ranking.accentHex))
                    Text(ranking.title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text(ranking.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                }
                .padding(16)
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                #if os(macOS)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(hovering ? 0.32 : 0.12), lineWidth: hovering ? 1.15 : 0.75)
                #else
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.75)
                #endif
            }
            #if os(macOS)
            .scaleEffect(hovering && !reduceMotion ? 1.018 : 1.0)
            #endif
        }
        #if os(macOS)
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.98))
        .macDebouncedHover(isHovering: $hovering)
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityIdentifier("ranking-card-\(ranking.id)")
    }
}

struct SharedGenreFanCard: View {
    let genre: DiscoveryGenreEntry
    let posters: [URL]
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    #if os(macOS)
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false
    #endif

    var body: some View {
        let tint = Color(dokiHex: genre.accentHex)
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    if posters.isEmpty {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(tint.opacity(0.28))
                            .frame(width: 40, height: 58)
                            .overlay {
                                Image(systemName: "sparkles")
                                    .font(.caption)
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
                                pixelLimit: 240,
                                animateTransition: true
                            )
                            .frame(width: 38, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(.white.opacity(0.24), lineWidth: 0.5)
                            }
                            #if os(macOS)
                            .shadow(color: .black.opacity(0.36), radius: 5, y: 2)
                            .rotationEffect(.degrees(Double(idx - 1) * (hovering && !reduceMotion ? 12.0 : 8.0)))
                            .offset(
                                x: CGFloat(idx - 1) * (hovering && !reduceMotion ? 9.5 : 7.0),
                                y: CGFloat(abs(idx - 1)) * (hovering && !reduceMotion ? 1.5 : 2.0)
                            )
                            #else
                            .rotationEffect(.degrees(Double(idx - 1) * 8))
                            .offset(x: CGFloat(idx - 1) * 7, y: CGFloat(abs(idx - 1)) * 2)
                            #endif
                        }
                    }
                }
                .frame(width: 62, height: 66)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(genre.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text(genre.blurb)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: 178, height: 86)
            .background {
                #if os(macOS)
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                ZStack {
                    shape.fill(scheme == .dark ? Color.white.opacity(hovering ? 0.11 : 0.065) : Color.black.opacity(hovering ? 0.085 : 0.05))
                    shape.fill(
                        RadialGradient(
                            colors: [
                                tint.opacity(hovering ? 0.36 : 0.24),
                                tint.opacity(0.08),
                                .clear
                            ],
                            center: UnitPoint(x: 0.22, y: 0.5),
                            startRadius: 4,
                            endRadius: 124
                        )
                    )
                }
                #else
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                #endif
            }
            .overlay {
                #if os(macOS)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(hovering ? 0.36 : 0.22),
                                tint.opacity(hovering ? 0.56 : 0.28)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: hovering ? 1.15 : 0.75
                    )
                #else
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(tint.opacity(0.28), lineWidth: 0.75)
                #endif
            }
            #if os(macOS)
            .shadow(
                color: .black.opacity(hovering ? 0.36 : 0.20),
                radius: hovering ? 14 : 7,
                y: hovering ? 5 : 3
            )
            .scaleEffect(hovering && !reduceMotion ? 1.022 : 1.0)
            #endif
        }
        #if os(macOS)
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.975))
        .macDebouncedHover(isHovering: $hovering)
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityIdentifier("genre-card-\(genre.id)")
    }
}

struct SharedCreatorCircleCard: View {
    let creator: DiscoveryCreator
    let avatarURL: URL?
    #if os(macOS)
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false
    #endif

    var body: some View {
        NavigationLink(value: AppRoute.credit(creator.personID, false)) {
            VStack(spacing: 7) {
                Group {
                    if let avatarURL {
                        DokiArtworkView(
                            assetName: nil,
                            title: creator.name,
                            accentHex: "FB7299",
                            remoteURL: avatarURL,
                            retainWhileLoading: true,
                            imageAlignment: .top,
                            pixelLimit: 320,
                            animateTransition: true
                        )
                    } else {
                        ZStack {
                            LinearGradient(
                                colors: [Color(dokiHex: "2D2E38"), Color(dokiHex: "1C1D24")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Text(String(creator.name.prefix(1)))
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.white.opacity(0.88))
                        }
                    }
                }
                #if os(macOS)
                .frame(width: 90, height: 90)
                .overlay {
                    // Gently tame stark white studio headshots at the rim on deep jewel backdrops
                    RadialGradient(
                        stops: [
                            .init(color: .clear, location: 0.56),
                            .init(color: Color.black.opacity(0.18), location: 0.85),
                            .init(color: Color.black.opacity(0.38), location: 1.00)
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: 46
                    )
                    .allowsHitTesting(false)
                }
                .clipShape(Circle())
                .overlay {
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(hovering ? 0.52 : 0.34),
                                Color.white.opacity(hovering ? 0.22 : 0.10)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: hovering ? 1.4 : 0.85
                    )
                }
                .shadow(
                    color: .black.opacity(hovering ? 0.44 : 0.26),
                    radius: hovering ? 12 : 7,
                    y: hovering ? 5 : 3
                )
                .scaleEffect(hovering && !reduceMotion ? 1.05 : 1.0)
                #else
                .frame(width: 84, height: 84)
                .clipShape(Circle())
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.75)
                }
                #endif

                Text(creator.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(creator.role)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            #if os(macOS)
            .frame(width: 96)
            #else
            .frame(width: 92)
            #endif
        }
        #if os(macOS)
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.97))
        .macDebouncedHover(isHovering: $hovering)
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityIdentifier("creator-card-\(creator.personID)")
    }
}

struct SharedRandomBoxSheet: View {
    @Bindable var model: AppModel
    let initialPick: DiscoveryRandomPick?
    let onOpenSubject: (Subject) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dokiReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(\.colorScheme) private var scheme
    #endif
    @State private var currentPick: DiscoveryRandomPick?
    @State private var rerollTick = 0

    var body: some View {
        NavigationStack {
            Group {
                if let pick = currentPick ?? initialPick {
                    #if os(macOS)
                    macPick(pick)
                    #else
                    iOSPick(pick)
                    #endif
                } else {
                    ContentUnavailableView("暂无可抽取番剧", systemImage: "dice")
                }
            }
            .navigationTitle("手气不错 · 随机盲盒")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .macSheetNeutralActions()
        #endif
        .onAppear {
            if currentPick == nil {
                currentPick = initialPick ?? model.pickDiscoveryRandomBox()
            }
        }
        .task(id: "\((currentPick ?? initialPick)?.subject.id ?? "")|\(model.tmdbLanguage)|\(model.serviceConfigurationRevision)") {
            guard let pick = currentPick ?? initialPick,
                  model.needsChineseSynopsis(for: pick.subject) else { return }
            await model.enrichSubjectMetadataIfNeeded(pick.subject.id)
        }
    }

    #if os(macOS)
    private func macPick(_ pick: DiscoveryRandomPick) -> some View {
        let accent = Color(dokiHex: pick.subject.accentHex)
        return HStack(alignment: .top, spacing: 26) {
            randomPoster(pick, width: 180, height: 270)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(MacDesignTokens.hairline(for: scheme, hovering: true), lineWidth: 0.7)
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.16), radius: 18, y: 9)

            VStack(alignment: .leading, spacing: 12) {
                Text(pick.subject.title)
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.4)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    if pick.subject.year > 0 {
                        MacSheetMetaChip(title: String(pick.subject.year))
                    }
                    if let rating = pick.subject.rating, rating > 0 {
                        MacSheetMetaChip(title: String(format: "★ %.1f", rating))
                    }
                    ForEach(pick.subject.genres.prefix(2), id: \.self) { genre in
                        MacSheetMetaChip(title: genre)
                    }
                }

                Text(pick.reason)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .lineLimit(2)

                Group {
                    if model.isSynopsisResolving(for: pick.subject) {
                        DokiSynopsisSkeleton()
                            .frame(maxWidth: 420, alignment: .leading)
                            .transition(.opacity)
                    } else {
                        let synopsis = model.displaySynopsis(for: pick.subject)
                        if !synopsis.isEmpty {
                            Text(synopsis)
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                                .lineSpacing(4)
                                .lineLimit(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        }
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.isSynopsisResolving(for: pick.subject))

                Spacer(minLength: 10)

                HStack(spacing: 10) {
                    Button {
                        reroll(from: pick)
                    } label: {
                        Label("换一部", systemImage: "dice.fill")
                            .symbolEffect(.bounce, value: rerollTick)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(MacGlassPillButtonStyle(height: 40, fullWidth: true))
                    .accessibilityIdentifier("random-box-reroll")

                    Button {
                        open(pick)
                    } label: {
                        Label("查看详情", systemImage: "info.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(MacPrimaryCTAButtonStyle(height: 40, fullWidth: true))
                    .accessibilityIdentifier("random-box-open")
                }
            }
        }
        .id(pick.subject.id)
        .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.98)))
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MacEditorialSheetBackground(accentHex: pick.subject.accentHex))
        .frame(minWidth: 680, idealWidth: 740, maxWidth: 820, minHeight: 400, idealHeight: 440)
    }
    #endif

    private func iOSPick(_ pick: DiscoveryRandomPick) -> some View {
        VStack(spacing: 20) {
            VStack(spacing: 20) {
                randomPoster(pick, width: 170, height: 255)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.28), radius: 14, y: 6)

                VStack(spacing: 8) {
                    Text(pick.subject.title)
                        .font(.title3.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text(pick.reason)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Group {
                        if model.isSynopsisResolving(for: pick.subject) {
                            DokiSynopsisSkeleton()
                                .frame(width: 220)
                                .transition(.opacity)
                        } else {
                            let synopsis = model.displaySynopsis(for: pick.subject)
                            if !synopsis.isEmpty {
                                Text(synopsis)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 16)
                                    .transition(.opacity)
                            }
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.isSynopsisResolving(for: pick.subject))
                }
            }
            .id(pick.subject.id)
            .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.96)))

            HStack(spacing: 12) {
                Button {
                    reroll(from: pick)
                } label: {
                    Label("换一部", systemImage: "dice.fill")
                        .symbolEffect(.bounce, value: rerollTick)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("random-box-reroll")

                Button {
                    open(pick)
                } label: {
                    Label("查看详情", systemImage: "info.circle.fill")
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(dokiHex: "FB7299"))
                .accessibilityIdentifier("random-box-open")
            }
            .padding(.horizontal, 16)
        }
        .padding(24)
        .frame(minWidth: 340, minHeight: 420)
    }

    private func randomPoster(_ pick: DiscoveryRandomPick, width: CGFloat, height: CGFloat) -> some View {
        DokiArtworkView(
            assetName: pick.subject.posterAsset,
            title: pick.subject.title,
            accentHex: pick.subject.accentHex,
            remoteURL: pick.subject.preferredCardPosterURL,
            retainWhileLoading: true,
            pixelLimit: 600,
            animateTransition: true
        )
        .frame(width: width, height: height)
    }

    private func reroll(from pick: DiscoveryRandomPick) {
        rerollTick &+= 1
        if reduceMotion {
            currentPick = model.pickDiscoveryRandomBox(excluding: pick.subject.id)
        } else {
            withAnimation(.snappy(duration: 0.28)) {
                currentPick = model.pickDiscoveryRandomBox(excluding: pick.subject.id)
            }
        }
    }

    private func open(_ pick: DiscoveryRandomPick) {
        dismiss()
        onOpenSubject(pick.subject)
    }
}

struct SharedDiscoverLayoutSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("显示在发现页的栏目") {
                    ForEach(DiscoverySectionID.allCases) { section in
                        Toggle(isOn: Binding(
                            get: { model.discoverySectionLayout.isVisible(section) },
                            set: { model.setDiscoverySectionVisible(section, $0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(section.title)
                                Text(section.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("layout-toggle-\(section.rawValue)")
                    }
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            .tint(Color(nsColor: .controlAccentColor))
            .frame(minWidth: 480, idealWidth: 520, minHeight: 560)
            #else
            .tint(Color(dokiHex: "FB7299"))
            #endif
            .navigationTitle("自定义首页栏目")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("恢复默认") { model.resetDiscoveryLayout() }
                        .accessibilityIdentifier("layout-reset-button")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("layout-done-button")
                }
            }
        }
    }
}
