import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct SharedPosterCard: View {
    let subject: Subject
    var width: CGFloat
    var height: CGFloat
    var timeLabel: String?
    var statusLine: String?
    var model: AppModel?

    var body: some View {
        NavigationLink(value: AppRoute.subject(subject.id)) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        remoteURL: subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 480
                    )
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack {
                        HStack {
                            Spacer()
                            if let rating = subject.rating, rating > 0 {
                                Label(String(format: "%.1f", rating), systemImage: "star.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(.black.opacity(0.62), in: Capsule())
                            }
                        }
                        Spacer()
                        if let timeLabel, !timeLabel.isEmpty {
                            HStack {
                                Text(timeLabel)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(.ultraThinMaterial, in: Capsule())
                                Spacer()
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(width: width, height: height)

                Text(subject.title)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(width: width, alignment: .leading)
                if let statusLine, !statusLine.isEmpty {
                    Text(statusLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: width, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let model {
                Menu("追番状态") {
                    FollowStatusChoices(model: model, subject: subject, accessibilityIDPrefix: "context-follow-state")
                }
                let playIntent = model.externalPlayIntent(for: subject)
                if playIntent.isPlayable {
                    Button {
                        model.playSubjectExternally(subject)
                    } label: {
                        Label(playIntent.buttonTitle, systemImage: "play.fill")
                    }
                }
                Button {
                    model.openSubjectFromAnyTab(subject.id)
                } label: {
                    Label("查看详情", systemImage: "info.circle")
                }
            }
        }
        .accessibilityIdentifier("poster-\(subject.id)")
    }
}

struct SharedSubjectGrid: View {
    let subjects: [Subject]
    var columns: Int
    var cardWidth: CGFloat
    var cardHeight: CGFloat
    var model: AppModel?
    var timeLabel: ((Subject) -> String?)?
    var statusLine: ((Subject) -> String?)?
    var onNearEnd: (() -> Void)?

    private var gridItems: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: max(1, columns))
    }

    var body: some View {
        LazyVGrid(columns: gridItems, spacing: 14) {
            ForEach(Array(subjects.enumerated()), id: \.element.id) { index, subject in
                SharedPosterCard(
                    subject: subject,
                    width: cardWidth,
                    height: cardHeight,
                    timeLabel: timeLabel?(subject),
                    statusLine: statusLine?(subject),
                    model: model
                )
                .onAppear {
                    if index >= subjects.count - 4 {
                        onNearEnd?()
                    }
                }
            }
        }
    }
}

struct SharedBrowseStateView: View {
    var isLoading: Bool
    var error: String?
    var isEmpty: Bool
    var emptyTitle: String
    var emptySystemImage: String
    var emptyDescription: String
    var retry: (() -> Void)?

    var body: some View {
        Group {
            if isLoading && isEmpty {
                ProgressView("加载中…")
                    .frame(maxWidth: .infinity, minHeight: 240)
                    .accessibilityIdentifier("browse-loading")
            } else if let error, isEmpty {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    if let retry {
                        Button("重试", action: retry)
                            .accessibilityIdentifier("browse-retry")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 240)
                .accessibilityIdentifier("browse-error")
            } else if isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: emptySystemImage, description: Text(emptyDescription))
                    .frame(maxWidth: .infinity, minHeight: 240)
                    .accessibilityIdentifier("browse-empty")
            }
        }
    }
}
