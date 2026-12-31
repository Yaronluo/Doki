import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

// MARK: - Category chip

/// A light category chip: selected and focused are separate states. Only the
/// focused chip becomes a solid white system-style pill; unselected chips stay
/// quiet text so the row does not turn into a wall of grey capsules.
struct LibraryCategoryChip: View {
    let title: String
    let count: Int
    let selected: Bool
    let focused: Bool
    let width: CGFloat
    let height: CGFloat
    @Environment(\.colorScheme) private var scheme

    private var labelColor: Color {
        if focused { return TVDesignTokens.focusText(for: scheme) }
        if selected { return TVDesignTokens.selectedText(for: scheme) }
        return Color.primary.opacity(0.76)
    }

    private var countColor: Color {
        if focused { return TVDesignTokens.focusText(for: scheme).opacity(0.62) }
        if selected { return TVDesignTokens.selectedText(for: scheme).opacity(0.66) }
        return Color.primary.opacity(0.45)
    }

    private var fill: Color {
        if focused { return TVDesignTokens.focusFill(for: scheme) }
        if selected { return TVDesignTokens.selectedFill(for: scheme) }
        return .clear
    }

    var body: some View {
        HStack(spacing: LibraryCategoryMetrics.spacing) {
            Text(title)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(labelColor)
                .fixedSize()
            Text(LibraryCategoryMetrics.countText(count))
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(countColor)
                .fixedSize()
        }
        .frame(width: width, height: height)
        .background(Capsule().fill(fill))
        .overlay {
            if selected && !focused && scheme == .dark {
                Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
            }
        }
        .shadow(
            color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
            radius: focused ? 16 : 0,
            y: focused ? 6 : 0
        )
        .contentShape(Capsule())
    }
}

// MARK: - Empty action

/// Centred action for the compact empty state. The native wall owns the focus
/// cell; this view only draws the pill inside it.
struct LibraryEmptyAction: View {
    let title: String
    let systemImage: String
    let focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            TVSurfacePill(title: title, symbol: systemImage, focused: focused, fillsWidth: false)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Poster card

struct LibraryPosterCard: View {
    let entry: LibraryEntry
    var filter: LibraryFilter = .all
    var width: CGFloat = 240
    var trackingMode: Bool = false

    private var focused: Bool {
        // The wall supplies focus through the shared managed-focus environment.
        cardFocused
    }
    @Environment(\.dokiCardFocused) private var cardFocused
    @Environment(\.colorScheme) private var scheme

    private var posterHeight: CGFloat { width * 1.5 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            poster
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.subject.title)
                    .font(DokiType.cardTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: width, height: 56, alignment: .topLeading)
                Text(entry.statusLine ?? " ")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(scheme == .dark ? 0.72 : 0.62))
                    .lineLimit(1)
                    .frame(width: width, height: 24, alignment: .topLeading)
            }
        }
        .frame(width: width, height: posterHeight + 90, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(entry.accessibilityLine))
        .accessibilityHint(Text("确认查看作品预览"))
    }

    private var poster: some View {
        ZStack(alignment: .topTrailing) {
            DokiArtworkView(
                assetName: entry.subject.posterAsset,
                title: entry.subject.title,
                accentHex: entry.subject.accentHex,
                contentMode: .fill,
                remoteURL: entry.subject.preferredCardPosterURL,
                retainWhileLoading: true,
                pixelLimit: DokiArtworkView.cardPosterPixelLimit
            )
            .frame(width: width, height: posterHeight)
            VStack(alignment: .trailing, spacing: 6) {
                if entry.showsCompletedBadge(in: filter) {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                        Text("已看")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Color.black.opacity(0.52), in: Capsule())
                } else if entry.follow == .completed, filter == .all || filter == .today {
                    // Quiet mark so「全部」does not become a wall of badges.
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                }
                if entry.showsTodayBadge(in: filter) {
                    Text("今日")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(DokiTheme.accent.opacity(0.92), in: Capsule())
                }
                if trackingMode, let total = entry.totalEpisodes, total > 0 {
                    Text("追更 \(entry.watchedCount ?? 0)/\(total)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Color.teal.opacity(0.86), in: Capsule())
                }
            }
            .padding(10)
            .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous))
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous)
                    .strokeBorder(TVDesignTokens.focusRing(for: scheme), lineWidth: 3.5)
            } else {
                RoundedRectangle(cornerRadius: DokiTheme.cardRadius, style: .continuous)
                    .strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
            }
        }
        .shadow(
            color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
            radius: focused ? 22 : 10,
            y: focused ? 10 : 5
        )
    }
}

/// Sort chip that sits after the seven category pills. Selecting opens a native
/// sort sheet; the chip itself stays a light capsule like the categories.
struct LibrarySortChip: View {
    let title: String
    let focused: Bool
    let width: CGFloat
    let height: CGFloat
    var symbol: String = "arrow.up.arrow.down"
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
            Text(title)
                .font(.system(size: 21, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(focused ? TVDesignTokens.focusText(for: scheme) : Color.primary.opacity(0.76))
        .frame(width: width, height: height)
        .background(Capsule().fill(focused ? TVDesignTokens.focusFill(for: scheme) : TVDesignTokens.surface1(for: scheme)))
        .overlay {
            if !focused {
                Capsule().strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
            }
        }
        .shadow(
            color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
            radius: focused ? 16 : 4,
            y: focused ? 6 : 2
        )
        .contentShape(Capsule())
    }
}


/// Native sort sheet — mirrors the catalog quick-sort Form, not a custom panel.
struct LibrarySortSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(LibrarySort.allCases) { sort in
                        Button {
                            if model.librarySort != sort {
                                model.librarySort = sort
                                model.libraryCategoryFocus.removeValue(forKey: model.libraryFilter)
                            }
                            dismiss()
                        } label: {
                            HStack {
                                Text(sort.title)
                                Spacer()
                                if model.librarySort == sort {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .accessibilityIdentifier("library-sort-\(sort.rawValue)")
                    }
                } footer: {
                    Text("最近活动按播放与追番最近更新时间；名称按标题排序。")
                }
            }
            .navigationTitle("排序")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

struct LibraryEmptyState: View {
    let title: String
    let message: String
    let symbol: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(DokiTheme.accent.opacity(0.82))
            Text(title)
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(.primary)
            Text(message)
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 760)
        }
        .padding(.horizontal, DokiTheme.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library-empty-note")
    }
}
