import Foundation

/// Bounded, rebuildable disk cache for normalized comments. Credentials and
/// user intentions never enter this store; source prefixes are reduced to a
/// `DirectDanmakuService` before writing.
public actor DanmakuCache {
    public static let shared = DanmakuCache()

    private struct Envelope: Codable {
        let version: Int
        let saved: Date
        let comments: [DirectDanmakuComment]
    }

    private let directory: URL
    private var budget: Int
    private let maxEntryBytes: Int
    private let now: @Sendable () -> Date

    public init(
        directory: URL = ResourceCache.directory("danmaku"),
        budget: Int = 64 * 1024 * 1024,
        maxEntryBytes: Int = 12 * 1024 * 1024,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.directory = directory
        self.budget = max(4 * 1024 * 1024, budget)
        self.maxEntryBytes = max(64 * 1024, maxEntryBytes)
        self.now = now
    }

    public func load(key: String, maxAge: TimeInterval) -> [DirectDanmakuComment]? {
        let url = file(key)
        guard let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.version == 1 else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        let age = now().timeIntervalSince(envelope.saved)
        guard age >= 0, age <= maxAge else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: url.path)
        return envelope.comments
    }

    public func save(key: String, comments: [DirectDanmakuComment]) {
        guard let data = try? JSONEncoder().encode(Envelope(version: 1, saved: now(), comments: comments)),
              data.count <= maxEntryBytes else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(key), options: .atomic)
        trim()
    }

    public func size() -> Int {
        files().reduce(0) { $0 + $1.1 }
    }

    public func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    public func setBudget(_ bytes: Int) {
        budget = max(4 * 1024 * 1024, bytes)
        trim()
    }

    private func file(_ key: String) -> URL {
        directory.appendingPathComponent(ResourceCache.digest(key))
    }

    private func files() -> [(URL, Int, Date)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(keys)
        )) ?? []
        return urls.compactMap { url in
            guard let info = try? url.resourceValues(forKeys: keys) else { return nil }
            return (url, info.fileSize ?? 0, info.contentModificationDate ?? .distantPast)
        }
    }

    private func trim() {
        let entries = files().sorted { $0.2 < $1.2 }
        var total = entries.reduce(0) { $0 + $1.1 }
        for entry in entries where total > budget {
            if (try? FileManager.default.removeItem(at: entry.0)) != nil {
                total -= entry.1
            }
        }
    }
}
