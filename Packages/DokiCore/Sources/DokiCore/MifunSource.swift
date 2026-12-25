import Foundation

extension OnlineSourceClient {
    /// The site's own embedded player exposes an HTTP signing/lookup flow. No
    /// browser runtime, arbitrary parser endpoint or Doki account store is used.
    func mifunMediaURL(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> URL {
        guard episode.url.host == "ios.mifun.org" else { throw DirectServiceError("MiFun 规则域名不匹配。") }
        let html = try await page(episode.url, rule: rule, throttle: false)
        if let direct = try? Self.extractMedia(html, baseURL: episode.url, rule: rule) { return direct }
        let pattern = #"player_[A-Za-z0-9_]+\s*=\s*(\{.*?\})\s*(?:;|</script>)"#
        guard let payload = try Self.playerCapture(pattern, in: html).data(using: .utf8),
              let values = try JSONSerialization.jsonObject(with: payload) as? [String: Any],
              var token = values["url"] as? String else { throw DirectServiceError("MiFun 播放参数已变化。") }
        let encoding = values["encrypt"] as? Int ?? 0
        if encoding == 2 { token = Data(base64Encoded: token).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
        if encoding == 1 || encoding == 2 { token = token.removingPercentEncoding ?? token }
        guard !token.isEmpty, token.count <= 8192 else { throw DirectServiceError("MiFun 播放参数无效。") }
        var player = URLComponents(string: "https://data.m3u8.in/player/")!
        player.queryItems = [.init(name: "url", value: token)]
        let playerURL = player.url!
        var request = URLRequest(url: playerURL)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://ios.mifun.org/", forHTTPHeaderField: "Referer")
        let response = try await http.send(request, maxBytes: 1024 * 1024, sourceRequest: true)
        let parser = String(decoding: try response.checked(), as: UTF8.self)
        let sign = try Self.playerCapture(#"const\s+Sign\s*=\s*["']([^"']+)["']"#, in: parser)
        var api = URLComponents(string: "https://data.m3u8.in/player/api.php")!
        api.queryItems = [.init(name: "url", value: token), .init(name: "sign", value: sign)]
        request = URLRequest(url: api.url!)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue(playerURL.absoluteString, forHTTPHeaderField: "Referer")
        let data = try await http.send(request, maxBytes: 256 * 1024, sourceRequest: true).checked()
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = value["url"] as? String, let url = URL(string: raw),
              url.scheme == "https", url.user == nil, url.password == nil,
              ["m3u8", "mp4"].contains(url.pathExtension.lowercased()) else {
            throw DirectServiceError("MiFun 没有返回支持的媒体地址。")
        }
        return url
    }

    static func playerCapture(_ pattern: String, in text: String) throws -> String {
        let regex = try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { throw DirectServiceError("站点取流参数已变化，请更新维护规则。") }
        return String(text[range])
    }
}
