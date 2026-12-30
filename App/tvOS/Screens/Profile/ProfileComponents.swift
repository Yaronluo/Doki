import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAppCore

// MARK: - Header & toolbar pills

/// Compact one-line-action header for「我的」. Left side carries the title and
/// concise status summary; trailing space is reserved for the two top-right
/// focusable tool pills (`profile-identity` and `profile-history`).
struct ProfileHeaderLine: View {
    let subtitle: String
    var trailingReserve: CGFloat = 460

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 5) {
                Text("我的")
                    .font(DokiType.compactPageTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: trailingReserve)
        }
        .padding(.horizontal, 64)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

enum ProfileToolMetrics {
    static let pillHeight: CGFloat = 54
    static let rowHeight: CGFloat = 86

    static func identityWidth(signedIn: Bool, name: String, expired: Bool) -> CGFloat {
        if !signedIn {
            return expired ? 186 : 212
        }
        let font = UIFont.systemFont(ofSize: 20, weight: .semibold)
        let textWidth = ceil((name as NSString).size(withAttributes: [.font: font]).width)
        // Avatar (28) + spacing (10) + text + spacing (8) + chevron (12) + horizontal padding (36)
        return min(300, max(190, textWidth + 94))
    }

    static func historyWidth(count: Int) -> CGFloat {
        guard count > 0 else { return 168 }
        let digits = "\(count)"
        let font = UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        let badgeTextWidth = ceil((digits as NSString).size(withAttributes: [.font: font]).width)
        // Icon (20) + spacing (9) + "播放历史" (~82) + spacing (10) + badge + horizontal padding (38)
        return min(232, max(188, badgeTextWidth + 174))
    }
}

private struct ProfileToolPillShell<Content: View>: View {
    let focused: Bool
    @ViewBuilder let content: Content
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .frame(height: ProfileToolMetrics.pillHeight)
            .background {
                Capsule().fill(
                    focused
                        ? TVDesignTokens.focusFill(for: scheme)
                        : TVDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency)
                )
            }
            .overlay {
                if !focused {
                    Capsule().strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                }
            }
            .shadow(
                color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
                radius: focused ? 18 : 6,
                y: focused ? 7 : 2
            )
            .scaleEffect(focused ? 1.03 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
            .contentShape(Capsule())
    }
}

/// Top-right account capsule: compact signed-in avatar + truncated name, or
/// a clean sign-in CTA when running in local-only mode.
struct ProfileIdentityPill: View {
    @Bindable var model: AppModel
    let focused: Bool
    @Environment(\.colorScheme) private var scheme

    private var title: String {
        if model.profileIsSignedIn { return model.profileDisplayName }
        return model.accountSessionExpired ? "重新登录" : "登录 Bangumi"
    }

    var body: some View {
        ProfileToolPillShell(focused: focused) {
            HStack(spacing: 10) {
                leadingVisual
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(focused ? TVDesignTokens.focusText(for: scheme) : Color.primary.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if model.profileIsSignedIn {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(focused ? TVDesignTokens.focusText(for: scheme).opacity(0.60) : Color.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(model.profileIsSignedIn
            ? "账号与同步，\(model.profileDisplayName)"
            : (model.accountSessionExpired ? "重新登录 Bangumi" : "登录 Bangumi")))
        .accessibilityHint(Text("打开账号与同步"))
    }

    @ViewBuilder
    private var leadingVisual: some View {
        if model.profileIsSignedIn {
            ZStack(alignment: .bottomTrailing) {
                if let url = model.profileAvatarURL {
                    DokiArtworkView(
                        assetName: nil,
                        title: model.profileDisplayName,
                        accentHex: "8BB8C8",
                        contentMode: .fill,
                        remoteURL: url,
                        retainWhileLoading: true
                    )
                    .frame(width: 28, height: 28)
                    .clipShape(Circle())
                } else {
                    Circle()
                        .fill(LinearGradient(
                            colors: [Color(dokiHex: "F6A8BE"), Color(dokiHex: "C86BD8"), Color(dokiHex: "6E5BE8")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .overlay {
                            Text(String(model.profileDisplayName.prefix(1)))
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .frame(width: 28, height: 28)
                }
                Circle()
                    .fill(TVDesignTokens.live(for: scheme))
                    .frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(focused ? TVDesignTokens.focusFill(for: scheme) : TVDesignTokens.canvas(for: scheme), lineWidth: 1.5))
            }
        } else {
            Image(systemName: model.accountSessionExpired ? "exclamationmark.circle.fill" : "person.crop.circle.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(focused ? TVDesignTokens.focusText(for: scheme) : (model.accountSessionExpired ? Color.orange : TVDesignTokens.accent(for: scheme)))
        }
    }
}

/// Top-right playback history capsule with a subtle count badge.
struct ProfileHistoryPill: View {
    let count: Int
    let detail: String
    let focused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ProfileToolPillShell(focused: focused) {
            HStack(spacing: 9) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(focused ? TVDesignTokens.focusText(for: scheme) : Color.primary.opacity(0.88))
                Text("播放历史")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(focused ? TVDesignTokens.focusText(for: scheme) : Color.primary.opacity(0.92))
                    .lineLimit(1)
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(focused ? TVDesignTokens.focusText(for: scheme).opacity(0.75) : Color.secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(
                            focused ? TVDesignTokens.focusText(for: scheme).opacity(0.14) : TVDesignTokens.surface2(for: scheme),
                            in: Capsule()
                        )
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("播放历史，\(detail)"))
    }
}

// MARK: - Section headers

struct ProfileSectionHeader: View {
    let title: String
    var count: String?
    var trailingHint: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title)
                .font(DokiType.sectionTitle)
            if let count {
                Text(count)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
            if let trailingHint, !trailingHint.isEmpty {
                Text(trailingHint)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 24)
        }
        .padding(.horizontal, 64)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

// MARK: - Continue watching

struct ProfileContinueCard: View {
    let item: ContinueWatchingItem
    let stillURL: URL?
    let focused: Bool
    var width: CGFloat = 432
    var artHeight: CGFloat = 243
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    static let captionHeight: CGFloat = 72

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ZStack(alignment: .bottom) {
                artwork
                    .frame(width: width, height: artHeight)
                LinearGradient(
                    colors: [.clear, .black.opacity(showsProgress || focused ? 0.56 : 0.28)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                if let badge = item.statusBadge {
                    Text(badge)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            (item.isNewEpisode ? TVDesignTokens.accent(for: .dark) : Color.black.opacity(0.66)),
                            in: Capsule()
                        )
                        .padding(14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if showsProgress {
                    DokiEdgeProgressBar(fraction: item.fraction, tint: TVDesignTokens.accent(for: .dark), height: 5)
                }
                if focused {
                    playBadge
                        .padding(.trailing, 14)
                        .padding(.bottom, 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
            .frame(width: width, height: artHeight)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(TVDesignTokens.focusRing(for: scheme), lineWidth: 3.5)
                } else {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                }
            }
            .shadow(
                color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
                radius: focused ? 26 : 12,
                y: focused ? 12 : 6
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: focused)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.subject.title)
                    .font(.system(size: width >= 540 ? 25 : 23, weight: .semibold))
                    .lineLimit(1)
                    .frame(width: width, alignment: .leading)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(item.statusBadge != nil ? item.rawEpisodeLine : item.episodeLine)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let remaining = item.remainingText {
                        Text(remaining)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .frame(width: width, height: artHeight + Self.captionHeight, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("继续观看 \(item.subject.title)，\(item.episodeLine)"))
        .accessibilityValue(Text(item.accessibilityProgressValue))
        .accessibilityHint(Text("确认直接续播"))
    }

    private var showsProgress: Bool {
        item.showsProgressBar
    }

    private var playBadge: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 36, height: 36)
            .background(Color.white.opacity(0.94), in: Circle())
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
    }

    @ViewBuilder
    private var artwork: some View {
        ZStack {
            if let stillURL {
                DokiArtworkView(
                    assetName: nil,
                    title: item.episodeLine,
                    accentHex: item.subject.accentHex,
                    contentMode: .fill,
                    remoteURL: stillURL,
                    retainWhileLoading: true
                )
            } else {
                LinearGradient(
                    colors: [
                        DokiTheme.accent(hex: item.subject.accentHex).opacity(0.55),
                        Color(dokiHex: "101014")
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                HStack {
                    Spacer()
                    Text(String(format: "%02.0f", item.episode.sort))
                        .font(.system(size: 52, weight: .black, design: .rounded))
                        .foregroundStyle(.white.opacity(0.16))
                }
                .padding(.trailing, 18)
            }
        }
    }
}
