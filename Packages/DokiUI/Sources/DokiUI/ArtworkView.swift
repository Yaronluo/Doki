import SwiftUI
import CoreImage
import DokiCore

public struct DokiArtworkView: View {
    public enum PlaceholderStyle: Sendable, Hashable {
        /// Calm Cel atmospheric fallback surface (no icon or duplicated title;
        /// cards render titles outside the artwork frame).
        case poster
        /// Clean neutral gray bust silhouette for character/person/actor avatars.
        case personBust
    }

    public let assetName: String?
    public let title: String
    public let accentHex: String
    public var imageAlignment: Alignment
    public var contentMode: ContentMode
    public var remoteURL: URL?
    public var retainWhileLoading: Bool
    /// Decode ceiling. Shelf posters keep 800; detail episode/credit cards pass a lower cap.
    public var pixelLimit: Int
    /// Optional short-edge pixel floor for `.fill`-cropped portraits (e.g. tall 1:3 character art).
    public var minimumShortEdge: Int?
    public var placeholderStyle: PlaceholderStyle
    public var animateTransition: Bool
    @State private var image: PlatformImage?
    @State private var displayedURL: URL?
    @State private var displayedPixelLimit: Int = 0
    @State private var displayedShortEdge: Int? = nil
    @State private var loadFailed = false
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiIsScrolling) private var isScrolling
    @Environment(\.colorScheme) private var colorScheme

    public init(
        assetName: String?,
        title: String,
        accentHex: String,
        contentMode: ContentMode = .fill,
        remoteURL: URL? = nil,
        retainWhileLoading: Bool = false,
        imageAlignment: Alignment = .center,
        pixelLimit: Int = 800,
        minimumShortEdge: Int? = nil,
        placeholderStyle: PlaceholderStyle = .poster,
        animateTransition: Bool = false
    ) {
        self.assetName = assetName; self.title = title; self.accentHex = accentHex
        self.imageAlignment = imageAlignment; self.contentMode = contentMode
        self.remoteURL = remoteURL; self.retainWhileLoading = retainWhileLoading
        let clampedLimit = max(16, pixelLimit)
        let clampedShortEdge = minimumShortEdge.map { max(16, $0) }
        self.pixelLimit = clampedLimit
        self.minimumShortEdge = clampedShortEdge
        self.placeholderStyle = placeholderStyle
        self.animateTransition = animateTransition
        if let remoteURL,
           let cached = ArtworkLoader.shared.cachedImage(
               at: remoteURL,
               minimumPixelLimit: clampedLimit,
               minimumShortEdge: clampedShortEdge
           ) {
            _image = State(initialValue: cached)
            _displayedURL = State(initialValue: remoteURL)
            _displayedPixelLimit = State(initialValue: clampedLimit)
            _displayedShortEdge = State(initialValue: clampedShortEdge)
        }
    }

    /// Exposes the short-edge-preserving thumbnail ceiling calculation for unit testing.
    nonisolated public static func effectiveMaxPixelSize(
        width: Double,
        height: Double,
        pixelLimit: Int,
        minimumShortEdge: Int?
    ) -> Int {
        ArtworkLoader.effectiveMaxPixelSize(
            width: width,
            height: height,
            pixelLimit: pixelLimit,
            minimumShortEdge: minimumShortEdge
        )
    }
    /// App 注入的图片主备地址：优先尝试主路线，备线用于抢跑兜底。
    @MainActor public static var primaryImageURLProvider: (@MainActor @Sendable (URL) -> URL)? {
        get { ArtworkLoader.primaryProvider }
        set { ArtworkLoader.primaryProvider = newValue }
    }
    @MainActor public static var alternateImageURLProvider: (@MainActor @Sendable (URL) -> URL?)? {
        get { ArtworkLoader.alternateProvider }
        set { ArtworkLoader.alternateProvider = newValue }
    }
    @MainActor public static var additionalImageCandidatesProvider: (@MainActor @Sendable (URL) -> [URL])? {
        get { ArtworkLoader.additionalCandidatesProvider }
        set { ArtworkLoader.additionalCandidatesProvider = newValue }
    }
    @MainActor public static var strictPrimaryImageRouting: (@MainActor @Sendable (URL) -> Bool)? {
        get { ArtworkLoader.strictPrimaryProvider }
        set { ArtworkLoader.strictPrimaryProvider = newValue }
    }
    @MainActor public static var imageTransportProvider: (@MainActor @Sendable (URL) -> (any BangumiTransport)?)? {
        get { ArtworkLoader.transportProvider }
        set { ArtworkLoader.transportProvider = newValue }
    }
    /// Warm the same bounded cache used by the view before committing a hero change.
    @MainActor public static func prefetch(_ url: URL, pixelLimit: Int = 1600) async throws {
        _ = try await ArtworkLoader.shared.image(
            at: url, alternate: alternateImageURLProvider?(url), pixelLimit: pixelLimit)
        try Task.checkCancellation()
    }
    @MainActor public static func cachedImage(at url: URL, pixelLimit: Int? = nil) -> PlatformImage? {
        if let pixelLimit { return ArtworkLoader.shared.cachedImage(at: url, pixelLimit: pixelLimit) }
        return ArtworkLoader.shared.cachedImage(at: url)
    }
    @MainActor public static func loadImage(at url: URL, pixelLimit: Int = 480) async throws -> PlatformImage {
        try await ArtworkLoader.shared.image(
            at: url,
            alternate: alternateImageURLProvider?(url),
            pixelLimit: pixelLimit
        )
    }
    /// Title logos decode at w500 class and enter the small handoff LRU.
    @MainActor public static func prefetchTitleLogo(_ url: URL) async throws {
        let image = try await ArtworkLoader.shared.image(
            at: url,
            alternate: alternateImageURLProvider?(url),
            pixelLimit: ArtworkLoader.logoPixelLimit
        )
        try Task.checkCancellation()
        ArtworkLoader.shared.rememberTitleLogo(url, image)
    }
    /// Neighbor warm-up: bytes only, no decode (izuko downloadToCache).
    @MainActor public static func prefetchToDisk(_ url: URL) async {
        await ArtworkLoader.shared.downloadToDisk(at: url, alternate: alternateImageURLProvider?(url))
    }
    /// Decode ceiling for dense shelf/grid poster cards (480px on 1080p, 800px on 4K).
    public static var cardPosterPixelLimit: Int { ArtworkLoader.cardPosterPixelLimit }
    public static func cardPosterPixelLimit(forDisplayScale scale: CGFloat) -> Int {
        ArtworkLoader.cardPosterPixelLimit(forDisplayScale: scale)
    }
    /// Daily discovery requires a real portrait and an independent landscape
    /// image. HTTP success or a nonempty URL alone cannot establish that.
    @MainActor public static func prefetch(_ url: URL, orientation: ArtworkOrientation) async throws {
        let size = try await ArtworkLoader.shared.imageDimensions(at: url, alternate: alternateImageURLProvider?(url))
        try Task.checkCancellation()
        guard orientation.accepts(width: size.width, height: size.height) else {
            throw URLError(.cannotDecodeContentData)
        }
    }
    @MainActor public static func resetHostPreference() { ArtworkLoader.shared.resetHostPreference() }
    @MainActor public static func clearMemoryCache() { ArtworkLoader.shared.clearMemory() }
    public var body: some View {
        let currentBitmap = bitmap
        let backingColor: Color = placeholderStyle == .personBust
            ? (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
            : Color(dokiHex: accentHex).opacity(0.12)
        backingColor
            .overlay(alignment: imageAlignment) {
                if let currentBitmap {
                    Image(platformImage: currentBitmap)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .id(displayedURL)
                        .transition(.opacity)
                }
            }
            .overlay {
                if currentBitmap == nil {
                    switch placeholderStyle {
                    case .poster:
                        if remoteURL != nil && !loadFailed {
                            DokiCelShimmerSurface(accentHex: accentHex)
                                .transition(.opacity)
                        } else {
                            DokiCelUnavailableSurface(accentHex: accentHex)
                                .transition(.opacity)
                        }
                    case .personBust:
                        DokiPersonBustPlaceholder()
                    }
                }
            }
            .clipped()
            .onChange(of: remoteURL) { _, _ in
                loadFailed = false
            }
            .task(id: "\(remoteURL?.absoluteString ?? "")#\(pixelLimit)#\(minimumShortEdge ?? 0)") {
                guard let remoteURL else {
                    loadFailed = false
                    return
                }
                loadFailed = false
                let limit = pixelLimit
                let shortEdge = minimumShortEdge
                if displayedURL == remoteURL,
                   displayedPixelLimit == limit,
                   displayedShortEdge == shortEdge,
                   image != nil {
                    return
                }
                if let cached = ArtworkLoader.shared.cachedImage(
                    at: remoteURL,
                    minimumPixelLimit: limit,
                    minimumShortEdge: shortEdge
                ) {
                    if image !== cached || displayedURL != remoteURL || displayedPixelLimit != limit || displayedShortEdge != shortEdge {
                        image = cached
                        displayedURL = remoteURL
                        displayedPixelLimit = limit
                        displayedShortEdge = shortEdge
                    }
                    return
                }
                for attempt in 0..<3 {
                    do {
                        let replacement = try await ArtworkLoader.shared.image(
                            at: remoteURL,
                            alternate: Self.alternateImageURLProvider?(remoteURL),
                            pixelLimit: limit,
                            minimumShortEdge: shortEdge
                        )
                        try Task.checkCancellation()
                        if !reduceMotion && !isScrolling {
                            withAnimation(.easeOut(duration: 0.22)) {
                                image = replacement
                                displayedURL = remoteURL
                                displayedPixelLimit = limit
                                displayedShortEdge = shortEdge
                            }
                        } else {
                            image = replacement
                            displayedURL = remoteURL
                            displayedPixelLimit = limit
                            displayedShortEdge = shortEdge
                        }
                        return
                    } catch {
                        guard !Task.isCancelled else { return }
                        if attempt < 2 {
                            do { try await Task.sleep(for: .seconds(attempt + 1)) } catch { return }
                        } else {
                            loadFailed = true
                            return
                        }
                    }
                }
            }
            .accessibilityLabel(Text(title))
    }
    private var bitmap: PlatformImage? {
        if let image {
            if displayedURL == remoteURL || retainWhileLoading { return image }
            if let displayedURL, let remoteURL,
               ArtworkLoader.logicalIdentity(for: displayedURL) == ArtworkLoader.logicalIdentity(for: remoteURL) {
                return image
            }
        }
        if let remoteURL {
            if let hit = ArtworkLoader.shared.cachedImage(
                at: remoteURL,
                minimumPixelLimit: pixelLimit,
                minimumShortEdge: minimumShortEdge
            ) {
                return hit
            }
            // Larger decoded copies are acceptable stand-ins until the card size lands.
            if minimumShortEdge == nil, let cached = ArtworkLoader.shared.cachedImage(at: remoteURL) { return cached }
        }
        if let assetName { return PlatformImage.dokiNamed(assetName) }
        return nil
    }
}

/// Neutral gray bust silhouette placeholder for character, staff, and voice-actor avatars
/// when no portrait exists or while artwork is loading.
public struct DokiPersonBustPlaceholder: View {
    @Environment(\.colorScheme) private var scheme

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            let side = max(24, min(geo.size.width, geo.size.height))
            ZStack(alignment: .bottom) {
                LinearGradient(
                    colors: scheme == .dark
                        ? [Color.white.opacity(0.09), Color.white.opacity(0.14)]
                        : [Color(white: 0.90), Color(white: 0.85)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Image(systemName: "person.fill")
                    .resizable()
                    .scaledToFit()
                    .frame(width: side * 0.78, height: side * 0.78)
                    .foregroundStyle(
                        scheme == .dark
                            ? Color.white.opacity(0.30)
                            : Color(white: 0.62)
                    )
                    .offset(y: side * 0.04)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

/// Sharp, aspect-aware portrait view for anime characters, production staff, and voice actors.
/// Uses short-edge-preserving decoding so tall 1:3 standing illustrations stay crisp inside
/// square/circular avatars, and falls back to `DokiPersonBustPlaceholder` with zero truncated text.
public struct DokiPersonAvatarView: View {
    public let title: String
    public let remoteURL: URL?
    public var minimumShortEdge: Int
    public var pixelLimit: Int
    public var animateTransition: Bool

    public init(
        title: String,
        remoteURL: URL?,
        minimumShortEdge: Int = 280,
        pixelLimit: Int = 400,
        animateTransition: Bool = true
    ) {
        self.title = title
        self.remoteURL = remoteURL
        self.minimumShortEdge = minimumShortEdge
        self.pixelLimit = pixelLimit
        self.animateTransition = animateTransition
    }

    public var body: some View {
        if let remoteURL {
            DokiArtworkView(
                assetName: nil,
                title: title,
                accentHex: "8E8E93",
                contentMode: .fill,
                remoteURL: remoteURL,
                retainWhileLoading: true,
                imageAlignment: .top,
                pixelLimit: pixelLimit,
                minimumShortEdge: minimumShortEdge,
                placeholderStyle: .personBust,
                animateTransition: animateTransition
            )
        } else {
            DokiPersonBustPlaceholder()
                .accessibilityLabel(Text(title))
        }
    }
}

/// Bounded in-memory negative cache so a failed or too-small studio logo is
/// not retried on every scroll/back navigation. Short TTL lets transient
/// network failures recover on a later visit.
final class StudioLogoFailureCache: @unchecked Sendable {
    static let shared = StudioLogoFailureCache()
    private let lock = NSLock()
    private var entries: [String: Date] = [:]
    private var order: [String] = []
    private let ttl: TimeInterval = 120
    private let maxCount = 128

    func isFailed(_ key: String, now: Date = Date()) -> Bool {
        lock.withLock {
            guard let timestamp = entries[key] else { return false }
            if now.timeIntervalSince(timestamp) < ttl { return true }
            entries.removeValue(forKey: key)
            return false
        }
    }

    func markFailed(_ key: String, now: Date = Date()) {
        lock.withLock {
            if entries[key] == nil {
                order.append(key)
                if order.count > maxCount {
                    let oldest = order.removeFirst()
                    entries.removeValue(forKey: oldest)
                }
            }
            entries[key] = now
        }
    }

    func isAllFailed(_ keys: [String], now: Date = Date()) -> Bool {
        guard !keys.isEmpty else { return false }
        return keys.allSatisfy { isFailed($0, now: now) }
    }

    func reset() {
        lock.withLock {
            entries.removeAll()
            order.removeAll()
        }
    }
}

/// Transparent-backing studio logo renderer for gallery tiles & hero badges.
/// Unlike `DokiArtworkView`, it draws no rectangular or monogram placeholder:
/// while loading or when every candidate fails / is too small, it renders an
/// optional plain-text fallback (or nothing). Successful bitmaps are processed
/// via CoreGraphics flood fill (`StudioLogoProcessor`) to knock out opaque
/// white outer backgrounds, adapt dark-ink wordmarks for dark glass surfaces,
/// and auto-trim empty margins.
public struct DokiStudioLogoView: View {
    public let remoteURLs: [URL]
    public var pixelLimit: Int
    /// When set, sizes the resolved bitmap to its exact aspect-fitted dimensions
    /// within `maxLogoSize` so surrounding glass plaques hug square and wide logos
    /// tightly without trailing dead space.
    public var maxLogoSize: CGSize?
    /// Overrides automatic dark-glass ink adaptation. Defaults to `colorScheme == .dark`.
    public var adaptForDarkSurface: Bool?
    /// Caps how far the bitmap may be enlarged relative to its native screen
    /// resolution. Pass `1.35`–`1.5` so tiny low-resolution wordmarks fall back
    /// to clean typography instead of turning blurry.
    public var maxUpscale: CGFloat?
    /// Brand-color adaptation (cards/search) or Apple TV+ luminous monochrome
    /// white silhouette (cinema heroes).
    public var renderingStyle: StudioLogoRenderingStyle
    /// Optional minimum cropped pixel dimensions required before a logo bitmap
    /// is accepted (e.g. hero lockups require at least 260×44px).
    public var minimumLongEdgePixels: CGFloat?
    public var minimumShortEdgePixels: CGFloat?
    public var onPhaseChange: ((StudioLogoLoadPhase) -> Void)?
    private let fallbackBuilder: (() -> AnyView)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var image: PlatformImage?
    @State private var displayedURL: URL?
    @State private var displayedDarkSurface: Bool = false
    @State private var displayedRenderingStyle: StudioLogoRenderingStyle = .brandColor
    @State private var phase: StudioLogoLoadPhase = .loading

    public init(
        remoteURLs: [URL],
        pixelLimit: Int = 360,
        maxLogoSize: CGSize? = nil,
        adaptForDarkSurface: Bool? = nil,
        maxUpscale: CGFloat? = nil,
        renderingStyle: StudioLogoRenderingStyle = .brandColor,
        minimumLongEdgePixels: CGFloat? = nil,
        minimumShortEdgePixels: CGFloat? = nil,
        onPhaseChange: ((StudioLogoLoadPhase) -> Void)? = nil
    ) {
        self.init(
            remoteURLs: remoteURLs,
            pixelLimit: pixelLimit,
            maxLogoSize: maxLogoSize,
            adaptForDarkSurface: adaptForDarkSurface,
            maxUpscale: maxUpscale,
            renderingStyle: renderingStyle,
            minimumLongEdgePixels: minimumLongEdgePixels,
            minimumShortEdgePixels: minimumShortEdgePixels,
            onPhaseChange: onPhaseChange,
            fallbackBuilder: nil
        )
    }

    public init<Fallback: View>(
        remoteURLs: [URL],
        pixelLimit: Int = 360,
        maxLogoSize: CGSize? = nil,
        adaptForDarkSurface: Bool? = nil,
        maxUpscale: CGFloat? = nil,
        renderingStyle: StudioLogoRenderingStyle = .brandColor,
        minimumLongEdgePixels: CGFloat? = nil,
        minimumShortEdgePixels: CGFloat? = nil,
        onPhaseChange: ((StudioLogoLoadPhase) -> Void)? = nil,
        @ViewBuilder fallback: @escaping () -> Fallback
    ) {
        self.init(
            remoteURLs: remoteURLs,
            pixelLimit: pixelLimit,
            maxLogoSize: maxLogoSize,
            adaptForDarkSurface: adaptForDarkSurface,
            maxUpscale: maxUpscale,
            renderingStyle: renderingStyle,
            minimumLongEdgePixels: minimumLongEdgePixels,
            minimumShortEdgePixels: minimumShortEdgePixels,
            onPhaseChange: onPhaseChange,
            fallbackBuilder: { AnyView(fallback()) }
        )
    }

    private init(
        remoteURLs: [URL],
        pixelLimit: Int,
        maxLogoSize: CGSize?,
        adaptForDarkSurface: Bool?,
        maxUpscale: CGFloat?,
        renderingStyle: StudioLogoRenderingStyle,
        minimumLongEdgePixels: CGFloat?,
        minimumShortEdgePixels: CGFloat?,
        onPhaseChange: ((StudioLogoLoadPhase) -> Void)?,
        fallbackBuilder: (() -> AnyView)?
    ) {
        let unique = Self.deduplicated(remoteURLs)
        self.remoteURLs = unique
        self.pixelLimit = max(32, pixelLimit)
        self.maxLogoSize = maxLogoSize
        self.adaptForDarkSurface = adaptForDarkSurface
        self.maxUpscale = maxUpscale
        self.renderingStyle = renderingStyle
        self.minimumLongEdgePixels = minimumLongEdgePixels
        self.minimumShortEdgePixels = minimumShortEdgePixels
        self.onPhaseChange = onPhaseChange
        self.fallbackBuilder = fallbackBuilder

        let initialDark = adaptForDarkSurface ?? (renderingStyle == .monochromeWhite)
        for url in unique {
            let key = Self.cacheKey(
                for: url,
                limit: self.pixelLimit,
                darkSurface: initialDark,
                renderingStyle: renderingStyle
            )
            if let processed = StudioLogoProcessor.cachedProcessed(forKey: key) {
                _image = State(initialValue: processed)
                _displayedURL = State(initialValue: url)
                _displayedDarkSurface = State(initialValue: initialDark)
                _displayedRenderingStyle = State(initialValue: renderingStyle)
                _phase = State(initialValue: .loaded)
                break
            }
        }
    }

    private var effectiveDarkSurface: Bool {
        adaptForDarkSurface ?? (renderingStyle == .monochromeWhite ? true : colorScheme == .dark)
    }

    public static func cacheKey(
        for url: URL,
        limit: Int,
        darkSurface: Bool,
        renderingStyle: StudioLogoRenderingStyle = .brandColor
    ) -> String {
        switch renderingStyle {
        case .brandColor:
            return "studio-logo-v2|\(darkSurface ? "dark" : "light")|\(url.absoluteString)#\(limit)"
        case .monochromeWhite:
            return "studio-logo-v3|mono-white|\(url.absoluteString)#\(limit)"
        }
    }

    /// Seeds a raw decoded bitmap in memory without a processed logo entry so
    /// tests can exercise the asynchronous logo loading lifecycle without network I/O.
    @MainActor public static func seedRawCache(_ image: PlatformImage, for url: URL, pixelLimit: Int = 480) {
        ArtworkLoader.shared.rememberRawImage(image, for: url, pixelLimit: max(32, pixelLimit))
    }

    public static func deduplicated(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for url in urls {
            let raw = url.absoluteString
            guard seen.insert(raw).inserted else { continue }
            result.append(url)
        }
        return result
    }

    public static func candidateKey(_ urls: [URL]) -> String {
        deduplicated(urls).map(\.absoluteString).joined(separator: "|")
    }

    public static func isDisplayable(
        _ bitmap: PlatformImage,
        maxLogoSize: CGSize?,
        displayScale: CGFloat,
        maxUpscale: CGFloat?,
        minimumLongEdgePixels: CGFloat? = nil,
        minimumShortEdgePixels: CGFloat? = nil
    ) -> Bool {
        guard let maxLogoSize else {
            let longEdge = max(bitmap.size.width, bitmap.size.height)
            let shortEdge = min(bitmap.size.width, bitmap.size.height)
            if let minimumLongEdgePixels, longEdge < minimumLongEdgePixels { return false }
            if let minimumShortEdgePixels, shortEdge < minimumShortEdgePixels { return false }
            return true
        }
        return !StudioLogoLayout.prefersTextFallback(
            bitmapSize: bitmap.size,
            limit: maxLogoSize,
            displayScale: displayScale,
            maxUpscale: maxUpscale,
            minLongEdgePixels: minimumLongEdgePixels,
            minShortEdgePixels: minimumShortEdgePixels
        )
    }

    public static func cachedPhase(
        for urls: [URL],
        pixelLimit: Int,
        darkSurface: Bool,
        maxLogoSize: CGSize?,
        displayScale: CGFloat,
        maxUpscale: CGFloat?,
        renderingStyle: StudioLogoRenderingStyle = .brandColor,
        minimumLongEdgePixels: CGFloat? = nil,
        minimumShortEdgePixels: CGFloat? = nil
    ) -> StudioLogoLoadPhase {
        let unique = deduplicated(urls)
        guard !unique.isEmpty else { return .unavailable }
        let limit = max(32, pixelLimit)
        var allUnavailable = true
        for url in unique {
            let key = cacheKey(
                for: url,
                limit: limit,
                darkSurface: darkSurface,
                renderingStyle: renderingStyle
            )
            if let processed = StudioLogoProcessor.cachedProcessed(forKey: key) {
                if isDisplayable(
                    processed,
                    maxLogoSize: maxLogoSize,
                    displayScale: displayScale,
                    maxUpscale: maxUpscale,
                    minimumLongEdgePixels: minimumLongEdgePixels,
                    minimumShortEdgePixels: minimumShortEdgePixels
                ) {
                    return .loaded
                }
                continue
            }
            if !StudioLogoFailureCache.shared.isFailed(key) {
                allUnavailable = false
            }
        }
        return allUnavailable ? .unavailable : .loading
    }

    public static func resolvedPhase(
        state: StudioLogoPhaseTracker,
        urls: [URL],
        pixelLimit: Int,
        darkSurface: Bool,
        maxLogoSize: CGSize?,
        displayScale: CGFloat,
        maxUpscale: CGFloat?,
        renderingStyle: StudioLogoRenderingStyle = .brandColor,
        minimumLongEdgePixels: CGFloat? = nil,
        minimumShortEdgePixels: CGFloat? = nil
    ) -> StudioLogoLoadPhase {
        let unique = deduplicated(urls)
        let key = candidateKey(unique)
        guard !key.isEmpty else { return .unavailable }
        if state.key == key {
            return state.phase
        }
        return cachedPhase(
            for: unique,
            pixelLimit: pixelLimit,
            darkSurface: darkSurface,
            maxLogoSize: maxLogoSize,
            displayScale: displayScale,
            maxUpscale: maxUpscale,
            renderingStyle: renderingStyle,
            minimumLongEdgePixels: minimumLongEdgePixels,
            minimumShortEdgePixels: minimumShortEdgePixels
        )
    }

    private func resolvedBitmap(forDark dark: Bool) -> PlatformImage? {
        for url in remoteURLs {
            let key = Self.cacheKey(
                for: url,
                limit: pixelLimit,
                darkSurface: dark,
                renderingStyle: renderingStyle
            )
            if let processed = StudioLogoProcessor.cachedProcessed(forKey: key),
               Self.isDisplayable(
                   processed,
                   maxLogoSize: maxLogoSize,
                   displayScale: displayScale,
                   maxUpscale: maxUpscale,
                   minimumLongEdgePixels: minimumLongEdgePixels,
                   minimumShortEdgePixels: minimumShortEdgePixels
               ) {
                return processed
            }
        }
        if let image,
           StudioLogoDisplayState.isCurrent(
               url: remoteURLs.first,
               displayedURL: displayedURL,
               displayedDarkSurface: displayedDarkSurface,
               darkSurface: dark,
               displayedRenderingStyle: displayedRenderingStyle,
               renderingStyle: renderingStyle
           ),
           Self.isDisplayable(
               image,
               maxLogoSize: maxLogoSize,
               displayScale: displayScale,
               maxUpscale: maxUpscale,
               minimumLongEdgePixels: minimumLongEdgePixels,
               minimumShortEdgePixels: minimumShortEdgePixels
           ) {
            return image
        }
        // Retain an already-loaded fallback (e.g. Bangumi) while a higher-priority
        // candidate (e.g. TMDB override) is loading, or when that candidate fails.
        if let image,
           displayedDarkSurface == dark,
           displayedRenderingStyle == renderingStyle,
           let displayedURL,
           remoteURLs.contains(displayedURL),
           Self.isDisplayable(
               image,
               maxLogoSize: maxLogoSize,
               displayScale: displayScale,
               maxUpscale: maxUpscale,
               minimumLongEdgePixels: minimumLongEdgePixels,
               minimumShortEdgePixels: minimumShortEdgePixels
           ) {
            return image
        }
        return nil
    }

    private func fittedSize(for bmp: PlatformImage, inside maxSize: CGSize) -> CGSize {
        StudioLogoLayout.fittedSize(
            bitmapSize: bmp.size,
            limit: maxSize,
            displayScale: displayScale,
            maxUpscale: maxUpscale
        )
    }

    private func updatePhase(_ next: StudioLogoLoadPhase) {
        phase = next
        onPhaseChange?(next)
    }

    private func taskID(dark: Bool) -> String {
        "\(Self.candidateKey(remoteURLs))#\(pixelLimit)#\(dark ? "dark" : "light")#\(renderingStyle.rawValue)#\(displayScale)"
    }

    public var body: some View {
        ZStack {
            if let bmp = resolvedBitmap(forDark: effectiveDarkSurface) {
                if let maxLogoSize {
                    let fitted = fittedSize(for: bmp, inside: maxLogoSize)
                    Image(platformImage: bmp)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: fitted.width, height: fitted.height)
                        .transition(.opacity)
                } else {
                    Image(platformImage: bmp)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .transition(.opacity)
                }
            } else if let fallbackBuilder {
                fallbackBuilder()
                    .transition(.opacity)
            } else {
                // Keep a concrete view in the hierarchy so SwiftUI mounts this
                // view's `.task` lifecycle even when no bitmap or text fallback
                // is available yet (for example studio cards on detail pages).
                Color.clear
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: displayedURL)
        .task(id: taskID(dark: effectiveDarkSurface)) {
            await runLoad(dark: effectiveDarkSurface)
        }
    }

    private func runLoad(dark: Bool) async {
        let urls = remoteURLs
        let style = renderingStyle
        guard !urls.isEmpty else {
            image = nil
            displayedURL = nil
            updatePhase(.unavailable)
            return
        }

        if let first = urls.first,
           StudioLogoDisplayState.isCurrent(
               url: first,
               displayedURL: displayedURL,
               displayedDarkSurface: displayedDarkSurface,
               darkSurface: dark,
               displayedRenderingStyle: displayedRenderingStyle,
               renderingStyle: style
           ),
           let image,
           Self.isDisplayable(
               image,
               maxLogoSize: maxLogoSize,
               displayScale: displayScale,
               maxUpscale: maxUpscale,
               minimumLongEdgePixels: minimumLongEdgePixels,
               minimumShortEdgePixels: minimumShortEdgePixels
           ) {
            updatePhase(.loaded)
            return
        }

        let initialBitmap = resolvedBitmap(forDark: dark)
        if initialBitmap == nil {
            image = nil
            displayedURL = nil
            updatePhase(.loading)
        } else {
            updatePhase(.loaded)
        }

        for url in urls {
            if Task.isCancelled { return }
            let key = Self.cacheKey(for: url, limit: pixelLimit, darkSurface: dark, renderingStyle: style)
            if let processed = StudioLogoProcessor.cachedProcessed(forKey: key) {
                if Self.isDisplayable(
                    processed,
                    maxLogoSize: maxLogoSize,
                    displayScale: displayScale,
                    maxUpscale: maxUpscale,
                    minimumLongEdgePixels: minimumLongEdgePixels,
                    minimumShortEdgePixels: minimumShortEdgePixels
                ) {
                    image = processed
                    displayedURL = url
                    displayedDarkSurface = dark
                    displayedRenderingStyle = style
                    updatePhase(.loaded)
                    return
                } else {
                    StudioLogoFailureCache.shared.markFailed(key)
                    continue
                }
            }
            if StudioLogoFailureCache.shared.isFailed(key) { continue }

            var rawLoaded: PlatformImage? = ArtworkLoader.shared.cachedImage(at: url, minimumPixelLimit: pixelLimit)
                ?? ArtworkLoader.shared.cachedImage(at: url)
            if rawLoaded == nil {
                do {
                    rawLoaded = try await ArtworkLoader.shared.image(
                        at: url,
                        alternate: DokiArtworkView.alternateImageURLProvider?(url),
                        pixelLimit: pixelLimit
                    )
                } catch {
                    if Task.isCancelled { return }
                    if !(error is CancellationError) {
                        StudioLogoFailureCache.shared.markFailed(key)
                    }
                    continue
                }
            }
            guard let rawLoaded, !Task.isCancelled else {
                if !Task.isCancelled {
                    StudioLogoFailureCache.shared.markFailed(key)
                }
                continue
            }
            let processed = await Task.detached(priority: .userInitiated) {
                StudioLogoProcessor.process(
                    rawLoaded,
                    cacheKey: key,
                    darkSurface: dark,
                    maxDimension: pixelLimit,
                    renderingStyle: style
                )
            }.value
            guard !Task.isCancelled else { return }
            if Self.isDisplayable(
                processed,
                maxLogoSize: maxLogoSize,
                displayScale: displayScale,
                maxUpscale: maxUpscale,
                minimumLongEdgePixels: minimumLongEdgePixels,
                minimumShortEdgePixels: minimumShortEdgePixels
            ) {
                image = processed
                displayedURL = url
                displayedDarkSurface = dark
                displayedRenderingStyle = style
                updatePhase(.loaded)
                return
            } else {
                StudioLogoFailureCache.shared.markFailed(key)
            }
        }

        if Task.isCancelled { return }
        if let retained = resolvedBitmap(forDark: dark), retained.size.width > 0 {
            updatePhase(.loaded)
        } else {
            image = nil
            displayedURL = nil
            updatePhase(.unavailable)
        }
    }
}

/// Offscreen pre-blurred artwork cache so ambient backgrounds and fallback cards
/// render a flat GPU-ready bitmap with zero live `.blur(...)` Metal pass per frame.
final class DokiBlurredArtworkCache: @unchecked Sendable {
    static let shared = DokiBlurredArtworkCache()

    private let cache = NSCache<NSString, PlatformImage>()
    private let ciContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false
    ])

    private init() {
        cache.countLimit = 64
        cache.totalCostLimit = 16 * 1024 * 1024
    }

    func cached(forKey key: String) -> PlatformImage? {
        cache.object(forKey: key as NSString)
    }

    func blur(_ source: PlatformImage, radius: CGFloat, cacheKey: String) -> PlatformImage {
        if let hit = cache.object(forKey: cacheKey as NSString) {
            return hit
        }
        guard let cgImage = source.dokiCGImage else {
            return source
        }
        let ciInput = CIImage(cgImage: cgImage)
        let extent = ciInput.extent
        guard !extent.isEmpty else { return source }
        let clamped = ciInput.clampedToExtent()
        guard let filter = CIFilter(name: "CIGaussianBlur") else {
            return source
        }
        filter.setValue(clamped, forKey: kCIInputImageKey)
        filter.setValue(Double(max(1, radius)), forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: extent),
              let blurredCG = ciContext.createCGImage(output, from: extent) else {
            return source
        }
        let result = PlatformImage.dokiFromCGImage(blurredCG)
        cache.setObject(result, forKey: cacheKey as NSString, cost: result.dokiByteCost)
        return result
    }
}

/// Renders a pre-blurred offscreen bitmap instead of applying a live SwiftUI `.blur(...)`
/// filter on every display refresh.
public struct DokiBlurredArtworkView: View {
    public let assetName: String?
    public let title: String
    public let accentHex: String
    public let remoteURL: URL?
    public var pixelLimit: Int
    public var blurRadius: CGFloat
    public var imageAlignment: Alignment

    @State private var blurredImage: PlatformImage?
    @State private var displayedKey: String?

    public init(
        assetName: String?,
        title: String,
        accentHex: String,
        remoteURL: URL?,
        pixelLimit: Int = 120,
        blurRadius: CGFloat = 8,
        imageAlignment: Alignment = .center
    ) {
        self.assetName = assetName
        self.title = title
        self.accentHex = accentHex
        self.remoteURL = remoteURL
        self.pixelLimit = max(48, pixelLimit)
        self.blurRadius = max(1, blurRadius)
        self.imageAlignment = imageAlignment
        let key = Self.cacheKey(assetName: assetName, remoteURL: remoteURL, pixelLimit: max(48, pixelLimit), blurRadius: max(1, blurRadius))
        if let hit = DokiBlurredArtworkCache.shared.cached(forKey: key) {
            _blurredImage = State(initialValue: hit)
            _displayedKey = State(initialValue: key)
        }
    }

    private static func cacheKey(assetName: String?, remoteURL: URL?, pixelLimit: Int, blurRadius: CGFloat) -> String {
        let source = remoteURL.map { ArtworkLoader.logicalIdentity(for: $0) } ?? (assetName ?? "")
        return "blur-v1|\(source)#\(pixelLimit)@\(Int(blurRadius.rounded()))"
    }

    private var currentKey: String {
        Self.cacheKey(assetName: assetName, remoteURL: remoteURL, pixelLimit: pixelLimit, blurRadius: blurRadius)
    }

    private var resolvedBitmap: PlatformImage? {
        if let blurredImage, displayedKey == currentKey {
            return blurredImage
        }
        return DokiBlurredArtworkCache.shared.cached(forKey: currentKey)
    }

    public var body: some View {
        let key = currentKey
        GeometryReader { geo in
            Group {
                if let bmp = resolvedBitmap {
                    Image(platformImage: bmp)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: imageAlignment)
                } else {
                    LinearGradient(
                        colors: [
                            DokiTheme.accent(hex: accentHex).opacity(0.45),
                            Color(red: 0.06, green: 0.06, blue: 0.08)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .clipped()
        }
        .task(id: key) {
            if let hit = DokiBlurredArtworkCache.shared.cached(forKey: key) {
                blurredImage = hit
                displayedKey = key
                return
            }
            var raw: PlatformImage?
            if let remoteURL {
                raw = ArtworkLoader.shared.cachedImage(at: remoteURL, minimumPixelLimit: pixelLimit)
                    ?? ArtworkLoader.shared.cachedImage(at: remoteURL)
                if raw == nil {
                    raw = try? await ArtworkLoader.shared.image(
                        at: remoteURL,
                        alternate: DokiArtworkView.alternateImageURLProvider?(remoteURL),
                        pixelLimit: pixelLimit
                    )
                }
            } else if let assetName {
                raw = PlatformImage.dokiNamed(assetName)
            }
            guard let source = raw, !Task.isCancelled else { return }
            let radius = blurRadius
            let result = await Task.detached(priority: .userInitiated) {
                DokiBlurredArtworkCache.shared.blur(source, radius: radius, cacheKey: key)
            }.value
            guard !Task.isCancelled else { return }
            blurredImage = result
            displayedKey = key
        }
    }
}
