import SwiftUI
import DokiCore
import DokiUI

// MARK: - Shared Editorial Sheet Chrome (macOS)

/// Content-sheet backdrop used by Doki's macOS reading and gallery sheets.
/// It stays on the native canvas and only adds a restrained accent wash at the
/// top, so sheets no longer read as a plain white system form.
struct MacEditorialSheetBackground: View {
    var accentHex: String? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack

    var body: some View {
        let accent = accentHex.map { Color(dokiHex: $0) } ?? MacDesignTokens.accent(for: scheme)
        let base = MacDesignTokens.canvas(for: scheme, pureBlack: pureBlack)
        ZStack(alignment: .top) {
            base
                .ignoresSafeArea()

            LinearGradient(
                stops: [
                    .init(color: base, location: 0.0),
                    .init(color: accent.opacity(scheme == .dark ? 0.16 : 0.075), location: 0.14),
                    .init(color: accent.opacity(scheme == .dark ? 0.08 : 0.035), location: 0.42),
                    .init(color: base.opacity(0.0), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 400)
            .ignoresSafeArea(edges: .top)
        }
    }
}

struct MacSheetIdentityHeader<Leading: View, Accessory: View>: View {
    let title: String
    var subtitle: String? = nil
    var chips: [String] = []
    var titleSize: CGFloat = 26
    var leadingSpacing: CGFloat = 18
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(alignment: .top, spacing: leadingSpacing) {
            leading()

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: titleSize, weight: .bold))
                    .tracking(-0.35)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if !chips.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                            MacSheetMetaChip(title: chip)
                        }
                    }
                    .padding(.top, 1)
                }
            }

            Spacer(minLength: 12)
            accessory()
        }
    }
}

extension MacSheetIdentityHeader where Accessory == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        chips: [String] = [],
        titleSize: CGFloat = 26,
        leadingSpacing: CGFloat = 18,
        @ViewBuilder leading: @escaping () -> Leading
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            chips: chips,
            titleSize: titleSize,
            leadingSpacing: leadingSpacing,
            leading: leading,
            accessory: { EmptyView() }
        )
    }
}

struct MacSheetMetaChip: View {
    let title: String
    var prominent: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(prominent ? MacDesignTokens.accent(for: scheme) : .secondary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    prominent
                        ? MacDesignTokens.accent(for: scheme).opacity(0.30)
                        : MacDesignTokens.hairline(for: scheme),
                    lineWidth: 0.6
                )
            }
    }
}

struct MacSheetFact: Identifiable, Hashable, Sendable {
    let label: String
    let value: String

    var id: String { label }

    init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

struct MacSheetFactGrid: View {
    let facts: [MacSheetFact]
    var columns: Int = 2

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(minimum: 120), alignment: .leading), count: max(1, columns)),
            alignment: .leading,
            spacing: 14
        ) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 3) {
                    Text(fact.label)
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.7)
                        .foregroundStyle(.tertiary)
                    Text(fact.value)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct MacSheetSectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.bold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }
}

struct MacSheetProse: View {
    let paragraphs: [String]
    var fontSize: CGFloat = 15
    var lineSpacing: CGFloat = 6.5

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(.system(size: fontSize))
                    .lineSpacing(lineSpacing)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MacSheetLinkChip: View {
    let link: StudioExternalLink

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var hovering = false

    var body: some View {
        Link(destination: link.url) {
            HStack(spacing: 5) {
                Image(systemName: link.systemImage)
                    .font(.caption.weight(.semibold))
                Text(link.title)
                    .font(.caption.weight(.semibold))
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(0.55)
            }
            .foregroundStyle(hovering ? MacDesignTokens.accent(for: scheme) : .primary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    hovering
                        ? MacDesignTokens.accent(for: scheme).opacity(0.35)
                        : MacDesignTokens.hairline(for: scheme),
                    lineWidth: 0.6
                )
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Neutralises the app's berry tint inside content sheets while keeping the
/// brand accent on selected/rating controls that opt in explicitly.
struct MacSheetNeutralActionTint: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.tint(MacDesignTokens.ctaFill(for: scheme))
    }
}

extension View {
    func macSheetNeutralActions() -> some View {
        modifier(MacSheetNeutralActionTint())
    }
}
