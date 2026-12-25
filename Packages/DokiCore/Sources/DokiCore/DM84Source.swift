import Foundation
import SwiftSoup

extension OnlineSourceClient {
    /// Resolve the fixed embedded player through its public HTTP flow. The
    /// per-request bootstrap stays in memory and is never treated as a Doki key.
    func dm84MediaURL(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> URL {
        guard episode.url.host == "dmbus.cc" else { throw DirectServiceError("DM84 规则域名不匹配。") }
        let html = try await page(episode.url, rule: rule, throttle: false)
        let doc = try SwiftSoup.parse(html)
        guard let frame = try doc.select("iframe[src]").first(),
              let raw = URL(string: try frame.attr("src"), relativeTo: episode.url)?.absoluteURL,
              raw.scheme == "https", raw.host == "hhjx.hhplayer.com", raw.user == nil, raw.password == nil,
              var components = URLComponents(url: raw, resolvingAgainstBaseURL: false) else {
            throw DirectServiceError("DM84 播放器入口已变化。")
        }
        if components.path == "/index.php" { components.path = "/" }
        guard let parser = components.url else { throw DirectServiceError("DM84 播放器地址无效。") }
        var request = URLRequest(url: parser)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://dmbus.cc/", forHTTPHeaderField: "Referer")
        let response = try await http.send(request, maxBytes: 1024 * 1024, sourceRequest: true).checked()
        let text = String(decoding: response, as: UTF8.self)
        let bootstrap = try Self.playerCapture(#"window\.__HHJX_BOOTSTRAP__\s*=\s*(\{[^\n]+\})\s*;"#, in: text)
        guard let value = try JSONSerialization.jsonObject(with: Data(bootstrap.utf8)) as? [String: Any],
              let url = value["url"] as? String, let timestamp = value["t"] as? NSNumber,
              let key = value["key"] as? String, url.count <= 8192, key.count <= 8192 else {
            throw DirectServiceError("DM84 播放器参数无效。")
        }
        request = URLRequest(url: URL(string: "https://hhjx.hhplayer.com/api/parse")!)
        request.httpMethod = "POST"
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://hhjx.hhplayer.com", forHTTPHeaderField: "Origin")
        request.setValue(parser.absoluteString, forHTTPHeaderField: "Referer")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["url": url, "t": timestamp, "key": key, "client_fallback": false])
        let data = try await http.send(request, maxBytes: 256 * 1024, sourceRequest: true).checked()
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawMedia = result["url"] as? String, let media = URL(string: rawMedia),
              let scheme = media.scheme?.lowercased(), ["http", "https"].contains(scheme),
              media.user == nil, media.password == nil,
              ["m3u8", "mp4"].contains(media.pathExtension.lowercased()) else {
            throw DirectServiceError("DM84 没有返回受支持的媒体地址。")
        }
        return media
    }
}
