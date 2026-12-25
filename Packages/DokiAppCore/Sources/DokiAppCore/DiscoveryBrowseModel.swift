import Foundation
import Observation
import DokiCore

@MainActor @Observable
public final class DiscoveryBrowseModel {
    public private(set) var subjects: [Subject] = []
    public private(set) var isLoading = false
    public private(set) var hasMore = true
    public private(set) var hasLoadedPage = false
    public private(set) var error: String?
    public private(set) var columns = 6
    @ObservationIgnored private var pendingSubjects: [Subject] = []
    public let shelfID: String
    public let kind: DiscoveryKind
    public let title: String
    public var isToday: Bool { kind == .today }
    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let fetch: @Sendable (DiscoveryBrowseRequest) async throws -> DiscoveryBrowsePage
    @ObservationIgnored private var cursor: DiscoveryBrowseCursor
    @ObservationIgnored private var candidates: [DiscoveryCandidate] = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var fixtureOffset = 0
    @ObservationIgnored private var fixtureSubjects: [Subject] = []

    public init(app: AppModel, shelfID: String, fetch: (@Sendable (DiscoveryBrowseRequest) async throws -> DiscoveryBrowsePage)? = nil) {
        self.app = app
        self.shelfID = shelfID
        let kind = DiscoveryKind(rawValue: shelfID) ?? .season
        self.kind = kind
        // Freeze the editorial day/week for the lifetime of this destination.
        let homeShelf = app.discoverPersonalShelves.first { $0.id == shelfID }
            ?? (app.discoverChangeTasteShelf?.id == shelfID ? app.discoverChangeTasteShelf : nil)
            ?? app.discoveryHomepage.first { $0.id == shelfID }
        let fullShelf = kind.isPersonal ? (app.fullPersonalShelf(for: kind) ?? homeShelf) : homeShelf
        let day = app.discoveryShelves.first { $0.id == shelfID }?.day
        let date = day.flatMap { ISO8601DateFormatter().date(from: $0 + "T12:00:00+08:00") } ?? .now
        cursor = DiscoveryBrowseCursor(kind: kind, at: date)
        title = homeShelf?.title ?? fullShelf?.title ?? ([.themeA, .themeB].contains(kind) ? DiscoveryPolicy.theme(kind, at: date).title : kind.title)
        let client = app.catalogClient
        self.fetch = fetch ?? { try await client.discoveryPage($0, kind: kind, at: date) }
        // For personal shelves, expose the entire qualified pool (up to 36) rather than just homepage 10.
        subjects = fullShelf?.picks.compactMap { app.subject(id: $0.subjectID) ?? app.catalogSubjects[$0.subjectID] } ?? []
        if kind.isPersonal {
            hasMore = false
            hasLoadedPage = true
        }
        if app.usesFixtures {
            let seed = app.discoveryShelves.first { $0.id == shelfID }?.picks.compactMap { app.subject(id: $0.subjectID) } ?? app.library.subjects
            fixtureSubjects = seed
            if !isToday, !seed.isEmpty {
                for index in seed.count..<96 {
                    guard let data = try? JSONEncoder().encode(seed[index % seed.count]), var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    json["id"] = "browse-demo-\(shelfID)-\(index)"
                    if let data = try? JSONSerialization.data(withJSONObject: json), let subject = try? JSONDecoder().decode(Subject.self, from: data) { fixtureSubjects.append(subject) }
                }
            }
        }
    }
    public func setColumns(_ count: Int) {
        let count = max(1, count)
        guard columns != count else { return }
        columns = count
        guard hasMore, !isLoading else { return }
        let remainder = subjects.count % count
        if remainder > 0, subjects.count > count {
            pendingSubjects.insert(contentsOf: subjects.suffix(remainder), at: 0)
            subjects.removeLast(remainder)
        }
        publishBatch()
    }
    public func pause() {
        generation += 1; task?.cancel(); task = nil; isLoading = false
    }
    public func requestMore() {
        guard task == nil, !isLoading, hasMore else { return }
        let current = generation
        task = Task { [weak self] in
            guard let self else { return }
            await self.loadMore()
            if self.generation == current { self.task = nil }
        }
    }
    public func loadInitialIfNeeded() async {
        guard !hasLoadedPage, hasMore, !isLoading else { return }
        await loadMore()
    }
    public func nearing(_ id: String) {
        guard let index = subjects.firstIndex(where: { $0.id == id || "discovery-list-\($0.id)" == id }),
              index >= subjects.count - columns * 2 else { return }
        if error == nil { requestMore() }
    }
    public func loadMore() async {
        guard !isLoading, hasMore else { return }
        isLoading = true; error = nil
        let current = generation, address = app.hubURLString
        defer { if current == generation { isLoading = false } }
        do {
            let minimum = columns * 2 + (columns - subjects.count % columns) % columns
            if app.usesFixtures {
                repeat {
                    let next = Array(fixtureSubjects.dropFirst(fixtureOffset).prefix(24))
                    guard !Task.isCancelled, current == generation else { return }
                    fixtureOffset += next.count
                    for subject in next { app.catalogSubjects[subject.id] = subject }
                    stage(next); hasMore = fixtureOffset < fixtureSubjects.count
                } while hasMore && pendingSubjects.count < minimum
                publishBatch()
                hasLoadedPage = true
                return
            }
            // This compatibility path is not exposed by today's homepage.
            if isToday {
                let days = try await app.catalogClient.calendar()
                try Task.checkCancellation()
                guard current == generation, address == app.hubURLString else { return }
                guard !days.isEmpty else { throw CatalogError.unavailable }
                let weekday = DiscoveryPolicy.calendar.component(.weekday, from: .now)
                let entries = days.filter { $0.appleWeekday == weekday }.flatMap(\.items).filter { $0.type == 2 && $0.nsfw != true }
                for entry in entries { app.mergeCatalog(entry, weekday: weekday) }
                stage(entries.compactMap { app.catalogSubjects["bgm-\($0.id)"] }); hasMore = false; publishBatch()
                hasLoadedPage = true
                return
            }
            while hasMore && pendingSubjects.count < minimum {
                guard let request = cursor.request else { hasMore = false; break }
                let page = try await fetch(request)
                try Task.checkCancellation()
                guard current == generation, address == app.hubURLString else { return }
                var nextCursor = cursor
                let entries = try nextCursor.consume(page.source)
                let ids = Set(entries.map(\.id))
                let nextCandidates = candidates + page.candidates.filter { ids.contains($0.subject.id) }
                let picks = DiscoveryPolicy.shelf(kind, candidates: nextCandidates, at: cursor.date).picks
                let matches = Set(picks.map(\.subjectID))
                for candidate in page.candidates where matches.contains("bgm-\(candidate.subject.id)") { app.mergeCatalog(candidate.subject) }
                let values = picks.compactMap { app.catalogSubjects[$0.subjectID] }
                cursor = nextCursor; candidates = nextCandidates; hasMore = cursor.hasMore
                stage(values)
            }
            publishBatch()
            hasLoadedPage = true
        } catch is CancellationError { }
        catch {
            guard current == generation, !Task.isCancelled else { return }
            self.error = "暂时无法继续载入"
        }
    }
    private func stage(_ values: [Subject]) {
        var seen = Set(subjects.map(\.id) + pendingSubjects.map(\.id))
        pendingSubjects += values.filter { seen.insert($0.id).inserted }
    }
    private func publishBatch() {
        let available = subjects.count + pendingSubjects.count
        let count = hasMore ? available / columns * columns - subjects.count : pendingSubjects.count
        guard count > 0 else { return }
        subjects += pendingSubjects.prefix(count)
        pendingSubjects.removeFirst(count)
    }
}
