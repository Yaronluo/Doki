import WidgetKit
import SwiftUI

struct DokiAiringProvider: TimelineProvider {
    func placeholder(in context: Context) -> DokiAiringEntry {
        DokiAiringEntry(date: .now, items: [
            .init(id: "1", title: "今日放送示例", subtitle: "19:00")
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (DokiAiringEntry) -> Void) {
        completion(makeEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DokiAiringEntry>) -> Void) {
        let entry = makeEntry()
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
    }

    private func makeEntry() -> DokiAiringEntry {
        let snapshot = DokiWidgetSnapshotStore.load()
        let items = DokiWidgetSnapshotStore.todayItems(from: snapshot).prefix(4).map {
            DokiAiringEntry.Item(id: $0.id, title: $0.title, subtitle: $0.subtitle, subjectID: $0.subjectID)
        }
        if items.isEmpty {
            return DokiAiringEntry(date: .now, items: [
                .init(id: "empty", title: "今日暂无放送", subtitle: "打开日历同步后显示", subjectID: nil)
            ])
        }
        return DokiAiringEntry(date: .now, items: Array(items))
    }
}

struct DokiAiringEntry: TimelineEntry {
    struct Item: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        var subjectID: String? = nil
    }

    let date: Date
    let items: [Item]
}

struct DokiAiringWidgetView: View {
    var entry: DokiAiringEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("今日放送")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(entry.items) { item in
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(item.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(entry.items.first?.subjectID.flatMap { URL(string: "doki://subject/\($0)") } ?? URL(string: "doki://tab/calendar"))
    }
}

struct DokiAiringWidget: Widget {
    let kind = "DokiAiringWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DokiAiringProvider()) { entry in
            DokiAiringWidgetView(entry: entry)
        }
        .configurationDisplayName("今日放送")
        .description("桌面查看今日放送时刻表。")
        .supportedFamilies([.systemMedium])
    }
}
