import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct SharedDiscoveryDestinationView: View {
    @Bindable var model: AppModel
    let destination: DiscoveryDestinationBrowseModel.Destination
    var columns: Int = 3
    var cardWidth: CGFloat = 116.6
    var cardHeight: CGFloat = 175

    @State private var browser: DiscoveryDestinationBrowseModel?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let browser {
                    headerBanner(browser)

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
                    } else {
                        let rankMap = Dictionary(
                            browser.displayedSubjects.enumerated().map { ($0.element.id, "#\($0.offset + 1)") },
                            uniquingKeysWith: { first, _ in first }
                        )
                        SharedSubjectGrid(
                            subjects: browser.displayedSubjects,
                            columns: columns,
                            cardWidth: cardWidth,
                            cardHeight: cardHeight,
                            model: model,
                            timeLabel: browser.showsRankBadges ? { rankMap[$0.id] } : nil,
                            statusLine: { subject in
                                if let rating = subject.rating, rating > 0 {
                                    return subject.year > 0 ? String(format: "★ %.1f · %d", rating, subject.year) : String(format: "★ %.1f", rating)
                                }
                                return subject.year > 0 ? String(subject.year) : nil
                            },
                            onNearEnd: {
                                if let last = browser.displayedSubjects.last {
                                    browser.nearing(last.id)
                                }
                            }
                        )
                        if browser.isLoading {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        } else if let error = browser.error {
                            HStack {
                                Text(error).font(.caption).foregroundStyle(.secondary)
                                Button("重试") { Task { await browser.loadMore() } }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        }
                    }
                } else {
                    ProgressView("加载中…")
                        .frame(maxWidth: .infinity, minHeight: 240)
                }
            }
            .padding(16)
        }
        .navigationTitle(browser?.title ?? "精选列表")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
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

    private func headerBanner(_ browser: DiscoveryDestinationBrowseModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !browser.subtitle.isEmpty {
                Text(browser.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if browser.hideFollowed {
                Text("已过滤你的在追与收藏作品")
                    .font(.caption)
                    .foregroundStyle(Color(dokiHex: browser.accentHex))
            }
        }
    }
}

struct SharedDiscoveryAllCollectionsView: View {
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
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 300), spacing: 16)],
                spacing: 16
            ) {
                ForEach(Array(rows.enumerated()), id: \.element.collection.id) { index, row in
                    SharedEditorialCollectionCard(
                        collection: row.collection,
                        subjects: row.subjects,
                        coverSubject: covers[index],
                        width: 310,
                        model: model
                    )
                }
            }
            .padding(16)
        }
        .navigationTitle("全部策展特辑")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await model.loadCollectionPreviewsIfNeeded() }
        .accessibilityIdentifier("discovery-all-collections-root")
    }
}

struct SharedCreditDetailView: View {
    @Bindable var model: AppModel
    let creditID: Int
    let character: Bool
    var columns: Int = 3
    var cardWidth: CGFloat = 116.6
    var cardHeight: CGFloat = 175

    @State private var data = CreditDetailModel()
    @State private var showBio = false

    private var watchedCount: Int {
        data.works.filter {
            model.resolvedFollowState(for: $0.id) == .completed
                || model.resolvedFollowState(for: $0.id) == .watching
        }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                profileHeader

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
                } else if data.loading && data.works.isEmpty {
                    ProgressView("正在加载作品…")
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if !data.works.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(character ? "登场动画" : "参与动画作品")
                            .font(.title3.weight(.semibold))
                        SharedSubjectGrid(
                            subjects: data.works,
                            columns: columns,
                            cardWidth: cardWidth,
                            cardHeight: cardHeight,
                            model: model,
                            statusLine: { subject in
                                if model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id) {
                                    return model.resolvedFollowState(for: subject.id).title
                                }
                                return nil
                            }
                        )
                    }
                } else {
                    ContentUnavailableView("暂无关联动画作品", systemImage: "person.fill")
                        .frame(maxWidth: .infinity, minHeight: 180)
                }
            }
            .padding(16)
        }
        .navigationTitle(data.detail?.name ?? (character ? "角色详情" : "创作者详情"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .accessibilityIdentifier("credit-detail-root")
        .task(id: "\(creditID)-\(character)-\(model.catalogReadIdentity)") {
            await data.load(model: model, id: creditID, character: character)
        }
        .sheet(isPresented: $showBio) {
            NavigationStack {
                ScrollView {
                    Text(data.summaryParagraphs.isEmpty ? "暂无简介" : data.summaryParagraphs.joined(separator: "\n\n"))
                        .font(.body)
                        .lineSpacing(6)
                        .padding(20)
                }
                .navigationTitle(data.detail?.name ?? "人物简介")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showBio = false }
                    }
                }
            }
        }
    }

    private var profileHeader: some View {
        let rawImage = [data.detail?.images?.large, data.detail?.images?.medium, data.detail?.images?.small]
            .compactMap { $0 }
            .first
        let avatarURL = rawImage.flatMap { model.bangumiRoutePolicy.imageURL($0) }
            ?? model.curatedCreatorAvatars[creditID]
            ?? DiscoveryCuration.creators.first { $0.personID == creditID }?
                .defaultAvatarURL
                .flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }

        return HStack(alignment: .top, spacing: 16) {
            Group {
                if !model.usesFixtures, let avatarURL {
                    DokiArtworkView(
                        assetName: nil,
                        title: data.detail?.name ?? "创作者",
                        accentHex: "FB7299",
                        remoteURL: avatarURL,
                        retainWhileLoading: true,
                        imageAlignment: .top,
                        pixelLimit: 400
                    )
                } else {
                    ZStack {
                        Color.primary.opacity(0.10)
                        Image(systemName: "person.fill")
                            .font(.title)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 88, height: 88)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 6) {
                Text(data.detail?.name ?? DiscoveryCuration.creators.first { $0.personID == creditID }?.name ?? "创作者")
                    .font(.title2.weight(.bold))

                if !data.works.isEmpty {
                    Text("参与 \(data.works.count) 部动画 · 在追/已看 \(watchedCount) 部")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(DokiTheme.accent)
                }

                let summary = data.summaryParagraphs.prefix(2).joined(separator: " ")
                if !summary.isEmpty {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                    Button("查看完整简介") { showBio = true }
                        .font(.caption.weight(.semibold))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
