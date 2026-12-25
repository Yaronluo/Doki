import Testing
@testable import DokiCore

struct CatalogScopeCaptionTests {
    @Test func defaultQueryShowsSortAndCappedWindow() {
        let caption = CatalogScopeCaption.make(
            query: .initial,
            loadedCount: 30,
            reportedTotal: 1000
        )
        #expect(caption == "热度排序 · 收录 1,000+ 部")
    }

    @Test func filteredQueryComposesNaturalSummary() {
        let query = CatalogLibraryQuery(
            year: 2023,
            season: .fall,
            form: .tv,
            tag: "治愈",
            sort: .score,
            minimumRating: 8.0,
            excludeFollowed: true
        )
        let caption = CatalogScopeCaption.make(
            query: query,
            loadedCount: 18,
            reportedTotal: 42
        )
        #expect(caption == "2023 秋 · TV · 治愈 · 8.0 分+ · 仅看未追 · 收录 42 部")
    }

    @Test func fallbackWhenTotalMissingUsesLoadedCount() {
        let caption = CatalogScopeCaption.make(
            query: CatalogLibraryQuery(sort: .latest),
            loadedCount: 24,
            reportedTotal: nil
        )
        #expect(caption == "最新排序 · 已载入 24 部")
    }
}
