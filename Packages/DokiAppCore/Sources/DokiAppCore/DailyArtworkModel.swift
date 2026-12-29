import Foundation
import DokiCore

public extension AppModel {
    /// Best-effort artwork enhancement never gates the factual daily schedule.
    func refreshDailyArtwork() async {
        guard !usesFixtures else { return }
        guard hubURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || configuredHubURL != nil else { return }
        let day = DiscoveryPolicy.day(.now)
        let ids = calendarSubjects(on: .now, calendar: DiscoveryPolicy.calendar).map(\.id)
        guard !ids.isEmpty else { return }
        let address = hubURLString
        let key = "\(address)|\(day)|\(ids.joined(separator: ","))"
        guard dailyArtworkLoadingKey != key else { return }
        dailyArtworkGeneration += 1
        let generation = dailyArtworkGeneration
        dailyArtworkLoadingKey = key
        defer { if generation == dailyArtworkGeneration { dailyArtworkLoadingKey = nil } }
        for start in stride(from: 0, to: ids.count, by: 3) {
            let results = await withTaskGroup(of: (String, DailyArtworkProof?).self) { group in
                for id in ids.dropFirst(start).prefix(3) {
                    group.addTask { (id, await self.prepareDailyArtwork(id)) }
                }
                var result: [(String, DailyArtworkProof?)] = []
                for await value in group { result.append(value) }
                return result
            }
            guard !Task.isCancelled, generation == dailyArtworkGeneration, address == hubURLString,
                  day == DiscoveryPolicy.day(.now), ids == calendarSubjects(on: .now, calendar: DiscoveryPolicy.calendar).map(\.id) else { return }
            for (id, proof) in results {
                guard let proof, let subject = catalogSubjects[id], proof.matches(subject) else { continue }
                dailyArtworkProofs[id] = proof
            }
        }
        // A transient network failure keeps an earlier proof for the same two
        // URLs. Missing/new/replaced images still appear with the standard fallback.
        if dailyArtworkProofs.count > 256 {
            dailyArtworkProofs = Dictionary(uniqueKeysWithValues: dailyArtworkProofs.sorted { $0.value.verifiedAt > $1.value.verifiedAt }.prefix(256).map { ($0.key, $0.value) })
        }
        updateDiscoveryToday()
        persistDiscovery(); persistCatalog()
    }
    private func prepareDailyArtwork(_ id: String) async -> DailyArtworkProof? {
        guard let initial = catalogSubjects[id], initial.isRealCatalog else { return nil }
        if let proof = dailyArtworkProofs[id], proof.matches(initial), Date.now.timeIntervalSince(proof.verifiedAt) < 6 * 3600 {
            return proof
        }
        let address = hubURLString
        if initial.posterURL == nil {
            // The calendar is sparse; an existing full Bangumi cover may still
            // be available. Never guess another season's picture by title.
            if let detail = try? await catalogClient.subject(initial.bgmSubjectId), address == hubURLString, !Task.isCancelled {
                mergeCatalog(detail)
            }
        }
        guard !Task.isCancelled, address == hubURLString else { return nil }
        await loadArtwork(id, preheatLogo: false)
        guard !Task.isCancelled, address == hubURLString,
              let subject = catalogSubjects[id], let poster = subject.posterURL, let backdrop = subject.backdropURL,
              poster != backdrop else { return nil }
        do {
            async let portrait: () = environment.artworkCache.prefetch(poster, orientation: .poster)
            async let landscape: () = environment.artworkCache.prefetch(backdrop, orientation: .backdrop)
            _ = try await (portrait, landscape)
            try Task.checkCancellation()
            return DailyArtworkProof(poster: poster, backdrop: backdrop, verifiedAt: .now)
        } catch { return nil }
    }
}
