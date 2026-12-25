import SwiftUI

/// Shared compact presentation for TV actions. System presentation still owns
/// dismissal, accessibility and focus restoration.
public struct DokiActionPanel<Content: View>: View {
    let title: String
    let message: String?
    let content: Content
    public init(title: String, message: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.message = message; self.content = content()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text(title).font(.system(size: 34, weight: .semibold))
            if let message { Text(message).font(.system(size: 23)).foregroundStyle(.secondary) }
            VStack(spacing: 14) { content }
                .buttonStyle(DokiPanelButtonStyle())
                .focusEffectDisabled()
                .frame(maxWidth: .infinity)
        }.padding(44).frame(width: 780).fixedSize(horizontal: false, vertical: true)
            .presentationSizing(.fitted)
    }
}

public extension View {
    func dokiReadingPresentation(text: String, minimumHeight: CGFloat = 340) -> some View {
        let lines = (text.count + 35) / 36 + text.filter { $0 == "\n" }.count
        return frame(width: 1280, height: min(820, max(minimumHeight, 220 + CGFloat(lines) * 42)))
            .presentationSizing(.fitted)
    }
    func dokiFormPresentation() -> some View {
        frame(width: 1280, height: 820).presentationSizing(.fitted)
    }
}

private struct DokiPanelButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.dokiReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 25, weight: .medium))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.vertical, 18)
            .foregroundStyle(focused ? Color.black : Color.primary)
            .background(focused ? Color.white : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
    }
}
