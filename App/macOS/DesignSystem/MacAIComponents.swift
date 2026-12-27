#if os(macOS)
import SwiftUI
import AppKit
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

// MARK: - Unified macOS 26 Liquid Glass × Muse Minimalist AI Design Tokens

/// Clean, airy Apple-native desktop tokens inspired by Muse on macOS & Doki iOS:
/// - Serene near-white gallery canvas in Light mode (`#FAFAFC`) & calm dark cinema canvas in Dark mode
/// - Soft borderless matte assistant bubbles (`#F2F2F4` light / translucent slate dark)
/// - Floating pure-white pill composer with diffused ambient shadow over progressive edge-blur veils
/// - Restrained Doki sakura-iris accent reserved for AI signifiers, active search, and send CTA
enum MacAIStyle {
    static func canvas(for scheme: ColorScheme, pureBlack: Bool) -> Color {
        if scheme == .dark {
            return pureBlack ? .black : Color(red: 0.068, green: 0.071, blue: 0.084) // #111215
        }
        return Color(red: 0.988, green: 0.988, blue: 0.992) // #FCFCFD crisp Muse gallery white
    }

    static func assistantBubbleFill(for scheme: ColorScheme, reduceTransparency: Bool = false) -> Color {
        if scheme == .dark {
            return reduceTransparency
                ? Color(red: 0.135, green: 0.140, blue: 0.158)
                : Color.white.opacity(0.085)
        }
        return Color(red: 0.949, green: 0.949, blue: 0.957) // #F2F2F4 calm matte bubble
    }

    static func cardFill(
        for scheme: ColorScheme,
        hovering: Bool = false,
        reduceTransparency: Bool = false
    ) -> Color {
        if scheme == .dark {
            if reduceTransparency {
                return hovering
                    ? Color(red: 0.175, green: 0.182, blue: 0.205)
                    : Color(red: 0.128, green: 0.133, blue: 0.152)
            }
            return Color.white.opacity(hovering ? 0.115 : 0.072)
        }
        return hovering
            ? Color.white
            : Color(red: 0.955, green: 0.955, blue: 0.964) // soft matte at rest, lifts to pure white on hover
    }

    static func cardBorder(
        for scheme: ColorScheme,
        hovering: Bool = false,
        accented: Bool = false
    ) -> Color {
        if accented {
            return MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.55 : 0.45)
        }
        if scheme == .dark {
            return Color.white.opacity(hovering ? 0.20 : 0.08)
        }
        return Color.black.opacity(hovering ? 0.10 : 0.045)
    }

    static func cardShadow(for scheme: ColorScheme, hovering: Bool = false) -> Color {
        if scheme == .dark {
            return Color.black.opacity(hovering ? 0.34 : 0.14)
        }
        return Color(red: 0.06, green: 0.07, blue: 0.12).opacity(hovering ? 0.085 : 0.0)
    }

    static func floatingPillFill(for scheme: ColorScheme, reduceTransparency: Bool = false) -> Color {
        if scheme == .dark {
            return reduceTransparency
                ? Color(red: 0.155, green: 0.160, blue: 0.180)
                : Color(red: 0.145, green: 0.150, blue: 0.170).opacity(0.92)
        }
        return reduceTransparency ? Color.white : Color.white.opacity(0.96)
    }

    static func floatingPillBorder(for scheme: ColorScheme, focused: Bool = false) -> Color {
        if focused {
            return MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.55 : 0.40)
        }
        return scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.065)
    }

    static func floatingPillShadow(for scheme: ColorScheme, focused: Bool = false) -> Color {
        if scheme == .dark {
            return Color.black.opacity(focused ? 0.48 : 0.36)
        }
        return Color(red: 0.04, green: 0.05, blue: 0.09).opacity(focused ? 0.11 : 0.075)
    }

    static func composerFill(for scheme: ColorScheme, reduceTransparency: Bool = false) -> Color {
        floatingPillFill(for: scheme, reduceTransparency: reduceTransparency)
    }

    static func composerBorder(for scheme: ColorScheme, focused: Bool) -> Color {
        floatingPillBorder(for: scheme, focused: focused)
    }

    static func composerShadow(for scheme: ColorScheme, focused: Bool) -> Color {
        floatingPillShadow(for: scheme, focused: focused)
    }

    static func hoverControlFill(for scheme: ColorScheme, active: Bool = false) -> Color {
        if active {
            return MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.22 : 0.12)
        }
        return Color.primary.opacity(scheme == .dark ? 0.10 : 0.065)
    }

    static func inactiveSendFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
    }

    static func inactiveSendForeground(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.32) : Color.black.opacity(0.28)
    }
}

// MARK: - Serene Gallery Canvas & Progressive Edge-Blur Veils

/// Calm, distraction-free gallery backdrop mirroring Muse on macOS: crisp near-white
/// canvas in Light mode and deep calm charcoal in Dark mode with a whisper of ambient light.
struct MacAIStageBackdrop: View {
    let scheme: ColorScheme
    let pureBlack: Bool
    let reduceTransparency: Bool
    var isCompact: Bool = false

    var body: some View {
        if reduceTransparency || (scheme == .dark && pureBlack) {
            MacAIStyle.canvas(for: scheme, pureBlack: pureBlack)
                .ignoresSafeArea()
        } else {
            ZStack {
                MacAIStyle.canvas(for: scheme, pureBlack: false)

                RadialGradient(
                    colors: [
                        MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.07 : 0.032),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.02),
                    startRadius: 10,
                    endRadius: isCompact ? 240 : 440
                )
            }
            .ignoresSafeArea()
        }
    }
}

/// Progressive top/bottom feathering veil so scrolled messages gently fade beneath the
/// floating center persona badge and floating bottom pill composer with zero live
/// offscreen Metal blur overhead during drawer slide animations.
struct MacAIEdgeBlurVeil: View {
    enum Edge { case top, bottom }

    let edge: Edge
    let scheme: ColorScheme
    let pureBlack: Bool
    let reduceTransparency: Bool

    var body: some View {
        let base = MacAIStyle.canvas(for: scheme, pureBlack: pureBlack)
        let startPoint: UnitPoint = edge == .top ? .top : .bottom
        let endPoint: UnitPoint = edge == .top ? .bottom : .top

        LinearGradient(
            stops: [
                .init(color: base, location: 0.0),
                .init(color: base.opacity(0.94), location: 0.44),
                .init(color: base.opacity(0.45), location: 0.76),
                .init(color: base.opacity(0.0), location: 1.0)
            ],
            startPoint: startPoint,
            endPoint: endPoint
        )
        .allowsHitTesting(false)
    }
}

// MARK: - Muse-Style Floating Center Avatar + Name Pill Badge

/// Floating center persona orb with overlapping white frosted name pill (`小夏` / `平沢唯` style),
/// matching both Muse macOS and `IOSAIChatView`. Clicking opens the unified persona/model/thinking menu.
struct MacAIMuseAvatarMenu<MenuContent: View>: View {
    let persona: AIPersona
    let teaPartner: AIPersona?
    let isStreaming: Bool
    let isCompact: Bool
    let showsWarningDot: Bool
    var accessibilityIdentifier: String = "mac-ai-persona-menu"
    @ViewBuilder let menuContent: () -> MenuContent

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var avatarSize: CGFloat {
        isCompact ? 42 : 52
    }

    private var badgeTitle: String {
        if let teaPartner {
            let combined = "\(persona.name) · \(teaPartner.name)"
            return combined.count > 12 ? String(combined.prefix(11)) + "…" : combined
        }
        return persona.name
    }

    var body: some View {
        Menu {
            menuContent()
        } label: {
            VStack(spacing: isCompact ? -7 : -9) {
                ZStack {
                    if let teaPartner {
                        SharedAIAvatar(persona: teaPartner, size: avatarSize * 0.62)
                            .overlay {
                                Circle().strokeBorder(
                                    scheme == .dark ? Color.white.opacity(0.22) : Color.white.opacity(0.95),
                                    lineWidth: 1.5
                                )
                            }
                            .shadow(color: .black.opacity(scheme == .dark ? 0.30 : 0.10), radius: 5, y: 2)
                            .offset(x: avatarSize * 0.44, y: 2)
                    }

                    SharedAIAvatarAuraRing(size: avatarSize, isActive: isStreaming)

                    SharedAIAvatar(persona: persona, size: avatarSize)
                        .overlay {
                            Circle().strokeBorder(
                                scheme == .dark ? Color.white.opacity(0.20) : Color.white.opacity(0.96),
                                lineWidth: isCompact ? 1.5 : 2
                            )
                        }
                        .shadow(
                            color: Color.black.opacity(scheme == .dark ? 0.34 : 0.11),
                            radius: hovering ? 10 : 7,
                            y: hovering ? 3 : 2
                        )
                }

                HStack(spacing: 3.5) {
                    if showsWarningDot {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 5.5, height: 5.5)
                    }
                    Text(badgeTitle)
                        .font(.system(size: isCompact ? 11.5 : 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if hovering {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary)
                            .transition(.opacity.combined(with: .scale(scale: 0.7)))
                    }
                }
                .padding(.horizontal, isCompact ? 10 : 12)
                .padding(.vertical, isCompact ? 3.5 : 4.5)
                .background(
                    MacAIStyle.floatingPillFill(for: scheme, reduceTransparency: reduceTransparency),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(
                        MacAIStyle.floatingPillBorder(for: scheme, focused: false),
                        lineWidth: 0.65
                    )
                }
                .shadow(
                    color: MacAIStyle.floatingPillShadow(for: scheme),
                    radius: hovering ? 9 : 6,
                    y: 2
                )
                .fixedSize(horizontal: true, vertical: false)
            }
            .scaleEffect(hovering && !reduceMotion ? 1.025 : 1.0)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
        .help("\(persona.name) · 点击切换看板娘、茶话会与模型")
        .accessibilityLabel("\(persona.name)，切换看板娘与模型")
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// Floating pure-white/dark glass pill container matching Muse macOS top-right action pills.
struct MacAIFloatingGlassPill<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 2) {
            content()
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(
            MacAIStyle.floatingPillFill(for: scheme, reduceTransparency: reduceTransparency),
            in: Capsule()
        )
        .overlay {
            Capsule().strokeBorder(
                MacAIStyle.floatingPillBorder(for: scheme),
                lineWidth: 0.65
            )
        }
        .shadow(color: MacAIStyle.floatingPillShadow(for: scheme), radius: 8, y: 2)
    }
}

private struct MacInColumnGlassActionBarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    fileprivate var macInColumnGlassActionBar: Bool {
        get { self[MacInColumnGlassActionBarKey.self] }
        set { self[MacInColumnGlassActionBarKey.self] = newValue }
    }
}

/// Native macOS 26 Liquid Glass in-column action capsule used by detail/studio/broadcast
/// views when the trailing AI inspector is open, keeping page action buttons cleanly at
/// the top-right of the LEFT content column instead of overlapping the right AI drawer.
struct MacInColumnGlassActionBar<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        let inner = HStack(spacing: 10) {
            content()
        }
        .environment(\.macInColumnGlassActionBar, true)
        .labelStyle(.iconOnly)
        .menuStyle(.borderlessButton)
        .buttonStyle(.plain)
        .tint(.primary)
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .fixedSize()

        Group {
            if !reduceTransparency, #available(macOS 26.0, *) {
                inner.glassEffect(.regular.interactive(), in: Capsule())
            } else {
                inner
                    .background(
                        MacAIStyle.floatingPillFill(for: scheme, reduceTransparency: true),
                        in: Capsule()
                    )
                    .overlay {
                        Capsule().strokeBorder(
                            MacAIStyle.floatingPillBorder(for: scheme),
                            lineWidth: 0.7
                        )
                    }
                    .shadow(color: MacAIStyle.floatingPillShadow(for: scheme), radius: 8, y: 2)
            }
        }
    }
}

// MARK: - Native macOS 26 Liquid Glass Toolbar Buttons (Zero Double-Capsule)

private struct MacAIToolbarOrbGlass: ViewModifier {
    let scheme: ColorScheme
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if !reduceTransparency, #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            content
                .background(
                    MacAIStyle.floatingPillFill(for: scheme, reduceTransparency: true),
                    in: Circle()
                )
                .overlay {
                    Circle().strokeBorder(
                        MacAIStyle.floatingPillBorder(for: scheme),
                        lineWidth: 0.75
                    )
                }
        }
    }
}

/// Unified standalone toolbar entry for "问看板娘" across Subject Detail, Studio
/// Profile, and Broadcast Calendar.
///
/// Mirrors `IOSAIToolbarButton` (~83% avatar-to-orb fill ratio): when hosted in
/// its own `ToolbarItem` with `.sharedBackgroundVisibility(.hidden)`, renders a
/// `30pt` circular persona portrait inside a `36×36pt` native macOS 26 Liquid
/// Glass orb (3pt bezel), matching native macOS 26 toolbar control height.
/// Automatically switches to a compact `24pt` portrait when embedded inside the
/// `32pt` `MacInColumnGlassActionBar`.
struct MacAIToolbarButton: View {
    let persona: AIPersona
    var isStreaming: Bool = false
    var helpText: String = "向看板娘提问 (⌘J)"
    var accessibilityIdentifier: String
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.macInColumnGlassActionBar) private var inCompactBar

    private var hasPersonaAvatar: Bool {
        if persona.customAvatarData != nil { return true }
        if let raw = persona.avatarURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return true
        }
        return false
    }

    var body: some View {
        Button(action: action) {
            if inCompactBar {
                compactLabel
            } else {
                standaloneOrbLabel
            }
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel("问看板娘（\(persona.name)）")
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    @ViewBuilder
    private var standaloneOrbLabel: some View {
        ZStack {
            if hasPersonaAvatar {
                SharedAIAvatar(persona: persona, size: 30)
                    .overlay {
                        Circle().strokeBorder(
                            isStreaming
                                ? AnyShapeStyle(SharedAITheme.sparkleGradient)
                                : AnyShapeStyle(scheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.08)),
                            lineWidth: isStreaming ? 1.35 : 0.55
                        )
                    }
                    .overlay {
                        if isStreaming {
                            SharedAIAvatarAuraRing(size: 28, isActive: true)
                        }
                    }
            } else {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(SharedAITheme.sparkleGradient)
                    .symbolEffect(.pulse, isActive: isStreaming && !reduceMotion)
            }
        }
        .frame(width: 36, height: 36)
        .contentShape(Circle())
        .modifier(
            MacAIToolbarOrbGlass(
                scheme: scheme,
                reduceTransparency: reduceTransparency
            )
        )
    }

    @ViewBuilder
    private var compactLabel: some View {
        if hasPersonaAvatar {
            ZStack {
                SharedAIAvatar(persona: persona, size: 24)
                    .overlay {
                        Circle().strokeBorder(
                            isStreaming
                                ? AnyShapeStyle(SharedAITheme.sparkleGradient)
                                : AnyShapeStyle(scheme == .dark ? Color.white.opacity(0.24) : Color.black.opacity(0.10)),
                            lineWidth: isStreaming ? 1.25 : 0.65
                        )
                    }
                if isStreaming {
                    SharedAIAvatarAuraRing(size: 22, isActive: true)
                }
            }
            .frame(width: 26, height: 26)
            .contentShape(Circle())
        } else {
            Image(systemName: "sparkles")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(SharedAITheme.sparkleGradient)
                .symbolEffect(.pulse, isActive: isStreaming && !reduceMotion)
                .frame(width: 24, height: 24)
        }
    }
}

/// Standalone `36×36` Liquid Glass AI search toggle orb for `MacSearchView`.
///
/// Mirrors `IOSAISearchToggleToolbarButton` 1:1 (scaled from iOS `44/36` to
/// macOS 26 native toolbar `36/30`, 83% portrait fill): always hosted in its
/// own `ToolbarItem` with `.sharedBackgroundVisibility(.hidden)`, showing a
/// muted low-saturation standby portrait when OFF and a full-color portrait
/// with sakura-iris rim + bottom-trailing sparkle badge (and aura ring while
/// searching) when ON, or a `16pt` sparkle mark when no avatar is set.
struct MacAISearchToggleToolbarButton: View {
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
                    SharedAIAvatar(persona: persona, size: 30)
                        .saturation(isEnabled ? 1.0 : 0.12)
                        .opacity(isEnabled ? 1.0 : 0.65)
                        .overlay {
                            Circle().strokeBorder(
                                isEnabled
                                    ? AnyShapeStyle(SharedAITheme.sparkleGradient)
                                    : AnyShapeStyle(scheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.08)),
                                lineWidth: isEnabled ? 1.4 : 0.55
                            )
                        }
                        .overlay {
                            if isEnabled && isSearching {
                                SharedAIAvatarAuraRing(size: 28, isActive: true)
                            }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if isEnabled {
                                ZStack {
                                    Circle()
                                        .fill(SharedAITheme.sparkleGradient)
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 6.5, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                .frame(width: 11, height: 11)
                                .overlay {
                                    Circle().strokeBorder(
                                        scheme == .dark ? Color(dokiHex: "1C1C22") : Color.white,
                                        lineWidth: 1.15
                                    )
                                }
                                .offset(x: -1, y: -1)
                            }
                        }
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 16, weight: isEnabled ? .semibold : .medium))
                        .foregroundStyle(isEnabled ? AnyShapeStyle(SharedAITheme.sparkleGradient) : AnyShapeStyle(.secondary))
                        .symbolEffect(.pulse, isActive: isEnabled && isSearching && !reduceMotion)
                }
            }
            .frame(width: 36, height: 36)
            .overlay {
                if isEnabled && !hasPersonaAvatar {
                    Circle()
                        .inset(by: 1)
                        .strokeBorder(
                            SharedAITheme.sparkleGradient.opacity(scheme == .dark ? 0.55 : 0.48),
                            lineWidth: 1
                        )
                }
            }
            .contentShape(Circle())
            .modifier(
                MacAIToolbarOrbGlass(
                    scheme: scheme,
                    reduceTransparency: reduceTransparency
                )
            )
        }
        .buttonStyle(.plain)
        .help(isEnabled ? "关闭 AI 聚合搜索" : "开启 AI 聚合搜索（按圣地、歌曲、梗、声优中文名或厂牌简称联想）")
        .accessibilityLabel(isEnabled ? "关闭 AI 搜索" : "开启 AI 搜索")
        .accessibilityValue(isEnabled ? "已开启" : "已关闭")
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

// MARK: - Refined Hoverable Desktop Controls

/// Crisp circular desktop icon button with restrained hover fill & press response.
struct MacAIHoverCircleButton: View {
    let systemImage: String
    var iconSize: CGFloat = 12
    var iconWeight: Font.Weight = .semibold
    var diameter: CGFloat = 26
    var isActive: Bool = false
    var foreground: Color? = nil
    let helpText: String
    var accessibilityIdentifier: String? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: iconWeight))
                .foregroundStyle(resolvedForeground)
                .frame(width: diameter, height: diameter)
                .background(
                    (hovering || isActive)
                        ? MacAIStyle.hoverControlFill(for: scheme, active: isActive)
                        : Color.clear,
                    in: Circle()
                )
                .contentShape(Circle())
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.92, pressedOpacity: 0.90))
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
        .help(helpText)
        .modifier(MacOptionalAccessibilityID(id: accessibilityIdentifier))
    }

    private var resolvedForeground: Color {
        if let foreground { return foreground }
        if isActive { return MacDesignTokens.accent(for: scheme) }
        return hovering ? .primary : .secondary
    }
}

/// Hover-aware desktop circular menu button (e.g. drawer overflow menu or composer `+` menu).
struct MacAIHoverCircleMenu<MenuContent: View>: View {
    let systemImage: String
    var iconSize: CGFloat = 13.5
    var iconWeight: Font.Weight = .medium
    var diameter: CGFloat = 26
    var isActive: Bool = false
    let helpText: String
    var accessibilityIdentifier: String? = nil
    @ViewBuilder let menuContent: () -> MenuContent

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Menu {
            menuContent()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: iconWeight))
                .foregroundStyle(isActive ? MacDesignTokens.accent(for: scheme) : (hovering ? .primary : .secondary))
                .frame(width: diameter, height: diameter)
                .background(
                    (hovering || isActive)
                        ? MacAIStyle.hoverControlFill(for: scheme, active: isActive)
                        : Color.clear,
                    in: Circle()
                )
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
        .help(helpText)
        .modifier(MacOptionalAccessibilityID(id: accessibilityIdentifier))
    }
}

/// Compact pill toggle used inside composer/utility controls.
struct MacAIComposerPillToggle: View {
    let icon: String
    let title: String
    let isOn: Bool
    let helpText: String
    var accessibilityIdentifier: String? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isOn ? MacDesignTokens.accent(for: scheme) : (hovering ? .primary : .secondary))
                Text(title)
                    .font(.caption.weight(isOn ? .semibold : .medium))
                    .foregroundStyle(isOn ? MacDesignTokens.accent(for: scheme) : (hovering ? .primary : .secondary))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                isOn
                    ? MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.18 : 0.11)
                    : (hovering ? MacAIStyle.hoverControlFill(for: scheme) : Color.clear),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    isOn
                        ? MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.36 : 0.28)
                        : Color.primary.opacity(hovering ? 0.12 : 0.08),
                    lineWidth: 0.7
                )
            }
            .contentShape(Capsule())
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96, pressedOpacity: 0.92))
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
        .help(helpText)
        .modifier(MacOptionalAccessibilityID(id: accessibilityIdentifier))
    }
}

// MARK: - Starter Prompt Card (Main Stage 2×2 & Compact Drawer Stack)

struct MacAIStarterPromptItem: Identifiable {
    let id: String
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String?
    let prompt: String
}

/// Serene Muse-style matte-to-elevated prompt card with soft semantic icon badge,
/// crisp hover elevation, and trailing arrow micro-motion.
struct MacAIStarterPromptCard: View {
    let item: MacAIStarterPromptItem
    let isCompact: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let radius: CGFloat = isCompact ? 14 : 16
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        Button(action: action) {
            HStack(alignment: isCompact ? .top : .center, spacing: isCompact ? 10 : 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: isCompact ? 8.5 : 10, style: .continuous)
                        .fill(item.tint.opacity(scheme == .dark ? (hovering ? 0.24 : 0.16) : (hovering ? 0.15 : 0.10)))
                    Image(systemName: item.icon)
                        .font(.system(size: isCompact ? 12.5 : 14, weight: .semibold))
                        .foregroundStyle(item.tint)
                }
                .frame(width: isCompact ? 28 : 34, height: isCompact ? 28 : 34)
                .padding(.top, isCompact ? 1 : 0)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(item.title)
                        .font(isCompact ? .callout.weight(.medium) : .callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(isCompact ? 2 : 1)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(hovering ? item.tint : Color.secondary.opacity(0.45))
                    .offset(
                        x: hovering && !reduceMotion ? 1.5 : 0,
                        y: hovering && !reduceMotion ? -1.5 : 0
                    )
                    .padding(.top, isCompact ? 4 : 0)
            }
            .padding(.horizontal, isCompact ? 12 : 14)
            .padding(.vertical, isCompact ? 11 : 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                MacAIStyle.cardFill(for: scheme, hovering: hovering, reduceTransparency: reduceTransparency),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    MacAIStyle.cardBorder(for: scheme, hovering: hovering),
                    lineWidth: hovering ? 0.85 : 0.55
                )
            }
            .shadow(
                color: MacAIStyle.cardShadow(for: scheme, hovering: hovering),
                radius: hovering ? 10 : 0,
                y: hovering ? 4 : 0
            )
            .offset(y: hovering && !reduceMotion ? -1 : 0)
            .contentShape(shape)
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.985, pressedOpacity: 0.95))
        .macDebouncedHover(delayMilliseconds: 30, animation: MacMotion.micro, isHovering: $hovering)
    }
}

private struct MacOptionalAccessibilityID: ViewModifier {
    let id: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let id {
            content.accessibilityIdentifier(id)
        } else {
            content
        }
    }
}
#endif
