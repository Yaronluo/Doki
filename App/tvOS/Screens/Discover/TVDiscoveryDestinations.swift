import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct TVDiscoveryDestinationView: View {
    @Bindable var model: AppModel
    let destination: DiscoveryDestinationBrowseModel.Destination
    let route: AppRoute

    @State private var browser: DiscoveryDestinationBrowseModel?
    @State private var focusID: String?
    @State private var previewID: String?
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var active: Bool {
        model.selectedNavigationPath.last == route && model.playerRoute == nil
    }

    private var ambientTint: Color {
        switch destination {
        case .ranking: return TVDesignTokens.rating(for: scheme)
        case .studio(let id):
            if let hex = DiscoveryCuration.studios.first(where: { $0.id == id })?.accentHex {
                return Color(dokiHex: hex)
            }
            return TVDesignTokens.accent(for: scheme)
        case .collection(let id):
            if let hex = DiscoveryCuration.allCollections().first(where: { $0.id == id })?.accentHex {
                return Color(dokiHex: hex)
            }
            return TVDesignTokens.accent(for: scheme)
        case .darkHorses: return Color(dokiHex: "5E8BFF")
        default: return TVDesignTokens.accent(for: scheme)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            PosterPreviewWall(
                model: model,
                tab: model.selectedTab,
                sections: sections,
                active: active,
                focusID: focusID,
                normalTopInset: 0,
                localPreview: $previewID,
                drawsBackdrop: true,
                onFocus: { id in
                    focusID = id
                    if id.hasPrefix("dest-item-") {
                        let subjectID = String(id.dropFirst("dest-item-".count))
                        browser?.nearing(subjectID)
                    }
                },
                onBoundary: { direction in
                    if direction == .down, browser?.error == nil {
                        Task { await browser?.loadMore() }
                    }
                }
            )
            if previewID == nil {
                TVAmbientHeaderBackdrop(tint: ambientTint)
            }
        }
        .task(id: destination) {
            let current: DiscoveryDestinationBrowseModel
            if let existing = browser, existing.destination == destination {
                current = existing
            } else {
                current = DiscoveryDestinationBrowseModel(app: model, destination: destination)
                browser = current
            }
            await current.loadInitialIfNeeded()
            if focusID == nil {
                focusID = current.displayedSubjects.first.map { "dest-item-\($0.id)" } ?? "dest-hide-followed"
            }
        }
    }

    private var sections: [TVWallSection] {
        guard let browser else {
            return [
                TVWallSection(
                    id: "dest-loading",
                    header: AnyView(ProgressView("加载中…").tint(DokiTheme.accent).controlSize(.large).frame(maxWidth: .infinity)),
                    headerHeight: 300
                )
            ]
        }

        var result: [TVWallSection] = []
        result.append(
            TVWallSection(
                id: "dest-header",
                header: AnyView(
                    VStack(alignment: .leading, spacing: 8) {
                        Text(browser.title)
                            .font(DokiType.pageTitle)
                        if !browser.subtitle.isEmpty {
                            Text(browser.subtitle)
                                .font(DokiType.body)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.horizontal, 64)
                    .padding(.bottom, 14)
                ),
                headerHeight: 170
            )
        )

        var controls: [TVWallItem] = []
        if browser.showsSortMenu {
            for sort in DiscoveryStudioSort.allCases {
                controls.append(
                    TVWallItem.control(
                        "dest-sort-\(sort.rawValue)",
                        title: sort.title,
                        symbol: browser.studioSort == sort ? "checkmark" : nil,
                        selected: browser.studioSort == sort
                    ) {
                        Task { await browser.updateStudioSort(sort) }
                    }
                )
            }
        }
        controls.append(
            TVWallItem.control(
                "dest-hide-followed",
                title: "隐藏已追",
                symbol: browser.hideFollowed ? "eye.slash.fill" : "eye",
                selected: browser.hideFollowed
            ) {
                browser.hideFollowed.toggle()
            }
        )
        result.append(
            TVWallSection(
                id: "dest-controls",
                headerHeight: 12,
                size: CGSize(width: 210, height: 64),
                spacing: 24,
                items: controls
            )
        )

        if !browser.displayedSubjects.isEmpty {
            let items = browser.displayedSubjects.enumerated().map { index, subject -> TVWallItem in
                if browser.showsRankBadges {
                    let rank = index + 1
                    return TVWallItem(
                        id: "dest-item-\(subject.id)",
                        label: "第 \(rank) 名，\(subject.title)",
                        poster: true,
                        previewSubjectID: subject.id,
                        revision: AnyHashable("rank|\(rank)|\(subject.id)|\(subject.title)|\(subject.preferredCardPosterURL?.absoluteString ?? "")"),
                        content: { _ in
                            AnyView(
                                DokiPosterTile(
                                    subject: subject,
                                    watched: subject.followState == .completed,
                                    width: 230,
                                    detail: subject.year > 0 ? String(subject.year) : nil,
                                    rating: subject.rating,
                                    focusRing: TVDesignTokens.adaptivePosterFocusRing
                                )
                                .overlay(alignment: .topLeading) {
                                    TVRankBadgePill(rank: rank)
                                        .padding(10)
                                        .allowsHitTesting(false)
                                }
                            )
                        },
                        select: {
                            focusID = "dest-item-\(subject.id)"
                            if previewID == nil {
                                withAnimation(PosterPreviewMotion.animation(reduced: reduceMotion)) {
                                    previewID = subject.id
                                }
                            } else {
                                model.transitionSourceID = nil
                                model.pushSubjectRoute(.subject(subject.id))
                            }
                        }
                    )
                }
                let detail = subject.year > 0 ? String(subject.year) : nil
                return TVWallItem.poster(
                    subject,
                    prefix: "dest-item",
                    detail: detail,
                    rating: subject.rating,
                    focusRing: TVDesignTokens.adaptivePosterFocusRing
                ) {
                    focusID = "dest-item-\(subject.id)"
                    if previewID == nil {
                        withAnimation(PosterPreviewMotion.animation(reduced: reduceMotion)) {
                            previewID = subject.id
                        }
                    } else {
                        model.transitionSourceID = nil
                        model.pushSubjectRoute(.subject(subject.id))
                    }
                }
            }
            result.append(TVWallSection(id: "dest-grid", grid: true, revealsWholeRow: true, items: items))
        }

        if let error = browser.error {
            result.append(
                TVWallSection(
                    id: "dest-error",
                    header: AnyView(Text(error).font(DokiType.caption).padding(24)),
                    headerHeight: 70,
                    size: CGSize(width: 240, height: 64),
                    items: [.control("dest-retry", title: "重试", symbol: "arrow.clockwise") {
                        Task { await browser.loadMore() }
                    }]
                )
            )
        } else if browser.isLoading {
            result.append(
                TVWallSection(
                    id: "dest-paging",
                    header: AnyView(ProgressView().tint(DokiTheme.accent).controlSize(.large).frame(maxWidth: .infinity)),
                    headerHeight: 100
                )
            )
        } else if browser.displayedSubjects.isEmpty {
            result.append(
                TVWallSection(
                    id: "dest-empty",
                    header: AnyView(
                        Text(browser.hideFollowed ? "已隐藏全部已追作品" : "暂无作品")
                            .font(DokiType.body)
                            .padding(64)
                    ),
                    headerHeight: 120
                )
            )
        }

        return result
    }
}

struct TVDiscoveryAllCollectionsView: View {
    @Bindable var model: AppModel
    @State private var focusID: String?

    private let collections = DiscoveryCuration.allCollections()
    private var active: Bool { model.discoverPath.last == .discoveryAllCollections && model.playerRoute == nil }

    private var collectionRows: [(collection: DiscoveryEditorialCollection, subjects: [Subject])] {
        collections.map { collection in
            let ids = model.curatedCollectionItems[collection.id] ?? []
            let subjects = ids.compactMap { model.subject(id: $0) ?? model.catalogSubjects[$0] }
            return (collection, subjects)
        }
    }

    private var collectionCovers: [Subject?] {
        DiscoveryCuration.distinctCollectionCovers(for: collectionRows.map(\.subjects))
    }

    var body: some View {
        ZStack {
            DokiBackground().ignoresSafeArea()
            TVContentWall(
                sections: sections,
                active: active,
                focusID: focusID ?? collections.first.map { "all-col-\($0.id)" },
                onFocus: { focusID = $0 },
                onBoundary: { _ in }
            )
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .task { await model.loadCollectionPreviewsIfNeeded() }
    }

    private var sections: [TVWallSection] {
        [
            TVWallSection(
                id: "all-col-header",
                header: AnyView(
                    Text("全部策展特辑")
                        .font(DokiType.pageTitle)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(.horizontal, 64)
                        .padding(.bottom, 12)
                ),
                headerHeight: 150
            ),
            TVWallSection(
                id: "all-col-grid",
                size: TVEditorialCollectionCard.size,
                gap: 36,
                spacing: 36,
                grid: true,
                items: collectionRows.enumerated().map { index, row in
                    TVWallItem(
                        id: "all-col-\(row.collection.id)",
                        label: row.collection.title,
                        focusScale: 1.04
                    ) { focused in
                        AnyView(TVEditorialCollectionCard(
                            collection: row.collection,
                            subjects: row.subjects,
                            coverSubject: collectionCovers[index],
                            focused: focused,
                            model: model
                        ))
                    } select: {
                        model.discoverPath.append(.discoveryCollection(row.collection.id))
                    }
                }
            )
        ]
    }
}
