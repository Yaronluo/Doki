import Foundation

/// Platform-appropriate User-Agent and token labels shared across tvOS, iOS, and macOS.
public enum DokiClientIdentity: Sendable {
    public static var platformTag: String {
        #if os(tvOS)
        "personal tvOS"
        #elseif os(iOS)
        "personal iOS"
        #elseif os(macOS)
        "personal macOS"
        #else
        "personal client"
        #endif
    }

    public static var defaultTokenName: String {
        #if os(tvOS)
        "Doki TV"
        #elseif os(iOS)
        "Doki iPhone"
        #elseif os(macOS)
        "Doki Mac"
        #else
        "Doki"
        #endif
    }

    public static var bangumiUserAgent: String {
        "Doki/0.2 (\(platformTag); https://github.com/bangumi/api)"
    }

    public static var catalogUserAgent: String {
        "Doki/0.2 (\(platformTag) catalog; https://github.com/bangumi/api)"
    }

    public static var clientUserAgent: String {
        "Doki/0.2 (\(platformTag) client)"
    }
}
