import Foundation

/// One exact per-episode broadcast slot from AniList's public GraphQL
/// `AiringSchedule` feed. Unlike weekly recurrence rules, this reflects real
/// episode numbers, premiere timestamps, and hiatus/preemption gaps.
public struct AniListAiringEpisode: Codable, Equatable, Sendable {
    public let mediaID: Int
    public let malID: Int?
    public let episode: Int
    public let airingAt: Date
    public let titleNative: String?
    public let titleRomaji: String?
    public let titleEnglish: String?
    public let synonyms: [String]

    public init(
        mediaID: Int,
        malID: Int? = nil,
        episode: Int,
        airingAt: Date,
        titleNative: String? = nil,
        titleRomaji: String? = nil,
        titleEnglish: String? = nil,
        synonyms: [String] = []
    ) {
        self.mediaID = mediaID
        self.malID = malID
        self.episode = episode
        self.airingAt = airingAt
        self.titleNative = titleNative
        self.titleRomaji = titleRomaji
        self.titleEnglish = titleEnglish
        self.synonyms = synonyms
    }
}

/// Cached window of AniList per-episode airing slots.
public struct AniListScheduleSnapshot: Codable, Equatable, Sendable {
    public let windowStart: Date
    public let windowEnd: Date
    public let episodes: [AniListAiringEpisode]

    public init(
        windowStart: Date,
        windowEnd: Date,
        episodes: [AniListAiringEpisode]
    ) {
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.episodes = episodes
    }

    public func covers(
        day: Date,
        timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai")!
    ) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let dayStart = cal.startOfDay(for: day)
        guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { return false }
        return dayStart >= windowStart && dayEnd <= windowEnd
    }
}

/// Anonymous, zero-API-key AniList GraphQL client for exact episode airing
/// timestamps within a bounded date window.
public struct DirectAniListScheduleClient: Sendable {
    public static let endpoint = URL(string: "https://graphql.anilist.co")!
    private let http: DirectHTTP

    private static let query = """
    query ($start: Int, $end: Int, $page: Int) {
      Page(page: $page, perPage: 50) {
        pageInfo { hasNextPage }
        airingSchedules(airingAt_greater: $start, airingAt_lesser: $end, sort: TIME) {
          airingAt
          episode
          media {
            id
            idMal
            title { native romaji english }
            synonyms
          }
        }
      }
    }
    """

    public init(http: DirectHTTP = DirectHTTP()) {
        self.http = http
    }

    public func schedule(
        from start: Date,
        to end: Date,
        maxPages: Int = 5
    ) async throws -> AniListScheduleSnapshot {
        let startTS = Int(start.timeIntervalSince1970)
        let endTS = Int(end.timeIntervalSince1970)
        var collected: [AniListAiringEpisode] = []

        for page in 1...max(1, maxPages) {
            try Task.checkCancellation()
            let payload = GraphQLRequest(
                query: Self.query,
                variables: .init(start: startTS, end: endTS, page: page)
            )
            let body = try JSONEncoder().encode(payload)
            var request = URLRequest(url: Self.endpoint)
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("Doki/1.0", forHTTPHeaderField: "User-Agent")

            let response = try await http.send(request, maxBytes: 4 * 1024 * 1024)
            guard (200..<300).contains(response.status) else {
                if !collected.isEmpty { break }
                throw DirectServiceError("AniList 放送时间表请求失败（HTTP \(response.status)）。")
            }

            let decoded = try JSONDecoder().decode(GraphQLResponse.self, from: response.data)
            let pageData = decoded.data?.Page
            for item in pageData?.airingSchedules ?? [] {
                guard let media = item.media, item.episode > 0 else { continue }
                collected.append(
                    AniListAiringEpisode(
                        mediaID: media.id,
                        malID: media.idMal,
                        episode: item.episode,
                        airingAt: Date(timeIntervalSince1970: TimeInterval(item.airingAt)),
                        titleNative: media.title?.native,
                        titleRomaji: media.title?.romaji,
                        titleEnglish: media.title?.english,
                        synonyms: media.synonyms ?? []
                    )
                )
            }
            if pageData?.pageInfo?.hasNextPage != true {
                break
            }
        }

        return AniListScheduleSnapshot(
            windowStart: start,
            windowEnd: end,
            episodes: collected
        )
    }

    private struct GraphQLRequest: Encodable {
        struct Variables: Encodable {
            let start: Int
            let end: Int
            let page: Int
        }
        let query: String
        let variables: Variables
    }

    private struct GraphQLResponse: Decodable {
        struct DataNode: Decodable {
            struct PageNode: Decodable {
                struct PageInfo: Decodable {
                    let hasNextPage: Bool?
                }
                struct ScheduleNode: Decodable {
                    struct MediaNode: Decodable {
                        struct TitleNode: Decodable {
                            let native: String?
                            let romaji: String?
                            let english: String?
                        }
                        let id: Int
                        let idMal: Int?
                        let title: TitleNode?
                        let synonyms: [String]?
                    }
                    let airingAt: Int
                    let episode: Int
                    let media: MediaNode?
                }
                let pageInfo: PageInfo?
                let airingSchedules: [ScheduleNode]?
            }
            let Page: PageNode?
        }
        let data: DataNode?
    }
}

/// Deterministic, punctuation-insensitive title/alias matcher linking AniList
/// per-episode schedules back to canonical Bangumi `Subject` identities.
public enum AniListSubjectMatcher {
    private static let strippedScalars = CharacterSet.whitespacesAndNewlines
        .union(.punctuationCharacters)
        .union(.symbols)

    public static func normalizedKey(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let folded = raw
            .applyingTransform(.fullwidthToHalfwidth, reverse: false)?
            .lowercased() ?? raw.lowercased()
        let cleaned = String(
            folded.unicodeScalars.filter { !strippedScalars.contains($0) }
        )
        return cleaned.count >= 2 ? cleaned : nil
    }

    /// Indexes AniList episodes by canonical `Subject.id` using subject titles
    /// plus `bgmlist` multilingual title translations (JP / EN / ZH) keyed by
    /// Bangumi subject ID.
    public static func indexBySubject(
        episodes: [AniListAiringEpisode],
        subjects: [Subject],
        bgmlistItems: [BgmlistSchedule.Item] = []
    ) -> [String: [AniListAiringEpisode]] {
        guard !episodes.isEmpty, !subjects.isEmpty else { return [:] }

        var extraTitlesByBgmID: [Int: [String]] = [:]
        for item in bgmlistItems {
            var titles: [String] = []
            if let t = item.title, !t.isEmpty { titles.append(t) }
            if let map = item.titleTranslate {
                for values in map.values {
                    titles.append(contentsOf: values)
                }
            }
            guard !titles.isEmpty else { continue }
            for site in item.sites ?? [] where site.site == "bangumi" {
                guard let id = Int(site.id), id > 0 else { continue }
                extraTitlesByBgmID[id, default: []].append(contentsOf: titles)
            }
        }

        // Build lookup from normalized title -> canonical Subject.id.
        // Prefer original/native title over localized titles to avoid collisions.
        var keyToSubjectID: [String: String] = [:]
        var keyConflict = Set<String>()

        func register(_ raw: String?, subjectID: String) {
            guard let key = normalizedKey(raw) else { return }
            if let existing = keyToSubjectID[key], existing != subjectID {
                keyConflict.insert(key)
            } else {
                keyToSubjectID[key] = subjectID
            }
        }

        for subject in subjects {
            register(subject.originalTitle, subjectID: subject.id)
            register(subject.title, subjectID: subject.id)
            if subject.bgmSubjectId > 0, let extras = extraTitlesByBgmID[subject.bgmSubjectId] {
                for title in extras {
                    register(title, subjectID: subject.id)
                }
            }
        }
        for conflicted in keyConflict {
            keyToSubjectID.removeValue(forKey: conflicted)
        }

        var result: [String: [AniListAiringEpisode]] = [:]
        for ep in episodes {
            let candidates: [String?] = [ep.titleNative, ep.titleRomaji, ep.titleEnglish] + ep.synonyms.map { Optional($0) }
            var matchedSubjectID: String?
            for candidate in candidates {
                if let key = normalizedKey(candidate), let subjectID = keyToSubjectID[key] {
                    matchedSubjectID = subjectID
                    break
                }
            }
            guard let subjectID = matchedSubjectID else { continue }
            result[subjectID, default: []].append(ep)
        }

        for (subjectID, list) in result {
            var seenEp = Set<Int>()
            result[subjectID] = list
                .sorted { $0.airingAt < $1.airingAt }
                .filter { seenEp.insert($0.episode).inserted }
        }
        return result
    }
}
