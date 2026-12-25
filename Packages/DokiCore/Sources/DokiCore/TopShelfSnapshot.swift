import Foundation

/// App Group identifiers and lightweight snapshot shared by Top Shelf / iOS Widget.
public enum DokiAppGroup {
    public static let tvIdentifier = "group.com.doki.tv"
    public static let iosIdentifier = "group.com.doki.ios"
    /// Backward-compatible alias (tvOS Top Shelf).
    public static let identifier = tvIdentifier
    public static let topShelfFilename = "top-shelf-snapshot.json"
    public static let widgetSnapshotFilename = "widget-snapshot.json"

    public static func snapshotURL(
        groupIdentifier: String = identifier,
        filename: String = topShelfFilename
    ) -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier)?
            .appendingPathComponent(filename)
    }

    public static func loadTopShelfSnapshot(
        groupIdentifier: String = identifier,
        filename: String = topShelfFilename
    ) -> TopShelfSnapshot? {
        guard let url = snapshotURL(groupIdentifier: groupIdentifier, filename: filename),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TopShelfSnapshot.self, from: data)
    }

    @discardableResult
    public static func saveTopShelfSnapshot(
        _ snapshot: TopShelfSnapshot,
        groupIdentifier: String = identifier,
        filename: String = topShelfFilename
    ) -> Bool {
        guard let url = snapshotURL(groupIdentifier: groupIdentifier, filename: filename),
              let data = try? JSONEncoder().encode(snapshot) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    public static func saveWidgetSnapshot(_ snapshot: TopShelfSnapshot) -> Bool {
        saveTopShelfSnapshot(
            snapshot,
            groupIdentifier: iosIdentifier,
            filename: widgetSnapshotFilename
        )
    }

    public static func loadWidgetSnapshot() -> TopShelfSnapshot? {
        loadTopShelfSnapshot(
            groupIdentifier: iosIdentifier,
            filename: widgetSnapshotFilename
        )
    }
}

public enum DokiDeepLink {
    public static let scheme = "doki"

    public static func subjectURL(subjectID: String) -> URL? {
        URL(string: "\(scheme)://subject/\(subjectID)")
    }

    public static func playURL(subjectID: String, episodeID: String? = nil) -> URL? {
        if let episodeID, !episodeID.isEmpty {
            return URL(string: "\(scheme)://play/\(subjectID)/\(episodeID)")
        }
        return URL(string: "\(scheme)://play/\(subjectID)")
    }

    public static func tabURL(_ tab: String) -> URL? {
        URL(string: "\(scheme)://tab/\(tab)")
    }

    public static func subscribeURL(url: String, name: String? = nil) -> URL? {
        guard let validated = SourceSubscriptionURL.canonicalString(url) else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = "subscribe"
        var items = [URLQueryItem(name: "url", value: validated)]
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            items.append(URLQueryItem(name: "name", value: name))
        }
        components.queryItems = items
        return components.url
    }

    public enum Destination: Equatable, Sendable {
        case subject(subjectID: String)
        case play(subjectID: String, episodeID: String?)
        case tab(String)
        case subscribe(url: String, name: String?)
    }

    public static func parse(_ url: URL) -> Destination? {
        guard url.scheme?.lowercased() == scheme,
              let host = url.host?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch host {
        case "subject":
            guard let subjectID = parts.first, !subjectID.isEmpty else { return nil }
            return .subject(subjectID: subjectID)
        case "play":
            guard let subjectID = parts.first, !subjectID.isEmpty else { return nil }
            let episodeID = parts.count >= 2 ? parts[1] : nil
            return .play(subjectID: subjectID, episodeID: episodeID)
        case "tab":
            guard let tab = parts.first, !tab.isEmpty else { return nil }
            return .tab(tab.lowercased())
        case "subscribe", "source":
            if host == "source", parts.first?.lowercased() != "subscribe" {
                return nil
            }
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let rawSubURL = components.queryItems?.first(where: { $0.name == "url" })?.value,
                  let validated = SourceSubscriptionURL.canonicalString(rawSubURL) else {
                return nil
            }
            let rawName = components.queryItems?.first(where: { $0.name == "name" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return .subscribe(url: validated, name: rawName?.isEmpty == false ? rawName : nil)
        default:
            return nil
        }
    }
}

public struct TopShelfItem: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let subjectID: String
    public let title: String
    public let subtitle: String
    public let imageURL: String?
    public let playEpisodeID: String?

    public init(
        id: String,
        subjectID: String,
        title: String,
        subtitle: String,
        imageURL: String? = nil,
        playEpisodeID: String? = nil
    ) {
        self.id = id
        self.subjectID = subjectID
        self.title = title
        self.subtitle = subtitle
        self.imageURL = imageURL
        self.playEpisodeID = playEpisodeID
    }
}

public struct TopShelfSection: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let items: [TopShelfItem]

    public init(id: String, title: String, items: [TopShelfItem]) {
        self.id = id
        self.title = title
        self.items = items
    }
}

public struct TopShelfSnapshot: Codable, Sendable, Equatable {
    public let generatedAt: Date
    public let sections: [TopShelfSection]

    public init(generatedAt: Date = .now, sections: [TopShelfSection]) {
        self.generatedAt = generatedAt
        self.sections = sections
    }
}
