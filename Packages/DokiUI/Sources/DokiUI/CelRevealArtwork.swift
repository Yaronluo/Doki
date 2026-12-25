import Foundation
import SwiftUI
import DokiCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
#if canImport(Metal)
import Metal
#endif

/// Tracks app-level foreground activity independently of SwiftUI's `scenePhase`.
/// Detached `UIHostingController` (iOS full-screen player) and AppKit `NSHostingView`
/// (macOS player window) do not receive `.active` from `scenePhase`, which would
/// otherwise freeze `TimelineView` animations inside those windows.
@MainActor
@Observable
final class DokiAppActivityObserver {
    static let shared = DokiAppActivityObserver()
    private(set) var isActive: Bool

    private init() {
        #if os(iOS) || os(tvOS)
        isActive = UIApplication.shared.applicationState != .background
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.isActive = true }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.isActive = true }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.isActive = false }
        }
        #elseif os(macOS)
        isActive = !(NSApp?.isHidden ?? false)
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.isActive = true }
        }
        center.addObserver(forName: NSApplication.didUnhideNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.isActive = true }
        }
        center.addObserver(forName: NSApplication.didHideNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.isActive = false }
        }
        #else
        isActive = true
        #endif
    }
}

/// Runtime availability check for the app-bundled Doki Prism stitchable shaders.
/// Host `swift test` binaries and previews do not ship the app metallib, so every
/// consumer falls back to SwiftUI surfaces instead of crashing or rendering blank.
public enum DokiCelShaderSupport {
    public static let isAvailable: Bool = {
        #if canImport(Metal)
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = try? device.makeDefaultLibrary(bundle: .main) else {
            return false
        }
        #if os(macOS)
        guard device.supportsFamily(.metal3) else { return false }
        #endif
        let names = library.functionNames
        return names.contains("dokiPrismLattice")
            && names.contains("dokiPrismWeaveReveal")
            && names.contains("dokiPrismLeave")
            && names.contains("dokiPrismMiniBadge")
        #else
        return false
        #endif
    }()
}

private enum DokiPrismDefaults {
    static var pitch: CGFloat {
        #if os(tvOS)
        return 30
        #else
        return 22
        #endif
    }

    static func resolvedPitch(_ pitch: CGFloat?) -> CGFloat {
        max(8, pitch ?? Self.pitch)
    }
}

private enum DokiPrismEasing {
    static func cubicBezier(_ x: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
        let clamped = min(1, max(0, x))
        if clamped <= 0 { return 0 }
        if clamped >= 1 { return 1 }
        var lower = 0.0
        var upper = 1.0
        var t = clamped
        for _ in 0..<12 {
            let sampleX = component(t, x1, x2)
            if abs(sampleX - clamped) < 1e-5 { break }
            if sampleX < clamped {
                lower = t
            } else {
                upper = t
            }
            t = (lower + upper) * 0.5
        }
        return component(t, y1, y2)
    }

    static func ease(_ x: Double) -> Double {
        cubicBezier(x, x1: 0.16, y1: 1.0, x2: 0.3, y2: 1.0)
    }

    private static func component(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
        let mt = 1 - t
        return 3 * mt * mt * t * p1 + 3 * mt * t * t * p2 + t * t * t
    }
}

enum DokiCelPalette {
    static func rgb(from hex: String) -> (r: Float, g: Float, b: Float) {
        var digits: [UInt8] = []
        for byte in hex.utf8 {
            switch byte {
            case 48...57: digits.append(byte - 48)
            case 65...70: digits.append(byte - 55)
            case 97...102: digits.append(byte - 87)
            default: continue
            }
            if digits.count >= 6 { break }
        }
        if digits.count == 3 {
            let r = Float(digits[0]) * 17.0 / 255.0
            let g = Float(digits[1]) * 17.0 / 255.0
            let b = Float(digits[2]) * 17.0 / 255.0
            return (r, g, b)
        }
        guard digits.count >= 6 else {
            return (251.0 / 255.0, 114.0 / 255.0, 153.0 / 255.0)
        }
        let r = Float(digits[0] * 16 + digits[1]) / 255.0
        let g = Float(digits[2] * 16 + digits[3]) / 255.0
        let b = Float(digits[4] * 16 + digits[5]) / 255.0
        return (r, g, b)
    }

    static func color(hex: String) -> Color {
        let c = rgb(from: hex)
        return Color(.sRGB, red: Double(c.r), green: Double(c.g), blue: Double(c.b), opacity: 1)
    }
}

/// L2 card & skeleton placeholder: calm colour-scheme surface with a globally
/// synchronized 1.35s neutral-luminous sheen sweep (12°), so every skeleton
/// block and synopsis bar on screen sweeps in unison. Stops motion for the
/// classic loading style, reduce motion and inactive scenes.
public struct DokiCelShimmerSurface: View {
    public let accentHex: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiLoadingAnimationStyle) private var loadingStyle
    @Environment(\.scenePhase) private var scenePhase

    public init(accentHex: String = "FB7299") {
        self.accentHex = accentHex
    }

    private var shouldAnimate: Bool {
        loadingStyle == .prism && !reduceMotion && scenePhase == .active
    }

    public var body: some View {
        Group {
            if shouldAnimate {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { context in
                    surface(time: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                surface(time: nil)
            }
        }
        .accessibilityHidden(true)
    }

    private func surface(time: TimeInterval?) -> some View {
        GeometryReader { geometry in
            let size = geometry.size
            let diagonal = max(1, sqrt(size.width * size.width + size.height * size.height))
            let dark = scheme == .dark
            let accent = DokiCelPalette.color(hex: accentHex)
            ZStack {
                Color(dokiHex: dark ? "171922" : "E6E8EE")
                RadialGradient(
                    colors: [accent.opacity(dark ? 0.14 : 0.075), .clear],
                    center: .topTrailing,
                    startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.9
                )
                RadialGradient(
                    colors: [Color.white.opacity(dark ? 0.035 : 0.18), .clear],
                    center: .bottomLeading,
                    startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.85
                )
                if let time {
                    let cycle = 1.35
                    let raw = time.truncatingRemainder(dividingBy: cycle) / cycle
                    let phase = raw < 0 ? raw + 1 : raw
                    let travel = (phase * 2 - 1) * diagonal * 0.95
                    let bandWidth = diagonal * 0.48
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: accent.opacity(dark ? 0.06 : 0.045), location: 0.34),
                            .init(color: Color.white.opacity(dark ? 0.16 : 0.42), location: 0.50),
                            .init(color: accent.opacity(dark ? 0.06 : 0.045), location: 0.66),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: bandWidth, height: diagonal * 1.42)
                    .rotationEffect(.degrees(12))
                    .offset(x: travel)
                    .accessibilityHidden(true)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }
}

/// Calm icon-less, text-less unavailable artwork surface: a neutral floor,
/// soft top-trailing accent glow and a delicate diagonal hairline sheen.
/// Used by poster cards whose titles are already rendered outside the frame
/// and whose accessibility label is supplied by `DokiArtworkView`.
public struct DokiCelUnavailableSurface: View {
    public let accentHex: String
    @Environment(\.colorScheme) private var scheme

    public init(accentHex: String = "FB7299") {
        self.accentHex = accentHex
    }

    public var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let diagonal = max(1, sqrt(size.width * size.width + size.height * size.height))
            let dark = scheme == .dark
            let accent = DokiCelPalette.color(hex: accentHex)
            ZStack {
                LinearGradient(
                    colors: dark
                        ? [Color(dokiHex: "1B1E28"), Color(dokiHex: "12141B")]
                        : [Color(dokiHex: "ECEFF4"), Color(dokiHex: "E2E6EE")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [accent.opacity(dark ? 0.16 : 0.09), .clear],
                    center: .topTrailing,
                    startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.92
                )
                RadialGradient(
                    colors: [Color.white.opacity(dark ? 0.035 : 0.20), .clear],
                    center: .bottomLeading,
                    startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.85
                )
                Rectangle()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: Color.white.opacity(dark ? 0.07 : 0.36), location: 0.42),
                                .init(color: accent.opacity(dark ? 0.12 : 0.08), location: 0.50),
                                .init(color: Color.white.opacity(dark ? 0.06 : 0.28), location: 0.58),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: diagonal * 0.82, height: 1.25)
                    .rotationEffect(.degrees(-28))
                    .offset(y: -size.height * 0.12)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

/// L3 two-line synopsis skeleton (92% + 64%, 11pt bars, 6pt spacing).
public struct DokiSynopsisSkeleton: View {
    public init() {}

    public var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 6) {
                DokiCelShimmerSurface()
                    .frame(width: max(0, geometry.size.width * 0.92), height: 11)
                    .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                DokiCelShimmerSurface()
                    .frame(width: max(0, geometry.size.width * 0.64), height: 11)
                    .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(height: 28)
        .accessibilityHidden(true)
    }
}

/// L1 Hero / Detail top artwork reveal stage.
///
/// - A 280ms grace period avoids showing a veil for images that land almost
///   immediately; if `isReady` is already true on appear, no animation runs.
/// - After the grace period the calm ground plus Prism Tile Weave lattice waits.
/// - Once ready after the veil, a 1.35s tile-by-tile mosaic reveal hands off to
///   the sharp artwork, then all shader modifiers and TimelineView updates are
///   removed for pure native content rendering.
public struct DokiCelHeroStage<Content: View, RevealContent: View>: View {
    private let isReady: Bool
    private let failed: Bool
    private let accentHex: String
    private let isVisible: Bool
    private let graceDuration: TimeInterval
    private let revealDuration: TimeInterval
    private let footFade: Bool
    private let pitch: CGFloat
    private let content: () -> Content
    private let revealContent: () -> RevealContent

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dokiLoadingAnimationStyle) private var loadingStyle
    @Environment(\.displayScale) private var displayScale

    private enum Phase: Equatable {
        case grace
        case waiting
        case content
        case revealing
    }

    @State private var phase: Phase
    @State private var contentOpacity: Double
    @State private var waitVeilOpacity: Double = 0
    @State private var fallbackRevealActive = false
    @State private var revealStart: Date = .distantPast
    @State private var revealSequence: Int = 0
    @State private var stageClockOrigin: Date = .now

    public init(
        isReady: Bool,
        failed: Bool = false,
        accentHex: String = "FB7299",
        isVisible: Bool = true,
        graceDuration: TimeInterval = 0.28,
        revealDuration: TimeInterval = 1.35,
        footFade: Bool = true,
        pitch: CGFloat? = nil,
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder revealContent: @escaping () -> RevealContent
    ) {
        self.isReady = isReady
        self.failed = failed
        self.accentHex = accentHex
        self.isVisible = isVisible
        self.graceDuration = max(0, graceDuration)
        self.revealDuration = max(0.01, revealDuration)
        self.footFade = footFade
        self.pitch = DokiPrismDefaults.resolvedPitch(pitch)
        self.content = content
        self.revealContent = revealContent
        let initiallyVisible = isReady || failed
        _phase = State(initialValue: initiallyVisible ? .content : .grace)
        _contentOpacity = State(initialValue: initiallyVisible ? 1 : 0)
    }

    private struct ReadinessKey: Equatable {
        let isReady: Bool
        let failed: Bool
    }

    private struct RevealKey: Hashable {
        let active: Bool
        let start: Date
        let sequence: Int
        let duration: TimeInterval
    }

    private var usesMetalReveal: Bool {
        DokiCelShaderSupport.isAvailable && !reduceMotion && loadingStyle == .prism
    }

    private var metalRevealActive: Bool {
        phase == .revealing && usesMetalReveal
    }

    private var timelinePaused: Bool {
        !isVisible || scenePhase != .active || reduceMotion || failed || (isReady && phase != .revealing)
    }

    private var usesTimelineView: Bool {
        usesMetalReveal && (phase == .waiting || phase == .revealing)
    }

    public var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            Group {
                if usesTimelineView {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: timelinePaused)) { context in
                        stageFrame(size: size, date: context.date)
                    }
                } else {
                    stageFrame(size: size, date: .now)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .task(id: ReadinessKey(isReady: isReady, failed: failed)) {
            await handleReadinessChange()
        }
        .task(id: RevealKey(
            active: phase == .revealing,
            start: revealStart,
            sequence: revealSequence,
            duration: revealDuration
        )) {
            await waitForRevealCompletion()
        }
    }

    private func handleReadinessChange() async {
        if isReady {
            if phase == .grace {
                showContentQuickFade()
            } else if phase == .waiting {
                beginReveal()
            } else if phase == .content, contentOpacity < 1 {
                showContentQuickFade()
            }
            return
        }

        if failed {
            resetToCalmFallback()
            return
        }

        if phase == .content || phase == .revealing {
            resetToGrace()
            await runGraceTimer()
        } else if phase == .grace {
            await runGraceTimer()
        }
    }

    private func resetToGrace() {
        phase = .grace
        contentOpacity = 0
        waitVeilOpacity = 0
        fallbackRevealActive = false
        revealStart = .distantPast
    }

    private func resetToCalmFallback() {
        phase = .content
        contentOpacity = 1
        waitVeilOpacity = 0
        fallbackRevealActive = false
        revealStart = .distantPast
    }

    private func showContentQuickFade() {
        phase = .content
        waitVeilOpacity = 0
        fallbackRevealActive = false
        if reduceMotion {
            contentOpacity = 1
        } else if contentOpacity < 1 {
            withAnimation(.easeOut(duration: 0.20)) {
                contentOpacity = 1
            }
        }
    }

    private func runGraceTimer() async {
        let grace = graceDuration
        if grace > 0 {
            do {
                try await Task.sleep(for: .seconds(grace))
            } catch {
                return
            }
        }
        guard !Task.isCancelled, !isReady, !failed, phase == .grace else { return }
        stageClockOrigin = .now
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.26)) {
            waitVeilOpacity = 1
            phase = .waiting
        }
    }

    private func beginReveal() {
        guard phase != .revealing else { return }
        revealStart = .now
        revealSequence &+= 1
        if usesMetalReveal {
            contentOpacity = 1
            phase = .revealing
        } else {
            fallbackRevealActive = false
            phase = .revealing
        }
    }

    private func startFallbackRevealAnimationIfNeeded() {
        guard phase == .revealing, !usesMetalReveal, !fallbackRevealActive else { return }
        let duration = reduceMotion ? min(0.22, revealDuration) : revealDuration
        withAnimation(.easeOut(duration: duration)) {
            fallbackRevealActive = true
        }
    }

    private func waitForRevealCompletion() async {
        guard phase == .revealing else { return }
        let duration = revealDuration
        do {
            try await Task.sleep(for: .seconds(duration))
        } catch {
            return
        }
        guard !Task.isCancelled, phase == .revealing else { return }
        finishReveal()
    }

    private func finishReveal() {
        phase = .content
        contentOpacity = 1
        waitVeilOpacity = 0
        fallbackRevealActive = false
        revealStart = .distantPast
    }

    private func revealLinear(at date: Date) -> Double {
        let elapsed = date.timeIntervalSince(revealStart)
        return min(1, max(0, elapsed / max(0.001, revealDuration)))
    }

    private func stageTime(at date: Date) -> TimeInterval {
        reduceMotion ? 0 : max(0, date.timeIntervalSince(stageClockOrigin))
    }

    @ViewBuilder
    private func stageFrame(size: CGSize, date: Date) -> some View {
        let metalReveal = metalRevealActive
        let linear = metalReveal ? revealLinear(at: date) : 0
        ZStack {
            if phase == .waiting || (phase == .revealing && !metalReveal) {
                waitVisualLayer(size: size, date: date)
                    .opacity(waitVeilOpacity)
                    .transition(.opacity)
                    .zIndex(0)
            }

            contentLayer(size: size, date: date, metalReveal: metalReveal)
                .zIndex(1)

            if metalReveal {
                latticeOverlay(size: size, date: date)
                    .opacity(waitVeilOpacity * (1.0 - min(1.0, linear / 0.16)))
                    .zIndex(2)
            }

            if phase == .revealing, !metalReveal, !fallbackRevealActive {
                Color.clear
                    .frame(width: 0, height: 0)
                    .onAppear { startFallbackRevealAnimationIfNeeded() }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    @ViewBuilder
    private func contentLayer(size: CGSize, date: Date, metalReveal: Bool) -> some View {
        if metalReveal {
            let linear = revealLinear(at: date)
            let progress = DokiPrismEasing.ease(linear)
            let time = stageTime(at: date)
            let accent = DokiCelPalette.rgb(from: accentHex)
            let dark: Float = colorScheme == .dark ? 1.0 : 0.0
            let pixel = Float(1.0 / max(displayScale, 1.0))
            revealContent()
                .frame(width: size.width, height: size.height)
                .layerEffect(
                    ShaderLibrary.dokiPrismWeaveReveal(
                        .float2(Float(size.width), Float(size.height)),
                        .float(Float(progress)),
                        .float(Float(linear)),
                        .float(Float(pitch)),
                        .float(dark),
                        .float(footFade ? 1.0 : 0.0),
                        .float(pixel),
                        .float(Float(time)),
                        .float(accent.r),
                        .float(accent.g),
                        .float(accent.b)
                    ),
                    maxSampleOffset: CGSize(
                        width: size.width * 0.06 + pitch,
                        height: size.height * 0.06 + pitch
                    )
                )
        } else if phase == .content {
            let base = content()
                .frame(width: size.width, height: size.height)
            if contentOpacity >= 0.999 {
                base
            } else {
                base.opacity(contentOpacity)
            }
        } else {
            let opacity = contentOpacityValue
            let scale = fallbackScale
            let blur = fallbackBlur
            let base = content()
                .frame(width: size.width, height: size.height)
            if blur > 0.01 {
                base
                    .blur(radius: blur)
                    .scaleEffect(scale)
                    .opacity(opacity)
            } else {
                base
                    .scaleEffect(scale)
                    .opacity(opacity)
            }
        }
    }

    private var contentOpacityValue: Double {
        switch phase {
        case .grace, .waiting:
            return 0
        case .content:
            return contentOpacity
        case .revealing:
            if usesMetalReveal { return 1 }
            return fallbackRevealActive ? 1 : 0
        }
    }

    private var fallbackScale: CGFloat {
        guard phase == .revealing, !usesMetalReveal, !reduceMotion,
              loadingStyle == .prism, !fallbackRevealActive else { return 1 }
        return 1.04
    }

    private var fallbackBlur: CGFloat {
        guard phase == .revealing, !usesMetalReveal, !reduceMotion,
              loadingStyle == .prism, !fallbackRevealActive else { return 0 }
        return 10
    }

    @ViewBuilder
    private func waitVisualLayer(size: CGSize, date: Date) -> some View {
        ZStack {
            calmGroundLayer(size: size)
            if usesMetalReveal {
                latticeOverlay(size: size, date: date)
            } else {
                DokiCelFallbackVeil(
                    time: 0,
                    accentHex: accentHex,
                    dark: colorScheme == .dark
                )
                .frame(width: size.width, height: size.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func calmGroundLayer(size: CGSize) -> some View {
        let ground = Color(dokiHex: colorScheme == .dark ? "101116" : "E5E8EF")
            .frame(width: size.width, height: size.height)
        if footFade {
            ground.mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: 0.66),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        } else {
            ground
        }
    }

    @ViewBuilder
    private func latticeOverlay(size: CGSize, date: Date) -> some View {
        let time = stageTime(at: date)
        let accent = DokiCelPalette.rgb(from: accentHex)
        let dark = colorScheme == .dark
        let pixel = Float(1.0 / max(displayScale, 1.0))
        Rectangle()
            .fill(.black)
            .frame(width: size.width, height: size.height)
            .colorEffect(
                ShaderLibrary.dokiPrismLattice(
                    .float2(Float(size.width), Float(size.height)),
                    .float(Float(time)),
                    .float(Float(pitch)),
                    .float(dark ? 1.0 : 0.0),
                    .float(footFade ? 1.0 : 0.0),
                    .float(accent.r),
                    .float(accent.g),
                    .float(accent.b),
                    .float(pixel)
                )
            )
            .allowsHitTesting(false)
    }
}

public extension DokiCelHeroStage where RevealContent == Content {
    init(
        isReady: Bool,
        failed: Bool = false,
        accentHex: String = "FB7299",
        isVisible: Bool = true,
        graceDuration: TimeInterval = 0.28,
        revealDuration: TimeInterval = 1.35,
        footFade: Bool = true,
        pitch: CGFloat? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            isReady: isReady,
            failed: failed,
            accentHex: accentHex,
            isVisible: isVisible,
            graceDuration: graceDuration,
            revealDuration: revealDuration,
            footFade: footFade,
            pitch: pitch,
            content: content,
            revealContent: content
        )
    }
}

private struct DokiCelFallbackVeil: View {
    let time: TimeInterval
    let accentHex: String
    let dark: Bool

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let diagonal = max(1, sqrt(size.width * size.width + size.height * size.height))
            let accent = DokiCelPalette.color(hex: accentHex)
            let rawCycle = time.truncatingRemainder(dividingBy: 5.5) / 5.5
            let cycle = rawCycle < 0 ? rawCycle + 1 : rawCycle
            let breathA = 0.5 + 0.5 * sin(time * 0.50)
            let breathB = 0.5 + 0.5 * sin(time * 0.38 + 1.8)
            let travel = (cycle * 2 - 1) * diagonal * 1.05
            ZStack {
                RadialGradient(
                    colors: [
                        Color(dokiHex: dark ? "7A9AC4" : "FFFFFF")
                            .opacity((dark ? 0.34 : 0.55) * (0.72 + 0.28 * breathA)),
                        .clear
                    ],
                    center: UnitPoint(
                        x: 0.26 + 0.04 * sin(time * 0.42),
                        y: 0.22 + 0.03 * cos(time * 0.33)
                    ),
                    startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.78
                )
                RadialGradient(
                    colors: [
                        accent.opacity((dark ? 0.20 : 0.13) * (0.72 + 0.28 * breathB)),
                        .clear
                    ],
                    center: UnitPoint(
                        x: 0.78 + 0.03 * cos(time * 0.31),
                        y: 0.80 + 0.03 * sin(time * 0.37)
                    ),
                    startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.72
                )
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: Color(dokiHex: "6BE0F5").opacity(dark ? 0.18 : 0.14), location: 0.34),
                        .init(color: Color.white.opacity(dark ? 0.18 : 0.32), location: 0.50),
                        .init(color: Color(dokiHex: "FB7299").opacity(dark ? 0.14 : 0.11), location: 0.66),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: diagonal * 0.52, height: diagonal * 1.5)
                .rotationEffect(.degrees(22))
                .offset(x: travel)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }
}

/// Full-bleed breathing rounded-tile lattice overlay for player wait screens.
/// The shader emits premultiplied alpha, so it composites cleanly directly over
/// blurred artwork as well as the calm Hero ground.
public struct DokiPrismFieldView: View {
    public let accentHex: String
    public let pitch: CGFloat?
    public let footFade: Bool
    public let isPaused: Bool
    public let opacity: Double

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiLoadingAnimationStyle) private var loadingStyle
    @Environment(\.displayScale) private var displayScale
    @State private var appActivity = DokiAppActivityObserver.shared
    @State private var clockOrigin: Date = .now

    public init(
        accentHex: String = "FB7299",
        pitch: CGFloat? = nil,
        footFade: Bool = false,
        isPaused: Bool = false,
        opacity: Double = 0.85
    ) {
        self.accentHex = accentHex
        self.pitch = pitch
        self.footFade = footFade
        self.isPaused = isPaused
        self.opacity = opacity
    }

    private var usesPrism: Bool {
        DokiCelShaderSupport.isAvailable && loadingStyle == .prism
    }

    public var body: some View {
        Group {
            if !usesPrism {
                EmptyView()
            } else if reduceMotion {
                GeometryReader { geometry in
                    latticeFrame(size: geometry.size, time: 0)
                }
            } else {
                GeometryReader { geometry in
                    let size = geometry.size
                    TimelineView(.animation(
                        minimumInterval: 1.0 / 60.0,
                        paused: isPaused || !appActivity.isActive
                    )) { context in
                        let time = max(0, context.date.timeIntervalSince(clockOrigin))
                        latticeFrame(size: size, time: time)
                    }
                }
            }
        }
        .opacity(opacity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func latticeFrame(size: CGSize, time: TimeInterval) -> some View {
        let accent = DokiCelPalette.rgb(from: accentHex)
        let dark: Float = colorScheme == .dark ? 1.0 : 0.0
        let pixel = Float(1.0 / max(displayScale, 1.0))
        let resolvedPitch = DokiPrismDefaults.resolvedPitch(pitch)
        return Rectangle()
            .fill(.black)
            .frame(width: size.width, height: size.height)
            .colorEffect(
                ShaderLibrary.dokiPrismLattice(
                    .float2(Float(size.width), Float(size.height)),
                    .float(Float(time)),
                    .float(Float(resolvedPitch)),
                    .float(dark),
                    .float(footFade ? 1.0 : 0.0),
                    .float(accent.r),
                    .float(accent.g),
                    .float(accent.b),
                    .float(pixel)
                )
            )
    }
}

/// Compact breathing 4x4 micro-lattice badge (18–34pt).
public struct DokiPrismMiniIndicator: View {
    public let size: CGFloat
    public let tint: Color
    public let darkSurface: Bool

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiLoadingAnimationStyle) private var loadingStyle
    @Environment(\.displayScale) private var displayScale
    @State private var appActivity = DokiAppActivityObserver.shared
    @State private var clockOrigin: Date = .now

    public init(
        size: CGFloat = 18,
        tint: Color = .white,
        darkSurface: Bool = true
    ) {
        self.size = size
        self.tint = tint
        self.darkSurface = darkSurface
    }

    private var usesPrism: Bool {
        DokiCelShaderSupport.isAvailable && !reduceMotion && loadingStyle == .prism
    }

    public var body: some View {
        Group {
            if usesPrism {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !appActivity.isActive)) { context in
                    let time = max(0, context.date.timeIntervalSince(clockOrigin))
                    badge(time: time)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .tint(tint)
            }
        }
        .frame(width: size, height: size)
    }

    private func badge(time: TimeInterval) -> some View {
        let pixel = Float(1.0 / max(displayScale, 1.0))
        return Rectangle()
            .fill(.black)
            .frame(width: size, height: size)
            .colorEffect(
                ShaderLibrary.dokiPrismMiniBadge(
                    .float2(Float(size), Float(size)),
                    .float(Float(time)),
                    .float(darkSurface ? 1.0 : 0.0),
                    .float(pixel)
                )
            )
    }
}

/// Wraps a player wait overlay so the first video frame can open through the
/// Prism crystal-shutter leave shader. Rapid re-entry cancels the leave cleanly
/// and immediately restores an interactive overlay.
public struct DokiPlaybackWaitTransitionStage<Backdrop: View, Chrome: View>: View {
    private let isShowing: Bool
    private let allowsPrismLeave: Bool
    private let leaveDuration: TimeInterval
    private let backdrop: () -> Backdrop
    private let chrome: () -> Chrome

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiLoadingAnimationStyle) private var loadingStyle
    @Environment(\.displayScale) private var displayScale
    @State private var stage: Stage
    @State private var leaveStart: Date = .distantPast
    @State private var fadeOpacity: Double = 1
    @State private var chromeLeaveOpacity: Double = 1

    private enum Stage: Equatable {
        case hidden
        case shown
        case leavingPrism
        case leavingFade
    }

    public init(
        isShowing: Bool,
        allowsPrismLeave: Bool = true,
        leaveDuration: TimeInterval = 1.05,
        @ViewBuilder backdrop: @escaping () -> Backdrop,
        @ViewBuilder chrome: @escaping () -> Chrome
    ) {
        self.isShowing = isShowing
        self.allowsPrismLeave = allowsPrismLeave
        self.leaveDuration = max(0.01, leaveDuration)
        self.backdrop = backdrop
        self.chrome = chrome
        _stage = State(initialValue: isShowing ? .shown : .hidden)
    }

    private var usesShaderStage: Bool {
        DokiCelShaderSupport.isAvailable && allowsPrismLeave && loadingStyle == .prism
    }

    private var isPrismLeaveEnabled: Bool {
        usesShaderStage && !reduceMotion
    }

    private var isInteractive: Bool {
        stage == .shown
    }

    private var isLeavingPrism: Bool {
        stage == .leavingPrism
    }

    public var body: some View {
        Group {
            if usesShaderStage {
                shaderBackedStage
            } else {
                fallbackStage
            }
        }
        .onChange(of: isShowing) { _, newValue in
            handleShowingChange(newValue)
        }
        .onChange(of: stage) { _, newStage in
            switch newStage {
            case .leavingPrism:
                withAnimation(.easeOut(duration: 0.18)) {
                    chromeLeaveOpacity = 0
                }
            case .shown, .hidden, .leavingFade:
                chromeLeaveOpacity = 1
            }
        }
        .task(id: stage) {
            await handleLeaveCompletion()
        }
    }

    @ViewBuilder
    private var shaderBackedStage: some View {
        if isLeavingPrism {
            ZStack {
                GeometryReader { geometry in
                    let size = geometry.size
                    let pitch = DokiPrismDefaults.resolvedPitch(nil)
                    let pixel = Float(1.0 / max(displayScale, 1.0))
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: false)) { context in
                        let linear = prismLeaveLinear(at: context.date)
                        backdrop()
                            .frame(width: size.width, height: size.height)
                            .layerEffect(
                                ShaderLibrary.dokiPrismLeave(
                                    .float2(Float(size.width), Float(size.height)),
                                    .float(Float(DokiPrismEasing.ease(linear))),
                                    .float(Float(linear)),
                                    .float(Float(pitch)),
                                    .float(pixel)
                                ),
                                maxSampleOffset: .zero
                            )
                            .allowsHitTesting(false)
                    }
                }
                chrome()
                    .opacity(chromeLeaveOpacity)
                    .allowsHitTesting(false)
            }
        } else if stage == .shown {
            ZStack {
                backdrop()
                chrome()
            }
            .opacity(fadeOpacity)
            .allowsHitTesting(true)
        } else if stage == .leavingFade {
            ZStack {
                backdrop()
                chrome()
            }
            .opacity(fadeOpacity)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var fallbackStage: some View {
        if stage != .hidden {
            ZStack {
                backdrop()
                chrome()
            }
            .opacity(fadeOpacity)
            .allowsHitTesting(isInteractive)
        }
    }

    private func prismLeaveLinear(at date: Date) -> Double {
        guard stage == .leavingPrism else { return 0 }
        let elapsed = date.timeIntervalSince(leaveStart)
        return min(1, max(0, elapsed / max(0.001, leaveDuration)))
    }

    private func handleShowingChange(_ showing: Bool) {
        if showing {
            leaveStart = .distantPast
            fadeOpacity = 1
            chromeLeaveOpacity = 1
            stage = .shown
            return
        }
        guard stage != .hidden else { return }
        if isPrismLeaveEnabled {
            leaveStart = .now
            fadeOpacity = 1
            chromeLeaveOpacity = 1
            stage = .leavingPrism
        } else if reduceMotion {
            leaveStart = .distantPast
            fadeOpacity = 1
            chromeLeaveOpacity = 1
            stage = .hidden
        } else {
            leaveStart = .distantPast
            fadeOpacity = 1
            chromeLeaveOpacity = 1
            stage = .leavingFade
            withAnimation(.easeOut(duration: 0.22)) {
                fadeOpacity = 0
            }
        }
    }

    private func handleLeaveCompletion() async {
        switch stage {
        case .leavingPrism:
            do {
                try await Task.sleep(for: .seconds(leaveDuration))
            } catch {
                return
            }
            guard !Task.isCancelled, !isShowing, stage == .leavingPrism else { return }
            fadeOpacity = 1
            chromeLeaveOpacity = 1
            stage = .hidden
        case .leavingFade:
            do {
                try await Task.sleep(for: .seconds(0.22))
            } catch {
                return
            }
            guard !Task.isCancelled, !isShowing, stage == .leavingFade else { return }
            fadeOpacity = 1
            chromeLeaveOpacity = 1
            stage = .hidden
        case .shown, .hidden:
            return
        }
    }
}

public extension DokiPlaybackWaitTransitionStage where Chrome == EmptyView {
    init(
        isShowing: Bool,
        allowsPrismLeave: Bool = true,
        leaveDuration: TimeInterval = 1.05,
        @ViewBuilder overlay: @escaping () -> Backdrop
    ) {
        self.init(
            isShowing: isShowing,
            allowsPrismLeave: allowsPrismLeave,
            leaveDuration: leaveDuration,
            backdrop: overlay,
            chrome: { EmptyView() }
        )
    }
}
