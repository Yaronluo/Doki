import XCTest
@testable import DokiCore

final class SimilarSubjectsTests: XCTestCase {
    private func decode(_ json: String) throws -> CatalogSubject {
        try JSONDecoder().decode(CatalogSubject.self, from: Data(json.utf8))
    }

    func testTagsDropFormatTagsAndDuplicates() {
        XCTAssertEqual(
            SimilarSubjects.tags(from: ["漫画改", "校园", "校园", "日常", "原创", "  "]),
            ["校园", "日常"])
    }

    func testRankPrefersSharedGenresThenScoreAndDropsUnsafeEntries() throws {
        let candidates = [
            // 2 shared tags; lower score must still win.
            try decode(#"{"id":1,"type":2,"name":"A","rating":{"score":7.5,"total":2000},"tags":[{"name":"校园"},{"name":"日常"}]}"#),
            // 1 shared tag, highest score.
            try decode(#"{"id":2,"type":2,"name":"B","rating":{"score":8.6,"total":900},"tags":[{"name":"校园"},{"name":"科幻"}]}"#),
            // 1 shared tag, lower score.
            try decode(#"{"id":3,"type":2,"name":"C","rating":{"score":8.2,"total":700},"tags":[{"name":"日常"}]}"#),
            // 0 shared tags, still valid.
            try decode(#"{"id":4,"type":2,"name":"D","rating":{"score":9.0,"total":600},"tags":[{"name":"音乐"}]}"#),
            // Excluded by NSFW, series, low score, low count, self, wrong type.
            try decode(#"{"id":5,"type":2,"name":"E","nsfw":true,"rating":{"score":8.8,"total":900},"tags":[{"name":"校园"}]}"#),
            try decode(#"{"id":6,"type":2,"name":"F","rating":{"score":8.8,"total":900},"tags":[{"name":"校园"}]}"#),
            try decode(#"{"id":7,"type":2,"name":"G","rating":{"score":6.0,"total":900},"tags":[{"name":"校园"}]}"#),
            try decode(#"{"id":8,"type":2,"name":"H","rating":{"score":8.8,"total":100},"tags":[{"name":"校园"}]}"#),
            try decode(#"{"id":9,"type":2,"name":"I","rating":{"score":8.8,"total":900},"tags":[{"name":"校园"}]}"#),
            try decode(#"{"id":10,"type":3,"name":"J","rating":{"score":8.8,"total":900},"tags":[{"name":"校园"}]}"#)
        ]
        let ranked = SimilarSubjects.rank(
            candidates: candidates,
            excluding: [6, 9],
            rootTags: ["漫画改", "校园", "日常", "搞笑"])
        XCTAssertEqual(ranked.map(\.id), [1, 2, 3, 4])
    }

    func testRankRespectsLimitAndEmptyGenres() throws {
        let candidate = try decode(#"{"id":1,"type":2,"name":"A","rating":{"score":8.0,"total":900},"tags":[{"name":"校园"}]}"#)
        XCTAssertEqual(SimilarSubjects.rank(candidates: [candidate], excluding: [], rootTags: [], limit: 4).count, 1)
        XCTAssertEqual(SimilarSubjects.rank(candidates: [candidate], excluding: [], rootTags: ["校园"], limit: 0).count, 0)
        XCTAssertEqual(SimilarSubjects.tags(from: ["漫画改", "原创"]), [])
    }
}
