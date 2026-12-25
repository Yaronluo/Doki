import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct DiscoveryShelfView: View {
    @Bindable var model: AppModel
    let shelfID: String
    @State private var browser: DiscoveryBrowseModel
    @State private var focusID: String?
    @State private var previewID: String?
    @Environment(\.dokiReduceMotion) private var reduceMotion
    init(model: AppModel, shelfID: String) {
        self.model = model; self.shelfID = shelfID
        let browser = DiscoveryBrowseModel(app: model, shelfID: shelfID)
        _browser = State(initialValue: browser)
        _focusID = State(initialValue: browser.subjects.first.map { "discovery-list-\($0.id)" })
    }
    private var active: Bool { model.discoverPath.last == .discoveryShelf(shelfID) && model.playerRoute == nil }
    var body: some View {
        GeometryReader { geometry in
        PosterPreviewWall(model: model, tab: .discover, sections: sections, active: active, focusID: focusID,
            normalTopInset: 0, localPreview: $previewID, drawsBackdrop: true,
            onFocus: { id in focusID = id; browser.nearing(id) },
            onBoundary: { direction in if direction == .down, browser.error == nil { browser.requestMore() } })
            .onChange(of: geometry.size.width, initial: true) { _, width in
                browser.setColumns(TVWallSection(id: "columns", grid: true).columns(in: width))
            }
            .task(id: active) {
                if active { browser.requestMore() } else { browser.pause() }
            }
            .onChange(of: browser.isLoading) { _, loading in
                if !loading, active, browser.error == nil { prefetchIfNeeded() }
            }
            .onChange(of: browser.subjects.count) { _, _ in
                if focusID == nil { focusID = browser.subjects.first.map { "discovery-list-\($0.id)" } }
            }
            .onDisappear { browser.pause() }
        }
    }
    private func prefetchIfNeeded() {
        if let focusID { browser.nearing(focusID) }
        else { browser.requestMore() }
    }
    private var sections: [TVWallSection] {
        var result = [TVWallSection(id: "discovery-list-header", header: AnyView(
            Text(browser.title).font(DokiType.pageTitle)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.horizontal, 64).padding(.bottom, 12)
        ), headerHeight: 160)]
        result.append(TVWallSection(id: "discovery-list-grid", grid: true, items: browser.subjects.map { subject in
            .poster(subject, prefix: "discovery-list") {
                focusID = "discovery-list-\(subject.id)"
                if previewID == nil {
                    withAnimation(PosterPreviewMotion.animation(reduced: reduceMotion)) {
                        previewID = subject.id
                    }
                }
                else {
                    model.transitionSourceID = nil
                    model.discoverPath.append(.subject(subject.id))
                }
            }
        }))
        if let error = browser.error {
            result.append(TVWallSection(id: "discovery-pagination-error", header: AnyView(Text(error).font(DokiType.caption).padding(24)), headerHeight: 70,
                size: CGSize(width: 260, height: 68), items: [.control("discovery-retry", title: "重试", symbol: "arrow.clockwise") { browser.requestMore() }]))
        } else if browser.hasMore {
            result.append(TVWallSection(id: "discovery-pagination", header: AnyView(
                ProgressView().tint(DokiTheme.accent).controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("正在加载").accessibilityIdentifier("discovery-spinner")
                    .onAppear { if active { browser.requestMore() } }
            ), headerHeight: 100))
        } else if browser.subjects.isEmpty {
            result.append(TVWallSection(id: "discovery-empty", header: AnyView(Text("暂无番剧").font(DokiType.body).padding(64)), headerHeight: 120))
        }
        return result
    }
}
