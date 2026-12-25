import Foundation
import Testing
@testable import DokiCore

@Suite("Public subject short reviews")
struct CatalogCommentsTests {
    private func page(_ total: Int, _ records: [(Int, String)]) -> CatalogCommentPage {
        .init(total: total, data: records.map { CatalogComment(id: $0.0, user: .init(username: "self-made", nickname: ""), rate: 0, comment: $0.1, updatedAt: 1_790_000_000) })
    }
    @Test("Missing authors and short pages advance the raw limit, never skip remaining reviews")
    func cursor() {
        var feed = CatalogCommentFeed()
        feed.accept(page(41, [(1, "first"), (2, "second")]), at: 0)
        #expect(feed.offset == 20)
        #expect(feed.hasMore)
        feed.accept(page(41, []), at: 20)
        #expect(feed.offset == 40)
        #expect(feed.hasMore)
        feed.accept(page(41, [(3, "last")]), at: 40)
        #expect(feed.offset == 60)
        #expect(!feed.hasMore)
    }
    @Test("Duplicate reviews update in place; blank content and outdated pages never replace the feed")
    func recovery() {
        var feed = CatalogCommentFeed()
        feed.accept(page(50, [(1, "old"), (2, "keep"), (3, "   ")]), at: 0)
        feed.accept(page(50, [(1, "updated"), (4, "new")]), at: 20)
        #expect(feed.comments.map(\.id) == [1,2,4])
        #expect(feed.comments.first?.comment == "updated")
        feed.accept(page(1, [(99, "late first page")]), at: 0)
        #expect(feed.comments.map(\.id) == [1,2,4])
        #expect(feed.offset == 40)
    }
    @Test("Official camel-case response keeps real author, date and optional score")
    func decode() throws {
        let value = try JSONDecoder().decode(CatalogCommentPage.self, from: Data(#"{"total":1,"data":[{"id":98,"user":{"username":"self-made","nickname":"演示","avatar":{"medium":"https://lain.bgm.tv/demo.jpg"}},"rate":8,"comment":"自造测试内容","updatedAt":1790000000}]}"#.utf8))
        #expect(value.data.first?.authorName == "演示")
        #expect(value.data.first?.score == 8)
        #expect(value.data.first?.updatedAt == 1_790_000_000)
        #expect(page(1, [(1, "test")]).data.first?.score == nil)
        #expect(page(1, [(1, "test")]).data.first?.authorName == "self-made")
    }
}
