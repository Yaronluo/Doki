#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct IOSScheduleCard: View {
    let item: DiscoveryScheduleItem
    var model: AppModel
    var zoomNamespace: Namespace.ID
    var zoomCoordinator: IOSZoomCoordinator

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var sourceID: String { "schedule-\(item.subject.id)" }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        NavigationLink(value: AppRoute.subject(item.subject.id)) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    DokiArtworkView(
                        assetName: item.subject.posterAsset,
                        title: item.subject.title,
                        accentHex: item.subject.accentHex,
                        remoteURL: item.subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 480
                    )
                    .frame(width: 118, height: 176)

                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.48)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 50)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)

                    VStack {
                        if item.hasDistinctTimeBadge {
                            HStack {
                                HStack(spacing: 4) {
                                    if item.isNext {
                                        Circle()
                                            .fill(IOSPalette.accent)
                                            .frame(width: 6, height: 6)
                                    }
                                    Text(item.timeLabel)
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .modifier(DokiCinemaDarkGlassCapsule(
                                    reduceTransparency: reduceTransparency,
                                    darkOpacity: item.isNext ? 0.44 : 0.34
                                ))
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
                                .modifier(DokiCinemaDarkGlassCapsule(
                                    reduceTransparency: reduceTransparency,
                                    highlightedTint: item.isNext ? IOSPalette.accent.opacity(0.92) : nil
                                ))
                            Spacer()
                        }
                    }
                    .padding(7)
                }
                .frame(width: 118, height: 176)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(DokiCinemaSurfaces.specularRimGradient(hovering: false), lineWidth: 0.7)
                }
                .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
                .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))

                Text(item.subject.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: 118, alignment: .leading)
            }
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .simultaneousGesture(
            TapGesture().onEnded {
                zoomCoordinator.register(sourceID: sourceID, for: item.subject.id)
            }
        )
        .accessibilityIdentifier("schedule-\(item.subject.id)")
    }
}

struct IOSWishAlertCard: View {
    let alert: DiscoveryWishAlert
    var zoomNamespace: Namespace.ID
    var zoomCoordinator: IOSZoomCoordinator

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var sourceID: String { "wish-\(alert.subject.id)" }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        NavigationLink(value: AppRoute.subject(alert.subject.id)) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    DokiArtworkView(
                        assetName: alert.subject.posterAsset,
                        title: alert.subject.title,
                        accentHex: alert.subject.accentHex,
                        remoteURL: alert.subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 480
                    )
                    .frame(width: 114, height: 170)

                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.48)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 50)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)

                    Text(alert.badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .modifier(DokiCinemaDarkGlassCapsule(reduceTransparency: reduceTransparency))
                        .padding(7)
                }
                .frame(width: 114, height: 170)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(DokiCinemaSurfaces.specularRimGradient(hovering: false), lineWidth: 0.7)
                }
                .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
                .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))

                Text(alert.subject.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: 114, alignment: .leading)
            }
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .simultaneousGesture(
            TapGesture().onEnded {
                zoomCoordinator.register(sourceID: sourceID, for: alert.subject.id)
            }
        )
        .accessibilityIdentifier("wish-alert-\(alert.subject.id)")
    }
}

struct IOSDarkHorseCard: View {
    let subject: Subject
    var model: AppModel
    var zoomNamespace: Namespace.ID
    var zoomCoordinator: IOSZoomCoordinator

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var sourceID: String { "darkhorse-\(subject.id)" }

    var body: some View {
        NavigationLink(value: AppRoute.subject(subject.id)) {
            VStack(alignment: .leading, spacing: 6) {
                DokiLandscapeArtwork(subject: subject, wideState: model.wideArtworkState(for: subject))
                    .frame(width: 260, height: 260 * 9 / 16)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(DokiCinemaSurfaces.specularRimGradient(hovering: false), lineWidth: 0.75)
                    }
                    .overlay(alignment: .topTrailing) {
                        if let rating = subject.rating, rating > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(IOSPalette.ratingGold)
                                Text(String(format: "%.1f", rating))
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .modifier(DokiCinemaDarkGlassCapsule(reduceTransparency: reduceTransparency))
                            .padding(8)
                        }
                    }
                    .shadow(color: .black.opacity(0.26), radius: 9, y: 4)
                    .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))

                Text(subject.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(width: 260, alignment: .leading)

                let meta = [
                    subject.genres.prefix(2).joined(separator: " / "),
                    subject.year > 0 ? String(subject.year) : nil
                ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                if !meta.isEmpty {
                    Text(meta)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: 260, alignment: .leading)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .simultaneousGesture(
            TapGesture().onEnded {
                zoomCoordinator.register(sourceID: sourceID, for: subject.id)
            }
        )
        .task(id: [subject.id, model.wideArtworkTriggerKey(for: subject.id)]) {
            await model.prepareWideArtwork(subject.id)
        }
        .accessibilityIdentifier("dark-horse-\(subject.id)")
    }
}

struct IOSEditorialCollectionCard: View {
    let collection: DiscoveryEditorialCollection
    let subjects: [Subject]
    var coverSubject: Subject? = nil
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil
    var width: CGFloat = 310
    var model: AppModel? = nil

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
                        if let wideState {
                            DokiLandscapeArtwork(subject: lead, wideState: wideState)
                        } else {
                            DokiArtworkView(
                                assetName: lead.backdropAsset ?? lead.posterAsset,
                                title: lead.title,
                                accentHex: collection.accentHex,
                                remoteURL: lead.backdropURL ?? lead.preferredCardPosterURL,
                                retainWhileLoading: true,
                                pixelLimit: 780
                            )
                        }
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
                        colors: [.clear, .black.opacity(0.45), tint.opacity(0.95)],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    VStack(spacing: 6) {
                        HStack(spacing: 10) {
                            Image(systemName: "laurel.leading")
                                .font(.system(size: 24, weight: .semibold))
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
                                .font(.system(size: 24, weight: .semibold))
                        }
                        .foregroundStyle(.white)

                        Text(collection.subtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.86))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }
                .frame(width: width, height: 184)
                .clipped()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editorial-collection-\(collection.id)")

            HStack(spacing: 10) {
                if subjects.isEmpty {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.white.opacity(0.14))
                            .frame(width: (width - 44) / 3, height: 104)
                            .overlay {
                                Image(systemName: "photo")
                                    .font(.system(size: 20, weight: .light))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                            .accessibilityHidden(true)
                    }
                }
                ForEach(Array(subjects.prefix(3))) { item in
                    let sourceID = "collection-\(collection.id)-\(item.id)"
                    NavigationLink(value: AppRoute.subject(item.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            DokiArtworkView(
                                assetName: item.posterAsset,
                                title: item.title,
                                accentHex: item.accentHex,
                                remoteURL: item.preferredCardPosterURL,
                                retainWhileLoading: true,
                                pixelLimit: 360
                            )
                            .frame(width: (width - 44) / 3, height: 104)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))

                            Text(item.title)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.94))
                                .lineLimit(1)
                                .frame(width: (width - 44) / 3, alignment: .leading)
                        }
                    }
                    .buttonStyle(IOSPressScaleButtonStyle())
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            zoomCoordinator?.register(sourceID: sourceID, for: item.id)
                        }
                    )
                }
            }
            .padding(12)
            .frame(width: width, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [tint.opacity(0.94), tint.opacity(0.68)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        .frame(width: width)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 0.75)
        }
        .task(id: lead.map { "\($0.id)|\(model?.wideArtworkTriggerKey(for: $0.id) ?? "")" } ?? "") {
            guard let model, let lead, lead.isRealCatalog else { return }
            await model.prepareWideArtwork(lead.id)
        }
    }
}

struct IOSStudioBrandCard: View {
    let studio: DiscoveryStudio
    let subjects: [Subject]

    var body: some View {
        let tint = Color(dokiHex: studio.accentHex)
        NavigationLink(value: AppRoute.discoveryStudio(studio.id)) {
            ZStack(alignment: .trailing) {
                LinearGradient(
                    colors: [Color(white: 0.10), tint.opacity(0.45)],
                    startPoint: .leading,
                    endPoint: .trailing
                )

                HStack(spacing: 7) {
                    ForEach(Array(subjects.prefix(4))) { item in
                        DokiArtworkView(
                            assetName: item.posterAsset,
                            title: item.title,
                            accentHex: item.accentHex,
                            remoteURL: item.preferredCardPosterURL,
                            retainWhileLoading: true,
                            pixelLimit: 320
                        )
                        .frame(width: 52, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                        }
                    }
                }
                .rotationEffect(.degrees(16))
                .offset(x: 38, y: 12)

                LinearGradient(
                    colors: [Color.black.opacity(0.86), Color.black.opacity(0.54), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(studio.name)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text(studio.englishName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.72))
                    Spacer(minLength: 4)
                    Text(studio.tagline)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(2)
                }
                .padding(14)
                .frame(maxWidth: 164, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 266, height: 128)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 0.75)
            }
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .accessibilityIdentifier("studio-card-\(studio.id)")
    }
}

struct IOSRankingMosaicCard: View {
    let ranking: DiscoveryRanking
    let subjects: [Subject]
    var size: CGFloat = 236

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
                                        pixelLimit: 240
                                    )
                                    .frame(width: size * 0.36, height: size * 0.50)
                                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }
                            }
                        }
                        .offset(y: column == 1 ? -16 : -4)
                    }
                }
                .frame(width: size, height: size, alignment: .top)

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.30),
                        .init(color: .black.opacity(0.88), location: 0.86)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 3) {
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
                .padding(14)
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
            }
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .accessibilityIdentifier("ranking-card-\(ranking.id)")
    }
}

struct IOSGenreFanCard: View {
    let genre: DiscoveryGenreEntry
    let posters: [URL]
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        let tint = Color(dokiHex: genre.accentHex)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    if posters.isEmpty {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(tint.opacity(0.24))
                            .frame(width: 38, height: 56)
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
                                pixelLimit: 240
                            )
                            .frame(width: 36, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(.white.opacity(0.24), lineWidth: 0.5)
                            }
                            .rotationEffect(.degrees(Double(idx - 1) * 8))
                            .offset(x: CGFloat(idx - 1) * 7, y: CGFloat(abs(idx - 1)) * 2)
                        }
                    }
                }
                .frame(width: 58, height: 64)

                VStack(alignment: .leading, spacing: 2) {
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
            .padding(.vertical, 8)
            .frame(width: 164, height: 80)
            .background {
                ZStack {
                    shape.fill(
                        reduceTransparency
                            ? IOSPalette.surface(for: scheme)
                            : (scheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.78))
                    )
                    shape.fill(
                        RadialGradient(
                            colors: [
                                tint.opacity(0.26),
                                tint.opacity(0.08),
                                .clear
                            ],
                            center: UnitPoint(x: 0.22, y: 0.5),
                            startRadius: 4,
                            endRadius: 116
                        )
                    )
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.22),
                            tint.opacity(0.32)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
            }
            .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .accessibilityIdentifier("genre-card-\(genre.id)")
    }
}

struct IOSCreatorCircleCard: View {
    let creator: DiscoveryCreator
    let avatarURL: URL?

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationLink(value: AppRoute.credit(creator.personID, false)) {
            VStack(spacing: 6) {
                Group {
                    if let avatarURL {
                        DokiArtworkView(
                            assetName: nil,
                            title: creator.name,
                            accentHex: "FB7299",
                            remoteURL: avatarURL,
                            retainWhileLoading: true,
                            imageAlignment: .top,
                            pixelLimit: 320
                        )
                    } else {
                        ZStack {
                            LinearGradient(
                                colors: scheme == .dark
                                    ? [Color(dokiHex: "2D2E38"), Color(dokiHex: "1C1D24")]
                                    : [Color(dokiHex: "E2E4EC"), Color(dokiHex: "CFD3DF")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Text(String(creator.name.prefix(1)))
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.primary.opacity(0.84))
                        }
                    }
                }
                .frame(width: 82, height: 82)
                .overlay {
                    DokiCinemaSurfaces.avatarVignette(endRadius: 42)
                        .allowsHitTesting(false)
                }
                .clipShape(Circle())
                .overlay {
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.34), Color.white.opacity(0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.85
                    )
                }
                .shadow(color: .black.opacity(0.26), radius: 7, y: 3)

                Text(creator.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(creator.role)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 88)
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .accessibilityIdentifier("creator-card-\(creator.personID)")
    }
}
#endif
