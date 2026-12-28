import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Clean, de-noised poster card for macOS 「番剧库」:
/// keeps the 2:3 cover artwork 100% free of heavy black corner rating stickers,
/// moves the rating cleanly below the cover alongside year & genre, and adds a
/// subtle specular rim & hover micro-elevation.
struct MacCatalogCleanPosterCard: View {
    let subject: Subject
    let width: CGFloat
    let height: CGFloat
    let model: AppModel
    var isFollowed: Bool = false
    var followBadgeTitle: String? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var posterShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: MacDesignTokens.posterRadius, style: .continuous)
    }

    private var specularRim: Color {
        if hovering { return MacDiscoverPalette.cardStroke(for: scheme, hovering: true) }
        return scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                model.pushMacSubject(subject.id)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    ZStack(alignment: .topTrailing) {
                        DokiArtworkView(
                            assetName: subject.posterAsset,
                            title: subject.title,
                            accentHex: subject.accentHex,
                            remoteURL: subject.preferredCardPosterURL,
                            retainWhileLoading: true,
                            pixelLimit: MacDesignTokens.cardPosterPixelLimit,
                            animateTransition: true
                        )
                        .scaleEffect(hovering && !reduceMotion ? 1.028 : 1.0)
                        .frame(width: width, height: height)

                        if isFollowed {
                            Circle()
                                .fill(DokiTheme.accent)
                                .frame(width: 8, height: 8)
                                .overlay {
                                    Circle().strokeBorder(Color.white.opacity(0.92), lineWidth: 1.25)
                                }
                                .shadow(color: .black.opacity(0.32), radius: 3, y: 1)
                                .padding(8)
                                .accessibilityLabel("在追")
                        } else if let followBadgeTitle {
                            Text(followBadgeTitle)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.95))
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2.5)
                                .background(Color.black.opacity(0.50), in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.5)
                                }
                                .padding(8)
                        }

                        if hovering {
                            LinearGradient(
                                colors: [.clear, .black.opacity(0.54)],
                                startPoint: .center,
                                endPoint: .bottom
                            )
                            .allowsHitTesting(false)
                            .transition(.opacity)
                        }
                    }
                    .frame(width: width, height: height)
                    .clipShape(posterShape)
                    .overlay {
                        posterShape.strokeBorder(
                            specularRim,
                            lineWidth: hovering ? 1.15 : 0.6
                        )
                    }
                    .shadow(
                        color: Color.black.opacity(
                            hovering
                                ? (scheme == .dark ? 0.42 : 0.16)
                                : (scheme == .dark ? 0.24 : 0.07)
                        ),
                        radius: hovering ? 12 : 5,
                        y: hovering ? 6 : 2
                    )
                    .scaleEffect(hovering && !reduceMotion ? 1.02 : 1.0)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(subject.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .multilineTextAlignment(.leading)

                        HStack(spacing: 4) {
                            if let rating = subject.rating, rating > 0 {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(MacDesignTokens.rating(for: scheme))
                                Text(String(format: "%.1f", rating))
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.primary.opacity(0.86))
                            }
                            if subject.year > 0 {
                                Text(subject.rating != nil ? "· \(String(subject.year))" : String(subject.year))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if let genre = subject.genres.first, !genre.isEmpty {
                                Text("· \(genre)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(width: width, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.978))

            if hovering {
                HStack(spacing: 6) {
                    let currentlyFollowed = model.hasCollection(for: subject)
                    Button {
                        if reduceMotion {
                            model.setFollowState(subject, state: currentlyFollowed ? .planned : .watching)
                        } else {
                            withAnimation(MacMotion.micro) {
                                model.setFollowState(subject, state: currentlyFollowed ? .planned : .watching)
                            }
                        }
                    } label: {
                        Image(systemName: currentlyFollowed ? "checkmark" : "plus")
                            .font(.system(size: 11, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.black.opacity(0.60), in: Circle())
                            .overlay {
                                Circle().strokeBorder(.white.opacity(0.28), lineWidth: 0.7)
                            }
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                    .help(currentlyFollowed ? "已加入追番" : "加入在看")

                    let playIntent = model.externalPlayIntent(for: subject)
                    if playIntent.isPlayable {
                        Button {
                            model.playSubjectExternally(subject)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 30, height: 30)
                                .background(Color.white.opacity(0.96), in: Circle())
                                .shadow(color: .black.opacity(0.26), radius: 5, y: 2)
                        }
                        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                        .help(playIntent.helpText)
                    }
                }
                .padding(.trailing, 8)
                .padding(.top, height - 38)
                .transition(.opacity.combined(with: .scale(scale: 0.90)))
            }
        }
        .macDebouncedHover(isHovering: $hovering)
        .onChange(of: hovering) { _, isHovering in
            if isHovering { model.preheatHoverChapters(subjectID: subject.id) }
            else { model.cancelHoverChapterPreheat(subjectID: subject.id) }
        }
        .contextMenu {
            macSubjectContextMenu(subject: subject, model: model)
        }
        .accessibilityIdentifier("poster-\(subject.id)")
    }
}
