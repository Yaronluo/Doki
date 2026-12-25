import SwiftUI
import CoreImage
import DokiCore

/// Low-resolution off-main-thread Gaussian pre-blur cache for ambient full-screen
/// backdrops, avoiding live 4K `.blur(radius: 48)` passes on every frame.
private final class AmbientBlurStore: @unchecked Sendable {
    static let shared = AmbientBlurStore()
    private let context = CIContext(options: [.useSoftwareRenderer: false])
    private let lock = NSLock()
    private var entries: [Int: CGImage] = [:]
    private var order: [Int] = []
    private let maxCount = 16

    func cachedCGImage(forKey key: Int) -> CGImage? {
        lock.withLock { entries[key] }
    }

    func blurCGImage(_ cg: CGImage, key: Int) -> CGImage? {
        if let hit = cachedCGImage(forKey: key) { return hit }
        let input = CIImage(cgImage: cg)
        let maxSide = max(input.extent.width, input.extent.height)
        let targetMax: CGFloat = 320
        let scale = maxSide > targetMax ? (targetMax / maxSide) : 1
        let scaled = scale < 1
            ? input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            : input
        let extent = scaled.extent
        let blurred = scaled
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 14])
            .cropped(to: extent)
        guard let outCG = context.createCGImage(blurred, from: extent) else { return nil }
        lock.withLock {
            entries[key] = outCG
            order.removeAll { $0 == key }
            order.append(key)
            if order.count > maxCount {
                let evicted = order.removeFirst()
                entries.removeValue(forKey: evicted)
            }
        }
        return outCG
    }
}

private enum AmbientBackdropBlurCache {
    @MainActor
    static func cached(for source: PlatformImage) -> PlatformImage? {
        let key = ObjectIdentifier(source).hashValue
        return AmbientBlurStore.shared.cachedCGImage(forKey: key).map { PlatformImage.dokiFromCGImage($0) }
    }

    @MainActor
    static func blurAsync(_ source: PlatformImage) async -> PlatformImage {
        let key = ObjectIdentifier(source).hashValue
        if let hit = AmbientBlurStore.shared.cachedCGImage(forKey: key) {
            return PlatformImage.dokiFromCGImage(hit)
        }
        guard let cg = source.dokiCGImage else { return source }
        let out = await Task.detached(priority: .userInitiated) {
            AmbientBlurStore.shared.blurCGImage(cg, key: key)
        }.value
        return out.map { PlatformImage.dokiFromCGImage($0) } ?? source
    }
}

/// The shared browsing floor. Only an explicit work supplies an image: idle,
/// loading and failed pages keep the same neutral grey as every other tab.
public struct DokiAmbientBackground: View {
    public let subject: Subject?
    public var explicitWideURL: URL?
    public var usesExplicitWideURL: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlackDark
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var displayedImage: PlatformImage?
    @State private var displayedSubjectID: String?
    @State private var fallbackPoster: PlatformImage?
    @State private var fallbackSubjectID: String?
    @State private var contentVisible = false
    let progressive: Bool
    private var requestedKey: String {
        if usesExplicitWideURL {
            return "\(subject?.id ?? "")|\(explicitWideURL?.absoluteString ?? "none")"
        }
        return subject.map { "\($0.id)|\($0.backdropURL?.absoluteString ?? $0.backdropAsset ?? $0.posterURL?.absoluteString ?? "")" } ?? "browsing"
    }
    public init(subject: Subject?, progressive: Bool = false, wideURL: URL? = nil, usesExplicitWideURL: Bool = false) {
        self.subject = subject
        self.progressive = progressive
        self.explicitWideURL = wideURL
        self.usesExplicitWideURL = usesExplicitWideURL
    }
    public var body: some View {
        let floor = DokiTheme.pageBackground(for: scheme, pureBlack: pureBlackDark)
        GeometryReader { geometry in
            ZStack {
                floor
                let poster = subject?.id == fallbackSubjectID ? fallbackPoster : nil
                let image = progressive && subject?.id != displayedSubjectID ? poster ?? displayedImage : displayedImage
                if !reduceTransparency, let image {
                    ZStack {
                        PreparedBackdropImage(image: image, fit: false, active: contentVisible,
                                              animated: !reduceMotion, direction: 0)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .scaleEffect(1.06)
                        // Cinema vignette: keep dark mode deep and lush without
                        // turning light mode into a muddy grey smog wall.
                        if scheme == .dark {
                            floor.opacity(0.32)
                            LinearGradient(
                                stops: [
                                    .init(color: floor.opacity(0.86), location: 0.0),
                                    .init(color: floor.opacity(0.54), location: 0.36),
                                    .init(color: floor.opacity(0.12), location: 0.68),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.42),
                                    .init(color: floor.opacity(0.72), location: 0.80),
                                    .init(color: floor, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        } else {
                            floor.opacity(0.46)
                            LinearGradient(
                                stops: [
                                    .init(color: floor.opacity(0.92), location: 0.0),
                                    .init(color: floor.opacity(0.68), location: 0.34),
                                    .init(color: floor.opacity(0.16), location: 0.64),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.46),
                                    .init(color: floor.opacity(0.78), location: 0.82),
                                    .init(color: floor, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                    }
                    .opacity(contentVisible || progressive && poster != nil ? 1 : 0)
                }
            }.clipped()
        }
        .accessibilityHidden(true)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: contentVisible)
        .task(id: "\(progressive)|\(subject?.id ?? "")|\(explicitWideURL?.absoluteString ?? "")|\(usesExplicitWideURL)|\(subject?.preferredCardPosterURL?.absoluteString ?? "")|\(reduceTransparency)") {
            guard progressive, !reduceTransparency, let subject else { return }
            let sourceURL = usesExplicitWideURL ? explicitWideURL : subject.backdropURL
            if let backdrop = sourceURL, ArtworkLoader.shared.cachedImage(at: backdrop, pixelLimit: 1600) != nil { return }
            let poster: PlatformImage?
            if let url = subject.preferredCardPosterURL {
                if let cached = ArtworkLoader.shared.cachedImage(at: url) { poster = cached }
                else { poster = try? await DokiArtworkView.loadImage(at: url, pixelLimit: ArtworkLoader.cardPosterPixelLimit) }
            } else {
                poster = subject.posterAsset.flatMap { PlatformImage.dokiNamed($0) }
            }
            guard !Task.isCancelled, let poster else { return }
            let blurred = await AmbientBackdropBlurCache.blurAsync(poster)
            guard !Task.isCancelled else { return }
            fallbackPoster = blurred
            fallbackSubjectID = subject.id
        }
        .task(id: "\(requestedKey)|\(reduceTransparency)|\(progressive)") {
            guard !reduceTransparency, let replacement = subject else {
                contentVisible = false
                return
            }
            let bitmap: PlatformImage
            let sourceURL = usesExplicitWideURL ? explicitWideURL : replacement.backdropURL
            if let url = sourceURL {
                do { bitmap = try await ArtworkLoader.shared.image(at: url, alternate: DokiArtworkView.alternateImageURLProvider?(url)) }
                catch { return }
            } else if let image = replacement.backdropAsset.flatMap({ PlatformImage.dokiNamed($0) }) {
                bitmap = image
            } else if !progressive, let url = replacement.preferredCardPosterURL {
                // A portrait may provide diffuse colour, never a sharp hero.
                do { bitmap = try await ArtworkLoader.shared.image(at: url, alternate: DokiArtworkView.alternateImageURLProvider?(url), pixelLimit: ArtworkLoader.cardPosterPixelLimit) }
                catch { return }
            } else { return }
            guard !Task.isCancelled else { return }
            let blurred = await AmbientBackdropBlurCache.blurAsync(bitmap)
            guard !Task.isCancelled else { return }
            displayedImage = blurred
            displayedSubjectID = replacement.id
            contentVisible = true
        }
    }
}

public struct DokiHeroBackdrop: View {
    public let subject: Subject?
    public var explicitWideURL: URL?
    public var usesExplicitWideURL: Bool
    public var sharpHidden: Bool
    public var frosted: Bool
    public var contentOpacity: Double
    public var clearHeight: CGFloat
    public var slideDirection: Int
    public var progressive: Bool
    private let explicitWideState: WideArtworkState?
    private let heroLoadFailed: Bool
    @State private var displayedImage: PlatformImage?
    @State private var displayedSubjectID: String?
    @State private var displayedToken: String?
    @State private var loadFailedToken: String?
    @State private var sharpReady = false
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlackDark
    public init(subject: Subject?, wideURL: URL? = nil, usesExplicitWideURL: Bool = false, frosted: Bool = false, contentOpacity: Double = 1, clearHeight: CGFloat = 740, slideDirection: Int = 1, sharpHidden: Bool = false, progressive: Bool = false) {
        self.sharpHidden = sharpHidden; self.subject = subject; self.frosted = frosted; self.contentOpacity = contentOpacity; self.clearHeight = clearHeight; self.slideDirection = slideDirection
        self.explicitWideURL = wideURL
        self.usesExplicitWideURL = usesExplicitWideURL
        self.progressive = progressive
        self.explicitWideState = nil
        self.heroLoadFailed = false
    }
    public init(subject: Subject?, wideState: WideArtworkState?, heroLoadFailed: Bool = false, frosted: Bool = false, contentOpacity: Double = 1, clearHeight: CGFloat = 740, slideDirection: Int = 1, sharpHidden: Bool = false, progressive: Bool = false) {
        self.sharpHidden = sharpHidden
        self.subject = subject
        self.frosted = frosted
        self.contentOpacity = contentOpacity
        self.clearHeight = clearHeight
        self.slideDirection = slideDirection
        self.explicitWideURL = wideState?.previewURL
        self.usesExplicitWideURL = wideState != nil
        self.progressive = progressive
        self.explicitWideState = wideState
        self.heroLoadFailed = heroLoadFailed
    }
    private func loadToken(for subject: Subject?) -> String? {
        guard let subject else { return nil }
        if usesExplicitWideURL {
            if let url = explicitWideURL { return url.absoluteString }
            if let asset = subject.backdropAsset { return "asset:\(asset)" }
            return nil
        }
        if let url = subject.backdropURL { return url.absoluteString }
        if let asset = subject.backdropAsset { return "asset:\(asset)" }
        return nil
    }

    public var body: some View {
        let token = loadToken(for: subject)
        let currentImage: PlatformImage? = {
            guard let displayedImage, let subject, let token,
                  displayedSubjectID == subject.id, displayedToken == token else {
                return nil
            }
            if progressive && displayedSubjectID != subject.id { return nil }
            return displayedImage
        }()
        let hasSubjectImageTarget = subject.map { $0.backdropURL != nil || $0.backdropAsset != nil } ?? false
        let isExplicitResolving = usesExplicitWideURL && explicitWideURL == nil
            && (explicitWideState == nil || explicitWideState?.isResolving == true)
        let hasExplicitTarget = usesExplicitWideURL && (explicitWideURL != nil || isExplicitResolving)
        let usesStage = !frosted && subject != nil && (hasExplicitTarget || hasSubjectImageTarget)

        GeometryReader { geometry in
            Group {
                if usesStage {
                    let metrics = sharpHeroMetrics(geometry: geometry)
                    ZStack {
                        DokiTheme.pageBackground(for: scheme, pureBlack: pureBlackDark)
                        ambientBackground
                        featheredHeroEnvelope(
                            DokiCelHeroStage(
                                isReady: currentImage != nil,
                                failed: (isExplicitResolving && heroLoadFailed)
                                    || (token != nil && loadFailedToken == token && currentImage == nil),
                                accentHex: subject?.accentHex ?? "FB7299",
                                footFade: false
                            ) {
                                sharpPreparedArtwork(currentImage: currentImage, metrics: metrics)
                            } revealContent: {
                                sharpRevealArtwork(currentImage: currentImage, metrics: metrics)
                            },
                            geometry: geometry,
                            metrics: metrics,
                            isVisible: !sharpHidden && !frosted
                        )
                    }
                    .clipped()
                } else {
                    backdropContent(geometry: geometry, currentImage: currentImage)
                }
            }
        }
        .accessibilityHidden(true)
        .task(id: "\(frosted)-\(subject?.id ?? "")-\(token ?? "none")") {
            guard !frosted, let replacement = subject else {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) { sharpReady = false }
                return
            }
            let requestedURL = usesExplicitWideURL ? explicitWideURL : replacement.backdropURL
            let currentToken = loadToken(for: replacement)
            if loadFailedToken == currentToken { loadFailedToken = nil }
            let bitmap: PlatformImage
            if let url = requestedURL {
                do {
                    bitmap = try await ArtworkLoader.shared.image(at: url, alternate: DokiArtworkView.alternateImageURLProvider?(url))
                } catch is CancellationError {
                    return
                } catch {
                    loadFailedToken = currentToken
                    return
                }
            } else if let image = replacement.backdropAsset.flatMap({ PlatformImage.dokiNamed($0) }) {
                bitmap = image
            } else {
                if usesExplicitWideURL {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) { sharpReady = false }
                }
                return // Metadata/artwork is still pending: retain the working cover.
            }
            guard !Task.isCancelled, let token = loadToken(for: replacement) else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.30)) {
                displayedImage = bitmap
                displayedSubjectID = replacement.id
                displayedToken = token
                sharpReady = true
            }
        }
    }

    private var ambientBackground: some View {
        DokiAmbientBackground(
            subject: subject,
            progressive: progressive,
            wideURL: explicitWideURL,
            usesExplicitWideURL: usesExplicitWideURL
        )
    }

    struct SharpHeroMetrics: Equatable, Sendable {
        let sharpWidth: CGFloat
        let sharpHeight: CGFloat
        let leftEdgeRatio: CGFloat
        let fadeStart: CGFloat
        let fadeQuarter: CGFloat
        let fadeMid: CGFloat
        let fadeThreeQuarter: CGFloat
        let fadeEnd: CGFloat
    }

    static func computeSharpHeroMetrics(clearHeight: CGFloat, canvasSize: CGSize) -> SharpHeroMetrics {
        let width = max(1, canvasSize.width)
        let sharpHeight = min(clearHeight, width * 0.76 * 9 / 16)
        let sharpWidth = min(width * 0.78, sharpHeight * 16 / 9)
        let leftEdgeRatio = max(0.0, 1.0 - sharpWidth / width)
        // Always start strictly inside the right-aligned image's left boundary
        // so the hard clipped edge has 0% alpha and never leaves a vertical seam.
        let fadeStart = min(0.76, leftEdgeRatio + 0.03)
        let span = max(0.14, min(0.30, 0.94 - fadeStart))
        return SharpHeroMetrics(
            sharpWidth: sharpWidth,
            sharpHeight: sharpHeight,
            leftEdgeRatio: leftEdgeRatio,
            fadeStart: fadeStart,
            fadeQuarter: fadeStart + span * 0.25,
            fadeMid: fadeStart + span * 0.52,
            fadeThreeQuarter: fadeStart + span * 0.78,
            fadeEnd: fadeStart + span
        )
    }

    private func sharpHeroMetrics(geometry: GeometryProxy) -> SharpHeroMetrics {
        Self.computeSharpHeroMetrics(clearHeight: clearHeight, canvasSize: geometry.size)
    }

    private func featheredHeroEnvelope<Stage: View>(
        _ stage: Stage,
        geometry: GeometryProxy,
        metrics: SharpHeroMetrics,
        isVisible: Bool
    ) -> some View {
        stage
            .frame(width: metrics.sharpWidth, height: metrics.sharpHeight)
            .clipped()
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topTrailing)
            .mask {
                // Smooth 5-stop ease-in-out feather starting strictly inside the right-aligned
                // image so the left boundary dissolves seamlessly in both light and dark modes.
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: metrics.fadeStart),
                        .init(color: .black.opacity(0.10), location: metrics.fadeQuarter),
                        .init(color: .black.opacity(0.42), location: metrics.fadeMid),
                        .init(color: .black.opacity(0.80), location: metrics.fadeThreeQuarter),
                        .init(color: .black, location: metrics.fadeEnd)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .mask(alignment: .top) {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.54),
                        .init(color: .black.opacity(0.76), location: 0.70),
                        .init(color: .black.opacity(0.38), location: 0.84),
                        .init(color: .black.opacity(0.10), location: 0.93),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: metrics.sharpHeight)
            }
            .scaleEffect(1 + (1 - contentOpacity) * 0.035, anchor: .topTrailing)
            .offset(x: (1 - contentOpacity) * 24)
            .opacity(isVisible ? contentOpacity : 0)
    }

    @ViewBuilder
    private func sharpPreparedArtwork(currentImage: PlatformImage?, metrics: SharpHeroMetrics) -> some View {
        if let image = currentImage, !progressive || displayedSubjectID == subject?.id {
            PreparedBackdropImage(
                image: image,
                fit: false,
                active: sharpReady,
                animated: !reduceMotion,
                direction: CGFloat(slideDirection) * 28
            )
            .frame(width: metrics.sharpWidth, height: metrics.sharpHeight)
            .clipped()
        }
    }

    @ViewBuilder
    private func sharpRevealArtwork(currentImage: PlatformImage?, metrics: SharpHeroMetrics) -> some View {
        if let image = currentImage, !progressive || displayedSubjectID == subject?.id {
            Image(platformImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: metrics.sharpWidth, height: metrics.sharpHeight)
                .clipped()
        }
    }

    @ViewBuilder
    private func sharpPreparedContent(geometry: GeometryProxy, currentImage: PlatformImage?) -> some View {
        if let image = currentImage, !progressive || displayedSubjectID == subject?.id {
            let metrics = sharpHeroMetrics(geometry: geometry)
            featheredHeroEnvelope(
                sharpPreparedArtwork(currentImage: image, metrics: metrics),
                geometry: geometry,
                metrics: metrics,
                isVisible: !sharpHidden && !frosted && sharpReady
            )
        }
    }

    @ViewBuilder
    private func backdropContent(geometry: GeometryProxy, currentImage: PlatformImage?) -> some View {
        ZStack {
            // The material floor never depends on focus, menus or hero visibility.
            ambientBackground
            sharpPreparedContent(geometry: geometry, currentImage: currentImage)
        }
        .clipped()
    }
}

public struct DokiTitleArtwork: View {
    public let subject: Subject
    public var width: CGFloat
    public var height: CGFloat
    /// How long a real-catalog row may stay empty while the logo URL/bytes catch up
    /// before the plain title is admitted. Avoids the text→logo flash on TV.
    public var resolutionGraceMilliseconds: Int
    public var alignment: Alignment
    public var fallbackFontSize: CGFloat
    public var fallbackFontWeight: Font.Weight
    public var fallbackColor: Color?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var image: PlatformImage?
    @State private var loadedURL: URL?
    @State private var showFallback = false
    @State private var graceElapsed = false
    public init(
        subject: Subject,
        width: CGFloat = 550,
        height: CGFloat = 145,
        resolutionGraceMilliseconds: Int = 2000,
        alignment: Alignment = .leading,
        fallbackFontSize: CGFloat = 58,
        fallbackFontWeight: Font.Weight = .semibold,
        fallbackColor: Color? = nil
    ) {
        self.subject = subject
        self.width = width
        self.height = height
        self.resolutionGraceMilliseconds = max(0, resolutionGraceMilliseconds)
        self.alignment = alignment
        self.fallbackFontSize = fallbackFontSize
        self.fallbackFontWeight = fallbackFontWeight
        self.fallbackColor = fallbackColor
    }
    /// Effective grace window before showing fallback text: when a caller asks
    /// for 0ms grace on a real catalog item whose TMDB logo URL is already known,
    /// allow a brief decode grace so disk-cached logos do not flash white text first.
    public static func effectiveResolutionGraceMilliseconds(
        configured: Int,
        hasLogoURL: Bool,
        isRealCatalog: Bool
    ) -> Int {
        let clamped = max(0, configured)
        if clamped > 0 { return clamped }
        return (isRealCatalog && hasLogoURL) ? 180 : 0
    }

    private var effectiveGraceMilliseconds: Int {
        Self.effectiveResolutionGraceMilliseconds(
            configured: resolutionGraceMilliseconds,
            hasLogoURL: subject.titleLogoURL != nil,
            isRealCatalog: subject.isRealCatalog
        )
    }

    public var body: some View {
        let graceMS = effectiveGraceMilliseconds
        ZStack(alignment: alignment) {
            if let image = displayedLogo {
                logoView(for: image)
                    .frame(maxWidth: width, maxHeight: height, alignment: alignment)
            } else if showFallback || graceMS == 0 {
                fallbackTitleView
            }
        }.frame(width: width, height: height, alignment: alignment)
            .task(id: subject.id) {
                image = nil
                loadedURL = nil
                showFallback = false
                graceElapsed = false
                if !subject.isRealCatalog {
                    showFallback = subject.titleLogoURL == nil
                    return
                }
                let waitMS = effectiveGraceMilliseconds
                if waitMS == 0 {
                    graceElapsed = true
                    if displayedLogo == nil { showFallback = true }
                    return
                }
                // Keep the title slot empty while map/store/decode catch up.
                // Showing text immediately made every late logo look like a flash.
                do {
                    try await Task.sleep(for: .milliseconds(waitMS))
                    try Task.checkCancellation()
                    graceElapsed = true
                    if displayedLogo == nil { showFallback = true }
                } catch { }
            }
            .task(id: subject.titleLogoURL?.absoluteString ?? "nil-\(subject.id)") {
                guard subject.isRealCatalog else { return }
                guard let url = subject.titleLogoURL else {
                    image = nil
                    loadedURL = nil
                    if graceElapsed || resolutionGraceMilliseconds == 0 { showFallback = true }
                    return
                }
                if let cached = ArtworkLoader.shared.cachedTitleLogo(at: url) {
                    image = cached
                    loadedURL = url
                    showFallback = false
                    return
                }
                do {
                    let bitmap = try await ArtworkLoader.shared.image(at: url, pixelLimit: ArtworkLoader.logoPixelLimit)
                    try Task.checkCancellation()
                    ArtworkLoader.shared.rememberTitleLogo(url, bitmap)
                    image = bitmap
                    loadedURL = url
                    showFallback = false
                } catch is CancellationError {
                    return
                } catch {
                    if graceElapsed || resolutionGraceMilliseconds == 0 { showFallback = true }
                }
            }
            .accessibilityLabel(subject.title)
    }

    @ViewBuilder
    private var fallbackTitleView: some View {
        let base = Text(subject.title)
            .font(.system(size: fallbackFontSize, weight: fallbackFontWeight))
            .multilineTextAlignment(alignment == .center ? .center : .leading)
            .lineLimit(2)
            .minimumScaleFactor(fallbackColor == nil ? 0.7 : 0.65)
        if let color = fallbackColor {
            if color == .white || colorScheme == .dark {
                base
                    .foregroundStyle(color)
                    .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                    .shadow(color: .black.opacity(0.30), radius: 12, y: 3)
            } else {
                base
                    .foregroundStyle(color)
            }
        } else {
            // No logo means no artwork halo; a crisp dark edge keeps the
            // fallback legible over bright light-mode banners too.
            base
                .shadow(color: .black.opacity(0.65), radius: 3, y: 1)
                .shadow(color: .black.opacity(0.35), radius: 14, y: 4)
        }
    }

    private struct HaloConfiguration {
        let color: Color
        let edgeOpacity: Double
        let glowOpacity: Double
    }

    private func haloConfiguration(for logo: PlatformImage) -> HaloConfiguration? {
        let evaluation = TitleLogoContrastAnalyzer.evaluate(logo)
        if colorScheme == .dark, evaluation.needsSoftLightBackingOnDark {
            return HaloConfiguration(color: .white, edgeOpacity: 0.40, glowOpacity: 0.22)
        }
        if colorScheme == .light, evaluation.needsSoftDarkBackingOnLight {
            return HaloConfiguration(color: .black, edgeOpacity: 0.38, glowOpacity: 0.16)
        }
        return nil
    }

    @ViewBuilder
    private func logoView(for logo: PlatformImage) -> some View {
        let base = Image(platformImage: logo)
            .resizable()
            .scaledToFit()
        if let halo = haloConfiguration(for: logo) {
            // Keep the crisp edge lift and soft ambient halo on separate
            // sibling passes inside a compositing group so chained shadows
            // never re-blur each other into a fuzzy white fog during swipes
            // or opacity transitions.
            ZStack {
                base
                    .shadow(color: halo.color.opacity(halo.glowOpacity), radius: reduceTransparency ? 5 : 10)
                base
                    .shadow(color: halo.color.opacity(halo.edgeOpacity), radius: 1.5)
            }
            .compositingGroup()
        } else {
            base
        }
    }

    private var displayedLogo: PlatformImage? {
        if let url = subject.titleLogoURL {
            if loadedURL == url, let image { return image }
            if let cached = ArtworkLoader.shared.cachedTitleLogo(at: url) { return cached }
        }
        return nil
    }
}
