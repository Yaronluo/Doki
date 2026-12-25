import Foundation
import SwiftSoup

extension OnlineSourceClient {
    private func anime1Page(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://anime1.me/", forHTTPHeaderField: "Referer")
        for _ in 0..<4 {
            let response = try await http.send(request, maxBytes: 2 * 1024 * 1024, sourceRequest: true)
            if !(300..<400).contains(response.status) { return try response.checked() }
            guard let location = response.headers["location"], let next = URL(string: location, relativeTo: response.url)?.absoluteURL,
                  next.scheme == "https", next.host == "anime1.me", next.user == nil, next.password == nil else {
                throw DirectServiceError("Anime1 发生了不支持的跳转。")
            }
            request.url = next
        }
        throw DirectServiceError("Anime1 跳转次数过多。")
    }

    func anime1Search(_ text: String, rule: OnlineSourceRule) async throws -> [OnlineSourceSubject] {
        let url = URL(string: "https://anime1.me/animelist.json")!
        let rows = try JSONSerialization.jsonObject(with: try await anime1Page(url)) as? [[Any]] ?? []
        let needle = OnlinePlaybackCoordinator.normalizedTitle(text)
        return rows.compactMap { row -> OnlineSourceSubject? in
            guard row.count >= 2, let name = row[1] as? String,
                  OnlinePlaybackCoordinator.normalizedTitle(name).contains(needle), !needle.isEmpty else { return nil }
            let category = String(describing: row[0])
            guard category.allSatisfy(\.isNumber), !category.isEmpty else { return nil }
            return .init(id: "anime1-" + category, name: name, url: URL(string: "https://anime1.me/?cat=" + category)!, sourceID: rule.id)
        }.prefix(40).map { $0 }
    }

    func anime1Episodes(_ subject: OnlineSourceSubject, rule: OnlineSourceRule) async throws -> [OnlineSourceEpisode] {
        guard subject.url.host == "anime1.me" else { throw DirectServiceError("Anime1 作品地址不匹配。") }
        var current: URL? = subject.url
        var visited = Set<URL>(), episodes: [OnlineSourceEpisode] = []
        // Bounded pagination; episode numbers come from explicit single-episode titles, never list position or opaque tokens.
        for _ in 0..<8 {
            guard let url = current, visited.insert(url).inserted else { break }
            let doc = try SwiftSoup.parse(String(decoding: try await anime1Page(url), as: UTF8.self))
            for article in try doc.select("article").array() {
                guard let video = try article.select("video[data-apireq]").first(),
                      let anchor = try article.select(".entry-title a[href]").first(),
                      let post = URL(string: try anchor.attr("href"), relativeTo: url)?.absoluteURL, post.host == "anime1.me" else { continue }
                _ = try Self.anime1Token(video.attr("data-apireq"))
                let title = try anchor.text()
                let number = Self.anime1EpisodeNumber(title)
                episodes.append(.init(id: OnlineSourceRule.identity(post.absoluteString), number: number, title: title, channel: "Anime1", url: post, numberingEvidence: number == nil ? nil : "explicit-single-episode-title"))
            }
            current = try doc.select(".nav-previous a[href]").first().flatMap { try URL(string: $0.attr("href"), relativeTo: url)?.absoluteURL }
            if current?.host != "anime1.me" { current = nil }
        }
        var seen = Set<String>()
        return episodes.filter { seen.insert($0.id).inserted }
    }

    static func anime1MediaCookies(_ combined: String, api: URL, media: URL) -> [HTTPCookie] {
        guard let host = media.host, host.hasSuffix(".anime1.me") else { return [] }
        // URLSession combines repeated Set-Cookie fields. Do not split the comma in an Expires date.
        let separator = try? NSRegularExpression(pattern: #",(?=\s*[^;,=\s]+=)"#)
        let split = separator?.stringByReplacingMatches(in: combined, range: NSRange(combined.startIndex..., in: combined), withTemplate: "\n") ?? combined
        return split.components(separatedBy: "\n").flatMap { HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": $0], for: api) }.filter {
            ["e", "p", "h"].contains($0.name) &&
            (host == $0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")) || ($0.domain.hasPrefix(".") && host.hasSuffix($0.domain))) &&
            media.path.hasPrefix($0.path) && (!$0.isSecure || media.scheme == "https") && ($0.expiresDate.map { $0 > .now } ?? true)
        }
    }

    static func anime1EpisodeNumber(_ title: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: #"[\[［]([0-9]+(?:\.[0-9]+)?)[\]］]"#),
              let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              let range = Range(match.range(at: 1), in: title) else { return nil }
        return Double(title[range])
    }

    static func anime1Token(_ encoded: String) throws -> (String, Double?) {
        let raw = encoded.removingPercentEncoding ?? encoded
        let value = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
        let number = value?["e"].flatMap { Double(String(describing: $0)) }
        return (raw, number)
    }

    func anime1Resolve(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> DirectResolvedAsset {
        guard episode.url.host == "anime1.me" else { throw DirectServiceError("Anime1 章节地址不匹配。") }
        let doc = try SwiftSoup.parse(String(decoding: try await anime1Page(episode.url), as: UTF8.self))
        guard let video = try doc.select("video[data-apireq]").first() else { throw DirectServiceError("Anime1 视频令牌缺失。") }
        let token = try Self.anime1Token(video.attr("data-apireq"))
        let title = try doc.select(".entry-title").first()?.text() ?? ""
        guard Self.anime1EpisodeNumber(title) == episode.number else { throw DirectServiceError("Anime1 章节编号发生变化，请重新选集。") }
        let api = URL(string: "https://v.anime1.me/api")!
        let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 13_3_1) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.4 Safari/605.1.15"
        var request = URLRequest(url: api); request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("https://anime1.me/", forHTTPHeaderField: "Referer")
        request.setValue("https://anime1.me", forHTTPHeaderField: "Origin")
        request.httpBody = Data(("d=" + (token.0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")).utf8)
        let response = try await http.send(request, maxBytes: 256 * 1024, sourceRequest: true)
        let payload = try JSONSerialization.jsonObject(with: response.checked()) as? [String: Any]
        guard let streams = payload?["s"] as? [[String: Any]], let raw = streams.first?["src"] as? String,
              let media = URL(string: raw, relativeTo: api)?.absoluteURL, media.scheme == "https",
              let host = media.host, host.hasSuffix(".anime1.me"), media.user == nil, media.password == nil else { throw DirectServiceError("Anime1 未返回受支持的视频。") }
        var headers = ["Referer": "https://anime1.me/", "Origin": "https://anime1.me", "User-Agent": userAgent]
        // Only cookies explicitly issued for this media host/path are forwarded. No account store is consulted.
        let cookies = Self.anime1MediaCookies(response.headers["set-cookie"] ?? "", api: api, media: media)
        if !cookies.isEmpty { headers["Cookie"] = HTTPCookie.requestHeaderFields(with: cookies)["Cookie"] }
        return .init(mediaID: episode.id, url: media, mediaType: "mp4", userAgent: headers["User-Agent"], headers: headers)
    }
}
