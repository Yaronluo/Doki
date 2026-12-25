import SwiftUI
import DokiCore
import DokiUI

/// Poster + title + year/score. The extra metadata line is what separates the
/// "更多相似番剧" shelf from a library grid.
struct DetailSimilarCard: View {
    let subject: Subject
    let focused: Bool
    static let size = CGSize(width: 230, height: 411)
    @Environment(\.colorScheme) private var scheme

    private var ring: Color { TVDesignTokens.focusRing(for: scheme) }
    private var yearSeason: String {
        var parts: [String] = []
        if let date = subject.airDate, !date.isEmpty { parts.append(String(date.prefix(4))) }
        else if subject.year > 0 { parts.append(String(subject.year)) }
        if !subject.season.isEmpty { parts.append(subject.season) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DokiArtworkView(assetName: subject.posterAsset, title: subject.title,
                            accentHex: subject.accentHex, remoteURL: subject.preferredCardPosterURL,
                            retainWhileLoading: true, pixelLimit: DokiArtworkView.cardPosterPixelLimit)
                .frame(width: 230, height: 345)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    if focused {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(ring, lineWidth: 3.5)
                    } else {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                    }
                }
                .shadow(color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
                        radius: focused ? 22 : 10, y: focused ? 12 : 5)

            Text(subject.title)
                .font(.system(size: 19, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(.primary)
                .padding(.top, 12)
            HStack(spacing: 6) {
                if !yearSeason.isEmpty {
                    Text(yearSeason)
                }
                if !yearSeason.isEmpty, subject.rating != nil {
                    Text("·").opacity(0.45)
                }
                if let rating = subject.rating {
                    Text("★").foregroundStyle(TVDesignTokens.rating(for: scheme))
                    Text(String(format: "%.1f", rating))
                        .foregroundStyle(.primary.opacity(0.84))
                }
            }
            .font(.system(size: 16, weight: .medium))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(.secondary)
            .padding(.top, 4)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}
