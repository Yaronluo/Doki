import Foundation

extension OnlineSourceClient {
    func akiMediaURL(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> URL? {
        guard let host = episode.url.host, ["www.akianime.cc", "www.akianime.com"].contains(host) else {
            throw DirectServiceError("Aki 规则域名不匹配。")
        }
        let html = try await page(episode.url, rule: rule, throttle: false)
        if let direct = try? Self.extractMedia(html, baseURL: episode.url, rule: rule) { return direct }
        func capture(_ pattern: String, in text: String) throws -> String {
            let regex = try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
            guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { throw DirectServiceError("Aki 解析参数已变化，请更新维护规则。") }
            return String(text[range]).replacingOccurrences(of: "\\/", with: "/")
        }
        let raw = try capture(#"player_[A-Za-z0-9_]+\s*=\s*(\{.*?\})\s*(?:;|</script>)"#, in: html)
        let payload = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
        guard let from = payload?["from"] as? String, var video = payload?["url"] as? String else { return nil }
        let encrypt = payload?["encrypt"] as? Int ?? 0
        if encrypt == 2 { video = Data(base64Encoded: video).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
        if encrypt == 1 || encrypt == 2 { video = video.removingPercentEncoding ?? video }
        let configURL = URL(string: "https://\(host)/static/js/playerconfig.js")!
        let config = try await page(configURL, rule: rule, throttle: false)
        let parser = try capture("\"" + NSRegularExpression.escapedPattern(for: from) + #""\s*:\s*\{.*?"parse"\s*:\s*"([^"]*)""#, in: config)
        guard let parserURL = URL(string: parser + video), parserURL.scheme == "https", let host = parserURL.host,
              parserURL.user == nil, parserURL.password == nil else { throw DirectServiceError("Aki 需要额外浏览器解析。") }
        // Public parser requests get no source/account cookies. DirectHTTP validates every destination.
        let response = try await http.send(URLRequest(url: parserURL), maxBytes: 1024 * 1024, sourceRequest: true)
        let parserHTML = String(decoding: try response.checked(), as: UTF8.self)
        let time = try capture(#""time"\s*:\s*"([^"]+)""#, in: parserHTML)
        let key = try capture(#""key"\s*:\s*"([^"]+)""#, in: parserHTML)
        var components = URLComponents(); components.scheme = "https"; components.host = host; components.path = "/api_config.php"
        guard let api = components.url else { return nil }
        var request = URLRequest(url: api); request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue("https://" + host, forHTTPHeaderField: "Origin")
        request.setValue(parserURL.absoluteString, forHTTPHeaderField: "Referer")
        request.httpBody = Data([("url",video),("time",time),("key",key)].map { $0.0 + "=" + ($0.1.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") }.joined(separator: "&").utf8)
        let data = try await http.send(request, maxBytes: 256 * 1024, sourceRequest: true).checked()
        let result = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let rawURL = result?["url"] as? String, let media = URL(string: rawURL), media.scheme == "https", media.user == nil, media.password == nil else { return nil }
        return media
    }
}
