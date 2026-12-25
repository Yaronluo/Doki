import SwiftUI
import UIKit
import DokiCore
import DokiUI

/// Unified Apple TV design tokens ("Living-Room Cinema × Native Craft"):
/// - Deep cinema dark canvas (`#0B0C10`, OLED `#000000`) & crisp Apple gallery light canvas (`#F2F3F6`)
/// - Maximum-contrast focus pills (pure white on dark, `#1D1D1F` near-black on light)
/// - Restrained Doki sakura (`#FB7299` / `#D94170`) for progress, live/today pulse, active tags & rank highlights
/// - Unified Bangumi gold (`#FFB340` / `#D98200`) for all rating stars across the entire TV app
enum TVDesignTokens {
    // MARK: - Canvas & Layered Surfaces

    static func canvas(for scheme: ColorScheme, pureBlack: Bool = false) -> Color {
        if scheme == .dark {
            return pureBlack ? .black : Color(dokiHex: "0B0C10")
        }
        return Color(dokiHex: "F2F3F6")
    }

    static func surface1(for scheme: ColorScheme, reduceTransparency: Bool = false) -> Color {
        if scheme == .dark {
            return reduceTransparency
                ? Color(dokiHex: "171920")
                : Color.white.opacity(0.068)
        }
        return reduceTransparency ? .white : Color.white.opacity(0.88)
    }

    static func surface2(for scheme: ColorScheme, reduceTransparency: Bool = false) -> Color {
        if scheme == .dark {
            return reduceTransparency
                ? Color(dokiHex: "222530")
                : Color.white.opacity(0.125)
        }
        return reduceTransparency
            ? Color(dokiHex: "E6E8EE")
            : Color.black.opacity(0.06)
    }

    static func hairline(for scheme: ColorScheme, focused: Bool = false) -> Color {
        if focused {
            return focusRing(for: scheme)
        }
        return scheme == .dark
            ? Color.white.opacity(0.11)
            : Color.black.opacity(0.085)
    }

    /// Subtle top-lit specular border gradient for cards, tiles, and glass panels.
    static func specularRim(for scheme: ColorScheme) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [Color.white.opacity(0.22), Color.white.opacity(0.06), Color.white.opacity(0.03)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [Color.white.opacity(0.95), Color.black.opacity(0.07), Color.black.opacity(0.11)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    // MARK: - Focus & Selection Contrast

    static func focusRing(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : Color(dokiHex: "1D1D1F")
    }

    /// High-contrast focus fill for pills, rows, and date plates on standard pages.
    static func focusFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : Color(dokiHex: "1D1D1F")
    }

    static func focusText(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(dokiHex: "0B0C10") : .white
    }

    /// Resting selected (unfocused) fill for filter pills / category chips / active days.
    static func selectedFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.18) : Color(dokiHex: "1D1D1F").opacity(0.88)
    }

    static func selectedText(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : .white
    }

    static func focusShadow(for scheme: ColorScheme, focused: Bool) -> Color {
        if !focused {
            return scheme == .dark ? .black.opacity(0.22) : Color(dokiHex: "0F1420").opacity(0.07)
        }
        return scheme == .dark ? .black.opacity(0.55) : Color(dokiHex: "0F1420").opacity(0.24)
    }

    // MARK: - Semantic Accents (Restrained)

    static func accent(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(dokiHex: "FB7299") : Color(dokiHex: "D94170")
    }

    static func rating(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(dokiHex: "FFB340") : Color(dokiHex: "D98200")
    }

    static func live(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(dokiHex: "30D158") : Color(dokiHex: "1FA347")
    }

    /// UIKit-backed dynamic focus ring for `DokiPosterTile` (adapts automatically to Light/Dark).
    static let adaptivePosterFocusRing = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .light
            ? UIColor(red: 0.114, green: 0.114, blue: 0.122, alpha: 0.92)
            : UIColor.white
    })

    // MARK: - Typography Helpers

    static func measurePillWidth(
        title: String,
        fontSize: CGFloat = 21,
        weight: UIFont.Weight = .semibold,
        hasSymbol: Bool = false,
        extraPadding: CGFloat = 52,
        minWidth: CGFloat = 128,
        maxWidth: CGFloat = 340
    ) -> CGFloat {
        let font = UIFont.systemFont(ofSize: fontSize, weight: weight)
        let textWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        let symbolWidth: CGFloat = hasSymbol ? 28 : 0
        return min(maxWidth, max(minWidth, textWidth + symbolWidth + extraPadding))
    }
}

// MARK: - Ambient Header Wash (Secondary Pages)

/// Soft top-edge radial color glow that adds editorial depth to secondary browse
/// pages (Tag Browse, Studios, Rankings, Collections, Credits) without tinting
/// the whole canvas or washing out posters.
struct TVAmbientHeaderBackdrop: View {
    let tint: Color
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        if !reduceTransparency {
            ZStack(alignment: .top) {
                RadialGradient(
                    colors: [
                        tint.opacity(scheme == .dark ? 0.24 : 0.13),
                        tint.opacity(scheme == .dark ? 0.08 : 0.03),
                        .clear
                    ],
                    center: UnitPoint(x: 0.24, y: 0.0),
                    startRadius: 20,
                    endRadius: 680
                )
                .frame(height: 560)
                .frame(maxWidth: .infinity)

                LinearGradient(
                    colors: [
                        tint.opacity(scheme == .dark ? 0.09 : 0.05),
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 300)
                .frame(maxWidth: .infinity)
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: 0.58),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Unified Glass & Surface Pills

/// Unified filter / action capsule used across browse pages, toolbars, and empty states.
struct TVSurfacePill: View {
    let title: String
    var symbol: String? = nil
    var badgeDot: Bool = false
    var selected: Bool = false
    var focused: Bool = false
    var compact: Bool = false
    var fillsWidth: Bool = true
    var onDarkMedia: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var effectiveScheme: ColorScheme { onDarkMedia ? .dark : scheme }

    private var labelColor: Color {
        if focused { return TVDesignTokens.focusText(for: effectiveScheme) }
        if selected { return TVDesignTokens.selectedText(for: effectiveScheme) }
        return effectiveScheme == .dark ? Color.white.opacity(0.90) : Color(dokiHex: "1D1D1F").opacity(0.88)
    }

    private var pillHeight: CGFloat { compact ? 48 : 54 }
    private var fontSize: CGFloat { compact ? 20 : 21 }
    private var symbolSize: CGFloat { compact ? 16 : 18 }

    var body: some View {
        HStack(spacing: compact ? 8 : 10) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: symbolSize, weight: .semibold))
            }
            Text(title)
                .font(.system(size: fontSize, weight: .semibold))
                .lineLimit(1)
            if badgeDot {
                Circle()
                    .fill(focused ? TVDesignTokens.accent(for: effectiveScheme) : TVDesignTokens.accent(for: effectiveScheme))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(labelColor)
        .padding(.horizontal, compact ? 20 : 24)
        .frame(maxWidth: fillsWidth ? .infinity : nil)
        .frame(height: pillHeight)
        .background { backgroundLayer }
        .overlay { borderLayer }
        .shadow(
            color: TVDesignTokens.focusShadow(for: effectiveScheme, focused: focused),
            radius: focused ? 18 : 6,
            y: focused ? 7 : 2
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: focused)
        .contentShape(Capsule())
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        if focused {
            Capsule().fill(TVDesignTokens.focusFill(for: effectiveScheme))
        } else if selected {
            Capsule().fill(TVDesignTokens.selectedFill(for: effectiveScheme))
        } else if onDarkMedia && !reduceTransparency {
            Capsule().fill(.ultraThinMaterial)
            Capsule().fill(Color.black.opacity(0.28))
        } else {
            Capsule().fill(TVDesignTokens.surface1(for: effectiveScheme, reduceTransparency: reduceTransparency))
        }
    }

    @ViewBuilder
    private var borderLayer: some View {
        if focused {
            Capsule().strokeBorder(Color.clear, lineWidth: 0)
        } else if selected {
            Capsule().strokeBorder(
                effectiveScheme == .dark ? Color.white.opacity(0.24) : Color.clear,
                lineWidth: 1
            )
        } else {
            Capsule().strokeBorder(TVDesignTokens.specularRim(for: effectiveScheme), lineWidth: 1)
        }
    }
}

/// Editorial rank badge used in TOP 10 and Ranking destination grids.
struct TVRankBadgePill: View {
    let rank: Int

    private var fill: LinearGradient {
        switch rank {
        case 1:
            return LinearGradient(colors: [Color(dokiHex: "FFD56B"), Color(dokiHex: "D48B14")], startPoint: .topLeading, endPoint: .bottomTrailing)
        case 2:
            return LinearGradient(colors: [Color(dokiHex: "E8ECF2"), Color(dokiHex: "8F99A8")], startPoint: .topLeading, endPoint: .bottomTrailing)
        case 3:
            return LinearGradient(colors: [Color(dokiHex: "F0B482"), Color(dokiHex: "A65C2A")], startPoint: .topLeading, endPoint: .bottomTrailing)
        default:
            return LinearGradient(colors: [Color.black.opacity(0.76), Color.black.opacity(0.64)], startPoint: .top, endPoint: .bottom)
        }
    }

    var body: some View {
        Text("#\(rank)")
            .font(.system(size: 16, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(rank <= 3 ? Color(dokiHex: "141210") : .white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(rank <= 3 ? 0.55 : 0.18), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }
}
