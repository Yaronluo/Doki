import Foundation

extension OnlineSourceClient {
    private static func animoePlayerFrom(_ html: String) throws -> String? {
        let raw = try playerCapture(#"player_[A-Za-z0-9_]+\s*=\s*(\{.*?\})\s*(?:;|</script>)"#, in: html)
        return (try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])?["from"] as? String
    }

    /// Keep the maintained path on the explicitly checked BG line. The site
    /// advertises other lines whose late segments failed during native trials.
    /// Check the actual player identity too; a tab label or list index alone
    /// must not silently switch the maintained line after a site reorder.
    func animoeBGMediaURL(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> URL {
        guard episode.url.host == "animoe.org" else { throw DirectServiceError("Animoe 规则域名不匹配。") }
        let html = try await page(episode.url, rule: rule, throttle: false)
        guard try Self.animoePlayerFrom(html) == "bg" else {
            throw DirectServiceError("此线路未纳入维护验证，正在尝试字幕组线路。")
        }
        return try Self.extractMedia(html, baseURL: episode.url, rule: rule)
    }
}
