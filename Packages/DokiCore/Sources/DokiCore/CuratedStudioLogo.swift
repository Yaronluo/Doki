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

/// Maps high-frequency Japanese/Chinese anime studio, publisher, record label,
/// and broadcast network names to their canonical English TMDB/Wikidata query
/// names so CJK-only Bangumi credits resolve reliably without waiting on
/// Bangumi infobox aliases.
public enum StudioSearchAliases {
    private static let table: [String: [String]] = [
        // Animation studios
        "动画工房": ["Doga Kobo"],
        "動画工房": ["Doga Kobo"],
        "银链": ["SILVER LINK."],
        "silverlink": ["SILVER LINK."],
        "olm": ["OLM"],
        "オーエルエム": ["OLM"],
        "kinemacitrus": ["Kinema Citrus"],
        "キネマシトラス": ["Kinema Citrus"],
        "lerche": ["Lerche"],
        "ラルケ": ["Lerche"],
        "8bit": ["8bit", "Eight Bit"],
        "エイトビット": ["8bit", "Eight Bit"],
        "studiodeen": ["Studio Deen"],
        "スタジオディーン": ["Studio Deen"],
        "小丑社": ["Studio Pierrot", "Pierrot"],
        "ぴえろ": ["Studio Pierrot", "Pierrot"],
        "pierrot": ["Studio Pierrot", "Pierrot"],
        "东映动画": ["Toei Animation"],
        "東映アニメーション": ["Toei Animation"],
        "cygamespictures": ["CygamesPictures"],
        "studiobind": ["Studio Bind"],
        "スタジオバインド": ["Studio Bind"],
        "feel": ["feel."],
        "フィール": ["feel."],
        "diomedea": ["Diomedéa"],
        "ディオメディア": ["Diomedéa"],
        "lidenfilms": ["LIDENFILMS"],
        "ライデンフィルム": ["LIDENFILMS"],
        "gohands": ["GoHands"],
        "troyca": ["TROYCA"],
        "トロイカ": ["TROYCA"],
        "studio3hz": ["Studio 3Hz"],
        "三次元": ["SANZIGEN"],
        "サンジゲン": ["SANZIGEN"],
        "orange": ["Orange"],
        "オレンジ": ["Orange"],
        "polygonpictures": ["Polygon Pictures"],
        "ポリゴンピクチュアズ": ["Polygon Pictures"],
        "スタジオコロリド": ["Studio Colorido"],
        "studiocolorido": ["Studio Colorido"],
        "connect": ["CONNECT"],
        "projectno9": ["project No.9"],
        "passione": ["Passione"],
        "パッショーネ": ["Passione"],
        "tnk": ["TNK"],
        "zexcs": ["ZEXCS"],
        "xebec": ["XEBEC"],
        "manglobe": ["Manglobe"],
        "satelight": ["Satelight"],
        "サテライト": ["Satelight"],
        "brainsbase": ["Brain's Base"],
        "ブレインズベース": ["Brain's Base"],
        "zerog": ["Zero-G"],
        "ゼロジー": ["Zero-G"],
        "pinejam": ["PINE JAM"],
        "yostarpictures": ["Yostar Pictures"],
        "layduce": ["Lay-duce"],
        "c2c": ["C2C"],
        "nexus": ["Nexus"],
        "engi": ["ENGI"],
        "五组": ["Studio Gokumi"],
        "studiogokumi": ["Studio Gokumi"],
        "studio五組": ["Studio Gokumi"],
        "axsiz": ["AXsiZ"],
        "bridge": ["Bridge"],
        "tmsentertainment": ["TMS Entertainment"],
        "トムスエンタテインメント": ["TMS Entertainment"],
        "日本动画公司": ["Nippon Animation"],
        "日本アニメーション": ["Nippon Animation"],
        "龙之子": ["Tatsunoko Production"],
        "タツノコプロ": ["Tatsunoko Production"],
        "khara": ["Studio Khara", "Khara"],
        "カラー": ["Studio Khara", "Khara"],
        "日升": ["Sunrise", "Bandai Namco Filmworks"],
        "サンライズ": ["Sunrise", "Bandai Namco Filmworks"],
        "万代南梦宫影像制作": ["Bandai Namco Filmworks", "Sunrise"],
        "バンダイナムコフィルムワークス": ["Bandai Namco Filmworks", "Sunrise"],
        // Producers, publishers & music labels
        "安尼普": ["Aniplex"],
        "アニプレックス": ["Aniplex"],
        "角川": ["KADOKAWA"],
        "角川书店": ["Kadokawa Shoten", "KADOKAWA"],
        "角川書店": ["Kadokawa Shoten", "KADOKAWA"],
        "mediafactory": ["Media Factory", "KADOKAWA"],
        "メディアファクトリー": ["Media Factory", "KADOKAWA"],
        "东宝": ["TOHO", "Toho Co."],
        "東宝": ["TOHO", "Toho Co."],
        "东宝株式会社": ["TOHO", "Toho Co."],
        "東宝株式会社": ["TOHO", "Toho Co."],
        "电通": ["Dentsu"],
        "電通": ["Dentsu"],
        "集英社": ["Shueisha"],
        "讲谈社": ["Kodansha"],
        "講談社": ["Kodansha"],
        "小学馆": ["Shogakukan"],
        "小学館": ["Shogakukan"],
        "小学馆集英社制作": ["ShoPro", "Shogakukan-Shueisha Productions"],
        "小学館集英社プロダクション": ["ShoPro", "Shogakukan-Shueisha Productions"],
        "双叶社": ["Futabasha"],
        "双葉社": ["Futabasha"],
        "芳文社": ["Houbunsha"],
        "白泉社": ["Hakusensha"],
        "史克威尔艾尼克斯": ["Square Enix"],
        "スクウェアエニックス": ["Square Enix"],
        "兰蒂斯": ["Lantis"],
        "ランティス": ["Lantis"],
        "波丽佳音": ["Pony Canyon"],
        "ポニーキャニオン": ["Pony Canyon"],
        "国王唱片": ["King Records"],
        "キングレコード": ["King Records"],
        "avexpictures": ["Avex Pictures"],
        "エイベックスピクチャーズ": ["Avex Pictures"],
        "nbcuniversal": ["NBCUniversal Entertainment Japan"],
        "nbcユニバーサルエンターテイメントジャパン": ["NBCUniversal Entertainment Japan"],
        "flyingdog": ["FlyingDog"],
        "フライングドッグ": ["FlyingDog"],
        "武士道": ["Bushiroad"],
        "ブシロード": ["Bushiroad"],
        "良笑社": ["Good Smile Company"],
        "グッドスマイルカンパニー": ["Good Smile Company"],
        "frontierworks": ["Frontier Works"],
        "フロンティアワークス": ["Frontier Works"],
        "ムービック": ["Movic"],
        "movic": ["Movic"],
        "日本哥伦比亚": ["Nippon Columbia"],
        "日本コロムビア": ["Nippon Columbia"],
        "victorentertainment": ["Victor Entertainment"],
        "ビクターエンタテインメント": ["Victor Entertainment"],
        "环球音乐日本": ["Universal Music Japan", "Universal Music"],
        "ユニバーサルミュージック": ["Universal Music Japan", "Universal Music"],
        "博报堂dy媒体合作伙伴": ["Hakuhodo DY Media Partners"],
        "博報堂dyメディアパートナーズ": ["Hakuhodo DY Media Partners"],
        "furyu": ["FuRyu"],
        "フリュー": ["FuRyu"],
        "happinet": ["Happinet"],
        "twinengine": ["Twin Engine"],
        "ツインエンジン": ["Twin Engine"],
        "哔哩哔哩": ["bilibili"],
        "bilibili": ["bilibili"],
        // Japanese broadcast networks
        "每日放送": ["MBS", "Mainichi Broadcasting System"],
        "毎日放送": ["MBS", "Mainichi Broadcasting System"],
        "mbs": ["MBS"],
        "tbs": ["TBS"],
        "东京电视台": ["TV Tokyo"],
        "テレビ東京": ["TV Tokyo"],
        "富士电视台": ["Fuji TV"],
        "フジテレビ": ["Fuji TV"],
        "朝日电视台": ["TV Asahi"],
        "テレビ朝日": ["TV Asahi"],
        "日本电视台": ["Nippon TV"],
        "日本テレビ": ["Nippon TV"],
        "nhk": ["NHK"],
        "atx": ["AT-X"],
        "tokyomx": ["TOKYO MX"],
        "bs11": ["BS11"],
        "wowow": ["WOWOW"]
    ]

    public static func queries(for names: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for name in names {
            let key = normalize(name)
            let stripped = stripJapaneseCorporateSuffix(key)
            let mapped = table[key] ?? (stripped != key ? table[stripped] : nil)
            guard let mapped else { continue }
            for alias in mapped where seen.insert(alias.lowercased()).inserted {
                result.append(alias)
            }
        }
        return result
    }

    private static func stripJapaneseCorporateSuffix(_ normalized: String) -> String {
        var value = normalized
        for token in ["株式会社", "有限会社", "合同会社"] {
            if value.hasPrefix(token) {
                value.removeFirst(token.count)
            }
            if value.hasSuffix(token) {
                value.removeLast(token.count)
            }
        }
        return value
    }

    private static func normalize(_ raw: String) -> String {
        let folded = raw
            .folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        return String(folded.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || ($0.value >= 0x3000 && $0.value <= 0x9FFF)
        }.map(Character.init))
    }
}
