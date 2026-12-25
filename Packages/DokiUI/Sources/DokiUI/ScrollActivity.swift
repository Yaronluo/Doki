import SwiftUI

/// Whether the nearest scrollable ancestor is actively moving. Dense macOS
/// browse pages use this to defer nonessential hover, fade-in and preheat work
/// until the scroll settles, keeping the display-link budget for layout and
/// compositing.
public struct DokiScrollActivityKey: EnvironmentKey {
    public static let defaultValue = false
}

public extension EnvironmentValues {
    var dokiIsScrolling: Bool {
        get { self[DokiScrollActivityKey.self] }
        set { self[DokiScrollActivityKey.self] = newValue }
    }
}

private struct DokiScrollActivityModifier: ViewModifier {
    @Environment(\.dokiIsScrolling) private var inheritedIsScrolling
    @State private var isScrolling = false

    func body(content: Content) -> some View {
        content
            .environment(\.dokiIsScrolling, inheritedIsScrolling || isScrolling)
            .onScrollPhaseChange { _, phase in
                let next = phase.isScrolling
                guard next != isScrolling else { return }
                isScrolling = next
            }
    }
}

public extension View {
    /// Publishes the receiving scroll view's interaction/deceleration state to
    /// its descendants through `\.dokiIsScrolling`. Nested scroll activity is
    /// OR-ed with the inherited value so a rail inside a moving page still
    /// suppresses effects for its content.
    func dokiScrollActivity() -> some View {
        modifier(DokiScrollActivityModifier())
    }
}
