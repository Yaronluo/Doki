import Foundation

/// Decides whether a media URL needs the loopback proxy.
///
/// AVPlayer can set a User-Agent through the public `AVURLAssetHTTPUserAgentKey`
/// option, but it cannot attach Referer/Cookie/Origin to HLS playlists, keys and
/// segments. The proxy exists only for those headers. Sending every source
/// through it would add a local hop, a per-request DNS validation and (with the
/// previous implementation) a new URLSession per segment, so UA-only sources
/// play directly.
public enum MediaProxyPolicy {
    /// Headers the public AVPlayer path can carry or that media CDNs do not use.
    private static let directPlayableHeaders: Set<String> = [
        "user-agent",
        "sec-fetch-dest",
        "sec-fetch-mode",
        "sec-fetch-site",
        "accept",
        "accept-language",
        "accept-encoding",
        "range",
    ]

    public static func requiresProxy(headers: [String: String]) -> Bool {
        headers.keys.contains { !directPlayableHeaders.contains($0.lowercased()) }
    }
}
