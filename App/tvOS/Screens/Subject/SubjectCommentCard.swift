import SwiftUI
import DokiCore
import DokiUI

struct SubjectCommentCard: View {
    let comment: CatalogComment
    let avatarURL: URL?
    let focused: Bool
    static let size = CGSize(width: 416, height: 216)
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var ring: Color { TVDesignTokens.focusRing(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let avatarURL {
                    DokiArtworkView(assetName: nil, title: "", accentHex: "8BB8C8", remoteURL: avatarURL)
                        .frame(width: 36, height: 36).clipShape(Circle())
                } else {
                    Text(String(comment.authorName.prefix(1))).font(.system(size: 19, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(TVDesignTokens.surface2(for: scheme), in: Circle())
                }
                Text(comment.authorName).font(.system(size: 19, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                if let score = comment.score {
                    Label("\(score)", systemImage: "star.fill")
                        .font(.system(size: 17, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(TVDesignTokens.rating(for: scheme))
                }
            }
            Text(comment.comment)
                .font(.system(size: 19))
                .lineSpacing(4)
                .lineLimit(3)
                .foregroundStyle(.primary.opacity(scheme == .dark ? 0.88 : 0.84))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack {
                Text(Date(timeIntervalSince1970: Double(comment.updatedAt)), format: .dateTime.year().month().day())
                    .font(.system(size: 14)).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(TVDesignTokens.surface1(for: scheme, reduceTransparency: true))
            } else {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(scheme == .dark ? Color(dokiHex: "0B0C10").opacity(0.42) : Color.white.opacity(0.55))
            }
        }
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(ring, lineWidth: 2.5)
            } else {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
            }
        }
        .shadow(color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
                radius: focused ? 20 : 10, y: focused ? 10 : 5)
        .scaleEffect(focused ? 1.015 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
    }
}

struct SubjectCommentReadingSheet: View {
    let comment: CatalogComment
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    HStack(alignment: .top, spacing: 32) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(comment.authorName).font(.system(size: 36, weight: .semibold)).accessibilityIdentifier("comment-reading-title")
                            HStack(spacing: 24) {
                                if let score = comment.score { Label("\(score) / 10", systemImage: "star.fill").foregroundStyle(DokiTheme.accent) }
                                Text(Date(timeIntervalSince1970: Double(comment.updatedAt)), format: .dateTime.year().month().day()).foregroundStyle(.secondary)
                            }.font(DokiType.caption)
                        }
                        Spacer()
                    }
                    ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph).font(.system(size: 28)).lineSpacing(12)
                            .frame(maxWidth: 1100, alignment: .leading).focusable()
                    }
                }.padding(64)
            }.background(DokiBackground())
        }.frame(width: 1160, height: min(780, max(340, 260 + CGFloat(comment.comment.count / 32 + 1) * 42)))
            .presentationSizing(.fitted)
    }
    private var paragraphs: [String] {
        let characters = Array(comment.comment)
        return stride(from: 0, to: characters.count, by: 260).map { String(characters[$0..<min($0 + 260, characters.count)]) }
    }
}
