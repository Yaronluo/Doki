import SwiftUI
import DokiCore

public struct DokiSectionHeader<Trailing: View>: View {
    public let title: String
    public let subtitle: String?
    private let trailing: Trailing

    public init(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(DokiType.sectionTitle)
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(DokiType.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 24)
            trailing
        }
        .padding(.horizontal, DokiTheme.pagePadding)
    }
}

public extension DokiSectionHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

public struct DokiBadge: View {
    public enum Tone: Sendable {
        case accent
        case available
        case scheduled
        case warning
        case neutral
        case demo
    }

    public let text: String
    public let tone: Tone
    public var symbol: String?
    @Environment(\.colorScheme) private var colorScheme

    public init(_ text: String, tone: Tone = .neutral, symbol: String? = nil) {
        self.text = text
        self.tone = tone
        self.symbol = symbol
    }

    public var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .bold))
            }
            Text(text)
                .font(DokiType.micro)
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(background, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(border, lineWidth: 1)
        )
    }

    private var isLight: Bool { colorScheme == .light }

    private var foreground: Color {
        if isLight { return .white }
        return switch tone {
        case .accent: DokiTheme.accent
        case .available: Color(red: 0.54, green: 0.93, blue: 0.72)
        case .scheduled: Color(red: 0.98, green: 0.82, blue: 0.48)
        case .warning: Color(red: 1.0, green: 0.66, blue: 0.58)
        case .neutral: Color.secondary
        case .demo: Color(red: 0.75, green: 0.82, blue: 1.0)
        }
    }

    private var background: Color {
        if isLight {
            switch tone {
            case .accent: return DokiTheme.accent
            case .available: return Color(red: 0.05, green: 0.38, blue: 0.23)
            case .scheduled: return Color(red: 0.48, green: 0.31, blue: 0.05)
            case .warning: return Color(red: 0.55, green: 0.16, blue: 0.12)
            case .neutral: return Color.black.opacity(0.66)
            case .demo: return Color(red: 0.12, green: 0.27, blue: 0.52)
            }
        }
        return switch tone {
        case .accent: DokiTheme.accent.opacity(0.16)
        case .available: Color(red: 0.22, green: 0.62, blue: 0.44).opacity(0.22)
        case .scheduled: Color(red: 0.55, green: 0.43, blue: 0.16).opacity(0.22)
        case .warning: Color(red: 0.55, green: 0.23, blue: 0.20).opacity(0.25)
        case .neutral: Color.primary.opacity(0.08)
        case .demo: Color(red: 0.20, green: 0.31, blue: 0.55).opacity(0.28)
        }
    }

    private var border: Color {
        if isLight {
            return Color.white.opacity(0.16)
        }
        return switch tone {
        case .accent: DokiTheme.accent.opacity(0.35)
        case .available: Color(red: 0.54, green: 0.93, blue: 0.72).opacity(0.35)
        case .scheduled: Color(red: 0.98, green: 0.82, blue: 0.48).opacity(0.32)
        case .warning: Color(red: 1.0, green: 0.66, blue: 0.58).opacity(0.35)
        case .neutral: Color.primary.opacity(0.12)
        case .demo: Color(red: 0.75, green: 0.82, blue: 1.0).opacity(0.25)
        }
    }
}

/// Full-bleed progress line pinned to a card's bottom edge. Unlike
/// `DokiProgressBar` it never invents a minimum fill at 0%; the caller hides it
/// when the media duration is unknown.
public struct DokiEdgeProgressBar: View {
    public let fraction: Double
    public var tint: Color
    public var height: CGFloat

    public init(fraction: Double, tint: Color = DokiTheme.accent, height: CGFloat = 3) {
        self.fraction = fraction
        self.tint = tint
        self.height = height
    }

    public var body: some View {
        let clamped = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        ZStack(alignment: .leading) {
            Rectangle().fill(Color.black.opacity(0.35))
            Rectangle().fill(Color.white.opacity(0.22))
            if clamped > 0 {
                Rectangle()
                    .fill(tint)
                    .scaleEffect(x: max(0.01, clamped), y: 1, anchor: .leading)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

public struct DokiProgressBar: View {
    public let fraction: Double
    public var tint: Color
    public var height: CGFloat

    public init(fraction: Double, tint: Color = DokiTheme.accent, height: CGFloat = 5) {
        self.fraction = fraction
        self.tint = tint
        self.height = height
    }

    public var body: some View {
        let clamped = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        Capsule()
            .fill(Color.white.opacity(0.18))
            .overlay(alignment: .leading) {
                if clamped > 0 {
                    Rectangle()
                        .fill(tint)
                        .scaleEffect(x: max(0.015, clamped), y: 1, anchor: .leading)
                }
            }
            .clipShape(Capsule())
            .frame(height: height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("观看进度"))
            .accessibilityValue(Text("\(Int(clamped * 100))%"))
    }
}

public struct DokiEmptyState: View {
    public let title: String
    public let message: String
    public var symbol: String

    public init(title: String, message: String, symbol: String = "rectangle.stack") {
        self.title = title
        self.message = message
        self.symbol = symbol
    }

    public var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbol)
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(DokiTheme.accent.opacity(0.82))
            Text(title)
                .font(DokiType.sectionTitle)
                .foregroundStyle(.primary)
            Text(message)
                .font(DokiType.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 720)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 54)
        .accessibilityElement(children: .combine)
    }
}

/// Quiet editorial callout for TMDB promotional taglines shown above the
/// synopsis when available. Renders nothing when `tagline` is absent.
public struct DokiDetailTaglineView: View {
    public let tagline: String
    public let accentColor: Color
    public var font: Font
    public var lineLimit: Int?
    public var barWidth: CGFloat
    public var spacing: CGFloat
    public var textSelectionEnabled: Bool

    public init(
        tagline: String,
        accentColor: Color,
        font: Font = .subheadline,
        lineLimit: Int? = 2,
        barWidth: CGFloat = 2.5,
        spacing: CGFloat = 10,
        textSelectionEnabled: Bool = false
    ) {
        self.tagline = tagline
        self.accentColor = accentColor
        self.font = font
        self.lineLimit = lineLimit
        self.barWidth = barWidth
        self.spacing = spacing
        self.textSelectionEnabled = textSelectionEnabled
    }

    public var body: some View {
        let trimmed = tagline.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            taglineText(trimmed)
                .font(font)
                .foregroundStyle(.secondary)
                .lineLimit(lineLimit)
                .multilineTextAlignment(.leading)
                .padding(.leading, barWidth + spacing)
                .overlay(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(accentColor.opacity(0.65))
                        .frame(width: barWidth)
                        .padding(.vertical, 2)
                }
                .accessibilityLabel("标语 \(trimmed)")
                .accessibilityIdentifier("detail-tagline")
        }
    }

    @ViewBuilder
    private func taglineText(_ text: String) -> some View {
        #if os(tvOS)
        Text(text)
        #else
        if textSelectionEnabled {
            Text(text)
                .textSelection(.enabled)
        } else {
            Text(text)
        }
        #endif
    }
}
