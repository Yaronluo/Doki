import Foundation

/// One source of truth for the artwork cache budget. The settings picker, the
/// persisted value and `ResourceCache` must all accept the same set; otherwise a
/// selection silently snaps back to a different value.
public enum ArtworkCacheBudget {
    public static let allowedMegabytes = [48, 128, 256, 512]
    #if os(macOS)
    public static let defaultMegabytes = 512
    #else
    public static let defaultMegabytes = 256
    #endif

    public static func normalized(_ megabytes: Int) -> Int {
        allowedMegabytes.contains(megabytes) ? megabytes : defaultMegabytes
    }
}
