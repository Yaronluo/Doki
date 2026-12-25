import Foundation
@preconcurrency import TVServices

/// Provides tvOS Top Shelf sectioned content (#25) from the App Group snapshot
/// written by DokiTV (`group.com.doki.tv`).
final class ContentProvider: TVTopShelfContentProvider, @unchecked Sendable {
    private let groupID = "group.com.doki.tv"
    private let snapshotFilename = "top-shelf-snapshot.json"

    private struct Snapshot: Decodable {
        struct Item: Decodable {
            let id: String
            let subjectID: String
            let title: String
            let subtitle: String
            let imageURL: String?
            let playEpisodeID: String?
        }
        struct Section: Decodable {
            let id: String
            let title: String
            let items: [Item]
        }
        let sections: [Section]
    }

    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        guard let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID),
              let data = try? Data(contentsOf: containerURL.appendingPathComponent(snapshotFilename)),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              !snapshot.sections.isEmpty else {
            return nil
        }

        let sections: [TVTopShelfItemCollection<TVTopShelfSectionedItem>] = snapshot.sections.compactMap { section in
            let items: [TVTopShelfSectionedItem] = section.items.map { entry in
                let item = TVTopShelfSectionedItem(identifier: entry.id)
                item.title = entry.title
                item.imageShape = .poster
                if let urlString = entry.imageURL, let imgURL = URL(string: urlString) {
                    item.setImageURL(imgURL, for: .screenScale1x)
                    item.setImageURL(imgURL, for: .screenScale2x)
                }
                if let epID = entry.playEpisodeID,
                   let playURL = URL(string: "doki://play/\(entry.subjectID)/\(epID)") {
                    item.playAction = TVTopShelfAction(url: playURL)
                }
                if let detailURL = URL(string: "doki://subject/\(entry.subjectID)") {
                    item.displayAction = TVTopShelfAction(url: detailURL)
                }
                return item
            }
            guard !items.isEmpty else { return nil }
            let collection = TVTopShelfItemCollection(items: items)
            collection.title = section.title
            return collection
        }

        guard !sections.isEmpty else { return nil }
        return TVTopShelfSectionedContent(sections: sections)
    }
}
