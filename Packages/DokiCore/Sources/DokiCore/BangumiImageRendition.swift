import Foundation

/// Builds a larger Bangumi image-proxy rendition for person / studio artwork.
///
/// The public person payload gives `medium` as `/r/400/...` and `large` as the
/// original path without a size prefix. The image proxy also serves `/r/600/`
/// and `/r/800/` renditions which contain more pixels than `large` for many
/// companies (for example Aniplex returns 800×798 at `/r/800/` while `large`
/// is only 400×399). Studio logos are rendered at up to 3× display scale, so
/// request the larger rendition explicitly.
///
/// Only person-image paths (`/pic/crt/`) participate. Covers, banners, TMDB
/// images and any other URL are returned unchanged.
public enum BangumiImageRendition {
    /// Supported proxy widths. `600` and `800` are the useful renditions for
    /// logo tiles and studio hero headers; `400` stays the API default.
    public enum Width: Int, Sendable {
        case card = 600
        case hero = 800
    }

    public static func url(_ source: URL, width: Width) -> URL {
        url(source, width: width.rawValue)
    }

    public static func url(_ source: URL, width: Int) -> URL {
        guard width > 0,
              var components = URLComponents(url: source, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(),
              host.hasPrefix("lain."),
              components.path.contains("/pic/crt/") else { return source }

        let path = components.path
        if let range = path.range(of: #"^/r/\d+/"#, options: .regularExpression) {
            components.path = path.replacingCharacters(in: range, with: "/r/\(width)/")
        } else {
            components.path = "/r/\(width)" + path
        }
        return components.url ?? source
    }
}
