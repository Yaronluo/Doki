import Foundation

/// Minimal decode of the App Group widget snapshot written by DokiiOS.
enum DokiWidgetSnapshotStore {
    static let groupID = "group.com.doki.ios"
    static let filename = "widget-snapshot.json"

    struct Item: Decodable, Identifiable {
        let id: String
        let subjectID: String
        let title: String
        let subtitle: String
        let imageURL: String?
        let playEpisodeID: String?
    }

    struct Section: Decodable, Identifiable {
        let id: String
        let title: String
        let items: [Item]
    }

    struct Snapshot: Decodable {
        let sections: [Section]
    }

    static func load() -> Snapshot? {
        guard let url = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent(filename),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    static func continueItems(from snapshot: Snapshot?) -> [Item] {
        snapshot?.sections.first(where: { $0.id == "continue" })?.items ?? []
    }

    static func todayItems(from snapshot: Snapshot?) -> [Item] {
        snapshot?.sections.first(where: { $0.id == "today" })?.items ?? []
    }
}
