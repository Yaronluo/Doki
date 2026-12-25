import Foundation

/// Public image hosts only. API credentials and Hub URLs never enter this route.
public enum TMDBImageRoute {
    public static let preferredHost = "images.tmdb.org"
    public static let canonicalHost = "image.tmdb.org"
    private static let pathPattern = #"^/t/p/(original|w[0-9]+|h[0-9]+)/[A-Za-z0-9_-]+\.(jpg|png|webp)$"#
    private static let relayState = RelayState()
    private static let builtInRelay = RelayState()

    public static var relayHost: String? { relayState.current().host }
    public static var relayAccessKey: String? { relayState.current().accessKey }

    /// Records the embedded relay host/key so a stored host without a user key
    /// can still authenticate against the same server.
    public static func configureBuiltInFallback(host: String?, accessKey: String?) {
        let normalizedHost = host.flatMap(normalizedRelayHost)
        let normalizedKey: String? = {
            guard normalizedHost != nil,
                  let trimmed = accessKey?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty else { return nil }
            return trimmed
        }()
        builtInRelay.set(host: normalizedHost, accessKey: normalizedKey)
    }

    public static func effectiveAccessKey(host: String?, accessKey: String?) -> String? {
        let trimmed = accessKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty { return trimmed }
        let builtIn = builtInRelay.current()
        guard let normalizedHost = host.flatMap(normalizedRelayHost),
              builtIn.host == normalizedHost,
              let key = builtIn.accessKey, !key.isEmpty else { return nil }
        return key
    }

    public static func configureRelay(host: String?, accessKey: String?) {
        let normalizedHost = host.flatMap(normalizedRelayHost)
        let normalizedKey = effectiveAccessKey(host: normalizedHost, accessKey: accessKey)
        relayState.set(host: normalizedHost, accessKey: normalizedKey)
    }

    public static func normalizedRelayHost(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("https://") {
            value = String(value.dropFirst("https://".count))
        } else if value.contains("://") {
            return nil
        }
        while value.hasSuffix("/") { value.removeLast() }
        guard !value.isEmpty,
              !value.contains("/"),
              !value.contains("?"),
              !value.contains("#"),
              !value.contains("@"),
              !value.contains(":"),
              let components = URLComponents(string: "https://" + value),
              let host = components.host?.lowercased(),
              host == value,
              components.port == nil,
              components.user == nil,
              components.password == nil,
              components.path.isEmpty,
              components.query == nil,
              components.fragment == nil,
              host.contains("."),
              !host.hasPrefix("."),
              !host.hasSuffix("."),
              !host.contains(".."),
              host != "localhost",
              !host.hasSuffix(".local"),
              host.range(of: #"^[a-z0-9.-]+$"#, options: .regularExpression) != nil,
              host.range(of: #"^[0-9.:\[\]]+$"#, options: .regularExpression) == nil,
              ![preferredHost, canonicalHost, "api.themoviedb.org"].contains(host) else {
            return nil
        }
        return host
    }

    /// Canonical image URL used as the shared memory and disk cache key.
    public static func canonicalCacheURL(for url: URL) -> URL? {
        guard let parts = validatedParts(for: url) else { return nil }
        var canonical = parts
        canonical.host = preferredHost
        return canonical.url
    }

    /// Also rewrites older cached singular-host URLs without invalidating artwork.
    public static func candidates(for url: URL) -> [URL]? {
        guard var parts = validatedParts(for: url) else { return nil }
        var hosts: [String] = []
        if let activeRelay = relayState.current().host {
            hosts.append(activeRelay)
        }
        hosts.append(preferredHost)
        hosts.append(canonicalHost)
        return hosts.compactMap { host in
            parts.host = host
            return parts.url
        }
    }

    private static func validatedParts(for url: URL) -> URLComponents? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.user == nil, parts.password == nil,
              parts.port == nil, parts.query == nil, parts.fragment == nil,
              let host = parts.host?.lowercased(),
              isAllowedHost(host),
              parts.path.range(of: pathPattern, options: .regularExpression) != nil else { return nil }
        return parts
    }

    private static func isAllowedHost(_ host: String) -> Bool {
        if host == preferredHost || host == canonicalHost { return true }
        return relayState.current().host == host
    }
}

private final class RelayState: @unchecked Sendable {
    private let lock = NSLock()
    private var host: String?
    private var accessKey: String?

    func current() -> (host: String?, accessKey: String?) {
        lock.withLock { (host, accessKey) }
    }

    func set(host: String?, accessKey: String?) {
        lock.withLock {
            self.host = host
            self.accessKey = accessKey
        }
    }
}
