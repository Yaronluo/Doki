import Foundation
import Testing
@testable import DokiCore

@Suite("Community skip APIs and subject skip memory")
struct CommunitySkipTests {
    @Test("TheIntroDB v4 parser handles null start/end bounds and all segment kinds")
    func parseTheIntroDBPayload() {
        let json = """
        {
          "tvdb_id": 424536,
          "type": "tv",
          "season": 1,
          "episode": 2,
          "recap": [{"start_ms": 0, "end_ms": 24000}],
          "intro": [{"start_ms": null, "end_ms": 90033}],
          "credits": [{"start_ms": 1460132, "end_ms": 1550078}],
          "preview": [{"start_ms": 1550377, "end_ms": null}]
        }
        """
        let entries = CommunitySkipClient.parseTheIntroDBResponse(Data(json.utf8))
        #expect(entries.count == 4)
        let intro = entries.first { $0.kind == .intro }
        #expect(intro?.startTime == 0)
        #expect(abs((intro?.endTime ?? 0) - 90.033) < 0.01)
        let outro = entries.first { $0.kind == .outro }
        #expect(abs((outro?.startTime ?? 0) - 1460.132) < 0.01)
        #expect(abs((outro?.endTime ?? 0) - 1550.078) < 0.01)
        let preview = entries.first { $0.kind == .preview }
        #expect(abs((preview?.startTime ?? 0) - 1550.377) < 0.01)
        #expect(preview?.endTime == nil)
    }

    @Test("ARM v2 parser maps TMDB seasons to MAL IDs and prefers TV entries")
    func parseARMSeasons() {
        let json = """
        [
          {"myanimelist": 99999, "media": "OVA", "themoviedb": 209867, "themoviedb-season": 1},
          {"myanimelist": 52991, "media": "TV", "themoviedb": 209867, "themoviedb-season": 1},
          {"myanimelist": 59978, "media": "TV", "themoviedb": 209867, "themoviedb-season": 2}
        ]
        """
        let map = CommunitySkipClient.parseARMSeasons(Data(json.utf8))
        #expect(map[1] == 52991)
        #expect(map[2] == 59978)
    }

    @Test("AniSkip v2 parser picks closest episodeLength match per kind")
    func parseAniSkipPayload() {
        let json = """
        {
          "found": true,
          "results": [
            {"interval": {"startTime": 10.0, "endTime": 100.0}, "skipType": "op", "episodeLength": 1490.0},
            {"interval": {"startTime": 6.5, "endTime": 96.5}, "skipType": "op", "episodeLength": 1566.5},
            {"interval": {"startTime": 1460.0, "endTime": 1550.0}, "skipType": "ed", "episodeLength": 1561.0}
          ]
        }
        """
        let entries = CommunitySkipClient.parseAniSkipResponse(Data(json.utf8), actualDuration: 1564.0)
        #expect(entries.count == 2)
        let op = entries.first { $0.kind == .intro }
        #expect(op?.startTime == 6.5)
        #expect(op?.endTime == 96.5)
        #expect(op?.provider == .aniSkip)
        let ed = entries.first { $0.kind == .outro }
        #expect(ed?.startTime == 1460.0)
    }

    @Test("DirectTMDBClient resolves season-2 continuation and explicit episode mappings")
    func resolveTMDBEpisodeIdentity() {
        var mapping = MappedArtwork(
            subjectID: 400602,
            mediaType: "tv",
            mediaID: 209867,
            backdropPath: nil,
            logoPath: nil,
            logoAspect: nil,
            manual: true
        )
        mapping.episodeMapping = "S2E1"
        let id = DirectTMDBClient.resolveEpisodeIdentity(mapping: mapping, episodeSort: 14, orderedMainIndex: 1)
        #expect(id == TMDBEpisodeIdentity(tmdbID: 209867, season: 2, episode: 2, isMovie: false))

        mapping.episodeMapping = "1-12:S1E1 12.5:S0E1"
        let sp = DirectTMDBClient.resolveEpisodeIdentity(mapping: mapping, episodeSort: 12.5, orderedMainIndex: nil)
        #expect(sp == TMDBEpisodeIdentity(tmdbID: 209867, season: 0, episode: 1, isMovie: false))
    }

    @Test("SubjectTrackPreference remains backwards-compatible and preserves cross-episode skip settings")
    func subjectTrackSkipMemoryCodable() throws {
        let legacyJSON = """
        {"audioLanguageCode":"ja","preferSubtitlesDisabled":false,"updatedAt":1000}
        """
        let decodedLegacy = try JSONDecoder().decode(SubjectTrackPreference.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.audioLanguageCode == "ja")
        #expect(decodedLegacy.skipMemory == nil)
        #expect(!decodedLegacy.isEmpty)

        // Old absolute-timestamp fields from earlier builds decode cleanly and are dropped.
        let oldTimestampJSON = """
        {"audioLanguageCode":"ja","preferSubtitlesDisabled":false,"skipMemory":{"introStartSeconds":130,"introEndSeconds":220,"introDurationSeconds":105,"outroStartFromEndSeconds":95,"updatedAt":1000},"updatedAt":1000}
        """
        let decodedOld = try JSONDecoder().decode(SubjectTrackPreference.self, from: Data(oldTimestampJSON.utf8))
        #expect(decodedOld.skipMemory?.introDurationSeconds == 105)
        #expect(decodedOld.skipMemory?.effectivePolicy == .inheritGlobal)
        #expect(decodedOld.skipMemory?.effectiveOffsetSeconds == 0)

        let memory = SubjectSkipPreference(policy: .manualOnly, offsetSeconds: 5.4, introDurationSeconds: 105)
        let pref = SubjectTrackPreference(skipMemory: memory)
        #expect(!pref.isEmpty)
        let roundTripped = try JSONDecoder().decode(SubjectTrackPreference.self, from: JSONEncoder().encode(pref))
        #expect(roundTripped.skipMemory?.policy == .manualOnly)
        #expect(roundTripped.skipMemory?.offsetSeconds == 5)
        #expect(roundTripped.skipMemory?.introDurationSeconds == 105)
    }
}
