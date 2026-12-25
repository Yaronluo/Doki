import SwiftUI
import DokiCore
import DokiUI

/// Fixed geometry keeps late artwork and focus changes out of wall layout.
/// The still carries only progress/watched state; number and title live below
/// it so bright artwork never has to compete with reading text.
struct DetailEpisodeCard: View {
    let episode: Episode
    let stillURL: URL?
    let watched: Bool
    let fraction: Double?
    let focused: Bool
    let fixtureArtwork: String?
    var titleOverride: String? = nil
    static let width: CGFloat = 384
    static let imageHeight: CGFloat = 216
    static let height: CGFloat = 288
    static let size = CGSize(width: width, height: height)
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    private var hasArtwork: Bool { stillURL != nil || fixtureArtwork != nil }
    private var hasProgress: Bool {
        guard let fraction else { return false }
        return fraction > 0 && fraction < 1 && !watched
    }
    private var numberLabel: String { EpisodeDisplayFormatter.shortLabel(for: episode) }
    private var titleLabel: String? {
        let value = (titleOverride ?? episode.title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              !EpisodeDisplayFormatter.isGenericEpisodeTitle(value, sort: episode.sort, ordinal: episode.number) else {
            return nil
        }
        return value
    }
    private var focusStroke: Color {
        TVDesignTokens.focusRing(for: scheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if hasArtwork {
                    DokiArtworkView(assetName: fixtureArtwork, title: "", accentHex: "8BB8C8",
                                    remoteURL: stillURL, pixelLimit: DirectTMDBClient.episodeStillPixelLimit)
                        .frame(width: Self.width, height: Self.imageHeight)
                        .opacity(watched ? 0.58 : 1)
                } else {
                    placeholder
                }

                if hasProgress || focused {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.55)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                }

                if hasProgress, let fraction {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        DokiEdgeProgressBar(fraction: fraction, tint: TVDesignTokens.accent(for: .dark), height: 5)
                    }
                }

                if watched {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white).frame(width: 28, height: 28)
                        .background(.black.opacity(0.66), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.20), lineWidth: 1))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(12)
                }

                if focused {
                    Image(systemName: "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color(dokiHex: "0B0C10"))
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.95), in: Circle())
                        .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(12)
                }
            }
            .frame(width: Self.width, height: Self.imageHeight)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(focusStroke, lineWidth: 3.5)
                } else {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                }
            }
            .shadow(color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
                    radius: focused ? 24 : 10, y: focused ? 12 : 5)

            VStack(alignment: .leading, spacing: 5) {
                Text(numberLabel)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(focused ? TVDesignTokens.accent(for: scheme) : .secondary)
                if let titleLabel {
                    Text(titleLabel)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
            .padding(.top, 12)
            .frame(width: Self.width, alignment: .leading)
        }
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: focused)
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color(dokiHex: "1C1F2A"), Color(dokiHex: "101218")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color.white.opacity(0.08), .clear],
                center: .topLeading,
                startRadius: 10,
                endRadius: 240
            )
            Text(String(format: "%02.0f", episode.sort))
                .font(.system(size: 74, weight: .black, design: .rounded))
                .foregroundStyle(.white.opacity(0.14))
                .monospacedDigit()
        }
        .frame(width: Self.width, height: Self.imageHeight)
    }
}

struct DetailEpisodeRevision: Hashable {
    let episode: Episode
    let displayTitle: String
    let stillURL: URL?
    let watched: Bool
    let fraction: Double?
}
