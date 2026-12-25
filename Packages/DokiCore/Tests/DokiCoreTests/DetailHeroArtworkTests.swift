import Foundation
import Testing
@testable import DokiCore

struct DetailHeroArtworkTests {
    private func image(
        _ name: String,
        kind: DetailHeroImageKind,
        width: Int,
        height: Int,
        votes: Int,
        language: String? = nil
    ) -> DetailHeroImage {
        DetailHeroImage.tmdb(
            path: "/\(name).jpg",
            kind: kind,
            width: width,
            height: height,
            voteCount: votes,
            voteAverage: Double(votes) / 2,
            language: language
        )!
    }

    private func tvMapping(
        stills: [String] = [],
        episodes: String? = nil
    ) -> MappedArtwork {
        var mapping = MappedArtwork(
            subjectID: 1,
            mediaType: "tv",
            mediaID: 42,
            backdropPath: nil,
            logoPath: nil,
            logoAspect: nil,
            manual: false
        )
        mapping.stillReferences = stills
        mapping.episodeMapping = episodes
        return mapping
    }

    @Test func explicitSeasonReferenceWins() {
        #expect(DetailHeroArtworkResolver.seasonIdentity(
            for: tvMapping(stills: ["tv/42/season/3"])
        ) == .season(3))
    }

    @Test func continuationInsideOneSeasonStillUsesThatSeason() {
        let mapping = tvMapping(episodes: "S1E13 S1E14 S1E15")
        #expect(DetailHeroArtworkResolver.seasonIdentity(for: mapping) == .season(1))
        #expect(DetailHeroArtworkResolver.seasonStartEpisode(for: mapping) == 13)
    }

    @Test func secondCourCanPickADifferentTextlessPosterFromTheSameSeason() {
        let candidates = DetailHeroCandidates(seasonPosters: [
            image("season-a", kind: .seasonPoster, width: 2_000, height: 3_000, votes: 20),
            image("season-b", kind: .seasonPoster, width: 1_800, height: 2_700, votes: 10),
        ])
        #expect(DetailHeroArtworkResolver.pickPortrait(
            identity: .season(1), candidates: candidates, variant: 0
        )?.fullURL.lastPathComponent == "season-a.jpg")
        #expect(DetailHeroArtworkResolver.pickPortrait(
            identity: .season(1), candidates: candidates, variant: 1
        )?.fullURL.lastPathComponent == "season-b.jpg")
    }

    @Test func singleSeasonStartingAtEpisodeOneUsesTheSeason() {
        #expect(DetailHeroArtworkResolver.seasonIdentity(
            for: tvMapping(episodes: "S2E1 S2E2")
        ) == .season(2))
    }

    @Test func multiSeasonMappingFallsBackToShowArtwork() {
        #expect(DetailHeroArtworkResolver.seasonIdentity(
            for: tvMapping(episodes: "S1E1 S2E1 S2E2")
        ) == .show)
    }

    @Test func movieMappingIsMovie() {
        let mapping = MappedArtwork(
            subjectID: 1,
            mediaType: "movie",
            mediaID: 42,
            backdropPath: nil,
            logoPath: nil,
            logoAspect: nil,
            manual: false
        )
        #expect(DetailHeroArtworkResolver.seasonIdentity(for: mapping) == .movie)
    }

    @Test func textlessSeasonPosterBeatsLocalizedAndShowArtwork() {
        let candidates = DetailHeroCandidates(
            seasonPosters: [
                image("season-zh", kind: .seasonPoster, width: 2_000, height: 3_000, votes: 300, language: "zh"),
                image("season-textless", kind: .seasonPoster, width: 1_500, height: 2_250, votes: 4),
            ],
            showPosters: [
                image("show-textless", kind: .showPoster, width: 2_000, height: 3_000, votes: 50),
            ]
        )
        let picked = DetailHeroArtworkResolver.pickPortrait(identity: .season(2), candidates: candidates)
        #expect(picked?.fullURL.lastPathComponent == "season-textless.jpg")
    }

    @Test func showPosterIsUsedWhenTheSeasonHasNoTextlessPoster() {
        let candidates = DetailHeroCandidates(
            seasonPosters: [
                image("season-zh", kind: .seasonPoster, width: 2_000, height: 3_000, votes: 300, language: "zh"),
            ],
            showPosters: [
                image("show-textless", kind: .showPoster, width: 1_400, height: 2_100, votes: 2),
            ]
        )
        let picked = DetailHeroArtworkResolver.pickPortrait(identity: .season(2), candidates: candidates)
        #expect(picked?.fullURL.lastPathComponent == "show-textless.jpg")
    }

    @Test func bangumiFallbackIsKeptWhenNoTextlessPosterExists() {
        let mapping = tvMapping()
        let bangumi = DetailHeroImage.bangumi(
            preview: URL(string: "https://lain.bgm.tv/pic/cover/c/1.jpg")!,
            full: URL(string: "https://lain.bgm.tv/pic/cover/l/1.jpg")!
        )
        let hero = DetailHeroArtworkResolver.resolve(
            mapping: mapping,
            candidates: DetailHeroCandidates(
                showPosters: [image("show-zh", kind: .showPoster, width: 1_000, height: 1_500, votes: 30, language: "zh")]
            ),
            bangumiPortrait: bangumi
        )
        #expect(hero.portrait?.kind == .bangumiPoster)
        #expect(hero.portraitIsTextless == false)
        #expect(hero.wide == nil)
        #expect(hero.usesPosterLedWide)
    }

    @Test func wideArtworkFiltersTextAndUsesOriginal() {
        let candidates = DetailHeroCandidates(
            backdrops: [
                image("square", kind: .backdrop, width: 1_920, height: 1_920, votes: 99),
                image("small", kind: .backdrop, width: 1_000, height: 562, votes: 99),
                image("localized", kind: .backdrop, width: 3_840, height: 2_160, votes: 99, language: "en"),
                image("hero", kind: .backdrop, width: 1_920, height: 1_080, votes: 12),
            ]
        )
        let picked = DetailHeroArtworkResolver.pickWide(candidates.backdrops)
        #expect(picked?.fullURL.absoluteString.hasSuffix("/original/hero.jpg") == true)
        #expect(picked?.previewURL.absoluteString.hasSuffix("/w1280/hero.jpg") == true)
        #expect(picked?.isTextless == true)
    }

    @Test func seasonsWalkTheWidePoolInOrder() {
        let candidates = DetailHeroCandidates(backdrops: [
            image("wide-a", kind: .backdrop, width: 3_840, height: 2_160, votes: 40),
            image("wide-b", kind: .backdrop, width: 3_840, height: 2_160, votes: 30),
            image("wide-c", kind: .backdrop, width: 3_840, height: 2_160, votes: 20),
            image("wide-d", kind: .backdrop, width: 3_840, height: 2_160, votes: 10),
        ])

        func wide(_ episodes: String) -> String? {
            DetailHeroArtworkResolver.resolve(
                mapping: tvMapping(episodes: episodes),
                candidates: candidates,
                bangumiPortrait: nil
            ).wide?.fullURL.lastPathComponent
        }

        #expect(wide("S1E1") == "wide-a.jpg")
        #expect(wide("S2E1") == "wide-b.jpg")
        #expect(wide("S3E1") == "wide-c.jpg")
        #expect(wide("S4E1") == "wide-d.jpg")
    }

    @Test func secondCourUsesADifferentWideFromTheSameSeason() {
        let candidates = DetailHeroCandidates(backdrops: [
            image("wide-a", kind: .backdrop, width: 3_840, height: 2_160, votes: 40),
            image("wide-b", kind: .backdrop, width: 3_840, height: 2_160, votes: 30),
            image("wide-c", kind: .backdrop, width: 3_840, height: 2_160, votes: 20),
            image("wide-d", kind: .backdrop, width: 3_840, height: 2_160, votes: 10),
        ])

        let firstCour = DetailHeroArtworkResolver.resolve(
            mapping: tvMapping(episodes: "S1E1"),
            candidates: candidates,
            bangumiPortrait: nil
        )
        let secondCour = DetailHeroArtworkResolver.resolve(
            mapping: tvMapping(episodes: "S1E13"),
            candidates: candidates,
            bangumiPortrait: nil,
            variant: 1
        )

        #expect(firstCour.wide?.fullURL.lastPathComponent == "wide-a.jpg")
        #expect(secondCour.wide?.fullURL.lastPathComponent == "wide-d.jpg")
        #expect(firstCour.wide != secondCour.wide)
    }

    @Test func oddWidePoolKeepsSecondCourDistinctFromItsMiddleSeason() {
        let candidates = DetailHeroCandidates(backdrops: [
            image("wide-a", kind: .backdrop, width: 3_840, height: 2_160, votes: 50),
            image("wide-b", kind: .backdrop, width: 3_840, height: 2_160, votes: 40),
            image("wide-c", kind: .backdrop, width: 3_840, height: 2_160, votes: 30),
            image("wide-d", kind: .backdrop, width: 3_840, height: 2_160, votes: 20),
            image("wide-e", kind: .backdrop, width: 3_840, height: 2_160, votes: 10),
        ])
        let firstCour = DetailHeroArtworkResolver.resolve(
            mapping: tvMapping(episodes: "S3E1"),
            candidates: candidates,
            bangumiPortrait: nil
        )
        let secondCour = DetailHeroArtworkResolver.resolve(
            mapping: tvMapping(episodes: "S3E13"),
            candidates: candidates,
            bangumiPortrait: nil,
            variant: 1
        )
        #expect(firstCour.wide?.fullURL.lastPathComponent == "wide-c.jpg")
        #expect(secondCour.wide != nil)
        #expect(firstCour.wide != secondCour.wide)
    }

    @Test func widePoolWrapsWhenThereAreFewerImagesThanSeasons() {
        let candidates = DetailHeroCandidates(backdrops: [
            image("wide-a", kind: .backdrop, width: 3_840, height: 2_160, votes: 40),
            image("wide-b", kind: .backdrop, width: 3_840, height: 2_160, votes: 30),
        ])

        func wide(_ episodes: String) -> String? {
            DetailHeroArtworkResolver.resolve(
                mapping: tvMapping(episodes: episodes),
                candidates: candidates,
                bangumiPortrait: nil
            ).wide?.fullURL.lastPathComponent
        }

        #expect(wide("S1E1") == "wide-a.jpg")
        #expect(wide("S2E1") == "wide-b.jpg")
        #expect(wide("S3E1") == "wide-a.jpg")
    }

    @Test func movieAndShowMappingsKeepTheBestWide() {
        let candidates = DetailHeroCandidates(backdrops: [
            image("wide-a", kind: .backdrop, width: 3_840, height: 2_160, votes: 40),
            image("wide-b", kind: .backdrop, width: 3_840, height: 2_160, votes: 30),
        ])
        let show = DetailHeroArtworkResolver.resolve(
            mapping: tvMapping(episodes: "S1E1 S2E1"),
            candidates: candidates,
            bangumiPortrait: nil
        )
        let movie = DetailHeroArtworkResolver.resolve(
            mapping: MappedArtwork(
                subjectID: 1,
                mediaType: "movie",
                mediaID: 42,
                backdropPath: nil,
                logoPath: nil,
                logoAspect: nil,
                manual: false
            ),
            candidates: candidates,
            bangumiPortrait: nil
        )
        #expect(show.wide?.fullURL.lastPathComponent == "wide-a.jpg")
        #expect(movie.wide?.fullURL.lastPathComponent == "wide-a.jpg")
    }

    @Test func portraitUsesW1280AndW780Renditions() {
        let poster = image("season", kind: .seasonPoster, width: 2_000, height: 3_000, votes: 3)
        #expect(poster.previewURL.absoluteString.hasSuffix("/w780/season.jpg"))
        #expect(poster.fullURL.absoluteString.hasSuffix("/w1280/season.jpg"))
    }

    @Test func noWideBackdropBecomesPosterLed() {
        let hero = DetailHeroArtworkResolver.resolve(
            mapping: tvMapping(stills: ["tv/42/season/1"]),
            candidates: DetailHeroCandidates(
                seasonPosters: [image("season", kind: .seasonPoster, width: 1_500, height: 2_250, votes: 3)]
            ),
            bangumiPortrait: nil
        )
        #expect(hero.portrait != nil)
        #expect(hero.wide == nil)
        #expect(hero.usesPosterLedWide)
    }
}
