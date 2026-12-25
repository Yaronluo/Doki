import Foundation

/// Native adapter for the public Xifan Next JSON API.
///
/// The upstream rule uses a publishable Supabase client key, not a user
/// account token. Only that key is sent; no Doki account credential, cookie
/// or Authorization header leaves the device for this source.
extension OnlineSourceClient {
    static let xifanNextAPIKey = "sb_publishable_OBIVAWACIX6lPXrO98_z24_HcsmalkA"
    static let xifanNextBase = URL(string: "https://api.xifanacg.com")!
    static let xifanNextOrigin = "https://next.xifanacg.com"

    private struct XifanSearchItem: Decodable {
        let id: Int
        let title: String
    }
    private struct XifanDetail: Decodable {
        let sources: [XifanChannel]?
    }
    private struct XifanChannel: Decodable {
        let id: Int
        let name: String
        let episodes: [XifanEpisode]
    }
    private struct XifanEpisode: Decodable {
        let id: Int
        let title: String
        let episode_number: Double?
    }
    private struct XifanPlayback: Decodable {
        let url: String?
        let candidates: [XifanCandidate]?
    }
    private struct XifanCandidate: Decodable {
        let url: String
        let source_name: String?
    }

    private func xifanNextPost(_ path: String, body: [String: Any], maxBytes: Int = 2 * 1024 * 1024) async throws -> Data {
        guard let url = URL(string: path, relativeTo: Self.xifanNextBase)?.absoluteURL,
              url.host == Self.xifanNextBase.host else { throw DirectServiceError("稀饭 Next 接口地址无效。") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.xifanNextAPIKey, forHTTPHeaderField: "apikey")
        request.setValue(Self.xifanNextOrigin, forHTTPHeaderField: "Origin")
        request.setValue(Self.xifanNextOrigin + "/", forHTTPHeaderField: "Referer")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await http.send(request, maxBytes: maxBytes, sourceRequest: true).checked()
    }

    func xifanNextSearch(_ text: String, rule: OnlineSourceRule) async throws -> [OnlineSourceSubject] {
        let keyword = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !keyword.isEmpty else { throw DirectServiceError("搜索关键词无效。") }
        let data = try await xifanNextPost("/rest/v1/rpc/search_animes", body: [
            "search_term": keyword,
            "page_number": 1,
            "items_per_page": 50,
            "sort_by": "bangumi_score",
            "sort_order": "desc",
            "filter_only_published": true
        ])
        let items = try JSONDecoder().decode([XifanSearchItem].self, from: data)
        return items.prefix(40).map { item in
            .init(id: "xifan-next-" + String(item.id),
                  name: item.title,
                  url: URL(string: Self.xifanNextOrigin + "/anime/" + String(item.id))!,
                  sourceID: rule.id)
        }
    }

    func xifanNextEpisodes(_ subject: OnlineSourceSubject, rule: OnlineSourceRule) async throws -> [OnlineSourceEpisode] {
        guard subject.url.host == URL(string: Self.xifanNextOrigin)?.host,
              let animeID = Int(subject.url.lastPathComponent) else { throw DirectServiceError("稀饭 Next 作品地址不匹配。") }
        let data = try await xifanNextPost("/rest/v1/rpc/get_anime_detail", body: ["p_id": animeID], maxBytes: 4 * 1024 * 1024)
        let detail = try JSONDecoder().decode(XifanDetail.self, from: data)
        var result: [OnlineSourceEpisode] = [], seen = Set<String>()
        for (line, channel) in (detail.sources ?? []).enumerated() {
            let channelID = OnlineSourceRule.identity(rule.id + "|" + subject.url.absoluteString + "|line:" + String(line))
            for (position, episode) in channel.episodes.enumerated() {
                guard seen.insert(channelID + "|" + String(episode.id)).inserted else { continue }
                let number = episode.episode_number.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                result.append(.init(
                    id: OnlineSourceRule.identity(channelID + "|" + String(episode.id)),
                    number: number,
                    title: episode.title,
                    channel: channel.name,
                    url: URL(string: Self.xifanNextOrigin + "/anime/" + String(animeID) + "/play/" + String(episode.id))!, channelID: channelID, position: position, numberingEvidence: number == nil ? nil : "site-api-episode-number"
                ))
            }
        }
        return result
    }

    func xifanNextResolve(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> DirectResolvedAsset {
        guard episode.url.host == URL(string: Self.xifanNextOrigin)?.host,
              let episodeID = Int(episode.url.lastPathComponent) else { throw DirectServiceError("稀饭 Next 章节地址不匹配。") }
        let data = try await xifanNextPost("/functions/v1/issue-web-playback",
                                          body: ["action": "fallback", "episode_id": episodeID], maxBytes: 512 * 1024)
        let playback = try JSONDecoder().decode(XifanPlayback.self, from: data)
        let candidates = playback.candidates ?? []
        // Prefer HLS: it starts faster and avoids a multi-hundred-MB progressive MP4.
        let chosen = candidates.first { $0.url.lowercased().contains(".m3u8") }
            ?? candidates.first
        guard let raw = chosen?.url ?? playback.url,
              let media = URL(string: raw), ["http", "https"].contains(media.scheme ?? ""),
              media.user == nil, media.password == nil else {
            throw DirectServiceError("稀饭 Next 未返回受支持的视频地址。")
        }
        let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15"
        let headers = ["Referer": Self.xifanNextOrigin + "/", "Origin": Self.xifanNextOrigin, "User-Agent": userAgent]
        return .init(mediaID: episode.id, url: media, mediaType: media.pathExtension.lowercased(),
                     userAgent: userAgent, headers: headers)
    }
}
