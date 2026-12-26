import Foundation

/// High-resolution brand marks for curated flagship studios, matching the
/// TMDB company-logo treatment used by 映匣. Bangumi's person images are
/// user uploads and many flagship studios either have low-res rasters or
/// missing entries.
///
/// These are verified transparent PNGs on TMDB's public image CDN; no API token
/// is required. Arbitrary non-curated studios resolve dynamically via
/// `StudioLogoResolver` and fall back to Bangumi imagery or clean typography.
public enum CuratedStudioLogo {
    public static func url(for curatedID: String?) -> URL? {
        guard let curatedID else { return nil }
        let path: String? = switch curatedID {
        case "kyoani": "/leZ8GPCL0GneHHayPVnXtB3p0We.png"
        case "ufotable": "/m6FEqz8rQECnmfjEwjNhNAlmhCJ.png"
        case "mappa": "/wSejGn3lAZdQ5muByxvzigwyDY6.png"
        case "wit": "/1vwZPG0zMVRvThCY8Lljh0ppxQo.png"
        case "cloverworks": "/kZvTniBgpTzAThHCa0OZ1FJtRjy.png"
        case "bones": "/cN3JNIKawjOMtfk0GBVIbsx69bg.png"
        case "shaft": "/l96PFbGQ8kUs030SrkYdK4LQklE.png"
        case "sciencesaru": "/fpUFQKvrWPWTA8lbLWtWX65miPS.png"
        case "madhouse": "/9k0nr75nwnNeT2MHerf1OXJN0hj.png"
        case "a1": "/xV5tPYKZhP2Ko9dOh5A3FahuKsx.png"
        case "paworks": "/8xKcaZSIRdsR616LQ7nMptjkUvg.png"
        case "trigger": "/g96SufLc3lXtaU73tAvEbTbXymY.png"
        case "ghibli": "/uFuxPEZRUcBTEiYIxjHJq62Vr77.png"
        case "production-ig": "/rwB6w2aPENQbx756pBWSw44Ouk.png"
        case "sunrise": "/yKZ9UarLSu9Y4Gpw33nKRQOPM7z.png"
        case "gainax": "/j9VqEdiNqIkMJKku1UTGMAvmuRr.png"
        case "jcstaff": "/tHzHPSKdmLT5zCdqFbcmHzZvRIc.png"
        case "comixwave": "/t38uPdbKmyBB8brKKeTFWIwojRz.png"
        case "whitefox": "/pROt6mT15AC5aTadf7NRBRiTVo3.png"
        case "davidproduction": "/aPH68PzQDtz7QorAU369IlxwgnU.png"
        default: nil
        }
        return path.flatMap { URL(string: "https://image.tmdb.org/t/p/w780\($0)") }
    }
}
