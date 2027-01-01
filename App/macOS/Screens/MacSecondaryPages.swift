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
