import Foundation

/// Per-subject title-logo URL resolution, separate from image bytes.
/// Hits stay until refreshed; confirmed misses retry after three days (logos arrive late on TMDB).
/// Network errors are never persisted as misses.
public actor TitleLogoResolutionStore {
    public static let shared = TitleLogoResolutionStore(persistDebounce: .milliseconds(1200))

    public struct Entry: Codable, Sendable, Equatable {
        public var logoPath: String?
        public var logoAspect: Double?
        public var checkedAt: Date
        public var mediaType: String?
        public var mediaID: Int?

        public init(logoPath: String?, logoAspect: Double?, checkedAt: Date, mediaType: String? = nil, mediaID: Int? = nil) {
            self.logoPath = logoPath
            self.logoAspect = logoAspect
            self.checkedAt = checkedAt
            self.mediaType = mediaType
            self.mediaID = mediaID
        }

        public var logoURL: URL? {
            logoPath.flatMap { ArtworkMapParser.imagePath($0) }.flatMap {
                URL(string: "https://image.tmdb.org/t/p/w500\($0)")
            }
        }
    }

    public static let missTTL: TimeInterval = 3 * 86400
    public static let maxEntries = 3000
    public static let evictBatch = 200

    private var entries: [Int: Entry] = [:]
    private var accessTicks: [Int: UInt64] = [:]
    private var nextTick: UInt64 = 1
    private var loaded = false
    private let fileURL: URL
    private let now: @Sendable () -> Date
    private let persistDebounce: Duration
    private var persistTask: Task<Void, Never>?

    public init(persistDebounce: Duration = .zero) {
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.init(
            fileURL: root.appendingPathComponent("doki-title-logo-resolution-v1.json"),
            persistDebounce: persistDebounce
        )
    }

    public init(
        fileURL: URL,
        now: @escaping @Sendable () -> Date = { Date() },
        persistDebounce: Duration = .zero
    ) {
        self.fileURL = fileURL
        self.now = now
        self.persistDebounce = persistDebounce
    }

    public func lookup(_ subjectID: Int) -> Entry? {
        loadIfNeeded()
        guard let entry = entries[subjectID] else { return nil }
        touch(subjectID)
        if entry.logoPath != nil { return entry }
        // Confirmed miss: usable until TTL, then callers may re-query TMDB.
        if now().timeIntervalSince(entry.checkedAt) < Self.missTTL { return entry }
        return nil
    }

    public func recordHit(subjectID: Int, logoPath: String, logoAspect: Double?, mediaType: String?, mediaID: Int?) {
        guard let path = ArtworkMapParser.imagePath(logoPath) else { return }
        loadIfNeeded()
        let normalizedAspect = logoAspect.flatMap { (0.2...15).contains($0) ? $0 : nil }
        if let existing = entries[subjectID],
           existing.logoPath == path,
           existing.logoAspect == normalizedAspect,
           existing.mediaType == mediaType,
           existing.mediaID == mediaID {
            touch(subjectID)
            return
        }
        upsert(subjectID, Entry(
            logoPath: path,
            logoAspect: normalizedAspect,
            checkedAt: now(),
            mediaType: mediaType,
            mediaID: mediaID
        ))
        schedulePersist()
    }

    public func recordMiss(subjectID: Int, mediaType: String?, mediaID: Int?) {
        loadIfNeeded()
        upsert(subjectID, Entry(
            logoPath: nil,
            logoAspect: nil,
            checkedAt: now(),
            mediaType: mediaType,
            mediaID: mediaID
        ))
        schedulePersist()
    }

    public func clear() {
        persistTask?.cancel()
        persistTask = nil
        entries.removeAll()
        accessTicks.removeAll()
        nextTick = 1
        loaded = true
        try? FileManager.default.removeItem(at: fileURL)
    }

    public func flush() {
        persistTask?.cancel()
        persistTask = nil
        persist()
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(Storage.self, from: data) else { return }
        entries = decoded.entries
        accessTicks.removeAll(keepingCapacity: true)
        nextTick = 1
        for id in decoded.order where entries[id] != nil {
            accessTicks[id] = nextTick
            nextTick += 1
        }
        for key in entries.keys where accessTicks[key] == nil {
            accessTicks[key] = nextTick
            nextTick += 1
        }
    }

    private func upsert(_ subjectID: Int, _ entry: Entry) {
        entries[subjectID] = entry
        touch(subjectID)
        trim()
    }

    private func touch(_ subjectID: Int) {
        accessTicks[subjectID] = nextTick
        nextTick += 1
    }

    private func orderedKeys() -> [Int] {
        entries.keys.sorted { (accessTicks[$0] ?? 0) < (accessTicks[$1] ?? 0) }
    }

    private func trim() {
        guard entries.count > Self.maxEntries else { return }
        let drop = min(Self.evictBatch, entries.count - Self.maxEntries + Self.evictBatch)
        let doomed = orderedKeys().prefix(drop)
        for id in doomed {
            entries[id] = nil
            accessTicks[id] = nil
        }
    }

    private func schedulePersist() {
        if persistDebounce <= .zero {
            persist()
            return
        }
        persistTask?.cancel()
        let delay = persistDebounce
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.persist()
        }
    }

    private func persist() {
        let payload = Storage(entries: entries, order: orderedKeys())
        guard let data = try? JSONEncoder().encode(payload), data.count < 4 * 1024 * 1024 else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    private struct Storage: Codable {
        var entries: [Int: Entry]
        var order: [Int]
    }
}
