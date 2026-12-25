import SwiftUI
import DokiCore
import DokiUI

/// Compact content header for the browsing pages that were rebuilt as poster
/// walls (追番 / 放送日历 / 我的). One title, one secondary line and optional
/// trailing facts; no brand eyebrow and no hero-sized spacing.
struct CompactPageHeader: View {
    let title: String
    var subtitle: String?
    var trailing: AnyView?

    init(title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = nil
    }

    init<Trailing: View>(title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = AnyView(trailing())
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(DokiType.compactPageTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(DokiType.compactPageSubtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 24)
            if let trailing {
                trailing
            }
        }
        .padding(.horizontal, DokiTheme.pagePadding)
        .padding(.top, 4)
        // Intrinsic height only — `maxHeight: .infinity` used to expand the header
        // in Settings' VStack and shove the Form into the bottom third of the screen.
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// The shared wall renders one focusable cell per action, so compact page
/// actions (去发现 / 回到全部) are drawn as a native-sized pill inside that
/// cell instead of nesting a second SwiftUI button with its own focus state.
struct DokiPillLabel: View {
    let title: String
    var systemImage: String?
    let focused: Bool
    var fillsWidth: Bool = true
    var compact: Bool = false
    var onDarkMedia: Bool = false

    var body: some View {
        TVSurfacePill(
            title: title,
            symbol: systemImage,
            focused: focused,
            compact: compact,
            fillsWidth: fillsWidth,
            onDarkMedia: onDarkMedia
        )
        .frame(maxWidth: .infinity, alignment: fillsWidth ? .center : .leading)
    }
}

struct ToastBanner: View {
    let message: String

    var body: some View {
        DokiControlBar {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(DokiTheme.accent)
                Text(message)
                    .font(DokiType.caption)
            }
        }
    }
}

struct DemoNotice: View {
    var text: String = "演示数据 · 非 Bangumi / TMDB / 源站真实响应"

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "testtube.2")
            Text(text)
        }
        .font(DokiType.micro)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.055), in: Capsule())
    }
}

extension EnvironmentValues {
    @Entry var dokiTransitionNamespace: Namespace.ID? = nil
}

struct DokiTransitionSource: ViewModifier {
    let id: String
    @Environment(\.dokiTransitionNamespace) private var namespace
    @Environment(\.dokiReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        if let namespace, !reduceMotion { content.matchedTransitionSource(id: id, in: namespace) }
        else { content }
    }
}

extension View {
    func dokiTransitionSource(_ id: String) -> some View { modifier(DokiTransitionSource(id: id)) }
}
