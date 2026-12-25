import SwiftUI
import DokiCore
import DokiUI

/// Square portrait above a two-line caption. Focus stays a ring around the
/// artwork; the card itself never flips to a white tile.
struct DetailCreditCard: View {
    let credit: CatalogCredit
    let imageURL: URL?
    let focused: Bool
    var subtitleOverride: String? = nil
    static let size = CGSize(width: 200, height: 278)
    @Environment(\.colorScheme) private var scheme

    private var ring: Color { TVDesignTokens.focusRing(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DokiPersonAvatarView(
                title: credit.name,
                remoteURL: imageURL,
                minimumShortEdge: 400,
                pixelLimit: 400,
                animateTransition: false
            )
            .frame(width: 200, height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(ring, lineWidth: 3.5)
                } else {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                }
            }
            .shadow(color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
                    radius: focused ? 22 : 8, y: focused ? 10 : 4)

            Text(credit.name)
                .font(.system(size: 20, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(.primary)
            Text(subtitleOverride ?? credit.subtitle)
                .font(.system(size: 15, weight: .regular))
                .lineLimit(2)
                .foregroundStyle(.secondary)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}
