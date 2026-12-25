import SwiftUI
import DokiAppCore
import DokiUI

/// 16:9 show-level TMDB still. No episode number, title, progress or watched
/// badge belongs here; this row is explicitly not the episode list.
struct DetailStillCard: View {
    let still: SubjectStill
    let focused: Bool
    let fixtureAsset: String?
    static let width: CGFloat = 432
    static let imageHeight: CGFloat = 243
    static let size = CGSize(width: width, height: imageHeight)

    @Environment(\.colorScheme) private var scheme

    private var artworkURL: URL? { fixtureAsset == nil ? still.thumbURL : nil }
    private var stroke: Color {
        focused ? .white : Color.white.opacity(scheme == .dark ? 0.16 : 0.32)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        DokiArtworkView(
            assetName: fixtureAsset,
            title: "",
            accentHex: "8BB8C8",
            remoteURL: artworkURL,
            pixelLimit: 780
        )
        .frame(width: Self.width, height: Self.imageHeight)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(stroke, lineWidth: focused ? 3 : 1)
        }
        .shadow(
            color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
            radius: focused ? 18 : 0,
            y: focused ? 7 : 0
        )
        .accessibilityLabel("剧照")
    }
}
