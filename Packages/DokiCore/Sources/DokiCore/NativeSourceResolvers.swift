import Foundation

extension OnlineSourceClient {
    private static func firstCapture(_ pattern: String, in text: String, group: Int = 1) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > group,
              let range = Range(match.range(at: group), in: text) else {
            return nil
        }
        return String(text[range])
    }

    private static func allCaptures(_ pattern: String, in text: String, group: Int = 1) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return []
        }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard match.numberOfRanges > group,
                  let range = Range(match.range(at: group), in: text) else {
                return nil
            }
            return String(text[range])
        }
    }

    private static func validatedMediaURL(_ raw: String) -> URL? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\/", with: "/")
        guard let url = URL(string: cleaned),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil else {
            return nil
        }
        return url
    }

    private static func isDirectMediaURL(_ url: URL) -> Bool {
        ["m3u8", "mp4", "m4v"].contains(url.pathExtension.lowercased())
    }

    private static func formEncodedBody(_ pairs: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = pairs.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }

    func sefunMediaURL(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> URL {
        guard episode.url.host == "www.7sefun.top" else {
            throw DirectServiceError("七色番规则域名不匹配。")
        }
        let html = try await page(episode.url, rule: rule, throttle: false)
        guard let payload = SourceCrypto.decodePlayerAaaa(html) else {
            return try Self.extractMedia(html, baseURL: episode.url, rule: rule)
        }
        if let direct = Self.validatedMediaURL(payload.url), Self.isDirectMediaURL(direct) {
            return direct
        }
        let vodID = Self.firstCapture(#"/vodplay/(\d+)-"#, in: episode.url.path) ?? payload.id ?? "0"
        var components = URLComponents(string: "https://www.7sefun.top/addons/dp/player/art.php")!
        components.queryItems = [
            .init(name: "key", value: "0"),
            .init(name: "uid", value: "0"),
            .init(name: "from", value: payload.from ?? ""),
            .init(name: "id", value: vodID),
            .init(name: "jump", value: ""),
            .init(name: "url", value: payload.url),
        ]
        guard let apiURL = components.url else {
            throw DirectServiceError("七色番解析地址无效。")
        }
        var request = URLRequest(url: apiURL)
        request.setValue(rule.arguments.searchConfig.userAgent ?? "Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue(episode.url.absoluteString, forHTTPHeaderField: "Referer")
        let data = try await sourceSend(request, rule: rule).checked()
        let text = String(decoding: data, as: UTF8.self)
        guard let raw = Self.firstCapture(#""url"\s*:\s*"(https?:[^"]+)""#, in: text),
              let media = Self.validatedMediaURL(raw) else {
            throw DirectServiceError("七色番未能返回可用视频地址。")
        }
        return media
    }

    func cyfzMediaURL(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> URL {
        guard episode.url.host == "www.cyfz.top" else {
            throw DirectServiceError("次元番规则域名不匹配。")
        }
        let html = try await page(episode.url, rule: rule, throttle: false)
        guard let payload = SourceCrypto.decodePlayerAaaa(html) else {
            return try Self.extractMedia(html, baseURL: episode.url, rule: rule)
        }
        if let direct = Self.validatedMediaURL(payload.url), Self.isDirectMediaURL(direct) {
            return direct
        }
        let ua = rule.arguments.searchConfig.userAgent ?? "Mozilla/5.0"
        for host in ["player.0072233.xyz", "playvod.manzhanw.top"] {
            var components = URLComponents()
            components.scheme = "https"
            components.host = host
            components.path = "/player/ec.php"
            components.queryItems = [
                .init(name: "code", value: "cyfz"),
                .init(name: "if", value: "1"),
                .init(name: "url", value: payload.url),
            ]
            guard let parserURL = components.url else { continue }
            var request = URLRequest(url: parserURL)
            request.setValue(ua, forHTTPHeaderField: "User-Agent")
            request.setValue("https://www.cyfz.top/", forHTTPHeaderField: "Referer")
            do {
                let data = try await http.send(request, maxBytes: 1024 * 1024, sourceRequest: true).checked()
                let parserHTML = String(decoding: data, as: UTF8.self)
                guard let encrypted = Self.firstCapture(#""url"\s*:\s*"([^"]+)""#, in: parserHTML),
                      let uid = Self.firstCapture(#""uid"\s*:\s*"?([^",}\s]+)"?"#, in: parserHTML) else {
                    continue
                }
                let decrypted = try SourceCrypto.aesCBCDecrypt(
                    base64: encrypted,
                    key: "2890" + uid + "tB959C",
                    iv: "2F131BE91247866E"
                )
                if let media = Self.validatedMediaURL(decrypted) {
                    return media
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }
        throw DirectServiceError("次元番解析未返回可用媒体地址。")
    }

    func moonciMediaURL(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> URL {
        guard episode.url.host == "www.moonci.com" else {
            throw DirectServiceError("Moonci 规则域名不匹配。")
        }
        let html = try await page(episode.url, rule: rule, throttle: false)
        guard let payload = SourceCrypto.decodePlayerAaaa(html) else {
            return try Self.extractMedia(html, baseURL: episode.url, rule: rule)
        }
        if let direct = Self.validatedMediaURL(payload.url), Self.isDirectMediaURL(direct) {
            return direct
        }
        var components = URLComponents(string: "https://www.moonci.com/player/")!
        components.queryItems = [.init(name: "url", value: payload.url)]
        guard let playerURL = components.url else {
            throw DirectServiceError("Moonci 播放器地址无效。")
        }
        var request = URLRequest(url: playerURL)
        request.setValue(rule.arguments.searchConfig.userAgent ?? "Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue(episode.url.absoluteString, forHTTPHeaderField: "Referer")
        let data = try await sourceSend(request, rule: rule).checked()
        let playerHTML = String(decoding: data, as: UTF8.self)
        guard let sessionKey = Self.firstCapture(#"\bconst\s+sessionKey\s*=\s*"([^"]+)""#, in: playerHTML),
              let encryptedURL = Self.firstCapture(#"\bconst\s+encryptedUrl\s*=\s*"([A-Za-z0-9+/=]+)""#, in: playerHTML) else {
            throw DirectServiceError("Moonci 播放器参数已变化。")
        }
        let decrypted = try SourceCrypto.aesCBCDecryptIVPrefix(base64: encryptedURL, key: sessionKey)
        guard let media = Self.validatedMediaURL(decrypted) else {
            throw DirectServiceError("Moonci 未能解密有效媒体地址。")
        }
        return media
    }

    func lm6MediaURL(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> URL {
        guard episode.url.host == "m.lm6.net" else {
            throw DirectServiceError("路漫漫规则域名不匹配。")
        }
        let html = try await page(episode.url, rule: rule, throttle: false)
        guard let payload = SourceCrypto.decodePlayerAaaa(html) else {
            return try Self.extractMedia(html, baseURL: episode.url, rule: rule)
        }
        if let direct = Self.validatedMediaURL(payload.url), Self.isDirectMediaURL(direct) {
            return direct
        }
        let purl = payload.url
        let from = payload.from ?? ""
        let vid = purl.replacingOccurrences(of: #"&(?:c?t)=[^&]+"#, with: "", options: .regularExpression)
        let type = Self.firstCapture(#"&t=([^&]+)"#, in: purl) ?? from
        let dir = (type == "hls" || type == "mp4") ? "mp4hls" : "yunbox"

        var components = URLComponents(string: "https://yun.92cj.com/\(dir)/")!
        components.queryItems = [
            .init(name: "type", value: type),
            .init(name: "vid", value: vid),
            .init(name: "referer", value: episode.url.absoluteString),
        ]
        guard let playerURL = components.url else {
            throw DirectServiceError("路漫漫播放器地址无效。")
        }
        let ua = rule.arguments.searchConfig.userAgent ?? "Mozilla/5.0"
        var pageReq = URLRequest(url: playerURL)
        pageReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        pageReq.setValue(episode.url.absoluteString, forHTTPHeaderField: "Referer")
        let playerData = try await http.send(pageReq, maxBytes: 1024 * 1024, sourceRequest: true).checked()
        let playerHTML = String(decoding: playerData, as: UTF8.self)

        guard let vid2 = Self.firstCapture(#"var\s+vid\s*=\s*"([^"]*)""#, in: playerHTML),
              let t = Self.firstCapture(#"var\s+t\s*=\s*"([^"]*)""#, in: playerHTML),
              let token = Self.firstCapture(#"var\s+token\s*=\s*"([^"]*)""#, in: playerHTML),
              let act = Self.firstCapture(#"var\s+act\s*=\s*"([^"]*)""#, in: playerHTML),
              let play = Self.firstCapture(#"var\s+play\s*=\s*"([^"]*)""#, in: playerHTML),
              let apiPath = Self.firstCapture(#"\$\.post\("([^"]+)""#, in: playerHTML),
              let apiURL = URL(string: apiPath, relativeTo: playerURL)?.absoluteURL,
              apiURL.scheme == "https", apiURL.host == "yun.92cj.com",
              apiURL.user == nil, apiURL.password == nil else {
            throw DirectServiceError("路漫漫播放器参数已变化。")
        }

        let sig = try SourceCrypto.aesCBCDecrypt(
            base64: token,
            key: "&_MP&GzFSu8M_jkp",
            iv: "4wcyIgh+#gKDv(RC"
        )
        var apiReq = URLRequest(url: apiURL)
        apiReq.httpMethod = "POST"
        apiReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        apiReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        apiReq.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        apiReq.setValue("https://yun.92cj.com", forHTTPHeaderField: "Origin")
        apiReq.setValue(playerURL.absoluteString, forHTTPHeaderField: "Referer")
        apiReq.httpBody = Self.formEncodedBody([
            ("vid", vid2),
            ("t", t),
            ("token", sig),
            ("act", act),
            ("play", play),
        ])
        let apiData = try await http.send(apiReq, maxBytes: 256 * 1024, sourceRequest: true).checked()
        guard let json = try? JSONSerialization.jsonObject(with: apiData) as? [String: Any],
              let rawMedia = json["url"] as? String,
              let media = Self.validatedMediaURL(rawMedia) else {
            throw DirectServiceError("路漫漫未返回有效媒体地址。")
        }
        return media
    }

    func mgnacgMediaURL(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> URL {
        guard episode.url.host == "www.mgnacg.com" else {
            throw DirectServiceError("橘子动漫规则域名不匹配。")
        }
        let html = try await page(episode.url, rule: rule, throttle: false)
        guard let payload = SourceCrypto.decodePlayerAaaa(html),
              let from = payload.from, !from.isEmpty else {
            return try Self.extractMedia(html, baseURL: episode.url, rule: rule)
        }
        if let direct = Self.validatedMediaURL(payload.url), Self.isDirectMediaURL(direct) {
            return direct
        }
        let configURL = URL(string: "https://www.mgnacg.com/static/js/playerconfig.js")!
        let configText = try await page(configURL, rule: rule, throttle: false)
        let parsePattern = "\"" + NSRegularExpression.escapedPattern(for: from) + #""\s*:\s*\{[^}]*"parse"\s*:\s*"([^"]*)""#
        guard let rawBase = Self.firstCapture(parsePattern, in: configText) else {
            throw DirectServiceError("橘子动漫播放器配置已变化。")
        }
        let parserBase = rawBase.replacingOccurrences(of: "\\/", with: "/")
        let rawToken = payload.encrypt == 2 ? payload.rawURL : payload.url
        guard let parserURL = URL(string: parserBase + rawToken),
              let scheme = parserURL.scheme?.lowercased(), ["http", "https"].contains(scheme),
              parserURL.user == nil, parserURL.password == nil else {
            throw DirectServiceError("橘子动漫解析地址无效。")
        }
        let ua = rule.arguments.searchConfig.userAgent ?? "Mozilla/5.0"
        var parserReq = URLRequest(url: parserURL)
        parserReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        parserReq.setValue("https://www.mgnacg.com/", forHTTPHeaderField: "Referer")
        let parserData = try await http.send(parserReq, maxBytes: 1024 * 1024, sourceRequest: true).checked()
        let parserHTML = String(decoding: parserData, as: UTF8.self)

        let nowIDs = Self.allCaptures(#"id="now_([^"]+)""#, in: parserHTML)
        guard nowIDs.count >= 2,
              let encryptedURL = Self.firstCapture(#""url"\s*:\s*"([^"]+)""#, in: parserHTML) else {
            throw DirectServiceError("橘子动漫播放器参数已变化。")
        }
        let digits = nowIDs[0]
        let chars = nowIDs[1]
        guard digits.count == chars.count, !digits.isEmpty else {
            throw DirectServiceError("橘子动漫密钥序列无效。")
        }
        let reordered = String(zip(digits, chars).sorted { $0.0 < $1.0 }.map(\.1))
        let digest = SourceCrypto.md5Hex(reordered + "Mknacg123321")
        let iv = String(digest.prefix(16))
        let key = String(digest.dropFirst(16))
        let decrypted = try SourceCrypto.aesCBCDecrypt(base64: encryptedURL, key: key, iv: iv)
        guard let media = Self.validatedMediaURL(decrypted) else {
            throw DirectServiceError("橘子动漫未解密出有效媒体地址。")
        }
        return media
    }
}
