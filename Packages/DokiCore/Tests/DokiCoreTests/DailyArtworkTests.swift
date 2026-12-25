import Foundation
import Testing
@testable import DokiCore

struct DailyArtworkTests {
    @Test("Portraits and landscapes must be real, correctly oriented and large enough")
    func orientation() {
        #expect(ArtworkOrientation.poster.accepts(width: 400, height: 600))
        #expect(ArtworkOrientation.backdrop.accepts(width: 1280, height: 720))
        #expect(!ArtworkOrientation.poster.accepts(width: 1280, height: 720))
        #expect(!ArtworkOrientation.backdrop.accepts(width: 400, height: 600))
        #expect(!ArtworkOrientation.poster.accepts(width: 100, height: 100))
        #expect(!ArtworkOrientation.backdrop.accepts(width: 320, height: 180))
        #expect(!ArtworkOrientation.poster.accepts(width: .nan, height: 600))
    }
    @Test("A validation proof cannot bless a different image or a missing cover")
    func identity() throws {
        var subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"name":"Self-made","type":2,"images":{"large":"https://lain.bgm.tv/portrait.jpg"}}"#.utf8)).subject()
        let poster = try #require(subject.posterURL)
        let backdrop = URL(string: "https://image.tmdb.org/t/p/w1280/Backdrop.jpg")!
        let proof = DailyArtworkProof(poster: poster, backdrop: backdrop, verifiedAt: .now)
        #expect(!proof.matches(subject))
        subject.backdropURL = backdrop
        #expect(proof.matches(subject))
        subject.posterURL = URL(string: "https://lain.bgm.tv/replacement.jpg")
        #expect(!proof.matches(subject))
        subject.posterURL = nil
        #expect(!proof.matches(subject))
    }
}
