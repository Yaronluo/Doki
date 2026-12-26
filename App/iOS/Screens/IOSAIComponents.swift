#if os(iOS)
import SwiftUI
import UIKit
import DokiUI
import DokiAI

// MARK: - Chat Palette & Edge Feathering

/// Chat surface tokens marrying the frosted glass theater (`IOSAIGlassStage`) with
/// soft sakura-pink user pills, airy frosted-white/tinted AI bubbles, and subtle
/// progressive edge blur behind the floating top header and single-line capsule composer.
enum IOSAIChatStyle {
    static func userBubbleFill(scheme: ColorScheme, reduceTransparency: Bool) -> Color {
        if reduceTransparency {
            return scheme == .dark ? Color(dokiHex: "6E334E") : Color(dokiHex: "F6B8D6")
        }
        return scheme == .dark
            ? Color(dokiHex: "7B3354").opacity(0.90)
            : Color(dokiHex: "F6B4D4").opacity(0.90)
    }

    static func userBubbleText(scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.96) : Color(dokiHex: "1C1C1E")
    }

    static func assistantBubbleFill(scheme: ColorScheme, reduceTransparency: Bool) -> Color {
        if reduceTransparency {
            return IOSPalette.surface(for: scheme)
        }
        return scheme == .dark
            ? Color.white.opacity(0.11)
            : Color.white.opacity(0.76)
    }

    static func assistantBubbleBorder(scheme: ColorScheme, reduceTransparency: Bool) -> Color {
        if reduceTransparency {
            return IOSPalette.hairline(for: scheme)
        }
        return scheme == .dark
            ? Color.white.opacity(0.11)
            : Color.white.opacity(0.72)
    }

    static func scrollToBottomFill(scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(dokiHex: "C95C8E") : Color(dokiHex: "F5A9CC")
    }

    static func scrollToBottomForeground(scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white : Color(dokiHex: "1C1C1E")
    }
}

/// Progressive soft-blur veil behind floating chat chrome so scrolled messages gently
/// soften underneath the glass buttons, avatar badge, and capsule composer without
/// painting an opaque stripe over `IOSAIGlassStage`.
struct IOSAIEdgeBlurVeil: View {
    enum Edge { case top, bottom }

    let edge: Edge
    let scheme: ColorScheme
    let pureBlack: Bool
    let reduceTransparency: Bool

    var body: some View {
        let startPoint: UnitPoint = edge == .top ? .top : .bottom
        let endPoint: UnitPoint = edge == .top ? .bottom : .top

        if reduceTransparency || (scheme == .dark && pureBlack) {
            let base = IOSPalette.background(for: scheme, pureBlack: pureBlack)
            LinearGradient(
                stops: [
                    .init(color: base, location: 0.0),
                    .init(color: base.opacity(0.92), location: 0.70),
                    .init(color: base.opacity(0.0), location: 1.0)
                ],
                startPoint: startPoint,
                endPoint: endPoint
            )
            .allowsHitTesting(false)
        } else {
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.95), location: 0.0),
                            .init(color: .black.opacity(0.78), location: 0.56),
                            .init(color: .black.opacity(0.25), location: 0.84),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: startPoint,
                        endPoint: endPoint
                    )
                )
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Glass Stage

/// Full-bleed optical glass stage for the AI companion chat.
///
/// When the chat is presented as a root-level overlay, the page underneath stays
/// rendered and this stage samples it: an ambient colour wash (so an almost
/// empty page behind still feels alive) under one system material plus a thin
/// contrast scrim that keeps chat text legible.
struct IOSAIGlassStage: View {
    let scheme: ColorScheme
    let pureBlack: Bool
    let reduceTransparency: Bool
    var isStreamingActive: Bool = false

    var body: some View {
        if reduceTransparency || (scheme == .dark && pureBlack) {
            IOSPalette.background(for: scheme, pureBlack: pureBlack)
                .ignoresSafeArea()
        } else {
            // Keep the backing gradient static even while streaming: animating the layer
            // beneath a full-screen `.thinMaterial` forces the GPU to recompute a
            // full-screen Gaussian blur on every frame, causing visible scroll jank.
            ZStack {
                LinearGradient(
                    colors: [
                        IOSPalette.accent.opacity(scheme == .dark ? 0.16 : 0.10),
                        Color(dokiHex: "5A7CF8").opacity(scheme == .dark ? 0.10 : 0.07),
                        Color(dokiHex: "8B6BE8").opacity(scheme == .dark ? 0.08 : 0.05)
                    ],
                    startPoint: .topTrailing,
                    endPoint: .bottomLeading
                )
                Rectangle()
                    .fill(.thinMaterial)
                LinearGradient(
                    colors: scheme == .dark
                        ? [Color.black.opacity(0.40), Color.black.opacity(0.26)]
                        : [Color.white.opacity(0.30), Color.white.opacity(0.18)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .ignoresSafeArea()
        }
    }
}

// MARK: - AI Motion System (Restrained Apple-Native Physics)

/// Centralized spring presets, gesture math, and Reduce Motion guards shared across
/// all iOS AI companion surfaces so transitions feel cohesive and zero-jank.
enum IOSAIMotion {
    enum Preset {
        /// Micro controls: send/stop morph, thinking toggle, context banner dismiss.
        case snappy
        /// Content surfaces: message insertion, disclosure expansion, rich cards reveal.
        case smooth
        /// Spatial stage transitions: full-screen overlay enter/exit, header/composer settle.
        case stage
        /// Interactive drag release / rubber-band recovery.
        case gesture
    }

    static func animation(_ preset: Preset, reduceMotion: Bool) -> Animation {
        if reduceMotion {
            return .easeOut(duration: 0.14)
        }
        switch preset {
        case .snappy:
            return .snappy(duration: 0.28, extraBounce: 0.04)
        case .smooth:
            return .smooth(duration: 0.34)
        case .stage:
            return .spring(duration: 0.30, bounce: 0.10)
        case .gesture:
            return .interactiveSpring(response: 0.32, dampingFraction: 0.86)
        }
    }

    static func staggerDelay(index: Int, step: Double = 0.038, maxDelay: Double = 0.22) -> Double {
        guard index > 0 else { return 0 }
        return min(maxDelay, Double(index) * step)
    }

    /// Maps vertical downward drag translation on the chat header/lightbox to `[0, 1]`.
    static func dismissProgress(for translationY: CGFloat, threshold: CGFloat = 220) -> CGFloat {
        guard threshold > 0, translationY > 0 else { return 0 }
        return min(1, max(0, translationY / threshold))
    }

    /// Returns true when a vertical pull-down gesture should dismiss the modal stage.
    static func shouldDismiss(
        translationY: CGFloat,
        predictedEndY: CGFloat,
        distanceThreshold: CGFloat = 96,
        predictedThreshold: CGFloat = 165
    ) -> Bool {
        translationY >= distanceThreshold || predictedEndY >= predictedThreshold
    }
}

/// Restrained Apple-native tactile press feedback for interactive AI rows, cards and orbs.
struct IOSAIPressableStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.975
    var pressedOpacity: Double = 0.88

    @Environment(\.dokiReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .animation(
                reduceMotion ? .easeOut(duration: 0.10) : .snappy(duration: 0.22, extraBounce: 0.02),
                value: configuration.isPressed
            )
    }
}

/// Soft sakura-to-iris orbital halo shown around the companion avatar only while
/// streaming or executing agent tools; completely idle (zero animation) at rest.
struct IOSAIAvatarAuraRing: View {
    let size: CGFloat
    let isActive: Bool

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var rotationAngle: Double = 0

    private var shouldAnimate: Bool {
        isActive && !reduceMotion
    }

    var body: some View {
        ZStack {
            if isActive {
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(stops: [
                                .init(color: Color(dokiHex: "FF5C93").opacity(0.88), location: 0.0),
                                .init(color: IOSPalette.accent.opacity(0.80), location: 0.28),
                                .init(color: Color(dokiHex: "8B7CFF").opacity(0.82), location: 0.56),
                                .init(color: Color(dokiHex: "5A7CF8").opacity(0.22), location: 0.80),
                                .init(color: Color(dokiHex: "FF5C93").opacity(0.88), location: 1.0)
                            ]),
                            center: .center
                        ),
                        lineWidth: 2
                    )
                    .frame(width: size + 7, height: size + 7)
                    .rotationEffect(.degrees(shouldAnimate ? rotationAngle : 0))
                    .opacity(scheme == .dark ? 0.88 : 0.72)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeInOut(duration: 0.28), value: isActive)
        .onAppear {
            syncAnimation(active: shouldAnimate)
        }
        .onChange(of: shouldAnimate) { _, active in
            syncAnimation(active: active)
        }
    }

    private func syncAnimation(active: Bool) {
        if active {
            rotationAngle = 0
            withAnimation(.linear(duration: 2.8).repeatForever(autoreverses: false)) {
                rotationAngle = 360
            }
        } else {
            rotationAngle = 0
        }
    }
}

/// Restrained single breathing indicator dot used for live thinking/tool progress.
/// Much calmer and cleaner than triple bouncing dots, with zero offscreen blur cost.
struct IOSAIProcessPulseDot: View {
    var tint: Color = IOSPalette.accent
    var size: CGFloat = 7

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var isExpanded = false

    var body: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.26))
                .frame(width: size + 6, height: size + 6)
                .scaleEffect(!reduceMotion && isExpanded ? 1.15 : 0.75)
                .opacity(!reduceMotion && isExpanded ? 0.9 : 0.25)

            Circle()
                .fill(tint)
                .frame(width: size, height: size)
        }
        .frame(width: size + 6, height: size + 6)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                isExpanded = true
            }
        }
        .onDisappear {
            isExpanded = false
        }
        .accessibilityHidden(true)
    }
}

/// Legacy alias kept for compatibility; renders the calm single pulse dot.
struct IOSAIThinkingPulseDots: View {
    var tint: Color = IOSPalette.accent
    var dotSize: CGFloat = 6

    var body: some View {
        IOSAIProcessPulseDot(tint: tint, size: max(6, dotSize))
    }
}

/// Lightweight breathing status copy without `GeometryReader` + `Text.mask` double-layout cost.
struct IOSAIShimmerText: View {
    let text: String
    var font: Font = .footnote
    var baseColor: Color = .secondary

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var dimmed = false

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(baseColor)
            .opacity(!reduceMotion && dimmed ? 0.56 : 1.0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                    dimmed = true
                }
            }
            .onDisappear {
                dimmed = false
            }
    }
}

/// Clean live status label with a single calm pulse dot and smooth text crossfade.
struct IOSAIAnimatedToolStatusLabel: View {
    let status: String
    var font: Font = .footnote
    var dotTint: Color = IOSPalette.accent
    var textColor: Color = .secondary

    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            IOSAIProcessPulseDot(tint: dotTint, size: 6.5)
            IOSAIShimmerText(text: status, font: font, baseColor: textColor)
                .lineLimit(2)
                .id(status)
                .transition(.opacity)
                .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: status)
        }
    }
}

/// One-shot subtle upward glide for newly appended messages without disturbing
/// historical scroll loads or streaming character deltas.
struct IOSAIMessageEntranceModifier: ViewModifier {
    let isUser: Bool
    let animateOnAppear: Bool

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var appeared: Bool

    init(isUser: Bool, animateOnAppear: Bool) {
        self.isUser = isUser
        self.animateOnAppear = animateOnAppear
        _appeared = State(initialValue: !animateOnAppear)
    }

    func body(content: Content) -> some View {
        let isVisible = appeared || !animateOnAppear
        content
            .opacity(isVisible ? 1 : 0)
            .offset(y: isVisible || reduceMotion ? 0 : (isUser ? 14 : 10))
            .scaleEffect(
                isVisible || reduceMotion ? 1 : (isUser ? 0.96 : 0.98),
                anchor: isUser ? .bottomTrailing : .bottomLeading
            )
            .onAppear {
                guard animateOnAppear, !appeared else { return }
                withAnimation(IOSAIMotion.animation(.smooth, reduceMotion: reduceMotion)) {
                    appeared = true
                }
            }
    }
}

/// Staggered soft fade/glide used by empty-state greeting and quick prompt rows.
struct IOSAIStaggerEntranceModifier: ViewModifier {
    let index: Int
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared || reduceMotion ? 0 : 9)
            .onAppear {
                guard !appeared else { return }
                let delay = reduceMotion ? 0 : IOSAIMotion.staggerDelay(index: index)
                withAnimation(IOSAIMotion.animation(.smooth, reduceMotion: reduceMotion).delay(delay)) {
                    appeared = true
                }
            }
    }
}

/// Reveals completed rich cards with a restrained spring glide once streaming settles.
struct IOSAIRichCardsEntranceModifier: ViewModifier {
    let animateOnAppear: Bool
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var appeared: Bool

    init(animateOnAppear: Bool = true) {
        self.animateOnAppear = animateOnAppear
        _appeared = State(initialValue: !animateOnAppear)
    }

    func body(content: Content) -> some View {
        let isVisible = appeared || !animateOnAppear
        content
            .opacity(isVisible ? 1 : 0)
            .offset(y: isVisible || reduceMotion ? 0 : 12)
            .scaleEffect(isVisible || reduceMotion ? 1 : 0.98, anchor: .top)
            .onAppear {
                guard animateOnAppear, !appeared else { return }
                withAnimation(IOSAIMotion.animation(.stage, reduceMotion: reduceMotion)) {
                    appeared = true
                }
            }
    }
}

/// Interactive pull-to-dismiss image preview supporting zoom presentation and double-tap zoom.
struct IOSAIImageLightboxView: View {
    let image: UIImage
    let caption: String?
    let onDismiss: () -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var dragOffset: CGFloat = 0
    @State private var isZoomedIn = false

    private var dismissProgress: CGFloat {
        IOSAIMotion.dismissProgress(for: abs(dragOffset), threshold: 220)
    }

    var body: some View {
        ZStack {
            Color.black
                .opacity(Double(1 - dismissProgress * 0.55))
                .ignoresSafeArea()

            VStack(spacing: 12) {
                HStack {
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.white.opacity(0.16)))
                    }
                    .buttonStyle(IOSAIPressableStyle(pressedScale: 0.92))
                    .accessibilityLabel("关闭大图")
                    .padding(.trailing, 16)
                    .padding(.top, 8)
                }
                .opacity(Double(1 - dismissProgress * 1.4))

                Spacer(minLength: 0)

                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.horizontal, 12)
                    .scaleEffect(isZoomedIn ? 2.0 : max(0.86, 1 - dismissProgress * 0.14))
                    .offset(y: isZoomedIn ? 0 : dragOffset)
                    .onTapGesture(count: 2) {
                        withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                            isZoomedIn.toggle()
                        }
                    }

                if let caption, !caption.isEmpty {
                    Text(caption)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                        .opacity(Double(1 - dismissProgress * 1.6))
                }

                Spacer(minLength: 0)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard !isZoomedIn else { return }
                    dragOffset = value.translation.height
                }
                .onEnded { value in
                    guard !isZoomedIn else { return }
                    if IOSAIMotion.shouldDismiss(
                        translationY: abs(value.translation.height),
                        predictedEndY: abs(value.predictedEndTranslation.height)
                    ) {
                        onDismiss()
                    } else {
                        withAnimation(IOSAIMotion.animation(.gesture, reduceMotion: reduceMotion)) {
                            dragOffset = 0
                        }
                    }
                }
        )
        .environment(\.colorScheme, .dark)
    }
}

private struct IOSAISheetZoomSourceModifier: ViewModifier {
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        content.matchedTransitionSource(id: id, in: namespace)
    }
}

private struct IOSAISheetZoomDestinationModifier: ViewModifier {
    let sourceID: String
    let namespace: Namespace.ID
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if !reduceMotion {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }
}

extension View {
    func iosAISheetZoomSource(id: String, in namespace: Namespace.ID) -> some View {
        modifier(IOSAISheetZoomSourceModifier(id: id, namespace: namespace))
    }

    func iosAISheetZoomDestination(
        sourceID: String,
        in namespace: Namespace.ID,
        reduceMotion: Bool
    ) -> some View {
        modifier(
            IOSAISheetZoomDestinationModifier(
                sourceID: sourceID,
                namespace: namespace,
                reduceMotion: reduceMotion
            )
        )
    }

    func iosAIMessageEntrance(isUser: Bool, animateOnAppear: Bool) -> some View {
        modifier(IOSAIMessageEntranceModifier(isUser: isUser, animateOnAppear: animateOnAppear))
    }

    func iosAIStaggerEntrance(index: Int) -> some View {
        modifier(IOSAIStaggerEntranceModifier(index: index))
    }

    func iosAIRichCardsEntrance(animateOnAppear: Bool = true) -> some View {
        modifier(IOSAIRichCardsEntranceModifier(animateOnAppear: animateOnAppear))
    }
}

// MARK: - Avatar

@MainActor
private enum IOSAIAvatarImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 24
        return c
    }()

    static func image(personaID: String, data: Data) -> UIImage? {
        let key = "\(personaID)|\(data.count)|\(data.prefix(16).base64EncodedString())" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let decoded = UIImage(data: data) else { return nil }
        cache.setObject(decoded, forKey: key)
        return decoded
    }
}

/// Dedicated AI companion avatar.
///
/// Circular frame, with a top-aligned fill for tall contract artwork so the
/// face stays in view. A user-picked local image always wins over the remote
/// character artwork; a built-in persona falls back to the sparkle mark.
struct IOSAIAvatar: View {
    let persona: AIPersona
    var size: CGFloat = 32

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let data = persona.customAvatarData,
               let image = IOSAIAvatarImageCache.image(personaID: persona.id, data: data) {
                Image(uiImage: image)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFill()
            } else if let raw = persona.avatarURL, let url = URL(string: raw) {
                DokiArtworkView(
                    assetName: nil,
                    title: persona.name,
                    accentHex: "FB7299",
                    contentMode: .fill,
                    remoteURL: url,
                    imageAlignment: .top,
                    pixelLimit: max(120, Int(size * 3)),
                    placeholderStyle: .personBust
                )
            } else {
                ZStack {
                    LinearGradient(
                        colors: [IOSPalette.accent.opacity(0.24), IOSPalette.accent.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: persona.isBuiltIn ? "sparkles" : "person.fill")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(IOSPalette.accent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle().strokeBorder(
                scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.06),
                lineWidth: 0.6
            )
        )
        .accessibilityHidden(true)
    }
}

/// Unified standalone `44×44` Liquid Glass AI companion toolbar orb shared by
/// every iOS navigation bar (Discover, Broadcast, My Doki, Subject Detail, and
/// Studio Profile).
///
/// Matches Apple iOS 26 / Gemini avatar-orb proportions: a `36pt` circular
/// persona portrait framed inside a `4pt` optical Liquid Glass bezel (82% fill),
/// or an `18.5pt` sakura-to-iris gradient sparkle mark for the built-in persona.
/// Always hosted in its own `ToolbarItem` with `.sharedBackgroundVisibility(.hidden)`
/// and separated from sibling controls via `ToolbarSpacer(.fixed)`.
struct IOSAIToolbarButton: View {
    let persona: AIPersona
    var isStreaming: Bool = false
    var accessibilityLabel: String = "看板娘"
    var accessibilityIdentifier: String
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private var hasPersonaAvatar: Bool {
        if persona.customAvatarData != nil { return true }
        if let raw = persona.avatarURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return true
        }
        return false
    }

    static let sparkleGradient = LinearGradient(
        colors: [
            Color(dokiHex: "FF5C93"),
            IOSPalette.accent,
            Color(dokiHex: "8B7CFF")
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    var body: some View {
        Button(action: action) {
            ZStack {
                if hasPersonaAvatar {
                    IOSAIAvatar(persona: persona, size: 36)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    scheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.08),
                                    lineWidth: 0.5
                                )
                        )
                        .overlay {
                            IOSAIAvatarAuraRing(size: 34, isActive: isStreaming)
                        }
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 18.5, weight: .semibold))
                        .foregroundStyle(Self.sparkleGradient)
                        .symbolEffect(.pulse, isActive: isStreaming && !reduceMotion)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .modifier(
                IOSAIToolbarOrbGlass(
                    scheme: scheme,
                    reduceTransparency: reduceTransparency
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// Standalone `44×44` Liquid Glass AI search toggle orb for `IOSSearchView`.
///
/// Mirrors `IOSAIToolbarButton` 1:1 — showing the active persona's `36pt`
/// circular portrait inside the `44×44` `IOSAIToolbarOrbGlass` bezel (or the
/// `18.5pt` sparkle mark when no avatar is set) — and visually communicates
/// AI Search ON/OFF state: muted standby portrait/sparkle when OFF, full-color
/// portrait with sakura-iris rim + compact bottom-trailing sparkle badge (and
/// `IOSAIAvatarAuraRing` while searching) when ON.
struct IOSAISearchToggleToolbarButton: View {
    let persona: AIPersona
    let isEnabled: Bool
    var isSearching: Bool = false
    var accessibilityIdentifier: String = "search-ai-toggle"
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private var hasPersonaAvatar: Bool {
        if persona.customAvatarData != nil { return true }
        if let raw = persona.avatarURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return true
        }
        return false
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                if hasPersonaAvatar {
                    IOSAIAvatar(persona: persona, size: 36)
                        .saturation(isEnabled ? 1.0 : 0.12)
                        .opacity(isEnabled ? 1.0 : 0.65)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isEnabled
                                        ? AnyShapeStyle(IOSAIToolbarButton.sparkleGradient.opacity(scheme == .dark ? 0.85 : 0.78))
                                        : AnyShapeStyle(scheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.08)),
                                    lineWidth: isEnabled ? 1.4 : 0.5
                                )
                        )
                        .overlay {
                            IOSAIAvatarAuraRing(size: 34, isActive: isEnabled && isSearching)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if isEnabled {
                                ZStack {
                                    Circle()
                                        .fill(IOSAIToolbarButton.sparkleGradient)
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 7.5, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                .frame(width: 12, height: 12)
                                .overlay(
                                    Circle().strokeBorder(
                                        scheme == .dark ? Color(dokiHex: "141418") : Color.white,
                                        lineWidth: 1.2
                                    )
                                )
                                .offset(x: -2, y: -2)
                            }
                        }
                } else {
                    if isEnabled {
                        Image(systemName: "sparkles")
                            .font(.system(size: 18.5, weight: .semibold))
                            .foregroundStyle(IOSAIToolbarButton.sparkleGradient)
                            .symbolEffect(.pulse, isActive: isSearching && !reduceMotion)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 18.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 44, height: 44)
            .overlay {
                if isEnabled && !hasPersonaAvatar {
                    Circle()
                        .inset(by: 1)
                        .strokeBorder(
                            IOSAIToolbarButton.sparkleGradient.opacity(scheme == .dark ? 0.55 : 0.48),
                            lineWidth: 1
                        )
                }
            }
            .contentShape(Circle())
            .modifier(
                IOSAIToolbarOrbGlass(
                    scheme: scheme,
                    reduceTransparency: reduceTransparency
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isEnabled ? "关闭 AI 搜索" : "开启 AI 搜索")
        .accessibilityValue(isEnabled ? "已开启" : "已关闭")
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

private struct IOSAIToolbarOrbGlass: ViewModifier {
    let scheme: ColorScheme
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if !reduceTransparency, #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            content
                .background(IOSPalette.surface(for: scheme).opacity(0.92), in: Circle())
                .overlay {
                    Circle().strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.75)
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.10), radius: 6, y: 2)
        }
    }
}

// MARK: - Unified Glass Panel

/// One shared container for every AI result panel: a single Liquid Glass plate
/// with no nested card outlines. Rows inside grow with Dynamic Type.
struct IOSAIPanel<Content: View>: View {
    private let cornerRadius: CGFloat
    private let content: () -> Content

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    init(cornerRadius: CGFloat = 24, @ViewBuilder content: @escaping () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            IOSAIChatStyle.assistantBubbleFill(scheme: scheme, reduceTransparency: reduceTransparency),
            in: shape
        )
        .overlay(
            shape.strokeBorder(
                IOSAIChatStyle.assistantBubbleBorder(scheme: scheme, reduceTransparency: reduceTransparency),
                lineWidth: 0.65
            )
        )
    }
}

/// Quiet section header for a result panel: no filled pills, only a caption,
/// an SF Symbol and an optional monospaced count.
struct IOSAIPanelHeader: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var iconTint: Color? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(iconTint ?? .secondary)

            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 8)

            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }
}

struct IOSAIPanelDivider: View {
    var leadingInset: CGFloat = 16

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Rectangle()
            .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
            .frame(height: 0.5)
            .padding(.leading, leadingInset)
    }
}

/// Frosted row-card tone shared by secondary AI sheets (history, persona contracts, model picker).
enum IOSAICardTone {
    static func row(scheme: ColorScheme, reduceTransparency: Bool) -> Color {
        if reduceTransparency { return IOSPalette.surface(for: scheme) }
        return scheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.60)
    }

    /// Full-bleed list row background that composites the active sakura highlight
    /// directly onto the `.insetGrouped` cell surface instead of nesting an inner
    /// rounded rectangle inside a rectangular cell background.
    @ViewBuilder
    static func rowBackground(
        isHighlighted: Bool,
        scheme: ColorScheme,
        reduceTransparency: Bool
    ) -> some View {
        ZStack {
            row(scheme: scheme, reduceTransparency: reduceTransparency)
            if isHighlighted {
                IOSPalette.accent.opacity(scheme == .dark ? 0.16 : 0.10)
            }
        }
    }
}

// MARK: - Empty State Greetings

/// Cozy greeting lines for the chat empty state. Character greetings
/// interpolate `{name}`; built-in greetings stay persona-agnostic.
enum IOSAIEmptyGreetings {
    static let builtInTemplates: [String] = [
        "今天想聊点什么？",
        "来聊聊最近在追的番吧",
        "想看点什么？我陪你聊聊",
        "新番老番，都可以聊",
        "今晚想看点什么？",
        "有什么想聊的番吗？",
        "今天也一起看番吧",
        "要不要聊聊今晚的更新？",
        "我来啦，今天想聊什么？",
        "挑一部想聊的番，我们开始吧"
    ]

    static let personaTemplates: [String] = [
        "我是{name}，随时陪你聊番",
        "{name}已就位，想聊点什么？",
        "{name}陪你聊番，今天想看什么？",
        "轮到{name}上场啦",
        "{name}在听，想聊哪部番？",
        "嗨，我是{name}，今天聊什么？",
        "{name}来啦，一起看番吧",
        "想聊新番还是老番？{name}都陪你",
        "今天想看哪部？{name}陪你",
        "我是{name}，今天也一起看番吧"
    ]

    static func variants(for persona: AIPersona) -> [String] {
        persona.isBuiltIn ? builtInTemplates : personaTemplates
    }

    static func random(for persona: AIPersona) -> String {
        let pool = variants(for: persona)
        let template = pool.randomElement() ?? "今天想聊点什么？"
        return template.replacingOccurrences(of: "{name}", with: persona.name)
    }
}
#endif
