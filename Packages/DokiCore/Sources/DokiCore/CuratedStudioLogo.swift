import Foundation

/// High-resolution brand marks for curated flagship studios, matching the
/// TMDB company-logo treatment used by 映匣. Bangumi's person images are
/// user uploads and some flagship studios only have a 220px raster (Kyoto
/// Animation) that cannot be made crisp by upscaling.
///
/// These are transparent PNGs on TMDB's public image CDN; no API token is
/// required. Only studios with a verified company logo are listed; all other
/// studios keep the Bangumi rendition and fall back to plain typography when
/// no usable logo can be loaded.
public enum CuratedStudioLogo {
    public static func url(for curatedID: String?) -> URL? {
        switch curatedID {
        case "kyoani":
            URL(string: "https://image.tmdb.org/t/p/w780/leZ8GPCL0GneHHayPVnXtB3p0We.png")
        case "ufotable":
            URL(string: "https://image.tmdb.org/t/p/w780/m6FEqz8rQECnmfjEwjNhNAlmhCJ.png")
        default:
            nil
        }
    }
}
