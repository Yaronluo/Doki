import Foundation
import DokiCore

public extension AppModel {
    /// Route-agnostic catalog read identity: switching Bangumi route mode (auto /
    /// ECH / mirror / custom) must preserve cached public subjects, episodes, comments,
    /// and discovery curation instead of discarding local state.
    var catalogReadIdentity: String { hubURLString }
    func comments(for id: String) -> [CatalogComment] {
        guard commentSources[id] == catalogReadIdentity else { return [] }
        return subjectComments[id]?.comments ?? []
    }
    func loadComments(_ id: String, more: Bool = false) async {
        let source = catalogReadIdentity
        guard !loadingComments.contains(id) || commentSources[id] != source else { return }
        if usesFixtures {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--demo-detail-community") || ProcessInfo.processInfo.arguments.contains("--demo-detail-shelves") {
                let count = ProcessInfo.processInfo.arguments.contains("--demo-detail-shelves") ? 40 : 6
                let entries = (1...count).map { n in CatalogComment(id: n, user: .init(username: "demo-\(n)", nickname: "演示观众 \(n) · 自造"), rate: 8,
                    comment: "这是自造的界面测试短评。星海中的邮局、夜晚的来信与平凡的相遇，构成了这一段温柔的旅程。", updatedAt: 1_790_000_000 + n) }
                var feed = CatalogCommentFeed()
                for offset in stride(from: 0, to: entries.count, by: 20) { feed.accept(.init(total: entries.count, data: Array(entries.dropFirst(offset).prefix(20))), at: offset) }
                subjectComments[id] = feed; commentSources[id] = source
            }
            #endif
            return
        }
        guard let subject = subject(id: id), subject.isBangumiBacked else { return }
        if commentSources[id] != source {
            subjectComments[id] = CatalogCommentFeed(); commentSources[id] = source
            commentErrors[id] = nil
        }
        if !more, subjectComments[id]?.total != nil { return }
        guard subjectComments[id]?.hasMore != false, (subjectComments[id]?.offset ?? 0) <= 10000 else { return }
        let revision = UUID(), client = catalogClient
        commentRevisions[id] = revision; loadingComments.insert(id)
        defer {
            if commentRevisions[id] == revision { loadingComments.remove(id); commentRevisions[id] = nil }
        }
        do {
            let offset = subjectComments[id]?.offset ?? 0
            let page = try await client.comments(subject.bgmSubjectId, offset: offset)
            try Task.checkCancellation()
            guard catalogReadIdentity == source, commentRevisions[id] == revision else { return }
            subjectComments[id, default: CatalogCommentFeed()].accept(page, at: offset)
            commentErrors[id] = nil
        } catch is CancellationError {} catch {
            guard catalogReadIdentity == source, commentRevisions[id] == revision else { return }
            commentErrors[id] = "暂时无法读取吐槽"
        }
    }
}
