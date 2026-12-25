import SwiftUI
import DokiCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

public enum DokiTheme {
    public static let posterFocusScale: CGFloat = 1.06
    public static let accent = Color(dokiHex: "FB7299")
    public static let pagePadding: CGFloat = 48
    public static let sectionSpacing: CGFloat = 40
    public static let cardRadius: CGFloat = 16
    public static let heroRadius: CGFloat = 24
    public static let contentMaxWidth: CGFloat = 1_360

    public static func pageBackground(for scheme: ColorScheme, pureBlack: Bool = false) -> Color {
        if scheme == .dark && pureBlack { return Color.black }
        #if os(tvOS)
        return scheme == .light
            ? Color(dokiHex: "F2F3F6")
            : Color(dokiHex: "0B0C10")
        #else
        return scheme == .light
            ? Color(dokiHex: "BFC4C7")
            : Color(dokiHex: "2C2C2E")
        #endif
    }

    public static func ratingColor(for scheme: ColorScheme) -> Color {
        scheme == .light
            ? Color(dokiHex: "D98200")
            : Color(dokiHex: "FFB340")
    }

    public static func adaptiveAccent(for scheme: ColorScheme) -> Color {
        scheme == .light
            ? Color(dokiHex: "D94170")
            : Color(dokiHex: "FB7299")
    }

    public static func controlSurface(for scheme: ColorScheme) -> Color {
        scheme == .light
            ? Color(red: 0.88, green: 0.90, blue: 0.92)
            : Color(red: 0.10, green: 0.12, blue: 0.15)
    }

    fileprivate static func parseHexRGB(_ hex: String) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        var value: UInt64 = 0
        var digits = 0
        for byte in hex.utf8 {
            let nibble: UInt64
            switch byte {
            case 48...57: nibble = UInt64(byte - 48)
            case 65...70: nibble = UInt64(byte - 55)
            case 97...102: nibble = UInt64(byte - 87)
            default: continue
            }
            if digits < 16 {
                value = (value << 4) | nibble
            }
            digits += 1
        }
        let red: UInt64
        let green: UInt64
        let blue: UInt64
        if digits == 3 {
            red = (value >> 8) * 17
            green = ((value >> 4) & 0xF) * 17
            blue = (value & 0xF) * 17
        } else {
            red = (value >> 16) & 0xFF
            green = (value >> 8) & 0xFF
            blue = value & 0xFF
        }
        return (CGFloat(red) / 255, CGFloat(green) / 255, CGFloat(blue) / 255)
    }

    public static func accent(hex: String) -> Color {
        let rgb = parseHexRGB(hex)
        let red = rgb.r
        let green = rgb.g
        let blue = rgb.b
        #if canImport(UIKit)
        return Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .light {
                return UIColor(
                    red: red * 0.66,
                    green: green * 0.66,
                    blue: blue * 0.66,
                    alpha: 1
                )
            }
            return UIColor(red: red, green: green, blue: blue, alpha: 1)
        })
        #elseif canImport(AppKit)
        return Color(nsColor: NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua {
                return NSColor(
                    srgbRed: red * 0.66,
                    green: green * 0.66,
                    blue: blue * 0.66,
                    alpha: 1
                )
            }
            return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        })
        #endif
    }

    public static let fallbackGradients: [[Color]] = [
        [Color(red: 0.13, green: 0.50, blue: 0.47), Color(red: 0.04, green: 0.09, blue: 0.12)],
        [Color(red: 0.55, green: 0.28, blue: 0.22), Color(red: 0.09, green: 0.06, blue: 0.08)],
        [Color(red: 0.19, green: 0.32, blue: 0.53), Color(red: 0.04, green: 0.07, blue: 0.13)],
        [Color(red: 0.54, green: 0.43, blue: 0.16), Color(red: 0.10, green: 0.08, blue: 0.04)]
    ]

    public static func fallbackGradient(for title: String) -> [Color] {
        let index = title.unicodeScalars.reduce(0) { $0 + Int($1.value) } % fallbackGradients.count
        return fallbackGradients[index]
    }
}

public extension Color {
    init(dokiHex hex: String) {
        let rgb = DokiTheme.parseHexRGB(hex)
        self.init(
            .sRGB,
            red: Double(rgb.r),
            green: Double(rgb.g),
            blue: Double(rgb.b),
            opacity: 1
        )
    }
}

public enum DokiType {
    #if os(tvOS)
    public static let pageTitle = Font.system(size: 58, weight: .bold, design: .default)
    /// Compact wall pages keep a single 44–48pt title line and a 20pt fact line.
    public static let compactPageTitle = Font.system(size: 46, weight: .bold, design: .default)
    public static let compactPageSubtitle = Font.system(size: 20, weight: .medium, design: .default)
    public static let sectionTitle = Font.system(size: 30, weight: .semibold, design: .default)
    public static let cardTitle = Font.system(size: 23, weight: .semibold, design: .default)
    public static let body = Font.system(size: 23, weight: .regular, design: .default)
    public static let caption = Font.system(size: 20, weight: .medium, design: .default)
    public static let micro = Font.system(size: 16, weight: .medium, design: .default)
    public static let hero = Font.system(size: 68, weight: .bold, design: .default)
    #else
    public static let pageTitle = Font.largeTitle.bold()
    public static let compactPageTitle = Font.title2.bold()
    public static let compactPageSubtitle = Font.subheadline.weight(.medium)
    public static let sectionTitle = Font.title3.weight(.semibold)
    public static let cardTitle = Font.headline
    public static let body = Font.body
    public static let caption = Font.caption.weight(.medium)
    public static let micro = Font.caption2.weight(.medium)
    public static let hero = Font.largeTitle.bold()
    #endif
}


public struct DokiBackground: View {
    @Environment(\.dokiSharedBackground) private var sharedBackground
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dokiPureBlackDark) private var pureBlackDark

    public init() {}

    public var body: some View {
        if !sharedBackground {
            DokiTheme.pageBackground(for: colorScheme, pureBlack: pureBlackDark).ignoresSafeArea()
        }
    }
}

private struct DokiPureBlackDarkKey: EnvironmentKey {
    static let defaultValue = false
}

private struct DokiVisualEffectsLevelKey: EnvironmentKey {
    static let defaultValue = DokiVisualEffectsLevel.standard
}

public struct DokiLoadingAnimationStyleKey: EnvironmentKey {
    public static let defaultValue: DokiLoadingAnimationStyle = .prism
}

public extension EnvironmentValues {
    @Entry var dokiSharedBackground: Bool = false
    @Entry var dokiCardFocused: Bool = false
    @Entry var dokiManagedFocus: Bool = false

    var dokiPureBlackDark: Bool {
        get { self[DokiPureBlackDarkKey.self] }
        set { self[DokiPureBlackDarkKey.self] = newValue }
    }

    var dokiVisualEffectsLevel: DokiVisualEffectsLevel {
        get { self[DokiVisualEffectsLevelKey.self] }
        set { self[DokiVisualEffectsLevelKey.self] = newValue }
    }

    var dokiLoadingAnimationStyle: DokiLoadingAnimationStyle {
        get { self[DokiLoadingAnimationStyleKey.self] }
        set { self[DokiLoadingAnimationStyleKey.self] = newValue }
    }

    var dokiReduceMotion: Bool {
        #if DEBUG
        accessibilityReduceMotion
            || dokiVisualEffectsLevel == .minimal
            || ProcessInfo.processInfo.arguments.contains("--demo-reduce-motion")
        #else
        accessibilityReduceMotion || dokiVisualEffectsLevel == .minimal
        #endif
    }
    var dokiReduceTransparency: Bool {
        #if DEBUG
        accessibilityReduceTransparency
            || dokiVisualEffectsLevel == .minimal
            || ProcessInfo.processInfo.arguments.contains("--demo-reduce-transparency")
        #else
        accessibilityReduceTransparency || dokiVisualEffectsLevel == .minimal
        #endif
    }
}
