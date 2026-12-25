import SwiftUI
import DokiCore

/// Fixed viewport artwork. Content moves independently in the native wall.
///
/// tvOS is wide-artwork first: the official 16:9 backdrop stays a cinematic
/// full-bleed layer. The season portrait belongs to the iPhone and the Mac
/// sidebar; tvOS never adds a vertical key-art card or stretches a poster
/// across the screen. With no backdrop, the page falls back to a wide
/// map/legacy backdrop or the theme field.
public struct DokiDetailCoverArtwork: View {
    public let subject: Subject
    public var contentVisible: Bool
    public var blurredOnly: Bool
    public var hero: DetailHeroArtwork?
    /// The canonical wide-artwork decision. When present, a resolving or
    /// unavailable state must not fall back to `subject.backdropURL`; only an
    /// explicit map fallback may paint the public map's image.
    public var wideState: WideArtworkState?
    public var heroLoadFailed: Bool
    @State private var wideImage: PlatformImage?
    @State private var widePreview: PlatformImage?
    @State private var wideKey: String?
    @State private var widePreviewKey: String?
    @State private var wideFailedKey: String?
    @State private var legacyImage: PlatformImage?
    @State private var legacyKey: String?
    @State private var legacyFailedKey: String?
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlackDark

    public init(
        subject: Subject,
        contentVisible: Bool = false,
        blurredOnly: Bool = false,
        hero: DetailHeroArtwork? = nil,
        wideState: WideArtworkState? = nil,
        heroLoadFailed: Bool = false
    ) {
        self.subject = subject
        self.contentVisible = contentVisible
        self.blurredOnly = blurredOnly
        self.hero = hero
        self.wideState = wideState
        self.heroLoadFailed = heroLoadFailed
    }

    private var floor: Color {
        DokiTheme.pageBackground(for: scheme, pureBlack: pureBlackDark)
    }

    private var wide: DetailHeroImage? {
        if let wideState { return wideState.image }
        return hero?.wide
    }

    private var requestedWideKey: String? {
        wide.map { "\($0.previewURL.absoluteString)|\($0.fullURL.absoluteString)" }
    }

    private var legacyURL: URL? {
        if let wideState {
            return wideState.isMapFallback ? subject.backdropURL : nil
        }
        return hero == nil ? subject.backdropURL : nil
    }

    private var requestedLegacyKey: String? {
        legacyURL?.absoluteString
    }

    public var body: some View {
        background
            .accessibilityHidden(true)
    }

    private var wideDisplayImage: PlatformImage? {
        guard let wide, let requestedWideKey else { return nil }
        if let wideImage, wideKey == requestedWideKey { return wideImage }
        if let cached = ArtworkLoader.shared.cachedImage(at: wide.fullURL) { return cached }
        if let widePreview, widePreviewKey == requestedWideKey { return widePreview }
        if let cached = ArtworkLoader.shared.cachedImage(at: wide.previewURL) { return cached }
        return nil
    }

    private var legacyDisplayImage: PlatformImage? {
        guard let url = legacyURL, let requestedLegacyKey else { return nil }
        if let legacyImage, legacyKey == requestedLegacyKey { return legacyImage }
        if let cached = ArtworkLoader.shared.cachedImage(at: url) { return cached }
        return nil
    }

    @ViewBuilder
    private var background: some View {
        ZStack {
            DokiAmbientBackground(subject: nil)
            backgroundContent
        }
        .task(id: requestedWideKey) {
            guard let wide, let requestedWideKey else { return }
            if wideFailedKey == requestedWideKey { wideFailedKey = nil }
            if let cached = ArtworkLoader.shared.cachedImage(at: wide.fullURL) {
                wideImage = cached
                wideKey = requestedWideKey
                return
            }
            var loadedAny = ArtworkLoader.shared.cachedImage(at: wide.previewURL) != nil
            if let preview = try? await ArtworkLoader.shared.image(
                at: wide.previewURL,
                alternate: DokiArtworkView.alternateImageURLProvider?(wide.previewURL),
                pixelLimit: 1_600
            ) {
                guard !Task.isCancelled else { return }
                widePreview = preview
                widePreviewKey = requestedWideKey
                loadedAny = true
            }
            if let full = try? await ArtworkLoader.shared.image(
                at: wide.fullURL,
                alternate: DokiArtworkView.alternateImageURLProvider?(wide.fullURL),
                pixelLimit: 3_840
            ) {
                guard !Task.isCancelled else { return }
                wideImage = full
                wideKey = requestedWideKey
                loadedAny = true
            }
            if !Task.isCancelled && !loadedAny {
                wideFailedKey = requestedWideKey
            }
        }
        .task(id: requestedLegacyKey) {
            guard let url = legacyURL, let requestedLegacyKey else { return }
            if legacyFailedKey == requestedLegacyKey { legacyFailedKey = nil }
            do {
                let replacement = try await ArtworkLoader.shared.image(
                    at: url,
                    alternate: DokiArtworkView.alternateImageURLProvider?(url)
                )
                guard !Task.isCancelled else { return }
                legacyImage = replacement
                legacyKey = requestedLegacyKey
            } catch is CancellationError {
                return
            } catch {
                // Poster/ambient fallback stays painted and stops the wait animation.
                legacyFailedKey = requestedLegacyKey
            }
        }
    }

    @ViewBuilder
    private var backgroundContent: some View {
        let resolving = wideState?.isResolving == true
        let displayImage: PlatformImage? = wide != nil ? wideDisplayImage : legacyDisplayImage
        let hasWideInput = wide != nil || legacyURL != nil
        let isFailed = (resolving && heroLoadFailed)
            || (wide != nil && displayImage == nil && wideFailedKey == requestedWideKey)
            || (wide == nil && legacyURL != nil && displayImage == nil && legacyFailedKey == requestedLegacyKey)
        if resolving || hasWideInput {
            ZStack {
                solidThemeField
                DokiCelHeroStage(
                    isReady: !resolving && displayImage != nil,
                    failed: isFailed,
                    accentHex: subject.accentHex,
                    graceDuration: 0.28
                ) {
                    if let displayImage {
                        if reduceTransparency {
                            solidThemeField
                        } else {
                            DetailBackdrop(
                                image: displayImage,
                                contentVisible: contentVisible || blurredOnly,
                                reduceMotion: reduceMotion,
                                reduceTransparency: reduceTransparency,
                                floor: floor
                            )
                        }
                    } else {
                        Color.clear
                    }
                } revealContent: {
                    if let displayImage {
                        if reduceTransparency {
                            solidThemeField
                        } else {
                            ZStack {
                                floor
                                Image(platformImage: displayImage)
                                    .resizable()
                                    .scaledToFit()
                                    .mask(
                                        LinearGradient(
                                            stops: [
                                                .init(color: .black, location: 0),
                                                .init(color: .black, location: 0.72),
                                                .init(color: .black.opacity(0.12), location: 1)
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                            }
                        }
                    } else {
                        solidThemeField
                    }
                }
            }
        } else {
            solidThemeField
        }
    }

    private var solidThemeField: some View {
        LinearGradient(
            colors: [
                DokiTheme.accent(hex: subject.accentHex).opacity(0.18),
                floor
            ],
            startPoint: .topLeading,
            endPoint: .bottom
        )
        .overlay(backgroundGradient)
    }

    private var backgroundGradient: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0.0),
                .init(color: floor.opacity(0.20), location: 0.45),
                .init(color: floor.opacity(0.70), location: 0.78),
                .init(color: floor, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .allowsHitTesting(false)
    }


}
