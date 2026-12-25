import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Clean, de-noised poster card for macOS 「番剧库」:
/// keeps the 2:3 cover artwork 100% free of heavy black corner rating stickers,
/// moves the rating cleanly below the cover alongside year & genre, adds a
/// subtle specular rim & hover micro-elevation, and offers quick inspect
/// without leaving the poster wall.
struct MacCatalogCleanPosterCard: View {
    let subject: Subject
    let width: CGFloat
    let height: CGFloat
    let model: AppModel
    var isFollowed: Bool = false
    var followBadgeTitle: String? = nil
    var isInspected: Bool = false
    var onInspect: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var posterShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: MacDesignTokens.posterRadius, style: .continuous)
    }

    private var specularRim: Color {
        if isInspected { return DokiTheme.accent }
        if hovering { return MacDiscoverPalette.cardStroke(for: scheme, hovering: true) }
        return scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                model.pushMacSubject(subject.id)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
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
                        .scaleEffect(hovering && !reduceMotion ? 1.028 : 1.0)
                        .frame(width: width, height: height)

                        if isFollowed {
                            Circle()
                                .fill(DokiTheme.accent)
                                .frame(width: 8, height: 8)
                                .overlay {
                                    Circle().strokeBorder(Color.white.opacity(0.92), lineWidth: 1.25)
                                }
                                .shadow(color: .black.opacity(0.32), radius: 3, y: 1)
                                .padding(8)
                                .accessibilityLabel("在追")
                        } else if let followBadgeTitle {
                            Text(followBadgeTitle)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.95))
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2.5)
                                .background(Color.black.opacity(0.50), in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.5)
                                }
                                .padding(8)
                        }

                        if hovering {
                            LinearGradient(
                                colors: [.clear, .black.opacity(0.54)],
                                startPoint: .center,
                                endPoint: .bottom
                            )
                            .allowsHitTesting(false)
                            .transition(.opacity)
                        }
                    }
                    .frame(width: width, height: height)
                    .clipShape(posterShape)
                    .overlay {
                        posterShape.strokeBorder(
                            specularRim,
                            lineWidth: isInspected ? 1.8 : (hovering ? 1.15 : 0.6)
                        )
                    }
                    .shadow(
                        color: Color.black.opacity(
                            hovering
                                ? (scheme == .dark ? 0.42 : 0.16)
                                : (scheme == .dark ? 0.24 : 0.07)
                        ),
                        radius: hovering ? 12 : 5,
                        y: hovering ? 6 : 2
                    )
                    .scaleEffect(hovering && !reduceMotion ? 1.02 : 1.0)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(subject.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .multilineTextAlignment(.leading)

                        HStack(spacing: 4) {
                            if let rating = subject.rating, rating > 0 {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(MacDesignTokens.rating(for: scheme))
                                Text(String(format: "%.1f", rating))
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.primary.opacity(0.86))
                            }
                            if subject.year > 0 {
                                Text(subject.rating != nil ? "· \(String(subject.year))" : String(subject.year))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if let genre = subject.genres.first, !genre.isEmpty {
                                Text("· \(genre)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(width: width, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.978))

            if hovering {
                HStack(spacing: 6) {
                    if let onInspect {
                        Button(action: onInspect) {
                            Image(systemName: "eye")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Color.black.opacity(0.60), in: Circle())
                                .overlay {
                                    Circle().strokeBorder(.white.opacity(0.28), lineWidth: 0.7)
                                }
                        }
                        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                        .help("快速预览 (空格)")
                    }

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
                            .frame(width: 28, height: 28)
                            .background(Color.black.opacity(0.60), in: Circle())
                            .overlay {
                                Circle().strokeBorder(.white.opacity(0.28), lineWidth: 0.7)
                            }
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                    .help(currentlyFollowed ? "已加入追番" : "加入在看")

                    let playIntent = model.externalPlayIntent(for: subject)
                    if playIntent.isPlayable {
                        Button {
                            model.playSubjectExternally(subject)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 30, height: 30)
                                .background(Color.white.opacity(0.96), in: Circle())
                                .shadow(color: .black.opacity(0.26), radius: 5, y: 2)
                        }
                        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                        .help(playIntent.helpText)
                    }
                }
                .padding(.trailing, 8)
                .padding(.top, height - 38)
                .transition(.opacity.combined(with: .scale(scale: 0.90)))
            }
        }
        .macDebouncedHover(isHovering: $hovering)
        .onChange(of: hovering) { _, isHovering in
            if isHovering { model.preheatHoverChapters(subjectID: subject.id) }
            else { model.cancelHoverChapterPreheat(subjectID: subject.id) }
        }
        .contextMenu {
            if let onInspect {
                Button {
                    onInspect()
                } label: {
                    Label("快速预览", systemImage: "eye")
                }
                Divider()
            }
            macSubjectContextMenu(subject: subject, model: model)
        }
        .accessibilityIdentifier("poster-\(subject.id)")
    }
}

/// Optional native `.inspector` quick-look drawer for macOS 「番剧库」.
/// Hidden by default (zero layout footprint); triggered on demand via Space,
/// toolbar toggle, card hover eye icon, or context menu.
struct MacCatalogQuickInspector: View {
    @Bindable var model: AppModel
    let subject: Subject?
    let onStep: (Int) -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack

    var body: some View {
        Group {
            if let subject {
                inspectorContent(for: subject)
            } else {
                ContentUnavailableView(
                    "快速预览",
                    systemImage: "eye",
                    description: Text("悬停海报点击预览或按空格键，即可在不离开海报墙的情况下查看简介与标签。")
                )
            }
        }
        .background(MacDiscoverPalette.canvasBackground(for: scheme, pureBlackDark: pureBlack))
        .accessibilityIdentifier("catalog-inspector")
    }

    private func inspectorContent(for subject: Subject) -> some View {
        let playIntent = model.externalPlayIntent(for: subject)
        let hasCollection = model.hasCollection(for: subject)
        let followTitle = hasCollection ? model.resolvedFollowState(for: subject.id).title : "追番"
        let synopsis = MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))
        let wideState = model.wideArtworkState(for: subject)

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("快速预览")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(action: { onStep(-1) }) {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("上一部")

                    Button(action: { onStep(1) }) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("下一部")

                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("关闭预览 (空格)")
                }

                Color.clear
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay {
                        if wideState == .unavailable {
                            ZStack {
                                DokiArtworkView(
                                    assetName: subject.posterAsset,
                                    title: subject.title,
                                    accentHex: subject.accentHex,
                                    remoteURL: subject.preferredCardPosterURL,
                                    retainWhileLoading: true,
                                    pixelLimit: 240,
                                    animateTransition: false
                                )
                                .blur(radius: 24, opaque: true)
                                .scaleEffect(1.18)
                                .overlay(Color.black.opacity(0.42))

                                DokiArtworkView(
                                    assetName: subject.posterAsset,
                                    title: subject.title,
                                    accentHex: subject.accentHex,
                                    remoteURL: subject.preferredCardPosterURL,
                                    retainWhileLoading: true,
                                    pixelLimit: 360,
                                    animateTransition: false
                                )
                                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75)
                                )
                                .shadow(color: .black.opacity(0.36), radius: 8, y: 3)
                                .padding(12)
                            }
                        } else {
                            DokiLandscapeArtwork(subject: subject, wideState: wideState)
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 0.75)
                    }

                VStack(alignment: .leading, spacing: 4) {
                    Text(subject.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)

                    if !subject.originalTitle.isEmpty && subject.originalTitle != subject.title {
                        Text(subject.originalTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }

                HStack(spacing: 10) {
                    if let rating = subject.rating, rating > 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill")
                                .font(.caption)
                                .foregroundStyle(MacDesignTokens.rating(for: scheme))
                            Text(String(format: "%.1f", rating))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(.primary)
                        }
                    }
                    if subject.year > 0 {
                        Text(String(subject.year))
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if subject.totalEpisodes > 0 {
                        Text("全 \(subject.totalEpisodes) 话")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    if !subject.season.isEmpty {
                        Text(subject.season)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }

                if let facts = subject.catalogFacts, !facts.isEmpty {
                    Text(facts)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !subject.genres.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(subject.genres.prefix(6), id: \.self) { genre in
                                Text(genre)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05),
                                        in: Capsule()
                                    )
                            }
                        }
                    }
                }

                VStack(spacing: 8) {
                    Button {
                        model.pushMacSubject(subject.id)
                    } label: {
                        Label("进入详情", systemImage: "arrow.up.right.square")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(MacPrimaryCTAButtonStyle(height: 34, horizontalPadding: 14))

                    HStack(spacing: 8) {
                        if playIntent.isPlayable {
                            Button {
                                model.playSubjectExternally(subject)
                            } label: {
                                Label("播放", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }

                        Menu {
                            FollowStatusChoices(model: model, subject: subject)
                        } label: {
                            Label(followTitle, systemImage: hasCollection ? "checkmark" : "plus")
                                .frame(maxWidth: .infinity)
                        }
                        .menuStyle(.borderedButton)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("剧情简介")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)

                    if model.isSynopsisResolving(for: subject) {
                        DokiSynopsisSkeleton()
                    } else if let synopsis, !synopsis.isEmpty {
                        Text(synopsis)
                            .font(.callout)
                            .foregroundStyle(.primary.opacity(0.86))
                            .lineSpacing(3)
                    } else {
                        Text("暂无中文简介。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(14)
        }
        .task(id: "\(subject.id)|\(model.wideArtworkTriggerKey(for: subject.id))") {
            await model.prepareWideArtwork(subject.id)
        }
        .task(id: "\(subject.id)|\(model.tmdbLanguage)") {
            guard model.needsChineseSynopsis(for: subject) else { return }
            await model.enrichSubjectMetadataIfNeeded(subject.id)
        }
    }
}
