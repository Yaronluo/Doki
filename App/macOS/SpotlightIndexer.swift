import Foundation
import CoreSpotlight
import UniformTypeIdentifiers
import DokiCore
import DokiAppCore

/// Indexes followed subjects and playback history into macOS Spotlight.
@MainActor
final class SpotlightIndexer {
    static let shared = SpotlightIndexer()

    private let domain = "com.doki.mac.spotlight"
    private var debounceTask: Task<Void, Never>?
    private var lastSignature: Int?

    private struct IndexEntry: Sendable, Hashable {
        let uniqueID: String
        let title: String
        let description: String
        let keywords: [String]
    }

    func scheduleRefresh(from model: AppModel, delay: Duration = .seconds(2)) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1" { return }
        #endif
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            await self.refresh(from: model)
        }
    }

    func refresh(from model: AppModel) async {
        // Avoid TCC / indexing side-effects during UITest cold start (app can stay AX-disabled).
        #if DEBUG
        if ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1" { return }
        #endif

        var entries: [IndexEntry] = []
        let followed = model.allFollowedSubjects
        let history = Array(model.playbackHistoryItems.prefix(100))
        entries.reserveCapacity(followed.count + history.count)

        for subject in followed {
            entries.append(IndexEntry(
                uniqueID: "subject:\(subject.id)",
                title: subject.title,
                description: model.displaySynopsis(for: subject),
                keywords: ["Doki", "追番", subject.followState.title]
            ))
        }

        for item in history {
            entries.append(IndexEntry(
                uniqueID: "history:\(item.id)",
                title: item.title,
                description: "\(item.episodeLine) · \(item.progressText)",
                keywords: ["Doki", "播放历史"]
            ))
        }

        let signature = entries.hashValue
        guard signature != lastSignature else { return }
        lastSignature = signature

        let domain = self.domain
        await Task.detached(priority: .utility) {
            let items: [CSSearchableItem] = entries.map { entry in
                let attributes = CSSearchableItemAttributeSet(contentType: .content)
                attributes.title = entry.title
                attributes.displayName = entry.title
                attributes.contentDescription = entry.description
                attributes.keywords = entry.keywords
                return CSSearchableItem(
                    uniqueIdentifier: entry.uniqueID,
                    domainIdentifier: domain,
                    attributeSet: attributes
                )
            }
            do {
                try await CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain])
                if !items.isEmpty {
                    try await CSSearchableIndex.default().indexSearchableItems(items)
                }
            } catch {
                // Spotlight is best-effort; browse must not fail because indexing did.
            }
        }.value
    }
}
