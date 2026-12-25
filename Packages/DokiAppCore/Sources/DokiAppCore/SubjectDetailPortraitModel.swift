import Foundation
import DokiCore

/// Pure season resolution for the iPhone detail hero. The public map's
/// stills reference wins when it names a TMDB season; otherwise a single
/// primary `S<n>E` season is used only when its mapped episodes start at E1.
/// A continuation that starts at E13 inside the same TMDB season uses the
/// show-level poster instead of the wrong season's artwork.
enum SubjectDetailPortrait {
    private static let seasonEpisode = try! NSRegularExpression(pattern: #"S(\d+)E(\d+)"#)

    static func season(for mapping: MappedArtwork?) -> Int? {
        guard let mapping, mapping.mediaType == "tv" else { return nil }
        if mapping.stillReferences.count == 1 {
            let parts = mapping.stillReferences[0].split(separator: "/")
            if parts.count == 4, parts[2] == "season",
               let season = Int(parts[3]), season > 0 {
                return season
            }
        }
        guard mapping.stillReferences.count <= 1,
              let text = mapping.episodeMapping, !text.isEmpty else { return nil }
        let string = text as NSString
        let matches = seasonEpisode.matches(in: text, range: NSRange(location: 0, length: string.length))
        var seasons: [Int: [Int]] = [:]
        for match in matches {
            guard let season = Int(string.substring(with: match.range(at: 1))),
                  let episode = Int(string.substring(with: match.range(at: 2))),
                  season > 0 else { continue }
            seasons[season, default: []].append(episode)
        }
        guard seasons.count == 1,
              let (season, episodes) = seasons.first,
              episodes.min() == 1 else { return nil }
        return season
    }
}

public extension AppModel {
    func detailPortrait(for subjectID: String) -> URL? {
        detailPortraits[subjectID]
    }

    /// Fetches a text-free TMDB portrait for the iPhone detail hero when the
    /// home hero has none. Season-specific posters are preferred; otherwise
    /// the show/movie poster set is used. Failure keeps the existing Bangumi
    /// cover fallback and never blocks the page.
    func loadDetailPortrait(_ subjectID: String, force: Bool = false) async {
        guard !usesFixtures,
              let subject = subject(id: subjectID), subject.isRealCatalog else { return }
        // The home hero's text-free portrait is already a valid detail hero.
        if let persisted = subject.detailPortraitURL {
            detailPortraits[subjectID] = persisted
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
            return
        }
        guard subject.heroPortraitURL == nil else {
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
            return
        }
        guard let work = await resolvedTMDBWork(for: subjectID) else {
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
            return
        }
        let season = SubjectDetailPortrait.season(for: work.mapping)
        let configuration = serviceConfigurationRevision
        let key = "\(work.mediaType)/\(work.mediaID)|season=\(season ?? 0)|\(configuration)"
        if !force, detailPortraitKeys[subjectID] == key {
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
            return
        }
        if detailPortraitInflight[subjectID] == key { return }
        guard let tmdb = directTMDB else {
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
            return
        }

        detailPortraitInflight[subjectID] = key
        loadingDetailPortraitSubjectIDs.insert(subjectID)
        let revision = UUID()
        detailPortraitRevisions[subjectID] = revision
        defer {
            if detailPortraitInflight[subjectID] == key {
                detailPortraitInflight[subjectID] = nil
                loadingDetailPortraitSubjectIDs.remove(subjectID)
            }
            detailPortraitAttemptedSubjectIDs.insert(subjectID)
        }

        do {
            let url = try await tmdb.detailPortrait(
                mediaType: work.mediaType,
                mediaID: work.mediaID,
                season: season
            )
            try Task.checkCancellation()
            guard detailPortraitRevisions[subjectID] == revision,
                  configuration == serviceConfigurationRevision else { return }
            detailPortraits[subjectID] = url
            detailPortraitKeys[subjectID] = key
            if let url {
                catalogSubjects[subjectID]?.detailPortraitURL = url
                schedulePersistCatalog()
                let cache = environment.artworkCache
                Task(priority: .utility) { await cache.prefetchToDisk(url) }
            }
        } catch is CancellationError {
            return
        } catch {
            // Keep the Bangumi cover fallback; retry on the next detail visit.
        }
    }
}
