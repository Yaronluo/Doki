import SwiftUI
import DokiCore
import DokiUI

/// The discovery preview presentation shared by every ordinary poster wall.
/// Artwork titles, facts and synopsis use one layout and the same fallbacks.
struct PosterPreviewStage: View {
    let subject: Subject
    /// Bangumi synopsis with TMDB overview already resolved by the model.
    var synopsis: String? = nil
    var isSynopsisLoading = false
    var identifierPrefix = "shelf"
    var stageIdentifier: String? = nil
    var pick: DiscoveryPick? = nil
    @Environment(\.colorScheme) private var scheme

    private var displaySynopsis: String {
        let value = synopsis ?? subject.synopsis
        return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? subject.synopsis
            : value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            DokiTitleArtwork(subject: subject, width: 560, height: 118)
                .shadow(color: scheme == .dark ? .black.opacity(0.45) : .clear, radius: 14, y: 6)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(subject.title)
                .accessibilityIdentifier("\(identifierPrefix)-title")

            HStack(spacing: 14) {
                if let rating = subject.rating {
                    HStack(spacing: 6) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(TVDesignTokens.rating(for: scheme))
                        Text(String(format: "%.1f", rating))
                            .fontWeight(.bold)
                            .foregroundStyle(.primary)
                        Text("/ 10")
                            .foregroundStyle(.secondary)
                    }
                    .monospacedDigit()
                }
                if subject.rating != nil && (subject.totalEpisodes > 0 || subject.year > 0) {
                    Text("·").foregroundStyle(.tertiary)
                }
                if subject.totalEpisodes > 0 {
                    Text("全 \(subject.totalEpisodes) 话")
                        .foregroundStyle(.primary.opacity(0.84))
                }
                if subject.totalEpisodes > 0 && subject.year > 0 {
                    Text("·").foregroundStyle(.tertiary)
                }
                if subject.year > 0 {
                    Text(String(subject.year))
                        .monospacedDigit()
                        .foregroundStyle(.primary.opacity(0.84))
                }
            }
            .font(.system(size: 22, weight: .semibold))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([
                subject.rating.map { String(format: "评分 %.1f / 10", $0) },
                subject.totalEpisodes > 0 ? "全 \(subject.totalEpisodes) 话" : nil,
                subject.year > 0 ? String(subject.year) : nil
            ].compactMap { $0 }.joined(separator: "，"))
            .accessibilityIdentifier("\(identifierPrefix)-meta")

            if let facts = subject.isRealCatalog ? subject.catalogFacts : pick?.reason, !facts.isEmpty {
                HStack(spacing: 8) {
                    Circle()
                        .fill(TVDesignTokens.accent(for: scheme))
                        .frame(width: 7, height: 7)
                    Text(facts)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(TVDesignTokens.accent(for: scheme))
                        .lineLimit(1)
                }
                .accessibilityIdentifier("\(identifierPrefix)-facts")
            }

            if let pick, let prerequisite = pick.prerequisite {
                Text(prerequisite)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Group {
                if isSynopsisLoading {
                    DokiSynopsisSkeleton()
                        .frame(width: 620, alignment: .leading)
                        .transition(.opacity)
                } else {
                    Text(displaySynopsis)
                        .font(.system(size: 23, weight: .regular))
                        .foregroundStyle(.primary.opacity(scheme == .dark ? 0.86 : 0.80))
                        .lineSpacing(7)
                        .lineLimit(pick?.prerequisite == nil ? 5 : 4)
                        .frame(width: 620, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                        .accessibilityIdentifier("\(identifierPrefix)-synopsis")
                }
            }
            .animation(.easeOut(duration: 0.2), value: isSynopsisLoading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 64)
        .padding(.top, 42)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 460)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(stageIdentifier ?? "\(identifierPrefix)-stage")
        .accessibilityValue(subject.id)
    }
}
