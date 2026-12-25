import SwiftUI
import DokiCore
import DokiAppCore

struct SharedDiscoveryShelfView: View {
    @Bindable var model: AppModel
    let shelfID: String
    var columns: Int = 3
    var cardWidth: CGFloat = 116.6
    var cardHeight: CGFloat = 175
    @State private var browse: DiscoveryBrowseModel?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let browse {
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
                    } else {
                        SharedSubjectGrid(
                            subjects: browse.subjects,
                            columns: columns,
                            cardWidth: cardWidth,
                            cardHeight: cardHeight,
                            model: model,
                            onNearEnd: {
                                if let last = browse.subjects.last {
                                    browse.nearing(last.id)
                                }
                            }
                        )
                        if browse.isLoading {
                            ProgressView()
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
        .navigationTitle(browse?.title ?? "专题货架")
        .accessibilityIdentifier("discovery-shelf-\(shelfID)")
        .task(id: shelfID) {
            let current: DiscoveryBrowseModel
            if let existing = browse, existing.shelfID == shelfID {
                current = existing
            } else {
                current = DiscoveryBrowseModel(app: model, shelfID: shelfID)
                browse = current
            }
            current.setColumns(columns)
            await current.loadInitialIfNeeded()
        }
    }
}
