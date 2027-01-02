import AppKit
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Unified design tokens for Doki on macOS ("Midnight Cinema × Native Craft"):
/// - Dark cinema canvas (`#0E0F12` / pure black) & clean Apple gallery Light canvas (`#F5F5F7`)
/// - High-contrast monochrome inverted primary CTAs (white-on-black / near-black-on-white)
/// - Restrained Doki sakura accent (`#FB7299` dark / `#D94170` light) reserved strictly for
///   playback progress bars, live/today dots, active episode highlights, and rank markers
enum MacDesignTokens {
    static let horizontalInset: CGFloat = 28
    static let maxFormWidth: CGFloat = 720

    // MARK: - Surfaces

    static func canvas(for scheme: ColorScheme, pureBlack: Bool) -> Color {
        if scheme == .dark {
            return pureBlack ? .black : Color(red: 0.055, green: 0.059, blue: 0.071) // #0E0F12
        }
        return Color(red: 0.961, green: 0.961, blue: 0.969) // #F5F5F7
    }

    static func surface1(for scheme: ColorScheme, reduceTransparency: Bool = false) -> Color {
        if scheme == .dark {
            return reduceTransparency
                ? Color(red: 0.115, green: 0.120, blue: 0.138)
                : Color.white.opacity(0.055)
        }
        return reduceTransparency ? .white : Color.white.opacity(0.86)
    }

    static func surface2(for scheme: ColorScheme, reduceTransparency: Bool = false) -> Color {
        if scheme == .dark {
            return reduceTransparency
                ? Color(red: 0.165, green: 0.172, blue: 0.195)
                : Color.white.opacity(0.095)
        }
        return reduceTransparency
            ? Color(red: 0.925, green: 0.929, blue: 0.941)
            : Color.black.opacity(0.048)
    }

    static func hairline(for scheme: ColorScheme, hovering: Bool = false) -> Color {
        if scheme == .dark {
            return Color.white.opacity(hovering ? 0.34 : 0.09)
        }
        return Color.black.opacity(hovering ? 0.22 : 0.075)
    }

    static func cardShadow(for scheme: ColorScheme, hovering: Bool) -> Color {
        if scheme == .dark {
            return .black.opacity(hovering ? 0.48 : 0.24)
        }
        return Color(red: 0.06, green: 0.07, blue: 0.12).opacity(hovering ? 0.18 : 0.085)
    }

    // MARK: - High-Contrast Monochrome CTA

    static func ctaFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : Color(red: 0.114, green: 0.114, blue: 0.122) // #1D1D1F
    }

    static func ctaText(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.08, green: 0.08, blue: 0.09) : .white
    }

    // MARK: - Semantic Accents (Restrained)

    static func accent(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.984, green: 0.447, blue: 0.600) // #FB7299
            : Color(red: 0.851, green: 0.255, blue: 0.439) // #D94170 (AA contrast on light)
    }

    static func rating(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 1.0, green: 0.702, blue: 0.251) // #FFB340
            : Color(red: 0.851, green: 0.510, blue: 0.0)  // #D98200
    }

    static func live(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.188, green: 0.820, blue: 0.345) // #30D158
            : Color(red: 0.122, green: 0.639, blue: 0.278) // #1FA347
    }

    // MARK: - Radii, Decode Ceilings & Motion

    static let posterRadius: CGFloat = 10
    static let stillRadius: CGFloat = 10
    static let discoverPosterRadius: CGFloat = 14
    static let discoverStillRadius: CGFloat = 13
    static let cardRadius: CGFloat = 14
    /// Matches iOS `/r/400/` + 480px card decode bucket so poster walls and rich
    /// lists share one decoded bitmap cache entry at exact @2x Retina sharpness.
    static let cardPosterPixelLimit: Int = 480
    static let hoverDwellMilliseconds: Int = MacMotion.hoverDwellMilliseconds
    static let hoverSpring: Animation = MacMotion.micro
}

// MARK: - Unified macOS Desktop Motion System

/// Crisp, high-damping desktop motion curves tuned for Apple TV / Apple Music-style
/// native macOS craftsmanship on 60Hz fanless MacBook Air M2.
/// Every primitive respects `\.dokiReduceMotion` and keeps dense scrolling cards
/// free of permanent `.animation(...)` view-graph nodes at rest (ADR-218).
enum MacMotion {
    static let hoverDwellMilliseconds: Int = 80

    /// Crisp hover lift, badge pop, and icon response.
    static let micro: Animation = .spring(duration: 0.22, bounce: 0.14)

    /// Instant tactile press-down / release feel for cards and pills.
    static let press: Animation = .spring(duration: 0.16, bounce: 0.08)

    /// Sliding selection capsules (`matchedGeometryEffect`), grid↔list swaps, filters.
    static let snappy: Animation = .snappy(duration: 0.26, extraBounce: 0.03)

    /// Toolbar chrome cross-fades, overlays, banners, and status transitions.
    static let smooth: Animation = .smooth(duration: 0.28)

    /// Player side drawers (episodes / sources / danmaku).
    static let drawer: Animation = .spring(duration: 0.34, bounce: 0.05)

    /// Pushed detail / secondary page entrance curve (remedies macOS NavigationStack instant swap).
    static let page: Animation = .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.28)

    /// Instant-response GPU cross-fade when switching top-level sidebar tabs in `MacDetailPane`.
    static let tabCrossfadeDuration: Double = 0.16
    static let tabCrossfade: Animation = .easeOut(duration: tabCrossfadeDuration)

    /// Fluid cross-section sliding pill & SF Symbol transition inside `MacSidebarView`.
    static let sidebarSelection: Animation = .spring(duration: 0.24, bounce: 0.04)

    /// Pure-GPU dissolve + micro-glide when switching broadcast calendar days.
    static let calendarDayTransition: Animation = .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.20)

    static var isAutomatedCapture: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--demo-capture-dir")
        #else
        false
        #endif
    }

    static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }
}

// MARK: - Scroll-Safe Debounced Hover & Tactile Card Styles

extension View {
    /// Debounces `.onHover(true)` by `delayMilliseconds` so cards sweeping rapidly
    /// under a stationary mouse pointer during trackpad scrolling never trigger
    /// state mutations, spring animations, or `AppModel` queries; exiting clears
    /// immediately for crisp response. Hover transitions animate only on actual
    /// state flips so resting cards carry zero `.animation(...)` view-graph nodes.
    func macDebouncedHover(
        delayMilliseconds: Int = MacDesignTokens.hoverDwellMilliseconds,
        animation: Animation? = MacMotion.micro,
        isHovering: Binding<Bool>
    ) -> some View {
        modifier(
            MacDebouncedHoverModifier(
                delayMilliseconds: delayMilliseconds,
                animation: animation,
                isHovering: isHovering
            )
        )
    }

    /// Subtle desktop entrance for pushed `NavigationStack` pages (which swap
    /// without a push transition on macOS). Skips motion under `dokiReduceMotion`
    /// or automated screenshot capture.
    func macPageEntrance(offsetY: CGFloat = 10, delay: Double = 0) -> some View {
        modifier(MacPageEntranceModifier(offsetY: offsetY, delay: delay))
    }

    /// GPU-only `.visualEffect` pull-down stretch & gentle scroll parallax for
    /// hero / detail widescreen backdrops — zero SwiftUI layout invalidation.
    func macScrollParallaxHeader(
        baseHeight: CGFloat,
        maxPullScale: CGFloat = 0.22,
        parallaxFactor: CGFloat = 0.30
    ) -> some View {
        modifier(
            MacScrollParallaxHeaderModifier(
                baseHeight: baseHeight,
                maxPullScale: maxPullScale,
                parallaxFactor: parallaxFactor
            )
        )
    }

    /// Low-power opacity pulse for loading skeletons; automatically stops when
    /// scrolled off-screen and disables under `dokiReduceMotion` or capture mode.
    func macSkeletonPulse() -> some View {
        modifier(MacSkeletonPulseModifier())
    }

    /// Preserves this `ScrollView`'s vertical offset across pushed subpage
    /// navigation on macOS, where `NavigationStack` tears down and rebuilds
    /// the origin page on back. Uses only public SwiftUI scroll geometry and
    /// `ScrollPosition` APIs; user interaction immediately cancels restoration.
    func macPreserveScrollOffset(resetTrigger: AnyHashable? = nil) -> some View {
        modifier(MacPreservedScrollPositionModifier(resetTrigger: resetTrigger))
    }

    /// Observes container width without firing per-frame SwiftUI body rebuilds
    /// during live split-view, inspector, or window resize animations.
    ///
    /// The initial non-trivial measurement commits synchronously so first paint
    /// and offscreen snapshots render with exact geometry immediately; subsequent
    /// changes debounce until the animation settles.
    func macDebouncedWidth(
        debounceMilliseconds: Int = 120,
        threshold: CGFloat = 12,
        onChange: @escaping (CGFloat) -> Void
    ) -> some View {
        modifier(
            MacDebouncedWidthModifier(
                debounceMilliseconds: debounceMilliseconds,
                threshold: threshold,
                onChange: onChange
            )
        )
    }
}

private struct MacDebouncedWidthModifier: ViewModifier {
    let debounceMilliseconds: Int
    let threshold: CGFloat
    let onChange: (CGFloat) -> Void

    @State private var committedWidth: CGFloat?
    @State private var debounceTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                guard newWidth > 100 else { return }
                if committedWidth == nil {
                    committedWidth = newWidth
                    onChange(newWidth)
                    return
                }
                guard abs(newWidth - (committedWidth ?? 0)) >= threshold else { return }
                debounceTask?.cancel()
                let delay = max(0, debounceMilliseconds)
                if delay == 0 {
                    committedWidth = newWidth
                    onChange(newWidth)
                    return
                }
                debounceTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(delay))
                    guard !Task.isCancelled else { return }
                    committedWidth = newWidth
                    onChange(newWidth)
                }
            }
            .onDisappear {
                debounceTask?.cancel()
                debounceTask = nil
            }
    }
}

struct MacScrollGeometrySnapshot: Equatable {
    let offsetY: CGFloat
    let contentHeight: CGFloat
    let containerHeight: CGFloat
}

private struct MacPreservedScrollPositionModifier: ViewModifier {
    let resetTrigger: AnyHashable?

    @State private var position = ScrollPosition(edge: .top)
    @State private var savedOffsetY: CGFloat = 0
    @State private var isVisible = false
    @State private var hasDisappeared = false
    @State private var isRestoring = false
    @State private var restoreTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: MacScrollGeometrySnapshot.self) { geo in
                MacScrollGeometrySnapshot(
                    offsetY: max(0, geo.contentOffset.y + geo.contentInsets.top),
                    contentHeight: geo.contentSize.height,
                    containerHeight: geo.containerSize.height
                )
            } action: { _, snapshot in
                if isVisible && !isRestoring && snapshot.containerHeight > 50 && snapshot.contentHeight > 50 {
                    savedOffsetY = snapshot.offsetY
                } else if isVisible && isRestoring && savedOffsetY > 1 && snapshot.containerHeight > 50 {
                    let clamped = min(savedOffsetY, max(0, snapshot.contentHeight - snapshot.containerHeight))
                    if clamped > 1 && abs(snapshot.offsetY - clamped) > 2 {
                        scrollWithoutAnimation(toY: clamped)
                    }
                }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting {
                    cancelRestore()
                }
            }
            .onDisappear {
                isVisible = false
                hasDisappeared = true
                restoreTask?.cancel()
                restoreTask = nil
                isRestoring = false
            }
            .onAppear {
                isVisible = true
                guard hasDisappeared && savedOffsetY > 1 else { return }
                hasDisappeared = false
                isRestoring = true
                scrollWithoutAnimation(toY: savedOffsetY)
                restoreTask?.cancel()
                restoreTask = Task { @MainActor in
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    scrollWithoutAnimation(toY: savedOffsetY)
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled else { return }
                    isRestoring = false
                    restoreTask = nil
                }
            }
            .onChange(of: resetTrigger) { _, _ in
                cancelRestore()
                savedOffsetY = 0
                scrollToTopWithoutAnimation()
            }
    }

    private func cancelRestore() {
        restoreTask?.cancel()
        restoreTask = nil
        isRestoring = false
    }

    private func scrollWithoutAnimation(toY y: CGFloat) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            position.scrollTo(y: y)
        }
    }

    private func scrollToTopWithoutAnimation() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            position.scrollTo(edge: .top)
        }
    }
}

/// Zero-cost-at-rest tactile press style for cards & tiles: fires `withAnimation`
/// only when `configuration.isPressed` flips so dense grids carry zero resting
/// `.animation(...)` graph nodes (ADR-218).
struct MacCardTapButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.978
    var pressedOpacity: Double = 0.96

    func makeBody(configuration: Configuration) -> some View {
        MacCardTapBody(
            configuration: configuration,
            pressedScale: pressedScale,
            pressedOpacity: pressedOpacity
        )
    }

    private struct MacCardTapBody: View {
        let configuration: Configuration
        let pressedScale: CGFloat
        let pressedOpacity: Double
        @Environment(\.dokiReduceMotion) private var reduceMotion
        @State private var visualPressed = false

        var body: some View {
            configuration.label
                .scaleEffect(visualPressed && !reduceMotion ? pressedScale : 1.0)
                .opacity(visualPressed ? pressedOpacity : 1.0)
                .onChange(of: configuration.isPressed) { _, down in
                    if reduceMotion {
                        visualPressed = down
                    } else {
                        withAnimation(MacMotion.press) {
                            visualPressed = down
                        }
                    }
                }
        }
    }
}

private struct MacPageEntranceModifier: ViewModifier {
    let offsetY: CGFloat
    let delay: Double
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var appeared = false

    private var shouldAnimate: Bool {
        !reduceMotion && !MacMotion.isAutomatedCapture
    }

    func body(content: Content) -> some View {
        content
            .opacity(appeared || !shouldAnimate ? 1 : 0)
            .offset(y: appeared || !shouldAnimate ? 0 : offsetY)
            .onAppear {
                guard !appeared else { return }
                if !shouldAnimate {
                    appeared = true
                    return
                }
                let anim = delay > 0 ? MacMotion.page.delay(delay) : MacMotion.page
                withAnimation(anim) {
                    appeared = true
                }
            }
    }
}

private struct MacScrollParallaxHeaderModifier: ViewModifier {
    let baseHeight: CGFloat
    let maxPullScale: CGFloat
    let parallaxFactor: CGFloat
    @Environment(\.dokiReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion || baseHeight <= 0 {
            content
        } else {
            content.visualEffect { effect, proxy in
                let minY = proxy.frame(in: .scrollView).minY
                if minY > 0 {
                    let pullRatio = min(minY / max(baseHeight, 1), maxPullScale)
                    return effect
                        .scaleEffect(1.0 + pullRatio, anchor: .bottom)
                        .offset(y: -minY * 0.12)
                } else {
                    let clampedShift = min(-minY * parallaxFactor, baseHeight * 0.36)
                    return effect
                        .scaleEffect(1.0, anchor: .bottom)
                        .offset(y: clampedShift)
                }
            }
        }
    }
}

private struct MacSkeletonPulseModifier: ViewModifier {
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var pulsing = false

    func body(content: Content) -> some View {
        content
            .opacity(pulsing ? 0.50 : 1.0)
            .onAppear {
                guard !reduceMotion, !MacMotion.isAutomatedCapture, !pulsing else { return }
                withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
            .onDisappear {
                if pulsing {
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        pulsing = false
                    }
                }
            }
    }
}

private struct MacDebouncedHoverModifier: ViewModifier {
    let delayMilliseconds: Int
    let animation: Animation?
    @Binding var isHovering: Bool
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiIsScrolling) private var isScrolling
    @State private var dwellTask: Task<Void, Never>?
    @State private var pointerInside = false

    private func setHovering(_ value: Bool, animated: Bool = true) {
        guard isHovering != value else { return }
        if !animated || reduceMotion || animation == nil {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                isHovering = value
            }
        } else {
            withAnimation(animation) {
                isHovering = value
            }
        }
    }

    private func cancelDwell() {
        dwellTask?.cancel()
        dwellTask = nil
    }

    private func scheduleHoverIfNeeded() {
        cancelDwell()
        guard pointerInside, !isScrolling, !isHovering else { return }
        let delay = max(0, delayMilliseconds)
        if reduceMotion || animation == nil || delay == 0 {
            setHovering(true)
            return
        }
        dwellTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled, pointerInside, !isScrolling else { return }
            setHovering(true)
        }
    }

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                pointerInside = inside
                cancelDwell()
                if !inside {
                    setHovering(false)
                    return
                }
                // Rows sweep under a stationary pointer while scrolling. Never
                // enter hover during that motion; the onChange below re-arms a
                // dwell once the scroll settles.
                guard !isScrolling else {
                    setHovering(false, animated: false)
                    return
                }
                scheduleHoverIfNeeded()
            }
            .onChange(of: isScrolling) { _, scrolling in
                cancelDwell()
                if scrolling {
                    setHovering(false, animated: false)
                } else {
                    scheduleHoverIfNeeded()
                }
            }
            .onDisappear {
                cancelDwell()
                pointerInside = false
                if isHovering {
                    setHovering(false, animated: false)
                }
            }
    }
}

// MARK: - Cached Five-Star Rating Strip (Eliminates 5× SF Symbol ForEach Per Rich Card)

/// Renders the 5-star rating strip (0.0–10.0 mapped to 0–5 stars in 0.5 steps)
/// as a single pre-rasterized @2x `CGImage` cached by half-star bucket & color scheme.
/// Cuts 10 SF Symbol views + 2 `ForEach` loops per rich-list row while preserving
/// the exact orange/muted five-star appearance.
struct MacFiveStarStrip: View {
    let rating: Double
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let halfSteps = MacFiveStarImageCache.halfStarSteps(for: rating)
        if let cgImage = MacFiveStarImageCache.image(halfSteps: halfSteps, isDark: scheme == .dark) {
            Image(decorative: cgImage, scale: 2.0)
                .interpolation(.high)
                .frame(width: MacFiveStarImageCache.stripWidth, height: MacFiveStarImageCache.stripHeight)
        }
    }
}

@MainActor
private enum MacFiveStarImageCache {
    static let starSize: CGFloat = 10.5
    static let spacing: CGFloat = 3.0
    static let stripWidth: CGFloat = starSize * 5 + spacing * 4
    static let stripHeight: CGFloat = 12.0
    private static var cache: [Int: CGImage] = [:]

    static func halfStarSteps(for rating: Double) -> Int {
        let clamped = min(max(rating, 0), 10)
        return Int((clamped).rounded()) // 0...10 half-star steps (each 1.0 Bangumi point = 0.5 star)
    }

    static func image(halfSteps: Int, isDark: Bool) -> CGImage? {
        let key = halfSteps * 2 + (isDark ? 1 : 0)
        if let existing = cache[key] {
            return existing
        }
        let scale: CGFloat = 2.0
        let pxW = Int(ceil(stripWidth * scale))
        let pxH = Int(ceil(stripHeight * scale))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.scaleBy(x: scale, y: scale)
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = nsCtx
        defer { NSGraphicsContext.current = previous }

        let activeColor = NSColor.systemOrange
        let inactiveColor = isDark
            ? NSColor.white.withAlphaComponent(0.28)
            : NSColor.black.withAlphaComponent(0.24)
        let symConfig = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
        let fullStars = Double(halfSteps) / 2.0

        for idx in 0..<5 {
            let threshold = Double(idx) + 1.0
            let symbolName: String
            if fullStars >= threshold - 0.15 {
                symbolName = "star.fill"
            } else if fullStars >= threshold - 0.65 {
                symbolName = "star.leadinghalf.filled"
            } else {
                symbolName = "star"
            }
            let tint = symbolName == "star" ? inactiveColor : activeColor
            let config = symConfig.applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
            if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let x = CGFloat(idx) * (starSize + spacing)
                let symSize = sym.size
                let drawW = min(starSize, symSize.width)
                let drawH = min(stripHeight, symSize.height)
                let rect = NSRect(
                    x: x + (starSize - drawW) / 2,
                    y: (stripHeight - drawH) / 2,
                    width: drawW,
                    height: drawH
                )
                sym.draw(in: rect)
            }
        }

        guard let cgImage = ctx.makeImage() else { return nil }
        cache[key] = cgImage
        return cgImage
    }
}

// MARK: - Single-Layer Row Chunking (Avoids macOS 27 LazyVStack-in-LazyVGrid Regression)

/// Fixed-column row slice rendered directly inside an outer `LazyVStack`.
/// On macOS 27, nesting `LazyVGrid` inside `LazyVStack` causes 3–4× scroll
/// frame-time regressions (`~23ms` vs `~6ms`); chunking items into rows keeps
/// a single flat lazy container with stable row identities across pagination.
struct MacGridRowChunk<Element: Identifiable>: Identifiable {
    let id: String
    let startIndex: Int
    let items: [Element]
}

extension MacGridRowChunk: Equatable where Element: Equatable {}

enum MacGridRows {
    static func chunk<Element: Identifiable>(
        _ items: [Element],
        columns: Int
    ) -> [MacGridRowChunk<Element>] {
        let cols = max(1, columns)
        guard !items.isEmpty else { return [] }
        var rows: [MacGridRowChunk<Element>] = []
        rows.reserveCapacity((items.count + cols - 1) / cols)
        var index = 0
        while index < items.count {
            let end = min(index + cols, items.count)
            let slice = Array(items[index..<end])
            let rowID = "\(cols):\(index):\(slice[0].id)"
            rows.append(MacGridRowChunk(id: rowID, startIndex: index, items: slice))
            index = end
        }
        return rows
    }
}


/// Full-width row of poster placeholders aligned to the exact column count and
/// card geometry used by `MacPosterCard` rows during pagination.
struct MacPosterSkeletonRow: View {
    let columns: Int
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    var spacing: CGFloat = 18

    @Environment(\.colorScheme) private var scheme

    private var fill: Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    private var stroke: Color {
        scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05)
    }

    var body: some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(0..<max(1, columns), id: \.self) { _ in
                VStack(alignment: .leading, spacing: 7) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(fill)
                        .frame(width: cardWidth, height: cardHeight)
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(stroke, lineWidth: 0.5)
                        }
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(fill)
                        .frame(width: cardWidth * 0.78, height: 13)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(fill.opacity(0.7))
                        .frame(width: cardWidth * 0.48, height: 11)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 6)
        .macSkeletonPulse()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载更多番剧")
        .accessibilityIdentifier("grid-loading-skeleton-row")
    }
}

/// Full-width row of rich-list card placeholders aligned to 1- or 2-column
/// desktop list rows during pagination.
struct MacRichCardSkeletonRow: View {
    let columns: Int
    var spacing: CGFloat = 16

    @Environment(\.colorScheme) private var scheme

    private var fill: Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    private var cardSurface: Color {
        scheme == .dark ? Color.white.opacity(0.04) : Color.white.opacity(0.55)
    }

    var body: some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(0..<max(1, columns), id: \.self) { _ in
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(fill)
                        .frame(width: 84, height: 126)
                    VStack(alignment: .leading, spacing: 10) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(fill)
                            .frame(width: 170, height: 16)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(fill.opacity(0.75))
                            .frame(width: 115, height: 12)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(fill.opacity(0.6))
                            .frame(maxWidth: .infinity)
                            .frame(height: 12)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(fill.opacity(0.6))
                            .frame(width: 190, height: 12)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
                .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .macSkeletonPulse()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载更多番剧")
        .accessibilityIdentifier("grid-loading-skeleton-row")
    }
}

@MainActor
extension AppModel {
    /// Pushes a subject detail route onto the active macOS tab's NavigationStack
    /// without instantiating per-card `NavigationLink` controls inside dense grids.
    func pushMacSubject(_ subjectID: String) {
        switch selectedTab {
        case .discover: discoverPath.append(.subject(subjectID))
        case .catalog: catalogPath.append(.subject(subjectID))
        case .calendar: calendarPath.append(.subject(subjectID))
        case .search: searchPath.append(.subject(subjectID))
        case .profile, .library: profilePath.append(.subject(subjectID))
        case .settings: settingsPath.append(.subject(subjectID))
        }
    }
}

// MARK: - Unified Window Toolbar / Page Chrome

enum MacPageChromeMode {
    /// Primary browse screens whose Hero / ambient header bleeds under the window toolbar.
    case immersive(scrolled: Bool, title: String)
    /// Pushed secondary screens that always show an opaque native toolbar + title so
    /// the macOS back button never overlaps page content.
    case standard(title: String)
}

extension View {
    @ViewBuilder
    func macPageChrome(_ mode: MacPageChromeMode) -> some View {
        switch mode {
        case .immersive(let scrolled, let title):
            self
                .ignoresSafeArea(.container, edges: .top)
                .navigationTitle(scrolled ? title : "")
                .toolbarBackground(scrolled ? .visible : .hidden, for: .windowToolbar)
        case .standard(let title):
            self
                .macPageEntrance(offsetY: 10)
                .navigationTitle(title)
                .toolbarBackground(.visible, for: .windowToolbar)
        }
    }

    /// Isolates `isScrolledPastHeader` inside a leaf modifier so crossing the header
    /// scroll threshold only updates the window toolbar and never re-evaluates the
    /// parent browse screen's poster wall or `libraryEntries` calculation.
    func macImmersiveScrollChrome(
        title: String,
        threshold: CGFloat = 78,
        onChange: ((Bool) -> Void)? = nil
    ) -> some View {
        modifier(MacImmersiveScrollChromeModifier(title: title, threshold: threshold, onChange: onChange))
    }

    /// Standard centered grouped-form chrome for shared macOS secondary pages
    /// (login forms, sync/source/danmaku settings pushed in NavigationStack, etc.).
    func macSecondaryFormChrome(title: String? = nil) -> some View {
        modifier(MacSecondaryFormChromeModifier(title: title))
    }
}

private struct DokiMacTabActiveKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

extension EnvironmentValues {
    /// Indicates whether a kept-alive top-level macOS sidebar tab is currently active.
    /// Inactive tabs suppress window toolbar items, `.searchable`, keyboard shortcuts,
    /// and `.backgroundExtensionEffect()` while preserving scroll position & view state.
    var dokiMacTabActive: Bool {
        get { self[DokiMacTabActiveKey.self] }
        set { self[DokiMacTabActiveKey.self] = newValue }
    }
}

private struct MacImmersiveScrollChromeModifier: ViewModifier {
    let title: String
    let threshold: CGFloat
    let onChange: ((Bool) -> Void)?
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiMacTabActive) private var isTabActive
    @State private var isScrolledPastHeader = false

    func body(content: Content) -> some View {
        content
            .ignoresSafeArea(.container, edges: .top)
            .onScrollGeometryChange(for: Bool.self) { geo in
                (geo.contentOffset.y + geo.contentInsets.top) > threshold
            } action: { _, scrolled in
                guard isScrolledPastHeader != scrolled else { return }
                DispatchQueue.main.async {
                    guard isScrolledPastHeader != scrolled else { return }
                    if reduceMotion {
                        isScrolledPastHeader = scrolled
                    } else {
                        withAnimation(MacMotion.smooth) {
                            isScrolledPastHeader = scrolled
                        }
                    }
                    onChange?(scrolled)
                }
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollEdgeEffectHidden(!isScrolledPastHeader, for: .top)
            .background {
                if isTabActive {
                    Color.clear
                        .navigationTitle(isScrolledPastHeader ? title : "")
                        .toolbarBackground(isScrolledPastHeader ? .visible : .hidden, for: .windowToolbar)
                }
            }
    }
}

private struct MacSecondaryFormChromeModifier: ViewModifier {
    let title: String?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack

    func body(content: Content) -> some View {
        let styled = content
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: MacDesignTokens.maxFormWidth)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(MacDesignTokens.canvas(for: scheme, pureBlack: pureBlack).ignoresSafeArea())
            .toolbarBackground(.visible, for: .windowToolbar)

        if let title {
            styled.navigationTitle(title)
        } else {
            styled
        }
    }
}

// MARK: - Localized Ambient Top Bloom Backdrop

/// Cinema/gallery page backdrop with a subtle top subject-color bloom that melts
/// smoothly into `MacDesignTokens.canvas` — preventing full-page cyan/color wash
/// in Light mode while keeping a rich atmospheric glow at the top of browse & profile pages.
struct MacAmbientHeaderBackdrop: View {
    let subject: Subject?
    var preferBackdrop: Bool = false
    var wideURL: URL? = nil
    var allowLegacyBackdrop: Bool = true
    var bloomHeight: CGFloat = 340
    var lightStrength: Double = 0.28
    var darkStrength: Double = 0.56

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = SubjectPosterColorExtractor.shared

    var body: some View {
        let base = MacDesignTokens.canvas(for: scheme, pureBlack: pureBlack)
        let palette = extractor.themePalette(for: subject, scheme: scheme, pureBlack: pureBlack)
        let topStrength = scheme == .dark ? darkStrength : lightStrength

        ZStack(alignment: .top) {
            base.ignoresSafeArea()

            if !reduceTransparency && !(scheme == .dark && pureBlack) {
                LinearGradient(
                    stops: [
                        .init(color: palette.heroMelt.opacity(topStrength), location: 0.0),
                        .init(color: palette.pageMid.opacity(topStrength * 0.42), location: 0.52),
                        .init(color: base.opacity(0.0), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: bloomHeight)
                .ignoresSafeArea(edges: .top)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: palette)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: "\(subject?.id ?? "")|\(wideURL?.absoluteString ?? "")") {
            if let subject {
                await extractor.primeIfNeeded(
                    for: subject,
                    preferBackdrop: preferBackdrop,
                    wideURL: wideURL,
                    allowLegacyBackdrop: allowLegacyBackdrop
                )
            }
        }
    }
}

// MARK: - Cinematic 16:9 Still Thumbnail (Zero Ugly Missing-Photo Placeholders)

/// Reusable 16:9 episode still thumbnail with subject-colored cinematic gradient
/// and subtle episode numeral fallback when still artwork is unavailable.
struct MacStillThumb: View {
    let title: String
    let accentHex: String
    let stillURL: URL?
    let posterFallbackURL: URL?
    let posterAsset: String?
    let episodeNumber: Int?
    var width: CGFloat = 160
    var height: CGFloat = 90
    var cornerRadius: CGFloat = MacDesignTokens.stillRadius
    var progressFraction: Double? = nil
    var showPlayBadgeOnHover: Bool = false
    var isHovering: Bool = false
    var isWatched: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private var episodeCode: String {
        if let episodeNumber, episodeNumber > 0 {
            return String(format: "%02d", episodeNumber)
        }
        return "EP"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack(alignment: .bottom) {
            artworkLayer
                .frame(width: width, height: height)
                .scaleEffect(isHovering && !reduceMotion ? 1.035 : 1.0)

            if isWatched {
                Color.black.opacity(0.18)
                    .frame(width: width, height: height)
                    .allowsHitTesting(false)
            }

            if showPlayBadgeOnHover {
                Color.black.opacity(isHovering ? 0.28 : 0.0)
                    .frame(width: width, height: height)
                    .allowsHitTesting(false)

                Image(systemName: "play.fill")
                    .font(.system(size: min(16, height * 0.19), weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: min(44, height * 0.46), height: min(44, height * 0.46))
                    .background(Color.white.opacity(0.95), in: Circle())
                    .shadow(color: .black.opacity(0.30), radius: 8, y: 2)
                    .scaleEffect(isHovering ? 1.0 : 0.86)
                    .opacity(isHovering ? 1.0 : 0.0)
                    .frame(width: width, height: height)
                    .allowsHitTesting(false)
            }

            if let fraction = progressFraction, fraction > 0.01 {
                DokiEdgeProgressBar(
                    fraction: min(max(fraction, 0), 1),
                    tint: MacDesignTokens.accent(for: .dark),
                    height: 3
                )
            }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                MacDesignTokens.hairline(for: scheme, hovering: isHovering),
                lineWidth: isHovering ? 1.1 : 0.65
            )
        }
        .animation(reduceMotion ? nil : MacMotion.micro, value: isHovering)
    }

    @ViewBuilder
    private var artworkLayer: some View {
        if let stillURL {
            DokiArtworkView(
                assetName: nil,
                title: title,
                accentHex: accentHex,
                remoteURL: stillURL,
                retainWhileLoading: true,
                pixelLimit: DirectTMDBClient.episodeStillPixelLimit,
                animateTransition: true
            )
        } else if let posterAsset {
            DokiArtworkView(
                assetName: posterAsset,
                title: title,
                accentHex: accentHex,
                remoteURL: nil,
                retainWhileLoading: true,
                imageAlignment: .top,
                pixelLimit: 480
            )
        } else if let posterFallbackURL {
            ZStack {
                DokiBlurredArtworkView(
                    assetName: nil,
                    title: title,
                    accentHex: accentHex,
                    remoteURL: posterFallbackURL,
                    pixelLimit: 120,
                    blurRadius: 6,
                    imageAlignment: .top
                )
                .overlay(Color.black.opacity(0.36))

                HStack(spacing: 10) {
                    DokiArtworkView(
                        assetName: nil,
                        title: title,
                        accentHex: accentHex,
                        remoteURL: posterFallbackURL,
                        retainWhileLoading: true,
                        pixelLimit: 240
                    )
                    .frame(width: max(36, height * 0.52), height: max(54, height * 0.78))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 6, y: 2)

                    Spacer(minLength: 0)

                    Text(episodeCode)
                        .font(.system(size: min(36, height * 0.42), weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.28))
                }
                .padding(.horizontal, 12)
            }
        } else {
            ZStack {
                LinearGradient(
                    colors: [
                        DokiTheme.accent(hex: accentHex).opacity(0.62),
                        Color(red: 0.08, green: 0.09, blue: 0.12)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(2)
                        if let episodeNumber, episodeNumber > 0 {
                            Text("第 \(episodeNumber) 话")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.60))
                        }
                    }
                    .frame(maxWidth: width * 0.58, alignment: .leading)
                    Spacer(minLength: 4)
                    Text(episodeCode)
                        .font(.system(size: min(40, height * 0.46), weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.18))
                }
                .padding(.horizontal, 12)
            }
        }
    }
}

// MARK: - Monochrome Inverted Primary CTA & Cinema Glass Button Styles

struct MacPrimaryCTAButtonStyle: ButtonStyle {
    var height: CGFloat = 38
    var horizontalPadding: CGFloat = 18
    var cornerRadius: CGFloat? = nil
    var fullWidth: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let fill = MacDesignTokens.ctaFill(for: scheme)
        let ink = MacDesignTokens.ctaText(for: scheme)
        let radius = cornerRadius ?? (height / 2)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .background(
                fill.opacity(configuration.isPressed ? 0.84 : (hovering ? 0.92 : 1.0)),
                in: shape
            )
            .shadow(
                color: .black.opacity(scheme == .dark ? 0.30 : 0.14),
                radius: hovering ? 10 : 6,
                y: hovering ? 4 : 2
            )
            .scaleEffect(
                reduceMotion ? 1.0 : (configuration.isPressed ? 0.968 : (hovering ? 1.015 : 1.0))
            )
            .animation(reduceMotion ? nil : MacMotion.micro, value: hovering)
            .animation(reduceMotion ? nil : MacMotion.press, value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}

struct MacGlassPillButtonStyle: ButtonStyle {
    var height: CGFloat = 38
    var horizontalPadding: CGFloat = 14
    var cornerRadius: CGFloat? = nil
    var fullWidth: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let radius = cornerRadius ?? (height / 2)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let baseFill = MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency)

        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .background(
                baseFill.opacity(configuration.isPressed ? 1.35 : (hovering ? 1.25 : 1.0)),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    MacDesignTokens.hairline(for: scheme, hovering: hovering),
                    lineWidth: hovering ? 1.0 : 0.75
                )
            }
            .scaleEffect(
                reduceMotion ? 1.0 : (configuration.isPressed ? 0.968 : (hovering ? 1.015 : 1.0))
            )
            .animation(reduceMotion ? nil : MacMotion.micro, value: hovering)
            .animation(reduceMotion ? nil : MacMotion.press, value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}
