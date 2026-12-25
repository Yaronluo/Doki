import Foundation

public struct DirectServiceError: LocalizedError, Sendable {
    /// Stable failure category, so callers can branch (and UI can label) without
    /// matching Chinese message text.
    public enum Kind: String, Sendable {
        case network      // socket/transport failure
        case policy       // refused by the outbound policy
        case dns          // host did not resolve
        case redirect     // too many hops, loop, or forbidden target
        case http         // non-2xx status
        case timeout      // request or resource timeout
        case format       // not HTTP, or body larger than the caller allows
        case unsupported  // URL shape this client will not accept
    }
    public let message: String
    public let status: Int?
    public let kind: Kind
    let isSourceMediaResponse: Bool

    public init(_ message: String, status: Int? = nil, kind: Kind = .network) {
        self.init(message, status: status, kind: kind, isSourceMediaResponse: false)
    }

    init(_ message: String, status: Int?, kind: Kind, isSourceMediaResponse: Bool) {
        self.message = message
        self.status = status
        self.kind = kind
        self.isSourceMediaResponse = isSourceMediaResponse
    }
    public var errorDescription: String? { message }
}
public struct DirectResponse: Sendable {
    public let data: Data
    public let status: Int
    public let headers: [String: String]
    public let url: URL
    public init(data: Data, status: Int, headers: [String: String] = [:], url: URL) {
        self.data = data; self.status = status; self.headers = headers; self.url = url
    }
    public func checked() throws -> Data {
        try checked(isSourceMediaResponse: false)
    }

    func checked(isSourceMediaResponse: Bool) throws -> Data {
        guard (200..<300).contains(status) else {
            throw DirectServiceError(status == 401 ? "授权已失效，请重新登录或检查服务凭据。" : status == 429 ? "服务请求额度受限，请稍后再试。" : "服务暂时不可用（HTTP \(status)）。", status: status, kind: .http, isSourceMediaResponse: isSourceMediaResponse)
        }
        return data
    }
}
public struct DirectHTTP: Sendable {
    public typealias Transport = @Sendable (URLRequest, Int) async throws -> DirectResponse

    /// Source requests follow a few redirects: stations commonly bounce
    /// `http→https`, `/search → /search.html`, or onto a CDN. Service/API calls
    /// still never follow; dandanplay's trusted hop is handled by
    /// `DirectDanmaku.sendFollowingRedirects` with its own domain rule.
    static let sourceRedirectLimit = 3

    private let transport: Transport
    public init(transport: @escaping Transport) { self.transport = transport }
    public init() {
        let session = DirectSession.shared
        self.init { request, limit in
            guard request.url?.host != nil else { throw DirectServiceError("服务地址无效。", kind: .unsupported) }
            let prefixOnly = request.value(forHTTPHeaderField: "Range")?.hasPrefix("bytes=0-") == true
            let data: Data
            let response: URLResponse
            if !prefixOnly && request.httpMethod != "HEAD" {
                (data, response) = try await session.data(for: request)
                try Task.checkCancellation()
                guard data.count <= limit else { throw DirectServiceError("服务响应超出上限。", kind: .format) }
            } else {
                let (bytes, streamResponse) = try await session.bytes(for: request)
                guard streamResponse is HTTPURLResponse,
                      (prefixOnly || request.httpMethod == "HEAD" || streamResponse.expectedContentLength <= Int64(limit)) else {
                    throw DirectServiceError("服务响应过大或格式无效。", kind: .format)
                }
                var collected = Data()
                collected.reserveCapacity(min(limit, max(0, Int(streamResponse.expectedContentLength))))
                for try await byte in bytes {
                    if collected.count >= limit {
                        if prefixOnly { bytes.task.cancel(); break }
                        throw DirectServiceError("服务响应超出上限。", kind: .format)
                    }
                    collected.append(byte)
                }
                try Task.checkCancellation()
                data = collected
                response = streamResponse
            }
            guard let http = response as? HTTPURLResponse,
                  (prefixOnly || request.httpMethod == "HEAD" || response.expectedContentLength <= Int64(limit)) else {
                throw DirectServiceError("服务响应过大或格式无效。", kind: .format)
            }
            var headers: [String: String] = [:]
            for (key, value) in http.allHeaderFields { if let key = key as? String, let value = value as? String { headers[key.lowercased()] = value } }
            return DirectResponse(data: data, status: http.statusCode, headers: headers, url: response.url ?? request.url!)
        }
    }
    public func send(_ request: URLRequest, maxBytes: Int = 4 * 1024 * 1024, sourceRequest: Bool = false, sourceCookie: String? = nil, timeout: TimeInterval? = nil, redirectLimit: Int? = nil) async throws -> DirectResponse {
        guard let url = request.url else { throw DirectServiceError("地址无效。", kind: .unsupported) }
        try Self.validate(url, sourceRequest: sourceRequest)
        if sourceRequest {
            guard request.value(forHTTPHeaderField: "Authorization") == nil, request.value(forHTTPHeaderField: "Cookie") == nil else { throw DirectServiceError("账号凭据不能发送给片源站点。", kind: .policy) }
        }
        var outgoing = request
        if let timeout { outgoing.timeoutInterval = timeout }
        if sourceRequest, let sourceCookie { outgoing.setValue(sourceCookie, forHTTPHeaderField: "Cookie") }
        return try await perform(outgoing, maxBytes: maxBytes, sourceRequest: sourceRequest, sourceCookie: sourceCookie,
                                 redirectLimit: redirectLimit ?? (sourceRequest ? Self.sourceRedirectLimit : 0))
    }
    public func get(_ url: URL, maxBytes: Int = 4 * 1024 * 1024, sourceRequest: Bool = false, timeout: TimeInterval? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue(DokiClientIdentity.clientUserAgent, forHTTPHeaderField: "User-Agent")
        return try await send(request, maxBytes: maxBytes, sourceRequest: sourceRequest, timeout: timeout).checked()
    }

    // MARK: - Redirects
    private func perform(_ request: URLRequest, maxBytes: Int, sourceRequest: Bool, sourceCookie: String?, redirectLimit: Int) async throws -> DirectResponse {
        var current = request
        var hops = 0
        var visited = Set<String>()
        if let url = request.url { visited.insert(url.absoluteString) }
        while true {
            let response: DirectResponse
            do { response = try await transport(current, maxBytes) }
            catch is CancellationError { throw CancellationError() }
            catch let error as URLError where error.code == .cancelled { throw CancellationError() }
            catch let error as DirectServiceError { throw error }
            catch let error as URLError where error.code == .timedOut { throw DirectServiceError("片源响应超时，请稍后重试。", kind: .timeout) }
            catch { throw DirectServiceError("网络连接失败，请检查线路后重试。", kind: .network) }
            guard redirectLimit > 0, (300..<400).contains(response.status),
                  let location = response.headers["location"],
                  let target = URL(string: location, relativeTo: response.url)?.absoluteURL else { return response }
            guard hops < redirectLimit else { throw DirectServiceError("片源跳转次数过多，请换源。", status: response.status, kind: .redirect) }
            guard visited.insert(target.absoluteString).inserted else { throw DirectServiceError("片源出现循环跳转。", status: response.status, kind: .redirect) }
            hops += 1
            current = try Self.redirected(current, to: target, status: response.status, sourceRequest: sourceRequest, sourceCookie: sourceCookie)
        }
    }

    private static func redirected(_ current: URLRequest, to url: URL, status: Int, sourceRequest: Bool, sourceCookie: String?) throws -> URLRequest {
        try validate(url, sourceRequest: sourceRequest)
        var next = URLRequest(url: url)
        next.timeoutInterval = current.timeoutInterval
        next.httpMethod = (301...303).contains(status) ? (current.httpMethod == "HEAD" ? "HEAD" : "GET") : (current.httpMethod ?? "GET")
        // A hop may land on another origin: never carry credentials or service signatures.
        let blocked: Set<String> = ["authorization", "cookie", "x-appid", "x-timestamp", "x-signature"]
        for (key, value) in current.allHTTPHeaderFields ?? [:] where !blocked.contains(key.lowercased()) {
            next.setValue(value, forHTTPHeaderField: key)
        }
        // The station session cookie stays with its own host.
        if sourceRequest, let sourceCookie, url.host == current.url?.host {
            next.setValue(sourceCookie, forHTTPHeaderField: "Cookie")
        }
        return next
    }

    private static func validate(_ url: URL, sourceRequest: Bool) throws {
        guard let host = url.host, !host.isEmpty else { throw DirectServiceError("地址无效。", kind: .unsupported) }
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "https" || (sourceRequest && scheme == "http") else {
            throw DirectServiceError(sourceRequest ? "片源地址必须是 HTTP 或 HTTPS。" : "仅支持 HTTPS 地址。", kind: .unsupported)
        }
        guard url.user == nil, url.password == nil else { throw DirectServiceError("地址不能包含账号或密码。", kind: .unsupported) }
        // Source sites may live on a non-default port or a literal address
        // (self-hosted/LAN stations). Service calls keep the stricter form.
        guard sourceRequest || url.port == nil else { throw DirectServiceError("仅片源请求允许非默认端口。", kind: .unsupported) }
        if sourceRequest { return }
        guard host.contains("."), !host.hasSuffix(".local"), host != "localhost",
              host.range(of: #"^[0-9.:\[\]]+$"#, options: .regularExpression) == nil else {
            throw DirectServiceError("仅支持不含凭据的公开 HTTPS 地址。", kind: .unsupported)
        }
    }
}

/// One shared session for every `DirectHTTP` instance: Bangumi, danmaku, TMDB,
/// calendar and source clients reuse connections and TLS handshakes instead of
/// each creating an ephemeral session.
private final class DirectSession {
    static let shared: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 15; config.timeoutIntervalForResource = 25
        config.httpMaximumConnectionsPerHost = 8
        config.urlCache = nil
        return URLSession(configuration: config, delegate: DirectRedirectPolicy(), delegateQueue: nil)
    }()
}

private final class DirectRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    /// Redirects are handled explicitly in `DirectHTTP.perform` so every hop is
    /// re-validated and credentials can be dropped; the transport never follows.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
