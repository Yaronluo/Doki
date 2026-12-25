import SwiftUI
import DokiCore
import DokiUI

/// Read-only "作品信息" block that sits at the top of the episode shelf. It is
/// a wall header, not a focus target: reading order stays title → tags →
/// synopsis → rating, while the focus engine only visits actionable rows.
struct DetailAboutView: View {
    let subject: Subject
    /// Bangumi synopsis with TMDB overview fallback (already resolved by the model).
    var synopsis: String = ""
    /// Optional TMDB promotional tagline shown above the synopsis when available.
    var tagline: String? = nil
    /// Optional TMDB airing correction when Bangumi still looks “未开播”.
    var airingLabel: String? = nil
    @Environment(\.colorScheme) private var scheme

    private var ratingCount: Int? {
        guard let count = subject.statistics?.ratingCount, count > 0 else { return nil }
        return count
    }
    private var distribution: [String: Int] { subject.statistics?.distribution ?? [:] }
    private var displaySynopsis: String {
        let value = synopsis.isEmpty ? subject.synopsis : synopsis
        return value
    }
    private var trimmedTagline: String? {
        guard let raw = tagline?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return raw
    }

    var body: some View {
        let hasTagline = trimmedTagline != nil
        HStack(alignment: .top, spacing: 64) {
            VStack(alignment: .leading, spacing: hasTagline ? 12 : 16) {
                if !subject.genres.isEmpty {
                    Text(subject.genres.prefix(6).joined(separator: "  ·  "))
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let airingLabel {
                    Text(airingLabel)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(TVDesignTokens.accent(for: scheme))
                        .accessibilityIdentifier("detail-tmdb-airing")
                }
                if let trimmedTagline {
                    DokiDetailTaglineView(
                        tagline: trimmedTagline,
                        accentColor: TVDesignTokens.accent(for: scheme),
                        font: .system(size: 21, weight: .medium),
                        lineLimit: 1,
                        barWidth: 3,
                        spacing: 12
                    )
                    .frame(maxWidth: 1040, alignment: .leading)
                }

                if !displaySynopsis.isEmpty {
                    Text(displaySynopsis.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 23))
                        .lineSpacing(8)
                        .foregroundStyle(.primary.opacity(scheme == .dark ? 0.88 : 0.84))
                        .lineLimit(hasTagline ? 2 : 3)
                        .frame(maxWidth: 1040, alignment: .leading)
                }
            }

            Spacer(minLength: 24)

            rating
        }
        .padding(.horizontal, 80)
        .padding(.top, 42)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var rating: some View {
        if let rating = subject.rating {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(TVDesignTokens.rating(for: scheme))
                    Text(String(format: "%.1f", rating))
                        .font(.system(size: 62, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                    if let count = ratingCount {
                        Text("\(count.formatted()) 人评分")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)
                    }
                }
                if distribution.values.contains(where: { $0 > 0 }) {
                    bars
                }
            }
            .frame(width: 440, alignment: .leading)
            .accessibilityIdentifier("detail-rating-distribution")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("暂无评分")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 440, alignment: .leading)
        }
    }

    private var bars: some View {
        let largest = max(1, distribution.values.max() ?? 1)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(1...10, id: \.self) { score in
                    let count = max(0, distribution[String(score)] ?? 0)
                    let isPeak = count == largest && count > 0
                    Capsule(style: .continuous)
                        .fill(
                            isPeak
                                ? AnyShapeStyle(TVDesignTokens.accent(for: scheme))
                                : AnyShapeStyle(
                                    LinearGradient(
                                        colors: [
                                            TVDesignTokens.rating(for: scheme).opacity(count == 0 ? 0.16 : 0.78),
                                            TVDesignTokens.accent(for: scheme).opacity(count == 0 ? 0.12 : 0.45)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                        )
                        .frame(width: 15, height: max(5, 56 * CGFloat(count) / CGFloat(largest)))
                        .accessibilityLabel("\(score) 分，\(count) 人")
                }
            }
            .frame(height: 58, alignment: .bottom)

            HStack {
                Text("1")
                Spacer()
                Text("5")
                Spacer()
                Text("10")
            }
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.tertiary)
            .frame(width: 222)
        }
        .padding(.top, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("评分分布")
    }
}
