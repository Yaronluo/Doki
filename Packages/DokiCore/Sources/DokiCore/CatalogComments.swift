import Foundation

public struct CatalogCommentPage: Decodable, Sendable {
    public let total: Int
    public let data: [CatalogComment]
    public init(total: Int, data: [CatalogComment]) { self.total = total; self.data = data }
}

/// Bangumi's public collection short reviews (吐槽箱), not discussion replies.
public struct CatalogComment: Decodable, Identifiable, Hashable, Sendable {
    public struct Author: Decodable, Hashable, Sendable {
        public struct Avatar: Decodable, Hashable, Sendable { public let small: String?; public let medium: String?; public let large: String? }
        public let username: String
        public let nickname: String
        public let avatar: Avatar?
        public init(username: String, nickname: String) { self.username = username; self.nickname = nickname; avatar = nil }
    }
    public let id: Int
    public let user: Author
    public let rate: Int
    public let comment: String
    public let updatedAt: Int
    public var authorName: String { user.nickname.isEmpty ? user.username : user.nickname }
    public var score: Int? { (1...10).contains(rate) ? rate : nil }
    public init(id: Int, user: Author, rate: Int, comment: String, updatedAt: Int) {
        self.id = id; self.user = user; self.rate = rate; self.comment = comment; self.updatedAt = updatedAt
    }
}

/// Cursor uses the requested raw page width, because the upstream filters out
/// missing authors after pagination. A short visible page is not end-of-source.
public struct CatalogCommentFeed: Sendable {
    public static let pageSize = 20
    public private(set) var comments: [CatalogComment] = []
    public private(set) var offset = 0
    public private(set) var total: Int?
    public var hasMore: Bool { total.map { offset < $0 } ?? true }
    public init() {}
    public mutating func accept(_ page: CatalogCommentPage, at requestedOffset: Int) {
        guard requestedOffset == offset, page.total >= 0 else { return }
        var indexes = Dictionary(comments.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for item in page.data where item.id > 0 && !item.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let index = indexes[item.id] { comments[index] = item }
            else { indexes[item.id] = comments.count; comments.append(item) }
        }
        total = page.total
        offset = requestedOffset + Self.pageSize
    }
}
