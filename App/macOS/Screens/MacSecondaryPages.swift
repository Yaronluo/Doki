import AppKit
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

// MARK: - Discovery Destination (Collections / Studios / Rankings / Dark Horses)

struct MacDiscoveryDestinationView: View {
    @Bindable var model: AppModel
    let destination: DiscoveryDestinationBrowseModel.Destination

    @AppStorage("doki.mac.destination.listMode") private var listMode = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    @State private var browser: DiscoveryDestinationBrowseModel?
    @State private var measuredWidth: CGFloat = 1000

    private var layoutMetrics: (columns: Int, width: CGFloat, height: CGFloat) {
        MacCatalogLogic.cardSize(for: measuredWidth)
    }

    private var activeGridColumns: Int {
        listMode ? MacCatalogLogic.listColumns(for: measuredWidth) : layoutMetrics.columns
    }

    var body: some View {
        let metrics = layoutMetrics
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if let browser {
                    heroHeader(browser)

                    if browser.displayedSubjects.isEmpty {
                        SharedBrowseStateView(
                            isLoading: browser.isLoading,
                            error: browser.error,
                            isEmpty: true,
                            emptyTitle: browser.hideFollowed ? "已隐藏全部已追作品" : "暂无作品",
                            emptySystemImage: "square.grid.2x2",
                            emptyDescription: browser.hideFollowed ? "取消“隐藏已追”筛选即可恢复完整列表。" : "内容会在后台自动更新，请稍后再看。",
                            retry: { Task { await browser.loadMore() } }
                        )
                        .padding(.horizontal, MacDesignTokens.horizontalInset)
                    } else if listMode {
                        let listCols = MacCatalogLogic.listColumns(for: measuredWidth)
                        let subjects = GridRowAlignment.visibleItems(
                            browser.displayedSubjects,
                            columns: listCols,
                            hasMore: browser.hasMore
                        )
                        let rows = MacGridRows.chunk(subjects, columns: listCols)
                        let nearEndIDs = GridRowAlignment.nearEndIDs(in: subjects, columns: listCols, preloadRows: 2)
                        ForEach(rows) { row in
                            HStack(alignment: .top, spacing: 16) {
                                ForEach(row.items) { subject in
                                    MacCatalogRichCard(
                                        subject: subject,
                                        model: model,
                                        followBadgeTitle: followTitle(for: subject),
                                        synopsis: MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))
                                    )
                                }
                                if row.items.count < listCols {
                                    ForEach(0..<(listCols - row.items.count), id: \.self) { _ in
                                        Color.clear.frame(maxWidth: .infinity)
                                    }
                                }
                            }
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                            .onAppear {
                                if let last = row.items.last, nearEndIDs.contains(last.id) {
                                    browser.nearing(last.id, columns: listCols)
                                }
                            }
                        }
                    } else {
                        let subjects = GridRowAlignment.visibleItems(
                            browser.displayedSubjects,
                            columns: metrics.columns,
                            hasMore: browser.hasMore
                        )
                        let rows = MacGridRows.chunk(subjects, columns: metrics.columns)
                        let nearEndIDs = GridRowAlignment.nearEndIDs(in: subjects, columns: metrics.columns, preloadRows: 2)
                        ForEach(rows) { row in
                            HStack(alignment: .top, spacing: 18) {
                                ForEach(Array(row.items.enumerated()), id: \.element.id) { offset, subject in
                                    let rank = row.startIndex + offset + 1
                                    MacPosterCard(
                                        subject: subject,
                                        width: metrics.width,
                                        height: metrics.height,
                                        model: model,
                                        subtitle: browser.showsRankBadges
                                            ? "#\(rank) · \(subject.year > 0 ? String(subject.year) : "经典")"
                                            : nil,
                                        isFollowed: isFollowed(subject)
                                    )
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                            .padding(.bottom, 4)
                            .onAppear {
                                if let last = row.items.last, nearEndIDs.contains(last.id) {
                                    browser.nearing(last.id, columns: metrics.columns)
                                }
                            }
                        }
                    }

                    if browser.isLoading && !browser.displayedSubjects.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            if listMode {
                                MacRichCardSkeletonRow(columns: MacCatalogLogic.listColumns(for: measuredWidth))
                            } else {
                                MacPosterSkeletonRow(
                                    columns: metrics.columns,
                                    cardWidth: metrics.width,
                                    cardHeight: metrics.height
                                )
                            }
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在加载更多…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                        }
                        .padding(.horizontal, MacDesignTokens.horizontalInset)
                    } else if let error = browser.error, !browser.displayedSubjects.isEmpty {
                        HStack {
                            Text(error).font(.caption).foregroundStyle(.secondary)
                            Button("重试") { Task { await browser.loadMore() } }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                } else {
                    ProgressView("加载中…")
                        .frame(maxWidth: .infinity, minHeight: 280)
                }
            }
            .padding(.top, 20)
            .padding(.bottom, 44)
        }
        .macPreserveScrollOffset()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width > 100, abs(width - measuredWidth) > 1 {
                measuredWidth = width
            }
        }
        .dokiScrollActivity()
        .background {
            MacAmbientHeaderBackdrop(
                subject: browser?.displayedSubjects.first,
                bloomHeight: 300,
                lightStrength: 0.22,
                darkStrength: 0.44
            )
        }
        .macPageChrome(.standard(title: browser?.title ?? "精选列表"))
        .toolbar {
            if let browser {
                ToolbarItemGroup(placement: .primaryAction) {
                    if browser.showsSortMenu {
                        Picker("排序", selection: Binding(
                            get: { browser.studioSort },
                            set: { next in Task { await browser.updateStudioSort(next) } }
                        )) {
                            ForEach(DiscoveryStudioSort.allCases) { sort in
                                Text(sort.title).tag(sort)
                            }
                        }
                    }

                    Toggle(isOn: Binding(
                        get: { browser.hideFollowed },
                        set: { browser.hideFollowed = $0 }
                    )) {
                        Label("隐藏已追", systemImage: browser.hideFollowed ? "eye.slash.fill" : "eye.slash")
                    }

                    Picker("视图", selection: $listMode) {
                        Label("海报墙", systemImage: "square.grid.2x2").tag(false)
                        Label("列表", systemImage: "list.bullet.rectangle").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 92)
                }
            }
        }
        .accessibilityIdentifier("discovery-destination-root")
        .task(id: destination) {
            let current: DiscoveryDestinationBrowseModel
            if let existing = browser, existing.destination == destination {
                current = existing
            } else {
                current = DiscoveryDestinationBrowseModel(app: model, destination: destination)
                browser = current
            }
            await current.loadInitialIfNeeded()
        }
    }

    private func heroHeader(_ browser: DiscoveryDestinationBrowseModel) -> some View {
        HStack(alignment: .bottom, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(browser.title)
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.4)
                if !browser.subtitle.isEmpty {
                    Text(browser.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if browser.hideFollowed {
                    Text("已过滤你的在追与收藏作品")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(MacDesignTokens.accent(for: scheme))
                }
            }
            Spacer(minLength: 12)
            if !browser.displayedSubjects.isEmpty {
                Text("共 \(browser.displayedSubjects.count) 部")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                        in: Capsule()
                    )
            }
        }
        .padding(.horizontal, MacDesignTokens.horizontalInset)
    }

    private func isFollowed(_ subject: Subject) -> Bool {
        if model.followOverrides[subject.id] != nil {
            return model.resolvedFollowState(for: subject.id) == .watching
        }
        if model.accountCollectionIDs.contains(subject.id) {
            return model.resolvedFollowState(for: subject.id) == .watching
        }
        return false
    }

    private func followTitle(for subject: Subject) -> String? {
        guard model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id) else {
            return nil
        }
        return model.resolvedFollowState(for: subject.id).title
    }
}

// MARK: - Discovery Shelf ("查看全部")

struct MacDiscoveryShelfView: View {
    @Bindable var model: AppModel
    let shelfID: String

    @AppStorage("doki.mac.shelf.listMode") private var listMode = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    @State private var browse: DiscoveryBrowseModel?
    @State private var measuredWidth: CGFloat = 1000

    private var layoutMetrics: (columns: Int, width: CGFloat, height: CGFloat) {
        MacCatalogLogic.cardSize(for: measuredWidth)
    }

    private var activeGridColumns: Int {
        listMode ? MacCatalogLogic.listColumns(for: measuredWidth) : layoutMetrics.columns
    }

    var body: some View {
        let metrics = layoutMetrics
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if let browse {
                    HStack(alignment: .firstTextBaseline) {
                        Text(browse.title)
                            .font(.system(size: 26, weight: .bold))
                            .tracking(-0.4)
                        Spacer()
                        if !browse.subjects.isEmpty {
                            Text("已载入 \(browse.subjects.count) 部")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, MacDesignTokens.horizontalInset)

                    if browse.subjects.isEmpty {
                        SharedBrowseStateView(
                            isLoading: browse.isLoading,
                            error: browse.error,
                            isEmpty: true,
                            emptyTitle: "暂无内容",
                            emptySystemImage: "square.grid.2x2",
                            emptyDescription: "内容会在后台自动更新，请稍后再看。",
                            retry: { Task { await browse.loadMore() } }
                        )
                        .padding(.horizontal, MacDesignTokens.horizontalInset)
                    } else if listMode {
                        let listCols = MacCatalogLogic.listColumns(for: measuredWidth)
                        let subjects = GridRowAlignment.visibleItems(
                            browse.subjects,
                            columns: listCols,
                            hasMore: browse.hasMore
                        )
                        let rows = MacGridRows.chunk(subjects, columns: listCols)
                        let nearEndIDs = GridRowAlignment.nearEndIDs(in: subjects, columns: listCols, preloadRows: 2)
                        ForEach(rows) { row in
                            HStack(alignment: .top, spacing: 16) {
                                ForEach(row.items) { subject in
                                    MacCatalogRichCard(
                                        subject: subject,
                                        model: model,
                                        synopsis: MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))
                                    )
                                }
                                if row.items.count < listCols {
                                    ForEach(0..<(listCols - row.items.count), id: \.self) { _ in
                                        Color.clear.frame(maxWidth: .infinity)
                                    }
                                }
                            }
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                            .onAppear {
                                if let last = row.items.last, nearEndIDs.contains(last.id) {
                                    browse.nearing(last.id)
                                }
                            }
                        }
                    } else {
                        let subjects = GridRowAlignment.visibleItems(
                            browse.subjects,
                            columns: metrics.columns,
                            hasMore: browse.hasMore
                        )
                        let rows = MacGridRows.chunk(subjects, columns: metrics.columns)
                        let nearEndIDs = GridRowAlignment.nearEndIDs(in: subjects, columns: metrics.columns, preloadRows: 2)
                        ForEach(rows) { row in
                            HStack(alignment: .top, spacing: 18) {
                                ForEach(row.items) { subject in
                                    MacPosterCard(
                                        subject: subject,
                                        width: metrics.width,
                                        height: metrics.height,
                                        model: model
                                    )
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                            .padding(.bottom, 4)
                            .onAppear {
                                if let last = row.items.last, nearEndIDs.contains(last.id) {
                                    browse.nearing(last.id)
                                }
                            }
                        }
                    }

                    if browse.isLoading && !browse.subjects.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            if listMode {
                                MacRichCardSkeletonRow(columns: MacCatalogLogic.listColumns(for: measuredWidth))
                            } else {
                                MacPosterSkeletonRow(
                                    columns: metrics.columns,
                                    cardWidth: metrics.width,
                                    cardHeight: metrics.height
                                )
                            }
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在加载更多…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                        }
                        .padding(.horizontal, MacDesignTokens.horizontalInset)
                    }
                } else {
                    ProgressView("加载中…")
                        .frame(maxWidth: .infinity, minHeight: 280)
                }
            }
            .padding(.top, 20)
            .padding(.bottom, 44)
        }
        .macPreserveScrollOffset()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width > 100, abs(width - measuredWidth) > 1 {
                measuredWidth = width
            }
        }
        .dokiScrollActivity()
        .background {
            MacAmbientHeaderBackdrop(subject: browse?.subjects.first, bloomHeight: 280)
        }
        .macPageChrome(.standard(title: browse?.title ?? "专题货架"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker("视图", selection: $listMode) {
                    Label("海报墙", systemImage: "square.grid.2x2").tag(false)
                    Label("列表", systemImage: "list.bullet.rectangle").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 92)
            }
        }
        .accessibilityIdentifier("discovery-shelf-\(shelfID)")
        .onChange(of: activeGridColumns) { _, cols in
            browse?.setColumns(cols)
        }
        .task(id: shelfID) {
            let current: DiscoveryBrowseModel
            if let existing = browse, existing.shelfID == shelfID {
                current = existing
            } else {
                current = DiscoveryBrowseModel(app: model, shelfID: shelfID)
                browse = current
            }
            current.setColumns(activeGridColumns)
            await current.loadInitialIfNeeded()
        }
    }
}

// MARK: - All Editorial Collections

struct MacDiscoveryAllCollectionsView: View {
    @Bindable var model: AppModel
    private let collections = DiscoveryCuration.allCollections()

    private var collectionRows: [(collection: DiscoveryEditorialCollection, subjects: [Subject])] {
        collections.map { collection in
            let ids = model.curatedCollectionItems[collection.id] ?? []
            let subjects = ids.compactMap { model.subject(id: $0) ?? model.catalogSubjects[$0] }
            return (collection, subjects)
        }
    }

    var body: some View {
        ScrollView {
            let rows = collectionRows
            let covers = DiscoveryCuration.distinctCollectionCovers(for: rows.map(\.subjects))

            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Doki 策展特辑")
                        .font(.system(size: 28, weight: .bold))
                        .tracking(-0.4)
                    Text("按观影心情、年代与主题精选的专题片单")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 300, maximum: 380), spacing: 18)],
                    spacing: 18
                ) {
                    ForEach(Array(rows.enumerated()), id: \.element.collection.id) { index, row in
                        SharedEditorialCollectionCard(
                            collection: row.collection,
                            subjects: row.subjects,
                            coverSubject: covers[index],
                            width: 316,
                            model: model
                        )
                    }
                }
            }
            .padding(.horizontal, MacDesignTokens.horizontalInset)
            .padding(.top, 20)
            .padding(.bottom, 44)
        }
        .macPreserveScrollOffset()
        .dokiScrollActivity()
        .background {
            MacAmbientHeaderBackdrop(subject: collectionRows.first?.subjects.first, bloomHeight: 280)
        }
        .macPageChrome(.standard(title: "全部策展特辑"))
        .task { await model.loadCollectionPreviewsIfNeeded() }
        .accessibilityIdentifier("discovery-all-collections-root")
    }
}

// MARK: - Creator / Character Detail

struct MacCreditDetailView: View {
    @Bindable var model: AppModel
    let creditID: Int
    let character: Bool
    private let skipAutoLoad: Bool

    @AppStorage("doki.mac.credit.viewMode") private var storedViewMode = CreditWorksViewMode.timeline.rawValue
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var data: CreditDetailModel
    @State private var showBio = false
    @State private var measuredWidth: CGFloat = 1000
    @State private var extractor = SubjectPosterColorExtractor.shared
    #if DEBUG
    @State private var didAutoOpenBio = false
    #endif

    init(
        model: AppModel,
        creditID: Int,
        character: Bool,
        seededData: CreditDetailModel? = nil
    ) {
        self._model = Bindable(model)
        self.creditID = creditID
        self.character = character
        self.skipAutoLoad = seededData != nil
        self._data = State(initialValue: seededData ?? CreditDetailModel())
    }

    private var viewMode: CreditWorksViewMode {
        CreditWorksViewMode(rawValue: storedViewMode) ?? .timeline
    }

    private var viewModeBinding: Binding<CreditWorksViewMode> {
        Binding(
            get: { viewMode },
            set: { storedViewMode = $0.rawValue }
        )
    }

    private var profileTitle: String {
        data.detail?.name
            ?? DiscoveryCuration.creators.first { $0.personID == creditID }?.name
            ?? (character ? "角色详情" : "创作者详情")
    }

    private var watchedCount: Int {
        data.watchedCount(model: model)
    }

    private var castEntries: [CharacterCastEntry] {
        if data.hasCastMetadata { return data.voiceActors }
        return data.actors.map { CharacterCastEntry(credit: $0) }
    }

    private var castNote: String? {
        guard data.hasCastMetadata, data.voiceActors.count > 1 else { return nil }
        return "同一角色的幼年、成年或不同配音版本可能由不同声优饰演。"
    }

    private var themeAnchorSubject: Subject? {
        data.collageWorks.first ?? data.works.first
    }

    private var layoutMetrics: (columns: Int, width: CGFloat, height: CGFloat) {
        MacCatalogLogic.cardSize(for: measuredWidth)
    }

    var body: some View {
        let metrics = layoutMetrics
        let canvasBase = MacDesignTokens.canvas(for: scheme, pureBlack: pureBlack)
        let filteredWorks = data.filteredWorks(model: model)
        let yearGroups = data.timelineYearGroups(model: model)

        ScrollView {
            ZStack(alignment: .top) {
                DokiCreditCollageBackdrop(
                    works: data.collageWorks,
                    baseColor: canvasBase,
                    style: .wideRightFeathered,
                    usesFixtures: model.usesFixtures,
                    darkCanvas: scheme == .dark
                )
                .frame(height: 336)

                LazyVStack(alignment: .leading, spacing: 26) {
                    profileHeader
                        .padding(.horizontal, MacDesignTokens.horizontalInset)
                        .padding(.top, 64)

                    if character && !castEntries.isEmpty {
                        voiceActorsSection
                    }

                    if let error = data.error {
                        SharedBrowseStateView(
                            isLoading: false,
                            error: error,
                            isEmpty: data.works.isEmpty,
                            emptyTitle: "加载失败",
                            emptySystemImage: "wifi.exclamationmark",
                            emptyDescription: error,
                            retry: { Task { await data.load(model: model, id: creditID, character: character, force: true) } }
                        )
                        .padding(.horizontal, MacDesignTokens.horizontalInset)
                    } else if data.loading && data.works.isEmpty {
                        ProgressView("正在加载作品…")
                            .frame(maxWidth: .infinity, minHeight: 220)
                    } else if !data.works.isEmpty {
                        worksToolbar(shownCount: filteredWorks.count)
                            .padding(.horizontal, MacDesignTokens.horizontalInset)

                        if filteredWorks.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                    .font(.system(size: 28))
                                    .foregroundStyle(.secondary)
                                Text("当前筛选条件下没有作品")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Button("重置筛选") {
                                    data.resetFilters()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .frame(maxWidth: .infinity, minHeight: 160)
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                        } else if viewMode == .timeline {
                            let useTwoColumns = measuredWidth >= 1140
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(yearGroups.enumerated()), id: \.element.id) { index, group in
                                    let shouldPrefetch = data.sortMode == .newest && (group.year == nil || index >= max(0, yearGroups.count - 2))
                                    MacCreditTimelineYearSection(
                                        group: group,
                                        isFirst: index == 0,
                                        isLast: index == yearGroups.count - 1,
                                        twoColumns: useTwoColumns,
                                        model: model,
                                        scheme: scheme,
                                        reduceTransparency: reduceTransparency,
                                        enrichmentTick: data.enrichmentTick,
                                        onNeedsEnrichment: { _ = data.enrichNextBatchIfNeeded(model: model) }
                                    )
                                    .task(id: shouldPrefetch ? data.enrichmentTick : -1) {
                                        if shouldPrefetch {
                                            _ = data.enrichNextBatchIfNeeded(model: model)
                                        }
                                    }
                                }
                                if data.hasPendingEnrichment {
                                    enrichmentFooter
                                        .padding(.top, 12)
                                }
                            }
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                        } else {
                            let rows = MacGridRows.chunk(filteredWorks, columns: metrics.columns)
                            ForEach(rows) { row in
                                let shouldPrefetch = row.items.contains {
                                    ($0.airDate ?? "").isEmpty && $0.year == 0
                                }
                                HStack(alignment: .top, spacing: 18) {
                                    ForEach(row.items) { subject in
                                        MacPosterCard(
                                            subject: subject,
                                            width: metrics.width,
                                            height: metrics.height,
                                            model: model,
                                            subtitle: data.cardSubtitle(for: subject, followTitle: statusLine(for: subject))
                                        )
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, MacDesignTokens.horizontalInset)
                                .padding(.bottom, 4)
                                .task(id: shouldPrefetch ? data.enrichmentTick : -1) {
                                    if shouldPrefetch {
                                        data.enrichNextBatchIfNeeded(model: model)
                                    }
                                }
                            }
                            if data.hasPendingEnrichment {
                                enrichmentFooter
                                    .padding(.horizontal, MacDesignTokens.horizontalInset)
                            }
                        }
                    } else {
                        ContentUnavailableView("暂无关联动画作品", systemImage: "person.fill")
                            .frame(maxWidth: .infinity, minHeight: 200)
                    }
                }
                .padding(.bottom, 56)
            }
        }
        .macPreserveScrollOffset()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width > 100, abs(width - measuredWidth) > 1 {
                measuredWidth = width
            }
        }
        .dokiScrollActivity()
        .background {
            MacAmbientHeaderBackdrop(subject: themeAnchorSubject, bloomHeight: 420)
        }
        .macImmersiveScrollChrome(title: profileTitle, threshold: 210)
        .accessibilityIdentifier("credit-detail-root")
        .task(id: "\(creditID)-\(character)-\(model.catalogReadIdentity)") {
            guard !skipAutoLoad else { return }
            await data.load(model: model, id: creditID, character: character)
        }
        .task(id: themeAnchorSubject?.id ?? "none") {
            if let anchor = themeAnchorSubject {
                await extractor.primeIfNeeded(for: anchor)
            }
        }
        #if DEBUG
        .task(id: "auto-open-bio-\(creditID)") {
            guard ProcessInfo.processInfo.arguments.contains("--demo-open-bio"), !didAutoOpenBio else { return }
            didAutoOpenBio = true
            try? await Task.sleep(for: .seconds(2))
            showBio = true
        }
        #endif
        .sheet(isPresented: $showBio) {
            MacCreditBioSheet(
                model: model,
                creditID: creditID,
                character: character,
                detail: data.detail,
                worksCount: data.works.count,
                watchedCount: watchedCount,
                fallbackName: DiscoveryCuration.creators.first { $0.personID == creditID }?.name ?? (character ? "角色" : "创作者")
            )
        }
    }

    private func statusLine(for subject: Subject) -> String? {
        if model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id) {
            return model.resolvedFollowState(for: subject.id).title
        }
        return nil
    }

    private var enrichmentFooter: some View {
        HStack(spacing: 8) {
            if data.isEnrichingMetadata {
                ProgressView()
                    .controlSize(.small)
                Text("正在补全更早作品的封面与年份…")
            } else {
                Image(systemName: "clock.arrow.circlepath")
                Text("继续下滑补全剩余 \(data.pendingEnrichmentCount) 部作品资料")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .task(id: data.enrichmentTick) {
            _ = data.enrichNextBatchIfNeeded(model: model)
        }
        .accessibilityIdentifier("credit-enrichment-footer")
    }

    private func worksToolbar(shownCount: Int) -> some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 8) {
                Text(character ? "登场动画" : "参与动画作品")
                    .font(.title3.weight(.bold))
                Text(data.hasActiveFilters ? "\(shownCount) / \(data.works.count)" : "\(data.works.count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(
                        MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                        in: Capsule()
                    )

                if data.hasActiveFilters {
                    Button("重置筛选") {
                        data.resetFilters()
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacDesignTokens.accent(for: scheme))
                }
            }

            Spacer(minLength: 12)

            Menu {
                Section("排序") {
                    ForEach(CreditWorksSort.allCases) { sort in
                        Button {
                            data.sortMode = sort
                        } label: {
                            if data.sortMode == sort {
                                Label(sort.title, systemImage: "checkmark")
                            } else {
                                Text(sort.title)
                            }
                        }
                    }
                }

                Section("筛选") {
                    if watchedCount > 0 || data.watchedOnly {
                        Button {
                            data.watchedOnly.toggle()
                        } label: {
                            Label(
                                "仅看在追 / 已看",
                                systemImage: data.watchedOnly ? "checkmark.circle.fill" : "eye"
                            )
                        }
                    }

                    if !data.availableRoleFilters.isEmpty {
                        Menu("按职务筛选") {
                            Button {
                                data.roleFilter = nil
                            } label: {
                                if data.roleFilter == nil {
                                    Label("全部职务", systemImage: "checkmark")
                                } else {
                                    Text("全部职务")
                                }
                            }
                            ForEach(data.availableRoleFilters, id: \.self) { bucket in
                                Button {
                                    data.roleFilter = bucket
                                } label: {
                                    if data.roleFilter == bucket {
                                        Label(bucket, systemImage: "checkmark")
                                    } else {
                                        Text(bucket)
                                    }
                                }
                            }
                        }
                    }

                    if data.hasActiveFilters {
                        Button("重置筛选") {
                            data.resetFilters()
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.caption.weight(.semibold))
                    Text(filterButtonLabel)
                        .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(
                        data.hasActiveFilters
                            ? MacDesignTokens.accent(for: scheme).opacity(0.6)
                            : MacDesignTokens.hairline(for: scheme, hovering: false),
                        lineWidth: 0.75
                    )
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityIdentifier("credit-filter-menu")

            Picker("视图模式", selection: viewModeBinding) {
                ForEach(CreditWorksViewMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 144)
            .accessibilityIdentifier("credit-view-mode-picker")
        }
    }

    private var filterButtonLabel: String {
        if let role = data.roleFilter {
            return data.watchedOnly ? "\(role) · 已看" : role
        }
        if data.watchedOnly {
            return "在追 / 已看"
        }
        return data.sortMode.title
    }

    private var voiceActorsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            MacShelfHeader(title: "配音声优", badge: "\(castEntries.count)")

            if let castNote {
                Text(castNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, MacDesignTokens.horizontalInset)
            }

            MacHorizontalRail {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(castEntries) { entry in
                        MacCreditActorCard(actor: entry.credit, detail: entry.detail, model: model)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var profileHeader: some View {
        let rawImage = [data.detail?.images?.large, data.detail?.images?.medium, data.detail?.images?.small]
            .compactMap(CatalogSubject.approvedImage)
            .first?
            .absoluteString
        let avatarURL = rawImage.flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
            ?? model.curatedCreatorAvatars[creditID]
            ?? DiscoveryCuration.creators.first { $0.personID == creditID }?
                .defaultAvatarURL
                .flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
        let name = profileTitle
        let summary = data.summaryParagraphs.prefix(2).joined(separator: " ")
        let careers = data.localizedCareers
        let facts = Array(data.displayFacts.prefix(3))
        let accent = MacDesignTokens.accent(for: scheme)
        let roleTint = character ? accent : Color(dokiHex: "6B8CFF")
        let portraitShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        return HStack(alignment: .top, spacing: 26) {
            DokiPersonAvatarView(
                title: name,
                remoteURL: model.usesFixtures ? nil : avatarURL,
                minimumShortEdge: 380,
                pixelLimit: 560
            )
            .frame(width: 136, height: 180)
            .clipShape(portraitShape)
            .overlay {
                portraitShape.strokeBorder(
                    Color.white.opacity(scheme == .dark ? 0.22 : 0.65),
                    lineWidth: 1
                )
            }
            .shadow(color: .black.opacity(scheme == .dark ? 0.42 : 0.16), radius: 20, y: 10)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(roleTint)
                        .frame(width: 7, height: 7)
                    Text(character ? "登场角色" : (careers.isEmpty ? "声优 · 制作人员" : careers.prefix(3).joined(separator: " · ")))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }

                Text(name)
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-0.5)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    if !data.works.isEmpty {
                        Text(character ? "登场 \(data.works.count) 部动画" : "参与 \(data.works.count) 部动画")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }

                    if watchedCount > 0 {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text("在追/已看 \(watchedCount) / \(data.works.count) 部")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                    }
                }
                .lineLimit(1)

                if !facts.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(facts) { fact in
                            MacSheetMetaChip(title: "\(fact.label) \(fact.value)")
                        }
                    }
                }

                if !summary.isEmpty {
                    let fullBio = data.summaryParagraphs.joined(separator: "\n\n")
                    let creditEntityType: AITranslationEntityType = character ? .characterBio : .personBio
                    let creditEntityKey = "\(character ? "char" : "person")-\(creditID)"
                    let creditGlossary = AITranslationGlossaryBuilder.forCredit(
                        name: name,
                        originalName: data.detail?.name,
                        works: data.works
                    )
                    let displayedBio = model.ai.isShowingTranslatedMetadata(
                        entityType: creditEntityType,
                        entityID: creditEntityKey,
                        sourceText: fullBio
                    ) ? (model.ai.cachedTranslation(
                        entityType: creditEntityType,
                        entityID: creditEntityKey,
                        sourceText: fullBio
                    ) ?? summary) : summary
                    let bioMaxWidth = min(540, max(360, measuredWidth * 0.46))

                    Text(displayedBio)
                        .font(.system(size: 14.5))
                        .lineSpacing(5)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .frame(maxWidth: bioMaxWidth, alignment: .leading)
                        .padding(.top, 2)

                    HStack(spacing: 12) {
                        Button {
                            showBio = true
                        } label: {
                            HStack(spacing: 4) {
                                Text("阅读完整简介")
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("credit-read-full-bio")

                        SharedAIMetadataTranslatePill(
                            ai: model.ai,
                            entityType: creditEntityType,
                            entityID: creditEntityKey,
                            sourceText: fullBio,
                            glossary: creditGlossary,
                            compactLabel: "译简介",
                            inlineError: false
                        )
                    }

                    if !model.ai.isTranslatingMetadata(entityType: creditEntityType, entityID: creditEntityKey, sourceText: fullBio),
                       let err = model.ai.translationError(entityType: creditEntityType, entityID: creditEntityKey, sourceText: fullBio) {
                        SharedAIMetadataTranslationErrorRow(
                            ai: model.ai,
                            entityType: creditEntityType,
                            entityID: creditEntityKey,
                            sourceText: fullBio,
                            glossary: creditGlossary,
                            errorText: err
                        )
                    }
                }
            }
            .frame(maxWidth: 700, alignment: .leading)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
    }
}

private struct MacCreditTimelineYearSection: View {
    let group: CreditTimelineYearGroup
    let isFirst: Bool
    let isLast: Bool
    let twoColumns: Bool
    let model: AppModel
    let scheme: ColorScheme
    let reduceTransparency: Bool
    let enrichmentTick: Int
    let onNeedsEnrichment: () -> Void

    private var railStroke: Color {
        scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.15)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            // Left year gutter + continuous vertical timeline rail
            HStack(alignment: .top, spacing: 10) {
                Text(group.yearLabel)
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .frame(width: 58, alignment: .trailing)

                VStack(spacing: 0) {
                    Rectangle()
                        .fill(isFirst ? Color.clear : railStroke)
                        .frame(width: 1.5, height: 8)
                    Circle()
                        .fill(MacDesignTokens.accent(for: scheme))
                        .frame(width: 8, height: 8)
                    Rectangle()
                        .fill(isLast ? Color.clear : railStroke)
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
                .frame(width: 10)
            }

            Group {
                if twoColumns {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(minimum: 320), spacing: 14, alignment: .top),
                            GridItem(.flexible(minimum: 320), spacing: 14, alignment: .top)
                        ],
                        alignment: .leading,
                        spacing: 14
                    ) {
                        ForEach(group.entries) { entry in
                            MacCreditTimelineCard(
                                entry: entry,
                                model: model,
                                scheme: scheme,
                                reduceTransparency: reduceTransparency
                            )
                            .modifier(MacCreditCardEnrichmentTaskModifier(
                                needsEnrichment: (entry.subject.airDate ?? "").isEmpty && entry.subject.year == 0,
                                tick: enrichmentTick,
                                action: onNeedsEnrichment
                            ))
                        }
                    }
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(group.entries) { entry in
                            MacCreditTimelineCard(
                                entry: entry,
                                model: model,
                                scheme: scheme,
                                reduceTransparency: reduceTransparency
                            )
                            .modifier(MacCreditCardEnrichmentTaskModifier(
                                needsEnrichment: (entry.subject.airDate ?? "").isEmpty && entry.subject.year == 0,
                                tick: enrichmentTick,
                                action: onNeedsEnrichment
                            ))
                        }
                    }
                    .frame(maxWidth: 780, alignment: .leading)
                }
            }
            .padding(.bottom, isLast ? 0 : 24)
        }
    }
}

private struct MacCreditCardEnrichmentTaskModifier: ViewModifier {
    let needsEnrichment: Bool
    let tick: Int
    let action: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if needsEnrichment {
            content.task(id: tick) { action() }
        } else {
            content
        }
    }
}

private struct MacCreditTimelineCard: View {
    let entry: CreditTimelineEntry
    let model: AppModel
    let scheme: ColorScheme
    let reduceTransparency: Bool

    @State private var hovering = false

    private var trackedFollowState: Subject.FollowState? {
        let tracked = model.followOverrides[entry.subject.id] != nil
            || model.accountCollectionIDs.contains(entry.subject.id)
        guard tracked else { return nil }
        return model.resolvedFollowState(for: entry.subject.id)
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let posterShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        NavigationLink(value: AppRoute.subject(entry.subject.id)) {
            HStack(alignment: .top, spacing: 14) {
                DokiArtworkView(
                    assetName: entry.subject.posterAsset,
                    title: entry.subject.title,
                    accentHex: entry.subject.accentHex,
                    contentMode: .fill,
                    remoteURL: model.usesFixtures ? nil : entry.subject.preferredCardPosterURL,
                    retainWhileLoading: true,
                    pixelLimit: 240
                )
                .frame(width: 64, height: 92)
                .clipShape(posterShape)
                .overlay {
                    posterShape.strokeBorder(MacDesignTokens.hairline(for: scheme, hovering: false), lineWidth: 0.5)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(entry.subject.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)

                        if let month = entry.dateParts.monthLabel {
                            Text(month)
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let meta = entry.metadataSummary {
                        Text(meta)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if let role = entry.roleSummary {
                        Text(role)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary.opacity(0.84))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 2)

                    if entry.subject.rating != nil || trackedFollowState != nil {
                        HStack(spacing: 8) {
                            if let rating = entry.subject.rating, rating > 0 {
                                HStack(spacing: 4) {
                                    Text("BGM")
                                        .font(.system(size: 9, weight: .heavy))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 4.5)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        )
                                    Text(String(format: "%.1f", rating))
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(
                                            scheme == .dark ? Color(dokiHex: "F5A623") : Color(dokiHex: "B26A00")
                                        )
                                }
                            }

                            if let follow = trackedFollowState {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(follow == .watching ? MacDesignTokens.accent(for: scheme) : (follow == .completed ? Color(dokiHex: "30D158") : Color.secondary))
                                        .frame(width: 6, height: 6)
                                    Text(follow.title)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            }
            .padding(11)
            .background(
                hovering
                    ? MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency)
                    : MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency),
                in: cardShape
            )
            .overlay {
                cardShape.strokeBorder(
                    MacDesignTokens.hairline(for: scheme, hovering: hovering),
                    lineWidth: hovering ? 1.0 : 0.65
                )
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("credit-timeline-work-\(entry.subject.id)")
    }
}

// MARK: - Editorial Person / Character Bio Sheet

struct MacCreditBioSheet: View {
    @Bindable var model: AppModel
    let creditID: Int
    let character: Bool
    let detail: CatalogPersonDetail?
    let worksCount: Int
    let watchedCount: Int
    let fallbackName: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private var name: String {
        detail?.name ?? fallbackName
    }

    private var avatarURL: URL? {
        let rawImage = [detail?.images?.large, detail?.images?.medium, detail?.images?.small]
            .compactMap(CatalogSubject.approvedImage)
            .first?
            .absoluteString
        return rawImage.flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
            ?? model.curatedCreatorAvatars[creditID]
            ?? DiscoveryCuration.creators.first { $0.personID == creditID }?
                .defaultAvatarURL
                .flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
    }

    private var paragraphs: [String] {
        BangumiBBCodeCleaner.paragraphs(detail?.summary ?? "")
    }

    private var facts: [MacSheetFact] {
        (detail?.displayFacts ?? []).map { MacSheetFact(label: $0.label, value: $0.value) }
    }

    private var chips: [String] {
        var values: [String] = []
        if !careerChips.isEmpty {
            values.append(contentsOf: careerChips)
        }
        if worksCount > 0 {
            values.append("参与 \(worksCount) 部动画")
        }
        if watchedCount > 0 {
            values.append("在追/已看 \(watchedCount) 部")
        }
        return values
    }

    private var careerChips: [String] {
        detail?.localizedCareers ?? []
    }

    private var bangumiURL: URL? {
        guard creditID > 0 else { return nil }
        return URL(string: "https://bgm.tv/\(character ? "character" : "person")/\(creditID)")
    }

    private var accent: Color { MacDesignTokens.accent(for: scheme) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    MacSheetIdentityHeader(
                        title: name,
                        subtitle: nil,
                        chips: chips,
                        titleSize: 30
                    ) {
                        let sheetPortraitShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                        DokiPersonAvatarView(
                            title: name,
                            remoteURL: model.usesFixtures ? nil : avatarURL,
                            minimumShortEdge: 340,
                            pixelLimit: 520
                        )
                        .frame(width: 84, height: 112)
                        .clipShape(sheetPortraitShape)
                        .overlay {
                            sheetPortraitShape.strokeBorder(MacDesignTokens.hairline(for: scheme, hovering: true), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(scheme == .dark ? 0.34 : 0.10), radius: 14, y: 6)
                    }

                    Divider().opacity(scheme == .dark ? 0.24 : 0.40)

                    if paragraphs.isEmpty {
                        Text("暂无简介")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        let fullBio = paragraphs.joined(separator: "\n\n")
                        let creditEntityType: AITranslationEntityType = character ? .characterBio : .personBio
                        let creditEntityKey = "\(character ? "char" : "person")-\(creditID)"
                        let creditGlossary = AITranslationGlossaryBuilder.forCredit(
                            name: name,
                            originalName: detail?.name,
                            works: []
                        )
                        let displayedParagraphs: [String] = {
                            if model.ai.isShowingTranslatedMetadata(
                                entityType: creditEntityType,
                                entityID: creditEntityKey,
                                sourceText: fullBio
                            ),
                               let translated = model.ai.cachedTranslation(
                                   entityType: creditEntityType,
                                   entityID: creditEntityKey,
                                   sourceText: fullBio
                               ) {
                                return BangumiBBCodeCleaner.paragraphs(translated)
                            }
                            return paragraphs
                        }()
                        SharedAIMetadataTranslatePill(
                            ai: model.ai,
                            entityType: creditEntityType,
                            entityID: creditEntityKey,
                            sourceText: fullBio,
                            glossary: creditGlossary,
                            compactLabel: "译简介"
                        )
                        MacSheetProse(paragraphs: displayedParagraphs)
                    }

                    if !facts.isEmpty {
                        Divider().opacity(scheme == .dark ? 0.24 : 0.40)
                        VStack(alignment: .leading, spacing: 12) {
                            MacSheetSectionLabel(title: "档案")
                            MacSheetFactGrid(facts: facts)
                        }
                    }

                    if let bangumiURL {
                        Divider().opacity(scheme == .dark ? 0.24 : 0.40)
                        Link(destination: bangumiURL) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption.weight(.semibold))
                                Text("在 Bangumi 查看")
                                    .font(.caption.weight(.semibold))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(MacEditorialSheetBackground(accentHex: "FB7299"))
            .navigationTitle(character ? "角色简介" : "人物简介")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .macSheetNeutralActions()
        }
        .frame(minWidth: 600, idealWidth: 700, maxWidth: 780, minHeight: 460, idealHeight: 580)
    }
}

private struct MacCreditActorCard: View {
    let actor: CatalogCredit
    let detail: String
    let model: AppModel

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var avatarURL: URL? {
        actor.imageURL.flatMap { model.bangumiRoutePolicy.imageURL($0.absoluteString) ?? $0 }
    }

    var body: some View {
        NavigationLink(value: AppRoute.credit(actor.id, false)) {
            HStack(spacing: 12) {
                DokiPersonAvatarView(
                    title: actor.name,
                    remoteURL: model.usesFixtures ? nil : avatarURL,
                    minimumShortEdge: 220,
                    pixelLimit: 360
                )
                .frame(width: 56, height: 56)
                .clipShape(Circle())
                .overlay {
                    Circle().strokeBorder(
                        hovering ? MacDesignTokens.accent(for: scheme).opacity(0.8) : MacDesignTokens.hairline(for: scheme),
                        lineWidth: hovering ? 1.5 : 0.75
                    )
                }
                .scaleEffect(hovering && !reduceMotion ? 1.04 : 1.0)

                VStack(alignment: .leading, spacing: 3) {
                    Text(actor.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(detail.isEmpty ? "声优 · 人物资料" : detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(hovering ? Color.primary : Color.secondary.opacity(0.7))
                    .offset(x: hovering && !reduceMotion ? 3 : 0)
            }
            .padding(12)
            .frame(width: 280, alignment: .leading)
            .background(
                hovering
                    ? MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency)
                    : MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency),
                in: RoundedRectangle(cornerRadius: MacDesignTokens.cardRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: MacDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(MacDesignTokens.hairline(for: scheme, hovering: hovering), lineWidth: hovering ? 1.1 : 0.75)
            }
            .contentShape(RoundedRectangle(cornerRadius: MacDesignTokens.cardRadius, style: .continuous))
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.978))
        .macDebouncedHover(isHovering: $hovering)
        .accessibilityValue(detail)
        .accessibilityIdentifier("credit-actor-\(actor.id)")
    }
}

// MARK: - Offline Packs

struct MacOfflinePacksView: View {
    @Bindable var model: AppModel

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    @State private var packs: [OfflinePackManifest] = []
    @State private var errorMessage: String?
    @State private var pendingDeletePack: OfflinePackManifest?

    private var totalBytes: Int64 {
        packs.reduce(0) { $0 + max(0, $1.byteCount) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("离线缓存")
                            .font(.system(size: 26, weight: .bold))
                            .tracking(-0.4)
                        Text(packs.isEmpty
                             ? "可在任意番剧详情页右上角缓存单集或全部未看分集，自动打包视频与弹幕快照。"
                             : "已缓存 \(packs.count) 话 · 共占用 \(byteLabel(totalBytes))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    #if DEBUG
                    Button("安装演示离线包") { installDemo() }
                        .buttonStyle(MacGlassPillButtonStyle(height: 32, horizontalPadding: 14))
                        .accessibilityIdentifier("offline-install-demo")
                    #endif
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("offline-error")
                }

                if !model.activeOfflineDownloads.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("正在缓存")
                                .font(.headline)
                            Spacer()
                            if model.activeOfflineDownloads.count > 1 {
                                Button("取消全部", role: .destructive) {
                                    model.cancelAllOfflineDownloads()
                                }
                                .buttonStyle(.link)
                                .accessibilityIdentifier("offline-cancel-all")
                            }
                        }

                        ForEach(Array(model.activeOfflineDownloads).sorted(), id: \.self) { episodeID in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(model.episode(id: episodeID)?.title.isEmpty == false
                                         ? model.episode(id: episodeID)!.title
                                         : "分集 \(episodeID)")
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Button("取消", role: .destructive) {
                                        model.cancelOfflineDownload(episodeID: episodeID)
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityIdentifier("offline-cancel-\(episodeID)")
                                }
                                ProgressView(value: model.offlineDownloadProgress[episodeID] ?? 0.05)
                            }
                            .padding(14)
                            .background(
                                MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(MacDesignTokens.hairline(for: scheme), lineWidth: 0.75)
                            }
                        }
                    }
                }

                if packs.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 36, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("暂无离线缓存")
                            .font(.headline)
                            .accessibilityIdentifier("offline-empty")
                        Text("离线缓存支持 MP4 与去广告 HLS 视频流，并自动保存当时的弹幕快照，断网时也能直接播放。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 52)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(MacDesignTokens.hairline(for: scheme))
                            .frame(height: 0.5)
                    }
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(MacDesignTokens.hairline(for: scheme))
                            .frame(height: 0.5)
                    }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(packs.enumerated()), id: \.element.id) { index, pack in
                            offlinePackRow(pack)
                            if index < packs.count - 1 {
                                Divider()
                                    .opacity(0.35)
                                    .padding(.leading, 146)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, MacDesignTokens.horizontalInset)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(MacDesignTokens.canvas(for: scheme, pureBlack: pureBlack).ignoresSafeArea())
        .macPageChrome(.standard(title: "离线缓存"))
        .accessibilityIdentifier("offline-packs-root")
        .onAppear(perform: reload)
        .onChange(of: model.offlinePackRevision) { _, _ in reload() }
        .confirmationDialog(
            "删除离线包？",
            isPresented: Binding(
                get: { pendingDeletePack != nil },
                set: { if !$0 { pendingDeletePack = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let pack = pendingDeletePack { remove(pack) }
                pendingDeletePack = nil
            }
            Button("取消", role: .cancel) { pendingDeletePack = nil }
        } message: {
            Text("只删除本机离线视频与弹幕快照，不影响观看记录、Bangumi 收藏或已下载的其他分集。")
        }
    }

    private func offlinePackRow(_ pack: OfflinePackManifest) -> some View {
        let subject = model.subject(id: pack.subjectID)
        return HStack(spacing: 14) {
            MacStillThumb(
                title: pack.subjectTitle,
                accentHex: subject?.accentHex ?? "2A2E3B",
                stillURL: nil,
                posterFallbackURL: subject?.preferredCardPosterURL,
                posterAsset: subject?.backdropAsset ?? subject?.posterAsset,
                episodeNumber: Int(pack.displaySort.rounded()),
                width: 132,
                height: 74,
                cornerRadius: 9
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(pack.subjectTitle)
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                    Text(pack.mediaKind == "hls" ? "HLS 离线" : "MP4")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                            in: Capsule()
                        )
                }
                Text("\(EpisodeDisplayFormatter.shortLabel(sort: pack.displaySort)) · \(byteLabel(pack.byteCount))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Button {
                model.playOfflinePack(pack)
            } label: {
                Label("播放", systemImage: "play.fill")
            }
            .buttonStyle(MacPrimaryCTAButtonStyle(height: 32, horizontalPadding: 14))
            .accessibilityIdentifier("offline-play-\(pack.id)")

            Button(role: .destructive) {
                pendingDeletePack = pack
            } label: {
                Image(systemName: "trash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(
                        MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .help("删除离线包")
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
    }

    private func reload() {
        model.invalidateOfflinePackCache()
        packs = model.listedOfflinePacks()
    }

    private func installDemo() {
        errorMessage = nil
        do {
            _ = try model.installDemoOfflinePack()
            reload()
        } catch {
            errorMessage = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func remove(_ pack: OfflinePackManifest) {
        do {
            try model.removeOfflinePack(id: pack.id)
            reload()
        } catch {
            errorMessage = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func byteLabel(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Editorial About View

struct MacAboutView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.16), radius: 14, y: 6)

                    Text("Doki")
                        .font(.system(size: 28, weight: .bold))
                        .tracking(-0.4)

                    Text("版本 \(model.appVersion) · macOS")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("about-version")
                }
                .padding(.top, 12)

                VStack(alignment: .leading, spacing: 8) {
                    Text("数据来源")
                        .font(.caption.weight(.bold))
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        aboutRow(title: "条目与资料", detail: "Bangumi（bgm.tv）")
                        Divider().opacity(0.35)
                        aboutRow(title: "图片增强", detail: "TMDB API（非官方认证）")
                        Divider().opacity(0.35)
                        aboutRow(title: "弹幕网络", detail: "弹弹play（dandanplay.com）")
                        Divider().opacity(0.35)
                        aboutRow(title: "放送时刻与搜索别名", detail: "bgmlist / bangumi-data（CC BY 4.0）")
                        Divider().opacity(0.35)
                        aboutRow(title: "HTML 解析", detail: "SwiftSoup（MIT）")
                        Divider().opacity(0.35)
                        NavigationLink(value: AppRoute.licenses) {
                            HStack {
                                Text("开源许可与 NOTICE")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("查看")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("about-licenses")
                    }
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(MacDesignTokens.hairline(for: scheme))
                            .frame(height: 0.5)
                    }
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(MacDesignTokens.hairline(for: scheme))
                            .frame(height: 0.5)
                    }
                }
                .accessibilityIdentifier("about-data-sources")

                Text("目录可浏览不代表当前有可播放片源；播放以当前集实际检测结果为准。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, MacDesignTokens.horizontalInset)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
        .background(MacDesignTokens.canvas(for: scheme, pureBlack: pureBlack).ignoresSafeArea())
        .macPageChrome(.standard(title: "关于 Doki"))
        .accessibilityIdentifier("about-root")
    }

    private func aboutRow(title: String, detail: String) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 16)
            Text(detail)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 11)
    }
}
