import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// The personal destination on Apple TV, unifying account/history pills, 16:9
/// continue watching cards, and the full 7-category「我的追番」poster wall
/// (or a 6-column seasonal showcase when the user has not followed any works).
struct ProfileView: View {
    @Bindable var model: AppModel

    private enum Layout {
        static let sectionHeaderHeight: CGFloat = 42
        static let categoryHeight: CGFloat = 44
        static let categoryGap: CGFloat = 10
        static let posterTopGap: CGFloat = 22
        static let cardWidth: CGFloat = 240
        static let cardHeight: CGFloat = 450
        static let columnGap: CGFloat = 38
        static let rowGap: CGFloat = 40
    }

    var body: some View {
        let navigationExpanded = model.navigationExpanded
        let active = model.profilePath.isEmpty && model.playerRoute == nil && !navigationExpanded
        let counts = model.libraryCounts
        let entries = model.libraryEntries()
        let hasAnyLibrary = (counts[.all] ?? 0) > 0

        PosterPreviewWall(
            model: model,
            tab: .profile,
            sections: sections(counts: counts, entries: entries, hasAnyLibrary: hasAnyLibrary),
            active: active,
            focusID: focusID(entries: entries, hasAnyLibrary: hasAnyLibrary),
            onFocus: { id in
                model.profileFocusID = id
                if let filter = LibraryFilter.allCases.first(where: { LibraryFocus.filterID($0) == id }) {
                    model.libraryFilter = filter
                } else if let subjectID = LibraryFocus.subjectID(from: id),
                          entries.contains(where: { $0.subject.id == subjectID }) {
                    model.libraryCategoryFocus[model.libraryFilter] = id
                }
            },
            onBoundary: model.wallBoundary,
            onViewport: { model.rootHeaderVisible[.profile] = $0 }
        )
        .background(DokiBackground())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $model.librarySortSheetPresented) {
            LibrarySortSheet(model: model)
        }
        .task(id: model.profileContinueItems.map(\.id)) {
            model.prepareContinueWatchingStills()
        }
        .task(id: model.catalogReadIdentity + "|" + model.libraryFilter.rawValue) {
            await model.preloadLibraryEpisodes()
        }
        .task(id: "\(model.hubURLString)|\(focusedLibrarySubjectID(in: entries) ?? "")") {
            await model.scheduleFocusArtworkPreheat(
                centerID: focusedLibrarySubjectID(in: entries),
                wall: entries.map(\.subject)
            )
        }
    }

    private func focusedLibrarySubjectID(in entries: [LibraryEntry]) -> String? {
        guard let focus = model.profileFocusID,
              let subjectID = LibraryFocus.subjectID(from: focus),
              entries.contains(where: { $0.subject.id == subjectID }) else { return nil }
        return subjectID
    }

    // MARK: - Focus

    private func focusID(entries: [LibraryEntry], hasAnyLibrary: Bool) -> String {
        if let id = model.profileFocusID, exists(id, entries: entries, hasAnyLibrary: hasAnyLibrary) {
            return id
        }
        if let item = model.profileContinueItems.first {
            return "profile-continue-\(item.episode.id)"
        }
        if let remembered = model.libraryRememberedFocus(in: entries) {
            return remembered
        }
        if let first = entries.first {
            return first.cardFocusID
        }
        if hasAnyLibrary {
            return LibraryFocus.filterID(model.libraryFilter)
        }
        return "library-empty"
    }

    private func exists(_ id: String, entries: [LibraryEntry], hasAnyLibrary: Bool) -> Bool {
        switch id {
        case "profile-identity", "profile-history":
            return true
        case LibraryFocus.sortID, LibraryFocus.trackingID:
            return hasAnyLibrary
        case "library-empty":
            return entries.isEmpty
        default:
            break
        }
        if LibraryFilter.allCases.contains(where: { LibraryFocus.filterID($0) == id }) {
            return hasAnyLibrary
        }
        if id.hasPrefix("profile-continue-") {
            return model.profileContinueItems.contains { "profile-continue-\($0.episode.id)" == id }
        }
        return entries.contains { $0.cardFocusID == id }
    }

    // MARK: - Sections

    private func sections(
        counts: [LibraryFilter: Int],
        entries: [LibraryEntry],
        hasAnyLibrary: Bool
    ) -> [TVWallSection] {
        var result: [TVWallSection] = [toolsSection(counts: counts)]
        result.append(contentsOf: continueSection)
        result.append(contentsOf: librarySections(counts: counts, entries: entries, hasAnyLibrary: hasAnyLibrary))
        return result
    }

    private func headerSubtitle(counts: [LibraryFilter: Int]) -> String {
        if model.profileIsSignedIn {
            let all = counts[.all] ?? 0
            let watching = counts[.watching] ?? 0
            let planned = counts[.planned] ?? 0
            let completed = counts[.completed] ?? 0
            let summary = "共 \(all) 部 · 在看 \(watching) · 想看 \(planned) · 已看 \(completed)"
            if let username = model.accountStatus?.bangumi?.username ?? model.cachedAccount?.username {
                return "@\(username) · \(summary)"
            }
            return summary
        }
        if model.accountSessionExpired {
            return "登录已失效 · 本机 \(model.profileLocalHistoryCount) 条观看记录"
        }
        return model.profileLocalHistoryCount > 0
            ? "本机 \(model.profileLocalHistoryCount) 条观看记录 · 登录后同步追番"
            : "本机观看记录 · 登录后同步 Bangumi 追番"
    }

    private func toolsSection(counts: [LibraryFilter: Int]) -> TVWallSection {
        let identityWidth = ProfileToolMetrics.identityWidth(
            signedIn: model.profileIsSignedIn,
            name: model.profileDisplayName,
            expired: model.accountSessionExpired
        )
        let historyWidth = ProfileToolMetrics.historyWidth(count: model.profileLocalHistoryCount)
        let gap: CGFloat = 14
        return TVWallSection(
            id: "profile-tools",
            background: AnyView(ProfileHeaderLine(
                subtitle: headerSubtitle(counts: counts),
                trailingReserve: identityWidth + gap + historyWidth + 28
            )),
            backgroundAccessible: true,
            headerHeight: 0,
            size: CGSize(width: identityWidth, height: ProfileToolMetrics.rowHeight),
            gap: gap,
            spacing: 22,
            alignsTrailing: true,
            items: [
                TVWallItem(
                    id: "profile-identity",
                    label: model.profileIsSignedIn
                        ? "账号与同步，\(model.profileDisplayName)"
                        : (model.accountSessionExpired ? "重新登录 Bangumi" : "登录 Bangumi"),
                    width: identityWidth,
                    content: { focused in
                        AnyView(ProfileIdentityPill(model: model, focused: focused))
                    },
                    select: { model.profilePath.append(.bangumiAuth) }
                ),
                TVWallItem(
                    id: "profile-history",
                    label: "播放历史，\(model.historyEntryDetail)",
                    width: historyWidth,
                    content: { focused in
                        AnyView(ProfileHistoryPill(
                            count: model.profileLocalHistoryCount,
                            detail: model.historyEntryDetail,
                            focused: focused
                        ))
                    },
                    select: { model.profilePath.append(.playbackHistory) }
                ),
            ]
        )
    }

    private var continueSection: [TVWallSection] {
        guard !model.profileContinueItems.isEmpty else { return [] }
        let art = continueArtworkSize
        return [
            TVWallSection(
                id: "profile-continue-header",
                header: AnyView(ProfileSectionHeader(
                    title: "继续观看",
                    count: "\(model.profileContinueItems.count) 条"
                )),
                headerHeight: Layout.sectionHeaderHeight
            ),
            TVWallSection(
                id: "profile-continue",
                size: CGSize(width: art.width, height: art.height + ProfileContinueCard.captionHeight),
                gap: 26,
                spacing: 28,
                revealsWholeRow: true,
                items: model.profileContinueItems.map { continueItem($0, artSize: art) }
            ),
        ]
    }

    private var continueArtworkSize: CGSize {
        switch model.profileContinueItems.count {
        case 1: return CGSize(width: 520, height: 292)
        case 2: return CGSize(width: 460, height: 259)
        case 3: return CGSize(width: 430, height: 242)
        default: return CGSize(width: 396, height: 223)
        }
    }

    private func continueItem(_ item: ContinueWatchingItem, artSize: CGSize) -> TVWallItem {
        TVWallItem(
            id: "profile-continue-\(item.episode.id)",
            label: "继续观看 \(item.subject.title)，\(item.episodeLine)\(item.remainingText.map { "，\($0)" } ?? "")",
            menu: [
                TVWallCommand(title: item.playTitle) { model.resume(item) },
            ] + (item.isNextEpisode ? [] : [TVWallCommand(title: "从头播放") {
                    model.presentPlayer(for: item.subject, episode: item.episode, startAt: 0)
                }]) + [
                TVWallCommand(title: "标记本集已看") { model.markWatched(item.episode, watched: true) },
                TVWallCommand(title: "查看详情") {
                    model.transitionSourceID = nil
                    model.profilePath.append(.subject(item.subject.id))
                },
                TVWallCommand(title: "移出继续观看") { model.hideFromContinueWatching(item) },
            ],
            revision: AnyHashable("\(item.episode.id)|\(Int(artSize.width))|\(item.positionSeconds)|\(item.statusBadge ?? "")"),
            focusScale: 1.035,
            content: { focused in
                AnyView(ProfileContinueCard(
                    item: item,
                    stillURL: model.episodeStillURL(subjectID: item.subject.id, episodeID: item.episode.bgmEpisodeId),
                    focused: focused,
                    width: artSize.width,
                    artHeight: artSize.height
                ))
            },
            select: { model.resume(item) }
        )
    }

    // MARK: - Integrated Library

    private func librarySections(
        counts: [LibraryFilter: Int],
        entries: [LibraryEntry],
        hasAnyLibrary: Bool
    ) -> [TVWallSection] {
        guard hasAnyLibrary else {
            return emptySections()
        }

        let hint = "\(model.librarySort.title)\(model.libraryTrackingMode ? " · 追更中" : "")"
        var result: [TVWallSection] = [
            TVWallSection(
                id: "library-head",
                header: AnyView(ProfileSectionHeader(
                    title: "我的追番",
                    count: "共 \(counts[.all] ?? 0) 部",
                    trailingHint: hint
                )),
                headerHeight: Layout.sectionHeaderHeight
            ),
            TVWallSection(
                id: "library-categories",
                headerHeight: 0,
                size: CGSize(width: 140, height: Layout.categoryHeight),
                gap: Layout.categoryGap,
                spacing: 0,
                focusEntryID: LibraryFocus.filterID(model.libraryFilter),
                items: LibraryFilter.allCases.map { tabItem($0, count: counts[$0] ?? 0) } + [sortItem, trackingToggleItem]
            ),
        ]

        if entries.isEmpty {
            result.append(contentsOf: emptySections())
        } else {
            result.append(
                TVWallSection(
                    id: "library-grid",
                    headerHeight: 0,
                    size: CGSize(width: Layout.cardWidth, height: Layout.cardHeight),
                    gap: Layout.columnGap,
                    spacing: Layout.rowGap,
                    grid: true,
                    focusEntryID: model.libraryRememberedFocus(in: entries) ?? entries[0].cardFocusID,
                    posterTopGap: Layout.posterTopGap,
                    revealsWholeRow: true,
                    items: entries.map(card)
                )
            )
        }
        return result
    }

    private var trackingToggleItem: TVWallItem {
        let active = model.libraryTrackingMode
        return TVWallItem(
            id: LibraryFocus.trackingID,
            label: active ? "追更视图已开启" : "开启追更视图",
            focusScale: 1,
            width: 152,
            content: { focused in
                AnyView(LibrarySortChip(
                    title: active ? "追更中" : "追更进度",
                    focused: focused,
                    width: 152,
                    height: Layout.categoryHeight,
                    symbol: active ? "checklist.checked" : "checklist"
                ))
            },
            select: { model.libraryTrackingMode.toggle() }
        )
    }

    private var sortItem: TVWallItem {
        let width = LibraryCategoryMetrics.width(title: model.librarySort.title, count: 0) + 28
        return TVWallItem(
            id: LibraryFocus.sortID,
            label: "排序，\(model.librarySort.title)",
            focusScale: 1,
            width: max(width, 168),
            content: { focused in
                AnyView(LibrarySortChip(
                    title: model.librarySort.title,
                    focused: focused,
                    width: max(width, 168),
                    height: Layout.categoryHeight
                ))
            },
            select: { model.librarySortSheetPresented = true }
        )
    }

    private func tabItem(_ filter: LibraryFilter, count: Int) -> TVWallItem {
        let selected = model.libraryFilter == filter
        let width = LibraryCategoryMetrics.width(for: filter, count: count)
        return TVWallItem(
            id: LibraryFocus.filterID(filter),
            label: "\(filter.title)，\(count) 部",
            focusScale: 1,
            width: width,
            content: { focused in
                AnyView(LibraryCategoryChip(
                    title: filter.title,
                    count: count,
                    selected: selected,
                    focused: focused,
                    width: width,
                    height: Layout.categoryHeight
                ))
            },
            select: { model.libraryFilter = filter }
        )
    }

    private func card(_ entry: LibraryEntry) -> TVWallItem {
        var menu: [TVWallCommand] = []
        if entry.resumeFraction != nil {
            menu.append(TVWallCommand(title: "继续播放") {
                model.playLibraryEntry(entry, fromStart: false)
            })
        }
        menu.append(TVWallCommand(title: "查看详情") { model.openLibrarySubject(entry.subject) })
        menu.append(TVWallCommand(title: entry.playCommandTitle) {
            model.playLibraryEntry(entry, fromStart: true)
        })
        return TVWallItem(
            id: entry.cardFocusID,
            label: entry.accessibilityLine,
            poster: true,
            previewSubjectID: entry.subject.id,
            menu: menu,
            revision: AnyHashable(
                entry.revisionKey + "|" + model.libraryFilter.rawValue
                + "|t\(model.libraryTrackingMode)"
            ),
            content: { _ in
                AnyView(LibraryPosterCard(
                    entry: entry,
                    filter: model.libraryFilter,
                    width: Layout.cardWidth,
                    trackingMode: model.libraryTrackingMode
                ))
            },
            select: { model.selectPoster(entry.subject, in: .profile) }
        )
    }

    private func emptySections() -> [TVWallSection] {
        let spec = model.libraryEmptyStateSpec(for: model.libraryFilter)
        return [
            TVWallSection(
                id: "library-empty-note",
                header: AnyView(LibraryEmptyState(
                    title: spec.title,
                    message: spec.message,
                    symbol: spec.systemImage
                )),
                headerHeight: model.profileContinueItems.isEmpty ? 250 : 210
            ),
            TVWallSection(
                id: "library-empty-action",
                headerHeight: 0,
                size: CGSize(width: 1792, height: 64),
                items: [
                    TVWallItem(
                        id: "library-empty",
                        label: "\(spec.title)，\(spec.primaryAction.title)",
                        focusScale: 1,
                        width: 1792,
                        content: { focused in
                            AnyView(LibraryEmptyAction(
                                title: spec.primaryAction.title,
                                systemImage: spec.primaryAction.systemImage,
                                focused: focused
                            ))
                        },
                        select: {
                            model.performLibraryEmptyAction(spec.primaryAction.action)
                        }
                    )
                ]
            ),
        ]
    }
}
