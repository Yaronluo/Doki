import SwiftUI
import DokiCore
import DokiUI

/// Blurred artwork + a soft dark scrim. This is the tvOS "frosted background":
/// the real cover still gives the page its color, but text and glass panels stay
/// readable. It is intentionally less saturated than the earlier iOS-glass pass.
struct GlassBackdrop: View {
    let subject: Subject?
    var wideState: WideArtworkState? = nil
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if reduceTransparency {
                Color(dokiHex: "28384D")
            } else if let subject, wideState != nil || subject.backdropAsset != nil || subject.backdropURL != nil {
                DokiAmbientBackground(
                    subject: subject,
                    wideURL: wideState?.previewURL,
                    usesExplicitWideURL: wideState != nil
                )
                    .overlay(Color.black.opacity(0.32))
            } else {
                LinearGradient(
                    colors: [Color(dokiHex: "2B3445"), Color(dokiHex: "152436")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            if !reduceTransparency {
                RadialGradient(
                    colors: [DokiTheme.accent.opacity(0.16), .clear],
                    center: UnitPoint(x: 0.22, y: 0.24),
                    startRadius: 20,
                    endRadius: 520
                )
                RadialGradient(
                    colors: [Color(red: 0.22, green: 0.58, blue: 0.92).opacity(0.12), .clear],
                    center: UnitPoint(x: 0.78, y: 0.76),
                    startRadius: 20,
                    endRadius: 480
                )
            }
            LinearGradient(
                colors: [Color.black.opacity(0.18), Color.black.opacity(0.50)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}
