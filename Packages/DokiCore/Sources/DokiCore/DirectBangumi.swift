import Foundation
import SwiftSoup

public struct DirectBangumiProfile: Codable, Sendable {
    public struct Avatar: Codable, Sendable { public let large: String? }
    public let id: Int
    public let username: String
    public let nickname: String
    public let avatar: Avatar?
}

/// The writable fields of a Bangumi subject collection. A PATCH that carries
/// only `type` is risky for real accounts: the reference TV client explicitly
/// observed the server clearing a rating when `rate` was omitted. Reads are kept
/// so the write path can echo the current values back.
public struct BangumiCollectionDetail: Codable, Sendable {
    public let type: Int
    public let rate: Int?
    public let ep_status: Int?
    public let vol_status: Int?
    public let comment: String?
    public let isPrivate: Bool?
    public let tags: [String]?

    public init(
        type: Int,
        rate: Int? = nil,
        ep_status: Int? = nil,
        vol_status: Int? = nil,
        comment: String? = nil,
        isPrivate: Bool? = nil,
        tags: [String]? = nil
    ) {
        self.type = type
        self.rate = rate
        self.ep_status = ep_status
        self.vol_status = vol_status
        self.comment = comment
        self.isPrivate = isPrivate
        self.tags = tags
    }

    private enum CodingKeys: String, CodingKey {
        case type, rate, ep_status, vol_status, comment, tags
        case isPrivate = "private"
    }
}

private enum DirectBangumiRouting {
    static func send(
        _ request: URLRequest,
        canonicalURL: URL,
        maxBytes: Int,
        timeoutMessage: String,
        policy: BangumiRoutePolicy,
        retryable: Bool
    ) async throws -> DirectResponse {
        let routed: BangumiRouteResponse
        do {
            routed = try await policy.send(request, retryable: retryable, requireMainSite: true)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as DirectServiceError {
            throw error
        } catch let error as URLError where error.code == .timedOut {
            throw DirectServiceError(timeoutMessage, kind: .timeout)
        } catch {
            throw DirectServiceError("网络连接失败，请检查线路后重试。", kind: .network)
        }
        guard routed.data.count <= maxBytes else {
            throw DirectServiceError("服务响应超出上限。", kind: .format)
        }
        return DirectResponse(data: routed.data, status: routed.statusCode, headers: routed.headers, url: canonicalURL)
    }
}

public actor DirectBangumiClient {
    private let http: DirectHTTP
    private let routePolicy: BangumiRoutePolicy?
    private let userAgent: String
    public init(http: DirectHTTP = DirectHTTP(), routePolicy: BangumiRoutePolicy? = nil, userAgent: String = DokiClientIdentity.bangumiUserAgent) {
        self.http = http
        self.routePolicy = routePolicy
        self.userAgent = userAgent
    }
    private func request(_ path: String, token: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        guard path.hasPrefix("/v0/"), !token.isEmpty else { throw DirectServiceError("请先登录 Bangumi。") }
        let url = URL(string: "https://api.bgm.tv" + path)!
        var request = URLRequest(url: url)
        request.httpMethod = method; request.httpBody = body
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let routePolicy {
            let upper = method.uppercased()
            // GET/HEAD/PATCH/PUT are idempotent, and POST /v0/users/-/collections/{id}
            // is guarded against 400/409 duplicate-create by the caller; allow trusted
            // main-site failover (Relay -> ECH -> Official) so a single 502 never stalls sync.
            let retryable = upper == "GET" || upper == "HEAD" || upper == "PATCH" || upper == "PUT"
                || (upper == "POST" && path.hasPrefix("/v0/users/-/collections/"))
            return try await DirectBangumiRouting.send(
                request,
                canonicalURL: url,
                maxBytes: 4 * 1024 * 1024,
                timeoutMessage: "请求超时，请稍后重试。",
                policy: routePolicy,
                retryable: retryable
            ).checked()
        }
        return try await http.send(request).checked()
    }
    public func profile(token: String) async throws -> DirectBangumiProfile {
        let profile = try JSONDecoder().decode(DirectBangumiProfile.self, from: await request("/v0/me", token: token))
        guard profile.id > 0, !profile.username.isEmpty else { throw DirectServiceError("账号响应无效。") }
        return profile
    }
    private static let usernamePathAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))

    private static func encodedUsername(_ username: String) -> String {
        username.addingPercentEncoding(withAllowedCharacters: usernamePathAllowed) ?? username
    }

    private func resolveUsername(_ username: String?, token: String) async throws -> String {
        if let username {
            let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return try await profile(token: token).username
    }

    public func collections(username: String, token: String) async throws -> [AccountCollectionItem] {
        let encoded = Self.encodedUsername(username)
        var result: [AccountCollectionItem] = []; var offset = 0
        while offset < 10000 {
            let page = try JSONDecoder().decode(AccountCollectionPage.self, from: await request("/v0/users/\(encoded)/collections?subject_type=2&limit=100&offset=\(offset)", token: token))
            result += page.data; offset += page.data.count
            if page.data.isEmpty || offset >= page.total { break }
        }
        return result
    }
    /// Reads a single subject collection from Bangumi (`GET /v0/users/{username}/collections/{subject_id}`).
    /// Bangumi v0 does not support `-` as a placeholder for GET (it treats `-` as a literal username and returns 404);
    /// when `username` is omitted, this resolves it via `/v0/me`.
    public func collection(subjectID: Int, username: String? = nil, token: String) async throws -> BangumiCollectionDetail? {
        guard subjectID > 0 else { throw DirectServiceError("条目编号无效。") }
        let resolved = try await resolveUsername(username, token: token)
        let encoded = Self.encodedUsername(resolved)
        do {
            return try JSONDecoder().decode(BangumiCollectionDetail.self,
                from: await request("/v0/users/\(encoded)/collections/\(subjectID)", token: token))
        } catch let error as DirectServiceError where error.status == 404 {
            return nil
        }
    }
    /// Creates or updates a subject collection while preserving fields the
    /// caller did not intend to change. Bangumi's PATCH is a full collection
    /// object in practice; sending only `type` is not safe for ratings,
    /// comments or tags.
    public func updateCollection(subjectID: Int, type: Int, username: String? = nil, token: String) async throws {
        guard subjectID > 0 else { throw DirectServiceError("条目编号无效。") }
        guard (1...5).contains(type) else { throw DirectServiceError("收藏状态无效。") }
        let resolvedUsername = try await resolveUsername(username, token: token)
        if let current = try await collection(subjectID: subjectID, username: resolvedUsername, token: token) {
            try await patchCollection(subjectID: subjectID, type: type, current: current, token: token)
            return
        }
        do {
            _ = try await request("/v0/users/-/collections/\(subjectID)", token: token,
                                  method: "POST", body: try JSONSerialization.data(withJSONObject: ["type": type]))
        } catch let error as DirectServiceError where error.status == 400 {
            // A concurrent create (or a previous acknowledgement lost to a
            // network failure) may have produced the collection already.
            if let current = try await collection(subjectID: subjectID, username: resolvedUsername, token: token) {
                try await patchCollection(subjectID: subjectID, type: type, current: current, token: token)
            } else {
                throw error
            }
        }
    }
    /// Creates or updates collection rating, tags, comment, and privacy (#21).
    /// Unspecified fields keep their current server values so existing tags or
    /// comments are never accidentally wiped by Bangumi PATCH.
    public func updateCollectionDetails(
        subjectID: Int,
        type: Int? = nil,
        rate: Int? = nil,
        clearRate: Bool = false,
        comment: String? = nil,
        tags: [String]? = nil,
        isPrivate: Bool? = nil,
        requireExisting: Bool = false,
        username: String? = nil,
        token: String
    ) async throws -> BangumiCollectionDetail {
        guard subjectID > 0 else { throw DirectServiceError("条目编号无效。") }
        if let rate, !(0...10).contains(rate) { throw DirectServiceError("评分须在 0 到 10 之间。") }
        let resolvedUsername = try await resolveUsername(username, token: token)
        let current = try await collection(subjectID: subjectID, username: resolvedUsername, token: token)
        if requireExisting && current == nil {
            throw DirectServiceError("请先通过追番菜单收藏作品。", status: 404)
        }
        return try await writeCollectionDetails(subjectID: subjectID, type: type,
            edits: .init(rate: clearRate ? 0 : rate, comment: comment, tags: tags, isPrivate: isPrivate),
            current: current, username: resolvedUsername, token: token)
    }

    private func writeCollectionDetails(
        subjectID: Int, type: Int?, edits: CollectionEdits, current: BangumiCollectionDetail?,
        username: String, token: String, checkConcurrentCreate: Bool = true
    ) async throws -> BangumiCollectionDetail {
        let targetType = type ?? current?.type ?? 3
        guard (1...5).contains(targetType) else { throw DirectServiceError("收藏状态无效。") }
        var payload: [String: Any] = ["type": targetType]
        let effectiveRate = edits.rate ?? current?.rate
        if let effectiveRate { payload["rate"] = effectiveRate }
        if let effectiveComment = edits.comment ?? current?.comment { payload["comment"] = effectiveComment }
        if let effectivePrivate = edits.isPrivate ?? current?.isPrivate { payload["private"] = effectivePrivate }
        let tags = edits.tags.map { Array($0.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(12)) } ?? current?.tags
        if let tags { payload["tags"] = tags }
        let body = try JSONSerialization.data(withJSONObject: payload)
        if current != nil {
            _ = try await request("/v0/users/-/collections/\(subjectID)", token: token, method: "PATCH", body: body)
        } else {
            do {
                _ = try await request("/v0/users/-/collections/\(subjectID)", token: token, method: "POST", body: body)
            } catch let error as DirectServiceError where checkConcurrentCreate && (error.status == 400 || error.status == 409) {
                guard let existing = try await collection(subjectID: subjectID, username: username, token: token) else { throw error }
                return try await writeCollectionDetails(subjectID: subjectID, type: type, edits: edits,
                                                        current: existing, username: username, token: token, checkConcurrentCreate: false)
            }
        }
        return BangumiCollectionDetail(
            type: targetType,
            rate: (effectiveRate ?? 0) > 0 ? effectiveRate : nil,
            ep_status: current?.ep_status,
            vol_status: current?.vol_status,
            comment: (payload["comment"] as? String),
            isPrivate: (payload["private"] as? Bool),
            tags: (payload["tags"] as? [String])
        )
    }

    private func patchCollection(subjectID: Int, type: Int, current: BangumiCollectionDetail, token: String) async throws {
        var payload: [String: Any] = ["type": type]
        if let value = current.rate { payload["rate"] = value }
        // `ep_status` / `vol_status` are book-only fields in Bangumi's
        // collection payload; an anime collection derives them from the
        // episode states. Sending them can be rejected or ignored, so keep
        // them out of the write while still preserving rating/comment/tags.
        if let value = current.comment { payload["comment"] = value }
        if let value = current.isPrivate { payload["private"] = value }
        if let value = current.tags { payload["tags"] = value }
        _ = try await request("/v0/users/-/collections/\(subjectID)", token: token,
                              method: "PATCH", body: try JSONSerialization.data(withJSONObject: payload))
    }
    /// Batch episode-state write. Bangumi's PATCH groups by subject and type:
    /// this is one request for any number of episodes of the same subject.
    public func setEpisodeWatched(subjectID: Int, episodeIDs: [Int], watched: Bool, token: String) async throws {
        guard subjectID > 0, !episodeIDs.isEmpty else { return }
        let ids = Array(Set(episodeIDs.filter { $0 > 0 })).sorted()
        guard !ids.isEmpty else { return }
        let payload: [String: Any] = ["episode_id": ids, "type": watched ? 2 : 0]
        _ = try await request("/v0/users/-/collections/\(subjectID)/episodes", token: token,
                              method: "PATCH", body: try JSONSerialization.data(withJSONObject: payload))
    }
    public func episodeStates(subjectID: Int, token: String) async throws -> [Int: Bool] {
        guard subjectID > 0 else { throw DirectServiceError("条目编号无效。") }
        struct Page: Decodable { struct Entry: Decodable { struct Episode: Decodable { let id: Int }; let episode: Episode; let type: Int }; let total: Int; let data: [Entry] }
        var result: [Int: Bool] = [:], offset = 0
        while offset < 10000 {
            let page = try JSONDecoder().decode(Page.self, from: await request("/v0/users/-/collections/\(subjectID)/episodes?limit=100&offset=\(offset)", token: token))
            for row in page.data where row.episode.id > 0 { result[row.episode.id] = row.type == 2 }
            offset += page.data.count
            if page.data.isEmpty || offset >= page.total { break }
        }
        return result
    }
    @discardableResult
    public func sendIntent(_ intent: AccountIntent, username: String? = nil, token: String) async throws -> BangumiCollectionDetail? {
        let parts = intent.entity.split(separator: ":")
        guard parts.count == 2, let id = Int(parts[1]), id > 0 else { throw DirectServiceError("同步目标无效。") }
        if parts[0] == "subject" {
            let edits = intent.collectionEdits ?? .init()
            return try await updateCollectionDetails(
                subjectID: id, type: intent.collectionStatusUnchanged == true ? nil : intent.value,
                rate: edits.rate, comment: edits.comment, tags: edits.tags, isPrivate: edits.isPrivate,
                requireExisting: intent.collectionStatusUnchanged == true, username: username, token: token
            )
        } else if parts[0] == "episode" {
            if let parent = intent.parent {
                let parentParts = parent.split(separator: ":")
                if parentParts.count == 2, let subjectID = Int(parentParts[1]), subjectID > 0 {
                    try await setEpisodeWatched(subjectID: subjectID, episodeIDs: [id],
                                                watched: intent.value == 1, token: token)
                    return nil
                }
            }
            // Legacy queue items without a parent can still use the single
            // episode endpoint. New intents always carry the subject.
            _ = try await request("/v0/users/-/collections/-/episodes/\(id)", token: token,
                                  method: "PUT", body: try JSONSerialization.data(withJSONObject: ["type": intent.value == 1 ? 2 : 0]))
        } else { throw DirectServiceError("同步目标无效。") }
        return nil
    }
}

/// One ephemeral website session. Password and cookies never enter persistence.
public actor DirectBangumiLogin {
    private let http: DirectHTTP
    private let routePolicy: BangumiRoutePolicy?
    private let tokenName: String
    private var cookies: [HTTPCookie] = []
    private var formhash: String?
    private var busy = false
    public init(http: DirectHTTP = DirectHTTP(), routePolicy: BangumiRoutePolicy? = nil, tokenName: String = DokiClientIdentity.defaultTokenName) {
        self.http = http
        self.routePolicy = routePolicy
        self.tokenName = tokenName
    }
    public func clear() { cookies = []; formhash = nil }
    private func request(_ url: URL, method: String = "GET", body: Data? = nil, json: Bool = false, retryable: Bool? = nil) async throws -> DirectResponse {
        guard ["bgm.tv", "next.bgm.tv"].contains(url.host) else { throw DirectServiceError("登录地址无效。") }
        var req = URLRequest(url: url); req.httpMethod = method; req.httpBody = body
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        let selected = cookies.filter { cookie in
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return (url.host == domain || url.host?.hasSuffix("." + domain) == true) && url.path.hasPrefix(cookie.path) && (cookie.expiresDate ?? .distantFuture) > .now
        }
        if !selected.isEmpty { req.setValue(selected.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie") }
        if body != nil {
            req.setValue(json ? "application/json" : "application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            if url.host == "next.bgm.tv" {
                req.setValue("https://next.bgm.tv", forHTTPHeaderField: "Origin")
                req.setValue("https://next.bgm.tv/demo/access-token/create", forHTTPHeaderField: "Referer")
                req.setValue("same-origin", forHTTPHeaderField: "Sec-Fetch-Site")
            } else {
                req.setValue("https://bgm.tv", forHTTPHeaderField: "Origin")
                req.setValue("https://bgm.tv/login", forHTTPHeaderField: "Referer")
            }
        }
        let response: DirectResponse
        if let routePolicy {
            let canRetry = retryable ?? (method.uppercased() == "GET")
            response = try await DirectBangumiRouting.send(
                req,
                canonicalURL: url,
                maxBytes: 1024 * 1024,
                timeoutMessage: "登录请求超时，请稍后重试。",
                policy: routePolicy,
                retryable: canRetry
            )
        } else {
            response = try await http.send(req, maxBytes: 1024 * 1024)
        }
        let incoming = HTTPCookie.cookies(withResponseHeaderFields: response.headers["set-cookie"].map { ["Set-Cookie": $0] } ?? [:], for: url)
        for cookie in incoming {
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard ["bgm.tv", "next.bgm.tv"].contains(domain), url.host == domain || url.host?.hasSuffix("." + domain) == true else { continue }
            cookies.removeAll { $0.name == cookie.name && $0.domain == cookie.domain && $0.path == cookie.path }
            if cookie.value != "deleted", (cookie.expiresDate ?? .distantFuture) > .now { cookies.append(cookie) }
        }
        return response
    }
    public func captcha() async throws -> Data {
        guard !busy else { throw DirectServiceError("正在登录，请稍候。") }
        busy = true; defer { busy = false }; clear()
        let page = try await request(URL(string: "https://bgm.tv/login")!).checked()
        let doc = try SwiftSoup.parse(String(decoding: page, as: UTF8.self))
        let hash = try doc.select("input[name=formhash]").attr("value")
        guard !hash.isEmpty, hash.count <= 128 else { throw DirectServiceError("登录页面变化或官网暂时不可达，请重试。") }
        formhash = hash
        let image = try await request(URL(string: "https://bgm.tv/signup/captcha?\(Int(Date.now.timeIntervalSince1970))")!)
        guard image.headers["content-type"]?.hasPrefix("image/") == true else { throw DirectServiceError("验证码获取失败，请重试。") }
        return try image.checked()
    }
    public func login(email: String, password: String, captcha: String) async throws -> String {
        guard !busy, let formhash else { throw DirectServiceError("请先取得新的验证码。") }
        busy = true; defer { busy = false; clear() }
        self.formhash = nil
        var form = URLComponents()
        form.queryItems = ["formhash": formhash, "referer": "", "dreferer": "", "email": email, "password": password, "captcha_challenge_field": captcha, "loginsubmit": "登录"].sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        let encoded = (form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        _ = try await request(URL(string: "https://bgm.tv/FollowTheRabbit")!, method: "POST", body: Data(encoded.utf8))
        guard cookies.contains(where: { $0.name == "chii_auth" }) else { throw DirectServiceError("登录失败，请检查邮箱、密码并更换验证码。") }
        let tokenPage = try await request(URL(string: "https://next.bgm.tv/demo/access-token/create")!, retryable: false)
        guard (200..<300).contains(tokenPage.status) else {
            if (300..<400).contains(tokenPage.status) || tokenPage.status == 401 {
                throw DirectServiceError("网页登录成功，但令牌页未接受会话，请重试或改用「个人令牌」登录。", status: tokenPage.status, kind: .http)
            }
            _ = try tokenPage.checked()
            throw DirectServiceError("个人令牌页面暂时不可用，请稍后重试。", status: tokenPage.status, kind: .http)
        }
        let tokenDoc = try SwiftSoup.parse(String(decoding: tokenPage.data, as: UTF8.self))
        let csrfToken = try tokenDoc.select("input[name=csrf_token]").attr("value").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !csrfToken.isEmpty, csrfToken.count <= 256 else {
            throw DirectServiceError("Bangumi 令牌页面已变化，请改用「个人令牌」登录。", kind: .format)
        }
        let tokenResponse = try await request(
            URL(string: "https://next.bgm.tv/demo/access-tokens")!,
            method: "POST",
            body: JSONSerialization.data(withJSONObject: ["name": tokenName, "days": 365, "csrf_token": csrfToken]),
            json: true
        )
        if tokenResponse.status == 400 || tokenResponse.status == 403 {
            throw DirectServiceError("个人令牌签发被拒绝（HTTP \(tokenResponse.status)），请重试或改用「个人令牌」登录。", status: tokenResponse.status, kind: .http)
        }
        let raw = try tokenResponse.checked()
        let token = try JSONDecoder().decode(String.self, from: raw)
        guard token.count >= 16, token.count <= 512, token.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else { throw DirectServiceError("个人令牌未能生成。") }
        return token
    }
}
