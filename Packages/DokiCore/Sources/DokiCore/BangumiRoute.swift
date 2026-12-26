import Foundation

/// 用户选择的 Bangumi 连接方式：优先云端加速（异常自动回退官方）或仅官方直连。
public enum BangumiRouteMode: String, CaseIterable, Codable, Sendable {
    case cloud
    case official

    /// 兼容历史配置与备份中的旧枚举值（`auto`/`custom`/`encrypted`/`mirror`）。
    public static func fromStoredRawValue(_ raw: String) -> BangumiRouteMode? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "official":
            return .official
        case "cloud", "auto", "custom", "encrypted", "mirror":
            return .cloud
        default:
            return nil
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = Self.fromStoredRawValue(raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown BangumiRouteMode: \(raw)"
            )
        }
        self = parsed
    }
}

/// 一条发往 Bangumi 的线路。云端加速按通配子域映射：
/// `bgm.tv -> <root>`、`api.bgm.tv -> api.<root>`、`next.bgm.tv -> next.<root>`、`lain.bgm.tv -> lain.<root>`。
public struct BangumiRoute: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case official
        case custom
    }

    public let kind: Kind
    public let root: String?
    public let isBuiltIn: Bool

    public static let official = BangumiRoute(kind: .official, root: nil, isBuiltIn: false)

    private init(kind: Kind, root: String?, isBuiltIn: Bool = false) {
        self.kind = kind
        self.root = root
        self.isBuiltIn = isBuiltIn
    }

    public static func custom(_ raw: String, isBuiltIn: Bool = false) -> BangumiRoute? {
        guard let root = normalizedRoot(raw) else { return nil }
        return BangumiRoute(kind: .custom, root: root, isBuiltIn: isBuiltIn)
    }

    public var label: String {
        switch kind {
        case .official: "官方直连"
        case .custom: isBuiltIn ? "内置云端加速" : "自建 \(root ?? "")"
        }
    }

    public var apiHost: String {
        root.map { "api.\($0)" } ?? "api.bgm.tv"
    }

    public var imageHost: String {
        root.map { "lain.\($0)" } ?? "lain.bgm.tv"
    }

    public var servesMainSite: Bool {
        true
    }

    /// 把官方域名换算到这条线路上。不是 Bangumi 域名时返回 `nil`。
    public func host(forCanonical host: String) -> String? {
        guard let canonical = Self.canonicalBangumiHost(host) else { return nil }
        guard let root else { return canonical }
        if canonical == "bgm.tv" { return root }
        guard canonical.hasSuffix(".bgm.tv") else { return nil }
        return String(canonical.dropLast("bgm.tv".count)) + root
    }

    /// 把线路上的域名换回官方域名。不是这条线路的域名时返回 `nil`。
    public func canonicalHost(for host: String) -> String? {
        guard let root else { return Self.canonicalBangumiHost(host) }
        let normalized = host.lowercased()
        if normalized == root { return "bgm.tv" }
        guard normalized.hasSuffix(".\(root)") else { return nil }
        return String(normalized.dropLast(root.count)) + "bgm.tv"
    }

    /// 把官方地址换到这条线路上，保留 path 和 query。
    public func url(for canonical: URL) -> URL? {
        guard var parts = URLComponents(url: canonical, resolvingAgainstBaseURL: false),
              let originalHost = parts.host,
              let mapped = host(forCanonical: originalHost) else { return nil }
        parts.scheme = "https"
        parts.host = mapped
        parts.port = nil
        return parts.url
    }

    /// 官方域名（含 `bangumi.tv` 别名）归一成 `*.bgm.tv`。
    public static func canonicalBangumiHost(_ raw: String) -> String? {
        let host = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !host.isEmpty else { return nil }
        if host == "bgm.tv" || host.hasSuffix(".bgm.tv") { return host }
        if host == "bangumi.tv" || host.hasSuffix(".bangumi.tv") {
            return String(host.dropLast("bangumi.tv".count)) + "bgm.tv"
        }
        return nil
    }

    /// 把任意 Bangumi 图床地址（官方 `lain.bgm.tv`、`lain.bangumi.tv` 或加速/历史图床 `lain.<root>`）
    /// 统一归一化为 `https://lain.bgm.tv/<path>`，确保切换线路时内存与磁盘图片缓存 100% 共享。
    /// 非 Bangumi 图床地址（如 TMDB、本地、Hub）返回 `nil`。
    public static func canonicalImageURL(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              parts.user == nil, parts.password == nil, parts.port == nil,
              let host = parts.host?.lowercased(),
              host.hasPrefix("lain."),
              parts.path.hasPrefix("/pic/") || parts.path.hasPrefix("/r/") else {
            return nil
        }
        parts.scheme = "https"
        parts.host = "lain.bgm.tv"
        parts.port = nil
        return parts.url
    }

    /// 当小尺寸 Bangumi 封面（如 `/r/400/` 或 `/r/600/`）未命中磁盘时，按由小到大返回
    /// 可能已在磁盘上的更大同图候选（如 `/r/600/`、原图 `/pic/cover/l/`），供零联网本地下采样复用。
    public static func largerDiskImageKeys(for url: URL) -> [URL] {
        guard let canonical = canonicalImageURL(url) else { return [] }
        let path = canonical.path
        var results: [URL] = []
        if path.hasPrefix("/r/400/pic/cover/l/") {
            if let w600 = CatalogSubject.upgradedCardCoverURL(canonical, width: 600), w600 != canonical {
                results.append(w600)
            }
            if let orig = CatalogSubject.originalCoverURL(canonical), orig != canonical {
                results.append(orig)
            }
        } else if path.hasPrefix("/r/600/pic/cover/l/") {
            if let orig = CatalogSubject.originalCoverURL(canonical), orig != canonical {
                results.append(orig)
            }
        }
        return results
    }

    /// 把用户填的加速根域归一成裸根域名。只接受有至少两段、TLD 为字母的域名，
    /// 拒绝 IP、端口、路径、userinfo 和 Unicode。
    public static func normalizedRoot(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("https://") {
            value.removeFirst("https://".count)
        } else if value.hasPrefix("http://") {
            value.removeFirst("http://".count)
        } else if value.contains("://") {
            return nil
        }
        if let separator = value.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            value = String(value[..<separator])
        }
        guard !value.isEmpty, !value.contains("@"), !value.contains(":") else { return nil }
        var labels = value.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 }) else { return nil }
        for label in labels {
            guard let first = label.first, let last = label.last,
                  isASCIIAlphanumeric(first), isASCIIAlphanumeric(last),
                  label.allSatisfy({ isASCIIAlphanumeric($0) || $0 == "-" }) else { return nil }
        }
        guard let tld = labels.last, tld.count >= 2, tld.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        if labels.count > 2, ["api", "next", "lain", "www", "fast", "doujin"].contains(labels[0]) {
            labels.removeFirst()
        }
        let root = labels.joined(separator: ".")
        guard root.count <= 253 else { return nil }
        return root
    }

    private static func isASCIIAlphanumeric(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber)
    }
}

public struct BangumiRouteConfiguration: Sendable {
    public var mode: BangumiRouteMode
    public var customRoot: String?
    public var isBuiltInCustomRoot: Bool
    /// 云端加速与官方直连统一使用的完整请求超时（秒）。
    public var requestTimeout: TimeInterval
    /// 云端加速真实故障后短暂跳过并回退官方的冷却时长（秒），期满后自动重新优先云端加速。
    public var customCooldown: TimeInterval
    /// 全线路连续失败达到该次数后开启全局熔断，熔断期内公共读请求 0ms 跳过 Bangumi。`<= 0` 表示关闭熔断。
    public var circuitFailureThreshold: Int
    /// 首次进入熔断时的冷却时长（秒），后续探测仍失败按 2x 指数退避至 `circuitMaxOpenDuration`。
    public var circuitInitialOpenDuration: TimeInterval
    /// 熔断冷却上限（秒）。
    public var circuitMaxOpenDuration: TimeInterval

    public init(
        mode: BangumiRouteMode = .cloud,
        customRoot: String? = nil,
        isBuiltInCustomRoot: Bool = false,
        requestTimeout: TimeInterval = 12,
        customCooldown: TimeInterval = 60,
        circuitFailureThreshold: Int = 3,
        circuitInitialOpenDuration: TimeInterval = 25,
        circuitMaxOpenDuration: TimeInterval = 90
    ) {
        self.mode = mode
        self.customRoot = customRoot
        self.isBuiltInCustomRoot = isBuiltInCustomRoot
        self.requestTimeout = requestTimeout
        self.customCooldown = max(0, customCooldown)
        self.circuitFailureThreshold = circuitFailureThreshold
        self.circuitInitialOpenDuration = circuitInitialOpenDuration
        self.circuitMaxOpenDuration = max(circuitInitialOpenDuration, circuitMaxOpenDuration)
    }
}

public enum BangumiCircuitState: String, Equatable, Sendable {
    case closed
    case open
    case halfOpen
}

public struct BangumiCircuitSnapshot: Equatable, Sendable {
    public var state: BangumiCircuitState
    public var consecutiveFailures: Int
    public var openedAt: Date?
    public var retryAfter: Date?
    public var lastError: String?

    public var isDegraded: Bool { state != .closed }

    public init(
        state: BangumiCircuitState = .closed,
        consecutiveFailures: Int = 0,
        openedAt: Date? = nil,
        retryAfter: Date? = nil,
        lastError: String? = nil
    ) {
        self.state = state
        self.consecutiveFailures = consecutiveFailures
        self.openedAt = openedAt
        self.retryAfter = retryAfter
        self.lastError = lastError
    }
}

public struct BangumiRouteStatus: Equatable, Sendable {
    public var active: BangumiRoute?
    public var lastLatencyMilliseconds: Int?
    public var lastError: String?

    public init(active: BangumiRoute? = nil, lastLatencyMilliseconds: Int? = nil, lastError: String? = nil) {
        self.active = active
        self.lastLatencyMilliseconds = lastLatencyMilliseconds
        self.lastError = lastError
    }
}

public struct BangumiRouteResponse: Sendable {
    public let data: Data
    public let statusCode: Int
    public let route: BangumiRoute
    public let latencyMilliseconds: Int
    public let headers: [String: String]

    public init(data: Data, statusCode: Int, route: BangumiRoute, latencyMilliseconds: Int, headers: [String: String] = [:]) {
        self.data = data
        self.statusCode = statusCode
        self.route = route
        self.latencyMilliseconds = latencyMilliseconds
        self.headers = headers
    }
}

public struct BangumiHTTPResult: Sendable {
    public let data: Data
    public let statusCode: Int
    public let headers: [String: String]

    public init(data: Data, statusCode: Int, headers: [String: String] = [:]) {
        self.data = data
        self.statusCode = statusCode
        self.headers = headers
    }
}

public protocol BangumiTransport: Sendable {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult
    func resetTransportState()
}

public extension BangumiTransport {
    func resetTransportState() {}
}

public enum BangumiRouteError: LocalizedError, Equatable, Sendable {
    case noEligibleRoute
    case circuitOpen(retryAfter: Date)

    public var errorDescription: String? {
        switch self {
        case .noEligibleRoute:
            return "没有可用于当前请求的 Bangumi 线路。"
        case .circuitOpen:
            return "Bangumi 服务暂时不可达，已自动切换至备源模式。"
        }
    }
}

/// 按配置的顺序尝试线路：云端加速模式优先走加速根域（完整超时，仅故障时回退官方直连）；
/// 官方直连模式仅走官方 `bgm.tv`。4xx（除 429）为对方正常回答，不换线。
public final class BangumiRoutePolicy: @unchecked Sendable {
    private struct SendSnapshot {
        let routes: [BangumiRoute]
        let requestTimeout: TimeInterval
        let generation: UInt64
    }

    private enum CircuitBucket {
        case catalog
        case search
    }

    private struct CircuitRecord {
        var state: BangumiCircuitState = .closed
        var consecutiveFailures = 0
        var openCount = 0
        var openedAt: Date?
        var retryAfter: Date?
        var halfOpenProbeInFlight = false
    }

    private let lock = NSLock()
    private let transport: any BangumiTransport
    private let clock: @Sendable () -> Date
    private var generation: UInt64 = 0
    private var configuration: BangumiRouteConfiguration
    private var routes: [BangumiRoute]
    private var customSkipUntil: Date?
    private var consecutiveCustomFailures = 0
    private var status = BangumiRouteStatus()
    private var catalogCircuit = CircuitRecord()
    private var searchCircuit = CircuitRecord()

    public init(
        configuration: BangumiRouteConfiguration = BangumiRouteConfiguration(),
        transport: any BangumiTransport = URLSessionBangumiTransport(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.configuration = configuration
        self.transport = transport
        self.clock = clock
        self.routes = Self.routes(for: configuration)
    }

    public func update(configuration: BangumiRouteConfiguration) {
        withLock {
            self.generation &+= 1
            self.configuration = configuration
            self.routes = Self.routes(for: configuration)
            self.customSkipUntil = nil
            self.consecutiveCustomFailures = 0
            self.status = BangumiRouteStatus()
            resetCircuitLocked()
        }
    }

    public var circuitSnapshot: BangumiCircuitSnapshot {
        withLock {
            let now = clock()
            let record = catalogCircuit
            let effectiveState: BangumiCircuitState
            if record.state == .open, let retryAfter = record.retryAfter, now >= retryAfter {
                effectiveState = .halfOpen
            } else {
                effectiveState = record.state
            }
            return BangumiCircuitSnapshot(
                state: effectiveState,
                consecutiveFailures: record.consecutiveFailures,
                openedAt: record.openedAt,
                retryAfter: record.retryAfter,
                lastError: status.lastError
            )
        }
    }

    public func resetCircuit() {
        withLock {
            resetCircuitLocked()
            customSkipUntil = nil
            consecutiveCustomFailures = 0
            status.lastError = nil
        }
    }

    private func resetCircuitLocked(bucket: CircuitBucket? = nil) {
        switch bucket {
        case .catalog:
            catalogCircuit = CircuitRecord()
        case .search:
            searchCircuit = CircuitRecord()
        case nil:
            catalogCircuit = CircuitRecord()
            searchCircuit = CircuitRecord()
        }
    }

    private static func circuitBucket(for request: URLRequest, canonicalURL: URL) -> CircuitBucket {
        if (request.httpMethod ?? "GET").uppercased() == "POST",
           canonicalURL.path.hasPrefix("/v0/search/") {
            return .search
        }
        return .catalog
    }

    public var currentStatus: BangumiRouteStatus {
        withLock { status }
    }

    public var currentMode: BangumiRouteMode {
        withLock { configuration.mode }
    }

    public func resetTransport() {
        transport.resetTransportState()
    }

    public var preferredRoute: BangumiRoute {
        withLock { status.active ?? routes.first ?? .official }
    }

    public var currentImageHost: String {
        withLock { currentImageHostLocked() }
    }

    /// 已知的 `lain.*` 图床域名。模型与本地缓存中可能存有官方、加速或历史镜像地址，显示前统一映射。
    public var knownImageHosts: Set<String> {
        withLock { knownImageHostsLocked() }
    }

    /// 云端加速模式下提供官方 `lain.bgm.tv` 作为图片故障备选；官方直连模式严格不返回备选。
    public func alternateImageURL(_ url: URL?) -> URL? {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(),
              parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        let (hosts, target, strictSingleRoute) = withLock {
            let strict = configuration.mode == .official || routes.count <= 1
            let current = currentImageHostLocked()
            let fallback = routes.first(where: { $0.imageHost != current })?.imageHost ?? current
            return (knownImageHostsLocked(), current == host ? fallback : current, strict)
        }
        guard !strictSingleRoute, hosts.contains(host), target != host else { return nil }
        parts.scheme = "https"
        parts.host = target
        return parts.url
    }

    /// 把图床地址映射到当前线路。只接受已知的 `lain.*` 域名，并过滤 Bangumi 默认占位图。
    public func imageURL(_ raw: String?) -> URL? {
        guard let raw, var parts = URLComponents(string: raw),
              let host = parts.host?.lowercased(),
              parts.user == nil, parts.password == nil, parts.port == nil,
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              !CatalogSubject.isBangumiPlaceholderImagePath(parts.path) else { return nil }
        let (hosts, target) = withLock { (knownImageHostsLocked(), currentImageHostLocked()) }
        guard hosts.contains(host) else { return nil }
        parts.scheme = "https"
        parts.host = target
        return parts.url
    }

    /// 把已知的 `lain.*` 图床地址改写到当前首选图床域名。
    public func preferredImageURL(_ url: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(),
              parts.user == nil, parts.password == nil, parts.port == nil,
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return url
        }
        let (hosts, target) = withLock { (knownImageHostsLocked(), currentImageHostLocked()) }
        guard hosts.contains(host), target != host else { return url }
        parts.scheme = "https"
        parts.host = target
        return parts.url ?? url
    }

    /// 当用户填写了自建全站反代根域并处于云端加速模式时，将官方网页外链映射过去；
    /// 内置云端加速与官方直连保持 `bgm.tv` 官方外链。
    public func preferredWebURL(for canonical: URL) -> URL {
        let userCustom = withLock {
            configuration.mode == .cloud
                ? routes.first(where: { $0.kind == .custom && !$0.isBuiltIn })
                : nil
        }
        return userCustom?.url(for: canonical) ?? canonical
    }

    public func send(
        _ request: URLRequest,
        retryable: Bool = true,
        requireMainSite: Bool = false,
        bypassCircuit: Bool = false
    ) async throws -> BangumiRouteResponse {
        let carriesCredentials = request.value(forHTTPHeaderField: "Authorization") != nil ||
            request.value(forHTTPHeaderField: "Cookie") != nil ||
            request.value(forHTTPHeaderField: "Proxy-Authorization") != nil
        let snapshot = sendSnapshot()
        guard let canonicalURL = request.url, !snapshot.routes.isEmpty else {
            throw BangumiRouteError.noEligibleRoute
        }

        let participatesInCircuit = !carriesCredentials && !requireMainSite && retryable
        let bucket = Self.circuitBucket(for: request, canonicalURL: canonicalURL)
        var acquiredHalfOpenProbe = false
        if participatesInCircuit {
            if let blockedUntil = checkAndEnterCircuit(
                bucket: bucket,
                bypass: bypassCircuit,
                generation: snapshot.generation,
                acquiredProbe: &acquiredHalfOpenProbe
            ) {
                throw BangumiRouteError.circuitOpen(retryAfter: blockedUntil)
            }
        }
        defer {
            if acquiredHalfOpenProbe {
                releaseHalfOpenProbeIfNeeded(bucket: bucket, generation: snapshot.generation)
            }
        }

        let affectsCustomCooldown = !carriesCredentials && !requireMainSite
        var lastError: (any Error)?
        var lastServerResponse: BangumiRouteResponse?

        for route in snapshot.routes {
            guard let target = route.url(for: canonicalURL) else { continue }
            var attempt = request
            attempt.url = target
            attempt.timeoutInterval = snapshot.requestTimeout

            let started = clock()
            do {
                let result = try await transport.send(attempt)
                let latency = max(0, Int(clock().timeIntervalSince(started) * 1000))

                switch result.statusCode {
                case 429, 500...:
                    markRouteFailure(route, generation: snapshot.generation, affectsCustomCooldown: affectsCustomCooldown)
                    let response = BangumiRouteResponse(
                        data: result.data,
                        statusCode: result.statusCode,
                        route: route,
                        latencyMilliseconds: latency,
                        headers: result.headers
                    )
                    lastError = URLError(.badServerResponse)
                    lastServerResponse = response
                    if !retryable { return response }
                    continue
                case 300..<400:
                    if !retryable {
                        return BangumiRouteResponse(
                            data: result.data,
                            statusCode: result.statusCode,
                            route: route,
                            latencyMilliseconds: latency,
                            headers: result.headers
                        )
                    }
                    markRouteFailure(route, generation: snapshot.generation, affectsCustomCooldown: affectsCustomCooldown)
                    lastError = URLError(.httpTooManyRedirects)
                    continue
                case 400..<500:
                    recordAnswer(route: route, latency: latency, generation: snapshot.generation, bucket: bucket)
                    return BangumiRouteResponse(
                        data: result.data,
                        statusCode: result.statusCode,
                        route: route,
                        latencyMilliseconds: latency,
                        headers: result.headers
                    )
                default:
                    if isHTML(result), expectsJSONResponse(for: canonicalURL) {
                        markRouteFailure(route, generation: snapshot.generation, affectsCustomCooldown: affectsCustomCooldown)
                        if !retryable { throw URLError(.cannotParseResponse) }
                        lastError = URLError(.cannotParseResponse)
                        continue
                    }
                    settle(route: route, latency: latency, generation: snapshot.generation, bucket: bucket)
                    return BangumiRouteResponse(
                        data: result.data,
                        statusCode: result.statusCode,
                        route: route,
                        latencyMilliseconds: latency,
                        headers: result.headers
                    )
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                lastError = error
                markRouteFailure(route, generation: snapshot.generation, affectsCustomCooldown: affectsCustomCooldown)
                if !retryable { throw error }
                continue
            }
        }

        recordFailure(
            lastError,
            generation: snapshot.generation,
            bucket: bucket,
            participatesInCircuit: participatesInCircuit,
            fromHalfOpen: acquiredHalfOpenProbe
        )
        acquiredHalfOpenProbe = false
        if let lastServerResponse { return lastServerResponse }
        throw lastError ?? URLError(.cannotConnectToHost)
    }

    private func sendSnapshot() -> SendSnapshot {
        withLock {
            let now = clock()
            var candidates = routes
            if candidates.count > 1, let until = customSkipUntil, until > now,
               let index = candidates.firstIndex(where: { $0.kind == .custom }) {
                candidates.remove(at: index)
            }
            return SendSnapshot(
                routes: candidates,
                requestTimeout: configuration.requestTimeout,
                generation: generation
            )
        }
    }

    private func settle(route: BangumiRoute, latency: Int, generation: UInt64, bucket: CircuitBucket) {
        withLock {
            guard self.generation == generation else { return }
            status.active = route
            status.lastLatencyMilliseconds = latency
            status.lastError = nil
            resetCircuitLocked(bucket: bucket)
            if route.kind == .custom {
                customSkipUntil = nil
                consecutiveCustomFailures = 0
            }
        }
    }

    private func recordAnswer(route: BangumiRoute, latency: Int, generation: UInt64, bucket: CircuitBucket) {
        withLock {
            guard self.generation == generation else { return }
            status.active = route
            status.lastLatencyMilliseconds = latency
            status.lastError = nil
            resetCircuitLocked(bucket: bucket)
            if route.kind == .custom {
                customSkipUntil = nil
                consecutiveCustomFailures = 0
            }
        }
    }

    private func recordFailure(
        _ error: (any Error)?,
        generation: UInt64,
        bucket: CircuitBucket,
        participatesInCircuit: Bool = false,
        fromHalfOpen: Bool = false
    ) {
        withLock {
            guard self.generation == generation else { return }
            status.lastError = error.map { error in
                (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
            } ?? "所有 Bangumi 线路均不可用"
            if participatesInCircuit {
                recordCircuitFailureLocked(bucket: bucket, fromHalfOpen: fromHalfOpen)
            }
        }
    }

    private func withCircuitRecordLocked<T>(bucket: CircuitBucket, _ body: (inout CircuitRecord) -> T) -> T {
        switch bucket {
        case .catalog:
            return body(&catalogCircuit)
        case .search:
            return body(&searchCircuit)
        }
    }

    private func checkAndEnterCircuit(
        bucket: CircuitBucket,
        bypass: Bool,
        generation: UInt64,
        acquiredProbe: inout Bool
    ) -> Date? {
        withLock {
            guard self.generation == generation, configuration.circuitFailureThreshold > 0 else {
                return nil
            }
            let now = clock()
            return withCircuitRecordLocked(bucket: bucket) { record in
                switch record.state {
                case .closed:
                    return nil
                case .open:
                    if bypass {
                        record.state = .halfOpen
                        record.halfOpenProbeInFlight = true
                        acquiredProbe = true
                        return nil
                    }
                    if let retryAfter = record.retryAfter, now < retryAfter {
                        return retryAfter
                    }
                    record.state = .halfOpen
                    record.halfOpenProbeInFlight = true
                    acquiredProbe = true
                    return nil
                case .halfOpen:
                    if bypass {
                        record.halfOpenProbeInFlight = true
                        acquiredProbe = true
                        return nil
                    }
                    if record.halfOpenProbeInFlight {
                        return now.addingTimeInterval(5)
                    }
                    record.halfOpenProbeInFlight = true
                    acquiredProbe = true
                    return nil
                }
            }
        }
    }

    private func releaseHalfOpenProbeIfNeeded(bucket: CircuitBucket, generation: UInt64) {
        withLock {
            guard self.generation == generation else { return }
            withCircuitRecordLocked(bucket: bucket) { record in
                if record.state == .halfOpen {
                    record.halfOpenProbeInFlight = false
                }
            }
        }
    }

    private func recordCircuitFailureLocked(bucket: CircuitBucket, fromHalfOpen: Bool) {
        guard configuration.circuitFailureThreshold > 0 else { return }
        let now = clock()
        let threshold = configuration.circuitFailureThreshold
        let initialOpen = configuration.circuitInitialOpenDuration
        let maxOpen = configuration.circuitMaxOpenDuration
        withCircuitRecordLocked(bucket: bucket) { record in
            record.halfOpenProbeInFlight = false
            record.consecutiveFailures += 1
            if fromHalfOpen || record.state == .halfOpen || record.consecutiveFailures >= threshold {
                let exponent = min(record.openCount, 4)
                let backoff = min(
                    maxOpen,
                    initialOpen * pow(2.0, Double(exponent))
                )
                record.state = .open
                record.openCount += 1
                if record.openedAt == nil { record.openedAt = now }
                record.retryAfter = now.addingTimeInterval(max(1, backoff))
            }
        }
    }

    private func markRouteFailure(_ route: BangumiRoute, generation: UInt64, affectsCustomCooldown: Bool) {
        withLock {
            guard self.generation == generation else { return }
            guard route.kind == .custom, affectsCustomCooldown, configuration.customCooldown > 0 else { return }
            consecutiveCustomFailures += 1
            if consecutiveCustomFailures >= 2 {
                customSkipUntil = clock().addingTimeInterval(configuration.customCooldown)
            }
        }
    }

    private func currentImageHostLocked() -> String {
        status.active?.imageHost ?? routes.first?.imageHost ?? BangumiRoute.official.imageHost
    }

    private func knownImageHostsLocked() -> Set<String> {
        var hosts: Set<String> = ["lain.bgm.tv", "lain.bangumi.tv", "lain.bangumi.lat", "lain.agm.lat"]
        for route in routes where route.kind == .custom {
            hosts.insert(route.imageHost)
        }
        if let custom = configuration.customRoot,
           let route = BangumiRoute.custom(custom, isBuiltIn: configuration.isBuiltInCustomRoot) {
            hosts.insert(route.imageHost)
        }
        return hosts
    }

    private func isHTML(_ result: BangumiHTTPResult) -> Bool {
        result.headers["content-type"]?.lowercased().contains("text/html") == true
    }

    private func expectsJSONResponse(for canonicalURL: URL) -> Bool {
        guard isAPIHost(canonicalURL.host) else { return false }
        // `next.bgm.tv/demo/access-token/create` serves the HTML token form
        // carrying the double-submit `csrf_token` needed by `POST /demo/access-tokens`.
        if canonicalURL.path == "/demo/access-token/create" {
            return false
        }
        return true
    }

    private func isAPIHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "api.bgm.tv" || host == "next.bgm.tv" ||
            host == "api.bangumi.tv" || host == "next.bangumi.tv"
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private static func routes(for configuration: BangumiRouteConfiguration) -> [BangumiRoute] {
        let custom = configuration.customRoot
            .flatMap { BangumiRoute.custom($0, isBuiltIn: configuration.isBuiltInCustomRoot) }
            .map { [$0] } ?? []
        let ordered: [BangumiRoute]
        switch configuration.mode {
        case .official:
            ordered = [.official]
        case .cloud:
            ordered = custom.isEmpty ? [.official] : (custom + [.official])
        }
        var seen = Set<BangumiRoute>()
        return ordered.filter { seen.insert($0).inserted }
    }
}

/// 生产环境的 URLSession 传输。重定向一律拒绝。
public final class URLSessionBangumiTransport: BangumiTransport, @unchecked Sendable {
    private let session: URLSession
    private let redirectDelegate: BangumiRedirectDelegate

    public init(timeout: TimeInterval = 12) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = max(timeout, 20)
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let delegate = BangumiRedirectDelegate()
        self.redirectDelegate = delegate
        self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    public func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if http.expectedContentLength > 8 * 1024 * 1024 {
            throw URLError(.dataLengthExceedsMaximum)
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String {
                headers[key.lowercased()] = value
            }
        }
        return BangumiHTTPResult(data: data, statusCode: http.statusCode, headers: headers)
    }

    deinit {
        session.invalidateAndCancel()
    }
}

private final class BangumiRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
