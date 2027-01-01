import SwiftUI
import DokiCore

/// Pure-math Ken Burns camera drift for `DokiStudioCinemaBackdrop`.
/// Scale stays in `[1.08, 1.14]` while translation stays within `±11pt` (iPhone)
/// or `±16pt` (Mac/TV), mathematically preventing exposed border gaps at every
/// viewport size while delivering a calm Apple TV+ / Disney+ Brand Hub feel.
public enum DokiStudioShowcaseMotion {
    public static let slideDuration: TimeInterval = 7.5
    public static let crossfadeDuration: TimeInterval = 0.85

    public struct FrameTransform: Equatable, Sendable {
        public let scale: CGFloat
        public let offsetX: CGFloat
        public let offsetY: CGFloat

        public init(scale: CGFloat, offsetX: CGFloat, offsetY: CGFloat) {
            self.scale = scale
            self.offsetX = offsetX
            self.offsetY = offsetY
        }

        public static let identity = FrameTransform(scale: 1.0, offsetX: 0, offsetY: 0)
    }

    public static func frameTransform(
        elapsedInSlide: TimeInterval,
        slideIndex: Int,
        style: DokiStudioCinemaBackdrop.LayoutStyle
    ) -> FrameTransform {
        let clamped = min(1.0, max(0.0, elapsedInSlide / max(0.1, slideDuration)))
        let eased = 0.5 - 0.5 * cos(.pi * clamped)
        let zoomingIn = slideIndex.isMultiple(of: 2)
        let scaleStart: CGFloat = zoomingIn ? 1.08 : 1.14
        let scaleEnd: CGFloat = zoomingIn ? 1.14 : 1.08
        let scale = scaleStart + (scaleEnd - scaleStart) * CGFloat(eased)

        let maxX: CGFloat = style == .portraitBrandMist ? 11 : 16
        let maxY: CGFloat = style == .portraitBrandMist ? 5 : 6
        let directionX: CGFloat = zoomingIn ? 1 : -1
        let directionY: CGFloat = (slideIndex % 3 == 0) ? -1 : 1

        let offsetX = directionX * maxX * CGFloat(eased * 2 - 1)
        let offsetY = directionY * maxY * CGFloat(eased * 2 - 1)
        return FrameTransform(scale: scale, offsetX: offsetX, offsetY: offsetY)
    }

    public static func wrappedIndex(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let mod = index % count
        return mod >= 0 ? mod : mod + count
    }
}

/// Lightweight slide descriptor passed into `DokiStudioCinemaBackdrop`.
public struct DokiStudioShowcaseSlide: Identifiable, Equatable, Sendable {
    public let subject: Subject
    public let wideURL: URL?

    public var id: String { subject.id }

    public init(subject: Subject, wideURL: URL?) {
        self.subject = subject
        self.wideURL = wideURL
    }
}

/// Cinematic Brand-Hub hero backdrop inspired by Apple TV+ / Disney+ Studio Hubs.
///
/// - `.portraitBrandMist` (iPhone): Heavily diffused colour wash derived from the
///   active 16:9 showcase still — no recognisable composition is painted behind
///   the brand lockup, so widescreen artwork is never tall-cropped. It keeps the
///   upper plate luminous and dissolves to 0% alpha before the bottom edge.
/// - `.wideRightCinema` (Mac): Full-bleed widescreen cinema banner with bright,
///   un-darkened upper artwork (~54% crisp), progressive soft-focus melt, and a
///   seamless dissolve directly into the live dynamic theme `baseColor` (`heroMelt`)
///   so both Light and Dark modes stay luminous with zero dark blanket or gray seam.
/// - `.tvFullBleedCinema` (Apple TV): 1080p full-viewport cinema cover matching
///   `SubjectDetailView`, keeping the upper 55%+ razor-sharp at rest and smoothly
///   melting into a frosted ambient floor (`contentScrolled == true`) when the
///   viewer scrolls down into shelves.
public struct DokiStudioCinemaBackdrop: View {
    public enum LayoutStyle: Sendable {
        case portraitBrandMist
        case wideRightCinema
        case tvFullBleedCinema
    }

    public let slides: [DokiStudioShowcaseSlide]
    public let activeIndex: Int
    public let accentColor: Color
    public let baseColor: Color
    public let style: LayoutStyle
    public var usesFixtures: Bool
    public var pullDownOffset: CGFloat
    public var darkCanvas: Bool
    public var animateMotion: Bool
    public var contentScrolled: Bool
    public var allowPosterFallback: Bool

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    public init(
        slides: [DokiStudioShowcaseSlide],
        activeIndex: Int,
        accentColor: Color,
        baseColor: Color,
        style: LayoutStyle,
        usesFixtures: Bool = false,
        pullDownOffset: CGFloat = 0,
        darkCanvas: Bool = true,
        animateMotion: Bool = true,
        contentScrolled: Bool = false,
        allowPosterFallback: Bool = true
    ) {
        self.slides = slides
        self.activeIndex = activeIndex
        self.accentColor = accentColor
        self.baseColor = baseColor
        self.style = style
        self.usesFixtures = usesFixtures
        self.pullDownOffset = pullDownOffset
        self.darkCanvas = darkCanvas
        self.animateMotion = animateMotion
        self.contentScrolled = contentScrolled
        self.allowPosterFallback = allowPosterFallback
    }

    private var activeSlide: DokiStudioShowcaseSlide? {
        guard !slides.isEmpty else { return nil }
        return slides[DokiStudioShowcaseMotion.wrappedIndex(activeIndex, count: slides.count)]
    }

    public var body: some View {
        let resolvedIndex = DokiStudioShowcaseMotion.wrappedIndex(activeIndex, count: slides.count)
        let slide = activeSlide

        let hasEligibleArtwork: Bool = {
            guard let slide else { return false }
            if allowPosterFallback { return true }
            if usesFixtures {
                return slide.subject.backdropAsset != nil
            }
            return slide.wideURL != nil || slide.subject.backdropURL != nil || slide.subject.backdropAsset != nil
        }()

        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let height = max(1, geo.size.height)
            let stretch = reduceMotion ? 0 : max(0, min(pullDownOffset, 130))
            let pullScale = 1.0 + (stretch / max(height, 280)) * 0.24

            ZStack(alignment: .top) {
                if let slide, hasEligibleArtwork, !reduceTransparency {
                    DokiStudioKenBurnsLayer(
                        slide: slide,
                        slideIndex: resolvedIndex,
                        style: style,
                        width: width,
                        height: height,
                        usesFixtures: usesFixtures,
                        darkCanvas: darkCanvas,
                        animateMotion: animateMotion && !reduceMotion && !contentScrolled,
                        contentScrolled: contentScrolled,
                        allowPosterFallback: allowPosterFallback
                    )
                    .id(slide.id)
                    .transition(.opacity)
                    .scaleEffect(pullScale, anchor: .top)
                } else {
                    fallbackAura(width: width, height: height)
                }

                atmosphericScrim(width: width, height: height)
            }
            .frame(width: width, height: height)
            .clipped()
            .mask {
                outerBottomFeatherMask
            }
            .animation(
                reduceMotion ? nil : .easeInOut(duration: DokiStudioShowcaseMotion.crossfadeDuration),
                value: slide?.id
            )
            .animation(
                reduceMotion ? nil : .easeInOut(duration: 0.35),
                value: contentScrolled
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Guarantees every non-fullscreen studio hero backdrop (including
    /// `fallbackAura` under Reduce Transparency and `atmosphericScrim` radial
    /// glows) reaches strictly 0% alpha before the clipped bottom edge so no
    /// horizontal seam can ever appear against the continuous page canvas.
    @ViewBuilder
    private var outerBottomFeatherMask: some View {
        switch style {
        case .portraitBrandMist:
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.00),
                    .init(color: .black, location: 0.62),
                    .init(color: .black.opacity(0.45), location: 0.82),
                    .init(color: .black.opacity(0.08), location: 0.94),
                    .init(color: .clear, location: 1.00)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .wideRightCinema:
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.00),
                    .init(color: .black, location: 0.56),
                    .init(color: .black.opacity(0.48), location: 0.76),
                    .init(color: .black.opacity(0.12), location: 0.90),
                    .init(color: .clear, location: 0.98),
                    .init(color: .clear, location: 1.00)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .tvFullBleedCinema:
            Color.black
        }
    }

    @ViewBuilder
    private func fallbackAura(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            if style == .tvFullBleedCinema && !contentScrolled {
                Color(dokiHex: "0D1119")
            } else {
                baseColor
            }
            RadialGradient(
                stops: [
                    .init(color: accentColor.opacity(darkCanvas ? 0.34 : 0.16), location: 0.0),
                    .init(color: accentColor.opacity(darkCanvas ? 0.12 : 0.05), location: 0.48),
                    .init(color: .clear, location: 0.90)
                ],
                center: style == .portraitBrandMist ? UnitPoint(x: 0.5, y: 0.20) : UnitPoint(x: 0.65, y: 0.25),
                startRadius: 16,
                endRadius: max(width, height) * 0.78
            )
        }
    }

    @ViewBuilder
    private func atmosphericScrim(width: CGFloat, height: CGFloat) -> some View {
        let cinemaInk = Color(dokiHex: "0B0D12")
        switch style {
        case .portraitBrandMist:
            ZStack {
                // Status-bar, nav controls & brand-plate readability veil
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.34), location: 0.0),
                        .init(color: Color.black.opacity(0.14), location: 0.12),
                        .init(color: .clear, location: 0.25)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Deep-jewel cradle behind the centered studio crest/identity lockup,
                // melting cleanly to 0% alpha before the bottom edge.
                RadialGradient(
                    stops: [
                        .init(color: baseColor.opacity(0.54), location: 0.0),
                        .init(color: baseColor.opacity(0.26), location: 0.46),
                        .init(color: .clear, location: 0.84)
                    ],
                    center: UnitPoint(x: 0.5, y: 0.24),
                    startRadius: 24,
                    endRadius: min(width, height) * 0.64
                )
            }
        case .wideRightCinema:
            ZStack {
                // Ultra-light top edge whisper for transparent macOS toolbar (never darkens the still)
                LinearGradient(
                    stops: [
                        .init(color: (darkCanvas ? Color.black.opacity(0.18) : Color.white.opacity(0.14)), location: 0.0),
                        .init(color: .clear, location: 0.16)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Soft theme-tinted reading mist behind the bottom-left lockup that fades
                // completely to 0% alpha before the bottom edge (zero horizontal seam against
                // the continuous page theme gradient behind it).
                RadialGradient(
                    stops: [
                        .init(color: baseColor.opacity(darkCanvas ? 0.56 : 0.68), location: 0.0),
                        .init(color: baseColor.opacity(darkCanvas ? 0.24 : 0.34), location: 0.46),
                        .init(color: .clear, location: 0.80)
                    ],
                    center: UnitPoint(x: 0.22, y: 0.72),
                    startRadius: 20,
                    endRadius: min(width * 0.44, height * 0.56)
                )
            }
        case .tvFullBleedCinema:
            ZStack {
                if contentScrolled {
                    // Frosted ambient floor when viewer scrolls down into shelves
                    baseColor.opacity(darkCanvas ? 0.72 : 0.86)
                } else {
                    // Bottom-left reading cradle + lower cinema vignette matching SubjectDetailView
                    RadialGradient(
                        stops: [
                            .init(color: cinemaInk.opacity(0.44), location: 0.0),
                            .init(color: cinemaInk.opacity(0.18), location: 0.46),
                            .init(color: .clear, location: 0.82)
                        ],
                        center: UnitPoint(x: 0.18, y: 0.78),
                        startRadius: 40,
                        endRadius: max(width * 0.50, height * 0.75)
                    )

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .clear, location: 0.44),
                            .init(color: cinemaInk.opacity(0.44), location: 0.68),
                            .init(color: cinemaInk.opacity(0.82), location: 0.88),
                            .init(color: cinemaInk.opacity(0.94), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
    }
}

/// Leaf-isolated Ken Burns animation layer so 30/60fps motion ticks never invalidate
/// the enclosing studio catalog screen.
private struct DokiStudioKenBurnsLayer: View {
    let slide: DokiStudioShowcaseSlide
    let slideIndex: Int
    let style: DokiStudioCinemaBackdrop.LayoutStyle
    let width: CGFloat
    let height: CGFloat
    let usesFixtures: Bool
    let darkCanvas: Bool
    let animateMotion: Bool
    let contentScrolled: Bool
    let allowPosterFallback: Bool

    @Environment(\.dokiIsScrolling) private var isScrolling
    @State private var appActivity = DokiAppActivityObserver.shared
    @State private var slideStartDate = Date()
    @State private var accumulatedElapsed: TimeInterval = 0

    private var isPaused: Bool {
        !animateMotion || !appActivity.isActive || isScrolling
    }

    private var frameInterval: TimeInterval {
        #if os(macOS)
        return 1.0 / 30.0
        #else
        return 1.0 / 60.0
        #endif
    }

    private var resolvedRemoteURL: URL? {
        guard !usesFixtures else { return nil }
        if allowPosterFallback {
            return slide.wideURL ?? slide.subject.preferredHeroPosterURL ?? slide.subject.preferredCardPosterURL
        }
        return slide.wideURL ?? slide.subject.backdropURL
    }

    var body: some View {
        Group {
            if animateMotion {
                TimelineView(.animation(minimumInterval: frameInterval, paused: isPaused)) { context in
                    let elapsed: TimeInterval = isPaused
                        ? accumulatedElapsed
                        : accumulatedElapsed + max(0, context.date.timeIntervalSince(slideStartDate))
                    let transform = DokiStudioShowcaseMotion.frameTransform(
                        elapsedInSlide: elapsed,
                        slideIndex: slideIndex,
                        style: style
                    )
                    renderedArtwork(transform: transform)
                }
            } else {
                renderedArtwork(transform: .identity)
            }
        }
        .onAppear {
            accumulatedElapsed = 0
            slideStartDate = Date()
        }
        .onChange(of: slide.id) { _, _ in
            accumulatedElapsed = 0
            slideStartDate = Date()
        }
        .onChange(of: isPaused) { wasPaused, nowPaused in
            if !wasPaused && nowPaused {
                accumulatedElapsed += max(0, Date().timeIntervalSince(slideStartDate))
            } else if wasPaused && !nowPaused {
                slideStartDate = Date()
            }
        }
    }

    @ViewBuilder
    private func renderedArtwork(transform: DokiStudioShowcaseMotion.FrameTransform) -> some View {
        let alignment: Alignment = style == .wideRightCinema ? .top : .center
        let baseArtwork = DokiArtworkView(
            assetName: slide.subject.backdropAsset ?? slide.subject.posterAsset,
            title: slide.subject.title,
            accentHex: slide.subject.accentHex,
            contentMode: .fill,
            remoteURL: resolvedRemoteURL,
            retainWhileLoading: true,
            imageAlignment: alignment,
            pixelLimit: style == .portraitBrandMist ? 960 : 1920,
            animateTransition: false
        )
        .frame(width: width, height: height)
        .scaleEffect(transform.scale)
        .offset(x: transform.offsetX, y: transform.offsetY)
        .frame(width: width, height: height)
        .clipped()

        switch style {
        case .portraitBrandMist:
            // Heavily diffused colour wash: only the mood of the active still is
            // painted behind the brand plate, never a recognisable tall crop.
            baseArtwork
                .scaleEffect(1.12)
                .blur(radius: 40, opaque: true)
                .saturation(1.32)
                .brightness(-0.03)
                .opacity(0.50)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0.92), location: 0.0),
                            .init(color: .white, location: 0.28),
                            .init(color: .white.opacity(0.74), location: 0.56),
                            .init(color: .white.opacity(0.28), location: 0.82),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .compositingGroup()
        case .wideRightCinema:
            // Full-bleed widescreen cinema banner (zero left-side masking, zero black blanket);
            // upper ~54% stays bright & crisp, then softly blooms to 0% alpha over `baseColor`.
            ZStack {
                baseArtwork
                    .blur(radius: 16)
                    .saturation(1.12)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .clear, location: 0.44),
                                .init(color: .white.opacity(0.82), location: 0.68),
                                .init(color: .white.opacity(0.36), location: 0.84),
                                .init(color: .clear, location: 0.96),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }

                baseArtwork
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .white, location: 0.0),
                                .init(color: .white, location: 0.54),
                                .init(color: .white.opacity(0.62), location: 0.69),
                                .init(color: .white.opacity(0.16), location: 0.83),
                                .init(color: .clear, location: 0.93),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
            }
            .compositingGroup()
        case .tvFullBleedCinema:
            baseArtwork
                .blur(radius: contentScrolled ? 38 : 0)
                .saturation(contentScrolled ? 1.08 : 1.0)
                .scaleEffect(contentScrolled ? 1.06 : 1.0)
        }
    }
}
