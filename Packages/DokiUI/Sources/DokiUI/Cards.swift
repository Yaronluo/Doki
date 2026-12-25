import SwiftUI
import Foundation
import DokiCore

public struct DokiPosterTile: View {
    public let subject: Subject
    public let fraction: Double?
    public let watched: Bool
    public let badge: DokiBadge?
    public var width: CGFloat?
    public var titleOpacity: Double
    /// Optional second line used by search results and discovery shelves:
    /// "2026 · 12 话", with the rating rendered separately in gold.
    public var detail: String?
    public var rating: Double?
    /// Optional airing clock ("21:00") used by the calendar posters.
    public var timeLabel: String?
    /// Focus ring colour for a page whose content surface is light. The default
    /// stays the historical white ring, so other walls keep their look.
    public var focusRing: Color?
    @Environment(\.isFocused) private var systemFocused
    @Environment(\.dokiCardFocused) private var cardFocused
    @Environment(\.dokiManagedFocus) private var managedFocus
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dokiVisualEffectsLevel) private var visualEffects
    private var isFocused: Bool { cardFocused || (!managedFocus && systemFocused) }

    public init(
        subject: Subject,
        fraction: Double? = nil,
        watched: Bool = false,
        badge: DokiBadge? = nil,
        width: CGFloat? = nil,
        titleOpacity: Double = 1,
        detail: String? = nil,
        rating: Double? = nil,
        timeLabel: String? = nil,
        focusRing: Color? = nil
    ) {
        self.subject = subject
        self.fraction = fraction
        self.watched = watched
        self.badge = badge
        self.width = width
        self.titleOpacity = titleOpacity
        self.detail = detail
        self.rating = rating
        self.timeLabel = timeLabel
        self.focusRing = focusRing
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DokiArtworkView(
                assetName: subject.posterAsset,
                title: subject.title,
                accentHex: subject.accentHex,
                remoteURL: subject.preferredCardPosterURL,
                retainWhileLoading: true,
                pixelLimit: DokiArtworkView.cardPosterPixelLimit
            )
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .frame(width: width, height: width.map { $0 * 1.5 })
            .clipShape(RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous))
            .overlay(alignment: .bottom) {
                if let fraction {
                    DokiProgressBar(fraction: fraction, tint: DokiTheme.accent(hex: subject.accentHex))
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let timeLabel {
                    Text(timeLabel)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.74), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 1))
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                        .padding(10)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) {
                if watched {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white, DokiTheme.adaptiveAccent(for: colorScheme))
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                        .padding(10)
                        .accessibilityLabel("已看完")
                } else if let badge {
                    badge.padding(10)
                }
            }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous)
                        .strokeBorder(
                            focusRing ?? (colorScheme == .light ? Color(dokiHex: "1D1D1F") : Color.white),
                            lineWidth: 3.5
                        )
                } else {
                    RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: colorScheme == .dark
                                    ? [Color.white.opacity(0.22), Color.white.opacity(0.06), Color.white.opacity(0.03)]
                                    : [Color.white.opacity(0.90), Color.black.opacity(0.08), Color.black.opacity(0.12)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                }
            }
            .shadow(
                color: visualEffects.disablesShadows ? .clear : (
                    isFocused
                        ? .black.opacity(colorScheme == .dark ? 0.52 : 0.28)
                        : .black.opacity(colorScheme == .dark ? 0.28 : 0.11)
                ),
                radius: isFocused ? 22 : 10,
                y: isFocused ? 11 : 5
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(subject.title)
                    .font(DokiType.cardTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: width.map { $0 - 2 }, height: 56, alignment: .topLeading)
                    .shadow(color: colorScheme == .dark ? .black.opacity(0.34) : .clear, radius: 2, y: 1)
                    .opacity(titleOpacity)

                if detail != nil || rating != nil {
                    HStack(spacing: 6) {
                        if let detail {
                            Text(detail)
                        }
                        if detail != nil, rating != nil {
                            Text("·").opacity(0.42)
                        }
                        if let rating {
                            Text("★")
                                .foregroundStyle(DokiTheme.ratingColor(for: colorScheme))
                            Text(String(format: "%.1f", rating))
                                .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.86) : Color.primary.opacity(0.82))
                        }
                    }
                    .font(.system(size: 19, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: width.map { $0 - 2 }, height: 24, alignment: .topLeading)
                    .opacity(titleOpacity)
                }
            }
        }
        .frame(width: width, height: tileHeight, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(accessibilityTitle))
    }

    private var tileHeight: CGFloat? {
        guard let width else { return nil }
        let textHeight: CGFloat = (detail != nil || rating != nil) ? 82 : 56
        return width * 1.5 + 10 + textHeight
    }

    private var accessibilityTitle: String {
        var parts = [subject.title, subject.followState.title]
        if let detail { parts.append(detail) }
        if let rating { parts.append(String(format: "评分 %.1f", rating)) }
        return parts.joined(separator: "，")
    }
}
