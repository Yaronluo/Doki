import Foundation
import Testing
@testable import DokiCore

@Suite("Bangumi studio image renditions")
struct BangumiImageRenditionTests {
    private func url(_ raw: String) throws -> URL {
        try #require(URL(string: raw))
    }

    @Test("Medium person images upgrade to the requested proxy width")
    func upgradesMediumPersonImage() throws {
        let source = try url("https://lain.bgm.tv/r/400/pic/crt/l/b1/b1/645_prsn_jYa4W.jpg")
        let upgraded = BangumiImageRendition.url(source, width: .hero)
        #expect(upgraded.absoluteString == "https://lain.bgm.tv/r/800/pic/crt/l/b1/b1/645_prsn_jYa4W.jpg")
    }

    @Test("Large person images gain the proxy width prefix")
    func prefixesLargePersonImage() throws {
        let source = try url("https://lain.bgm.tv/pic/crt/l/35/5a/57_prsn_xGdDp.jpg?r=1712719287")
        let upgraded = BangumiImageRendition.url(source, width: .card)
        #expect(upgraded.absoluteString == "https://lain.bgm.tv/r/600/pic/crt/l/35/5a/57_prsn_xGdDp.jpg?r=1712719287")
    }

    @Test("Mirror hosts keep their host and only change the rendition path")
    func keepsMirrorHost() throws {
        let source = try url("https://lain.bangumi.lat/r/400/pic/crt/l/c3/e4/2481_prsn_7FM5M.jpg")
        let upgraded = BangumiImageRendition.url(source, width: .hero)
        #expect(upgraded.absoluteString == "https://lain.bangumi.lat/r/800/pic/crt/l/c3/e4/2481_prsn_7FM5M.jpg")
    }

    @Test("Covers, TMDB and unrelated URLs are untouched")
    func leavesNonPersonImagesAlone() throws {
        let cover = try url("https://lain.bgm.tv/r/400/pic/cover/l/ab/cd/123.jpg")
        let tmdb = try url("https://image.tmdb.org/t/p/w500/logo.png")
        let unrelated = try url("https://example.com/pic/crt/l/foo.jpg")
        #expect(BangumiImageRendition.url(cover, width: .hero) == cover)
        #expect(BangumiImageRendition.url(tmdb, width: .hero) == tmdb)
        #expect(BangumiImageRendition.url(unrelated, width: .hero) == unrelated)
    }
}
