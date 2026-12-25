import WidgetKit
import SwiftUI

struct DokiContinueProvider: TimelineProvider {
    func placeholder(in context: Context) -> DokiContinueEntry {
        DokiContinueEntry(date: .now, title: "继续观看", subtitle: "安装 Doki 后显示续播", subjectID: nil, episodeID: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (DokiContinueEntry) -> Void) {
        completion(makeEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DokiContinueEntry>) -> Void) {
        let entry = makeEntry()
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60))))
    }

    private func makeEntry() -> DokiContinueEntry {
        let snapshot = DokiWidgetSnapshotStore.load()
        if let item = DokiWidgetSnapshotStore.continueItems(from: snapshot).first {
            return DokiContinueEntry(
                date: .now,
                title: item.title,
                subtitle: item.subtitle,
                subjectID: item.subjectID,
                episodeID: item.playEpisodeID
            )
        }
        return DokiContinueEntry(
            date: .now,
            title: "暂无续播",
            subtitle: "打开 Doki 观看后会出现在这里",
            subjectID: nil,
            episodeID: nil
        )
    }
}

struct DokiContinueEntry: TimelineEntry {
    let date: Date
    let title: String
    let subtitle: String
    let subjectID: String?
    let episodeID: String?
}

struct DokiContinueWidgetView: View {
    var entry: DokiContinueEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("继续观看")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(entry.title)
                .font(.headline)
                .lineLimit(2)
            Text(entry.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(deepLink)
    }

    private var deepLink: URL? {
        guard let subjectID = entry.subjectID else { return URL(string: "doki://tab/discover") }
        if let episodeID = entry.episodeID {
            return URL(string: "doki://play/\(subjectID)/\(episodeID)")
        }
        return URL(string: "doki://subject/\(subjectID)")
    }
}

struct DokiContinueWidget: Widget {
    let kind = "DokiContinueWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DokiContinueProvider()) { entry in
            DokiContinueWidgetView(entry: entry)
        }
        .configurationDisplayName("继续观看")
        .description("一键回到最近续播。")
        .supportedFamilies([.systemSmall])
    }
}
