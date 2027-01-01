import SwiftUI
import DokiCore

/// Pure-math helper computing seamless, jump-free vertical column drift for
/// `DokiCreditCollageBackdrop`. Even columns glide gently upward while odd
/// columns glide gently downward; wrapping strictly over `cycleHeight` with an
/// extra top bleed (`-pitch`) guarantees bit-for-bit seamless loops with zero
/// empty corners even under `-11.5°` tilt.
public enum DokiCreditCollageMotion {
    public static let tilesPerCycle = 3
    /// Two full cycles + 1 extra bleed tile so `offsetY ∈ [-cycleHeight - pitch, -pitch)`
    /// always covers both the rotated top corner and bottom fade zone.
    public static let renderedTilesPerColumn = tilesPerCycle * 2 + 1

    public static func columnSpeed(column: Int, style: DokiCreditCollageBackdrop.LayoutStyle) -> Double {
        let speeds: [Double]
        switch style {
        case .fullBleedCentered:
            speeds = [-10.5, 8.4, -9.6, 8.8]
        case .wideFullBleedCentered:
            speeds = [-9.4, 7.8, -8.8, 7.4, -8.2, 7.0]
        case .wideRightFeathered:
            speeds = [-9.2, 7.6, -8.5, 7.2, -8.0]
        }
        return speeds[abs(column) % speeds.count]
    }

    public static func initialPhase(column: Int, style: DokiCreditCollageBackdrop.LayoutStyle) -> CGFloat {
        switch style {
        case .fullBleedCentered:
            switch abs(column) % 3 {
            case 0: return -34
            case 1: return 14
            default: return -58
            }
        case .wideFullBleedCentered:
            switch abs(column) % 4 {
            case 0: return -40
            case 1: return 18
            case 2: return -64
            default: return 8
            }
        case .wideRightFeathered:
            return (column % 2 == 0) ? -28 : 26
        }
    }

    /// Returns vertical offset in `[-cycleHeight - pitch, -pitch)` for `elapsed` seconds.
    public static func columnOffset(
        elapsed: TimeInterval,
        column: Int,
        style: DokiCreditCollageBackdrop.LayoutStyle,
        tileHeight: CGFloat,
        spacing: CGFloat
    ) -> CGFloat {
        let pitch = max(1, tileHeight + spacing)
        let cycleHeight = pitch * CGFloat(tilesPerCycle)
        let speed = CGFloat(columnSpeed(column: column, style: style))
        let phase = initialPhase(column: column, style: style)
        let raw = (CGFloat(elapsed) * speed + phase).truncatingRemainder(dividingBy: cycleHeight)
        let wrapped = raw <= 0 ? raw : raw - cycleHeight
        return wrapped - pitch
    }
}

/// Editorial tilted filmography poster collage used as the atmospheric backdrop
/// for Person & Character monograph headers across iPhone, Mac, and Apple TV.
///
/// - `.fullBleedCentered` (iPhone): Full-bleed staggered 3-column tilted poster
///   wall bleeding under the status bar & Dynamic Island, smoothly melting into
///   the cinema theme canvas with a soft portrait halo so the centered portrait
///   always pops cleanly.
/// - `.wideRightFeathered` (Mac / Apple TV): Widescreen staggered collage softly
///   feathered on both its left edge (reading zone) and bottom edge so editorial
///   typography and portrait stay effortless to read at desk or living-room range.
public struct DokiCreditCollageBackdrop: View {
    public enum LayoutStyle: Sendable {
        case fullBleedCentered
        case wideFullBleedCentered
        case wideRightFeathered
    }

    public let works: [Subject]
    public let baseColor: Color
    public let style: LayoutStyle
    public var usesFixtures: Bool
    public var pullDownOffset: CGFloat
    public var darkCanvas: Bool
    public var animateDrift: Bool

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    public init(
        works: [Subject],
        baseColor: Color,
        style: LayoutStyle,
        usesFixtures: Bool = false,
        pullDownOffset: CGFloat = 0,
        darkCanvas: Bool = true,
        animateDrift: Bool = true
    ) {
        self.works = works
        self.baseColor = baseColor
        self.style = style
        self.usesFixtures = usesFixtures
        self.pullDownOffset = pullDownOffset
        self.darkCanvas = darkCanvas
        self.animateDrift = animateDrift
    }

    private var displayableWorks: [Subject] {
        let filtered = works.filter { work in
            if usesFixtures {
                return work.posterAsset.flatMap(PlatformImage.dokiNamed) != nil
            }
            return work.preferredCardPosterURL != nil
                || work.posterAsset.flatMap(PlatformImage.dokiNamed) != nil
        }
        return filtered
    }

    public var body: some View {
        let activeWorks = displayableWorks
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let height = max(1, geo.size.height)
            let stretch = reduceMotion ? 0 : max(0, min(pullDownOffset, 120))
            let scale = 1.0 + (stretch / max(height, 280)) * 0.22

            ZStack(alignment: .top) {
                if !activeWorks.isEmpty {
                    DokiDriftingCollageTrack(
                        sourceWorks: activeWorks,
                        style: style,
                        width: width,
                        height: height,
                        usesFixtures: usesFixtures,
                        animateDrift: animateDrift && !reduceMotion
                    )
                    .scaleEffect(scale, anchor: .top)
                    .opacity(collageOpacity(count: activeWorks.count))
                    .mask {
                        featherMask(width: width, height: height)
                    }
                    .compositingGroup()
                }

                // Soft transparent atmospheric veil (strictly fades to 0 alpha before
                // the bottom edge so it never leaves a horizontal seam against the
                // underlying continuous page gradient).
                atmosphericScrim(width: width, height: height)
            }
            .frame(width: width, height: height)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func collageOpacity(count: Int) -> Double {
        let countScale: Double = count <= 2 ? 0.62 : (count <= 4 ? 0.78 : 1.0)
        if reduceTransparency {
            return (darkCanvas ? 0.36 : 0.24) * countScale
        }
        switch style {
        case .fullBleedCentered:
            return (darkCanvas ? 0.94 : 0.72) * countScale
        case .wideFullBleedCentered:
            return (darkCanvas ? 0.94 : 0.74) * countScale
        case .wideRightFeathered:
            return (darkCanvas ? 0.80 : 0.56) * countScale
        }
    }

    @ViewBuilder
    private func featherMask(width: CGFloat, height: CGFloat) -> some View {
        switch style {
        case .fullBleedCentered:
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.96), location: 0.0),
                    .init(color: .white.opacity(0.90), location: 0.42),
                    .init(color: .white.opacity(0.50), location: 0.64),
                    .init(color: .white.opacity(0.12), location: 0.82),
                    .init(color: .clear, location: 0.96),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .wideFullBleedCentered:
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.96), location: 0.0),
                    .init(color: .white.opacity(0.92), location: 0.46),
                    .init(color: .white.opacity(0.60), location: 0.66),
                    .init(color: .white.opacity(0.16), location: 0.84),
                    .init(color: .clear, location: 0.96),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .wideRightFeathered:
            ZStack {
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.95), location: 0.0),
                        .init(color: .white.opacity(0.76), location: 0.48),
                        .init(color: .white.opacity(0.18), location: 0.74),
                        .init(color: .clear, location: 0.90),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .clear, location: 0.44),
                        .init(color: .white.opacity(0.28), location: 0.58),
                        .init(color: .white.opacity(0.84), location: 0.74),
                        .init(color: .white, location: 0.88),
                        .init(color: .white, location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        }
    }

    @ViewBuilder
    private func atmosphericScrim(width: CGFloat, height: CGFloat) -> some View {
        switch style {
        case .fullBleedCentered:
            ZStack {
                // Status-bar readability veil (gentle, fades to clear well before bottom)
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.32), location: 0.0),
                        .init(color: Color.black.opacity(0.08), location: 0.16),
                        .init(color: .clear, location: 0.30)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Soft radial halo behind the centered portrait that dissolves cleanly
                // to 0 alpha well before the bottom edge (zero horizontal seam).
                RadialGradient(
                    stops: [
                        .init(color: baseColor.opacity(0.42), location: 0.0),
                        .init(color: baseColor.opacity(0.16), location: 0.44),
                        .init(color: .clear, location: 0.78)
                    ],
                    center: UnitPoint(x: 0.5, y: 0.62),
                    startRadius: 16,
                    endRadius: min(width, height) * 0.48
                )
            }
        case .wideFullBleedCentered:
            ZStack {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.28), location: 0.0),
                        .init(color: Color.black.opacity(0.08), location: 0.14),
                        .init(color: .clear, location: 0.28)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                RadialGradient(
                    stops: [
                        .init(color: baseColor.opacity(0.58), location: 0.0),
                        .init(color: baseColor.opacity(0.28), location: 0.42),
                        .init(color: .clear, location: 0.78)
                    ],
                    center: UnitPoint(x: 0.5, y: 0.76),
                    startRadius: 24,
                    endRadius: max(min(width, height) * 0.74, 240)
                )
            }
        case .wideRightFeathered:
            // Pure transparent fade on the left reading zone (no bottom opaque bar)
            EmptyView()
        }
    }
}

/// Leaf view isolating the `TimelineView` clock so drifting column offsets
/// never invalidate the enclosing person/character detail screen.
private struct DokiDriftingCollageTrack: View {
    let sourceWorks: [Subject]
    let style: DokiCreditCollageBackdrop.LayoutStyle
    let width: CGFloat
    let height: CGFloat
    let usesFixtures: Bool
    let animateDrift: Bool

    @Environment(\.dokiIsScrolling) private var isScrolling
    @State private var appActivity = DokiAppActivityObserver.shared
    @State private var accumulatedElapsed: TimeInterval = 0
    @State private var activeStartDate = Date()

    private var isPaused: Bool {
        !animateDrift || !appActivity.isActive || isScrolling
    }

    private var frameInterval: TimeInterval {
        #if os(macOS)
        return 1.0 / 30.0
        #else
        return 1.0 / 60.0
        #endif
    }

    var body: some View {
        Group {
            if animateDrift {
                TimelineView(.animation(minimumInterval: frameInterval, paused: isPaused)) { context in
                    let elapsed: TimeInterval = isPaused
                        ? accumulatedElapsed
                        : accumulatedElapsed + max(0, context.date.timeIntervalSince(activeStartDate))
                    columnsContent(elapsed: elapsed)
                }
            } else {
                columnsContent(elapsed: 0)
            }
        }
        .onChange(of: isPaused) { wasPaused, nowPaused in
            if !wasPaused && nowPaused {
                accumulatedElapsed += max(0, Date().timeIntervalSince(activeStartDate))
            } else if wasPaused && !nowPaused {
                activeStartDate = Date()
            }
        }
        .onAppear {
            activeStartDate = Date()
        }
    }

    @ViewBuilder
    private func columnsContent(elapsed: TimeInterval) -> some View {
        let columnCount: Int = switch style {
        case .fullBleedCentered: 4
        case .wideFullBleedCentered: width >= 1260 ? 6 : (width >= 900 ? 5 : 4)
        case .wideRightFeathered: width >= 1400 ? 5 : 4
        }
        let cycleCount = DokiCreditCollageMotion.tilesPerCycle
        let renderedRows = DokiCreditCollageMotion.renderedTilesPerColumn
        let spacing: CGFloat = style == .fullBleedCentered ? 11 : 14
        let tileWidth: CGFloat = {
            switch style {
            case .fullBleedCentered:
                return max(124, width * 0.36)
            case .wideFullBleedCentered:
                return max(168, min(250, (width * 1.18) / CGFloat(columnCount)))
            case .wideRightFeathered:
                return max(140, min(230, width * 0.165))
            }
        }()
        let tileHeight = tileWidth * 1.44
        let angle: Double = animateDrift ? -11.5 : 0
        let baseTiles = resolvedTiles(count: columnCount * cycleCount)

        HStack(alignment: .top, spacing: spacing) {
            ForEach(0..<columnCount, id: \.self) { col in
                let offsetY = DokiCreditCollageMotion.columnOffset(
                    elapsed: elapsed,
                    column: col,
                    style: style,
                    tileHeight: tileHeight,
                    spacing: spacing
                )

                VStack(spacing: spacing) {
                    ForEach(0..<renderedRows, id: \.self) { row in
                        let cycleRow = row % cycleCount
                        let idx = (col * cycleCount + cycleRow) % baseTiles.count
                        let work = baseTiles[idx]
                        DokiCollagePosterTile(
                            subject: work,
                            usesFixtures: usesFixtures,
                            cornerRadius: style == .fullBleedCentered ? 14 : 16
                        )
                        .frame(width: tileWidth, height: tileHeight)
                    }
                }
                .offset(y: offsetY)
            }
        }
        // Anchor the frame to the visible hero box BEFORE rotating so the rotation
        // pivot stays centered on the hero (never pulled left by the 7-tile track height).
        .frame(width: width, height: height, alignment: .top)
        .rotationEffect(.degrees(angle), anchor: .center)
        .offset(
            x: style == .wideRightFeathered ? width * 0.28 : 0,
            y: style == .wideFullBleedCentered ? -24 : -18
        )
    }

    /// Cycles works across collage slots with stride offset so adjacent columns
    /// never place the exact same poster next to itself when a creator has few works.
    private func resolvedTiles(count: Int) -> [Subject] {
        guard !sourceWorks.isEmpty else { return [] }
        if sourceWorks.count >= count {
            return Array(sourceWorks.prefix(count))
        }
        let strideStep = sourceWorks.count > 2 ? 2 : 1
        return (0..<count).map { idx in
            let mapped = (idx + (idx / sourceWorks.count) * strideStep) % sourceWorks.count
            return sourceWorks[mapped]
        }
    }
}

private struct DokiCollagePosterTile: View {
    let subject: Subject
    let usesFixtures: Bool
    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        DokiArtworkView(
            assetName: subject.posterAsset,
            title: subject.title,
            accentHex: subject.accentHex,
            contentMode: .fill,
            remoteURL: usesFixtures ? nil : subject.preferredCardPosterURL,
            retainWhileLoading: true,
            pixelLimit: 320,
            animateTransition: false
        )
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
        }
        .shadow(color: Color.black.opacity(0.28), radius: 10, y: 4)
    }
}
