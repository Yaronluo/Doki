import Foundation

/// Catalog-search name matching shared by macOS, iPhone and Apple TV.
///
/// Bangumi's keyword search is useful but punctuation-sensitive: `K-ON!` is
/// found for `K-ON`/`k on`, not for `KON`. The app therefore combines a bundled
/// title-translation seed and the locally cached infobox aliases, then ranks the
/// remote result page by literal relevance instead of trusting upstream order.
public enum SubjectSearch {
    /// Literal strength. `.none` means the upstream fuzzy hit was kept only
    /// because Bangumi returned it; it must stay after every literal match.
    public enum Tier: Int, Comparable, Sendable {
        case none = 0
        case contains = 1
        case prefix = 2
        case exact = 3

        public static func < (lhs: Tier, rhs: Tier) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    public struct Match: Sendable, Hashable {
        public let subject: Subject
        public let tier: Tier
        public let matchedName: String?

        public init(subject: Subject, tier: Tier, matchedName: String? = nil) {
            self.subject = subject
            self.tier = tier
            self.matchedName = matchedName
        }
    }

    /// One input to the final result ordering. `sequence` preserves upstream
    /// order for ties and for `.none` fuzzy results.
    public struct Candidate: Sendable {
        public let subject: Subject
        public let tier: Tier
        public let sequence: Int

        public init(subject: Subject, tier: Tier, sequence: Int) {
            self.subject = subject
            self.tier = tier
            self.sequence = sequence
        }
    }

    /// Compact comparison form: simplified Chinese, width/case/diacritic
    /// folded, with punctuation and spacing removed.
    public static func key(_ raw: String) -> String {
        foldedName(raw).compact
    }

    /// Converts Traditional Chinese and Japanese Shinjitai/variant kanji into
    /// Simplified Chinese while preserving whitespace and punctuation.
    public static func normalizedJapaneseSimplified(_ raw: String) -> String {
        let icuSimplified = raw.applyingTransform(
            StringTransform("Traditional-Simplified"),
            reverse: false
        ) ?? raw
        return normalizeJapaneseVariants(icuSimplified)
    }

    /// Produces a Japanese-kanji query variant for Simplified Chinese person /
    /// voice actor searches (e.g. "高桥李依" -> "高橋李依", "早见沙织" -> "早見沙織",
    /// "丰崎爱生" -> "豊崎愛生", "泽城美雪" -> "沢城美雪"). Returns `nil` when the
    /// query contains no convertible characters.
    public static func japaneseKanjiQueryVariant(for raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var output = ""
        output.reserveCapacity(trimmed.count)
        var changed = false
        for ch in trimmed {
            if let mapped = simplifiedToJapaneseNameKanji[ch] {
                output.append(mapped)
                changed = true
            } else {
                output.append(ch)
            }
        }
        return changed ? output : nil
    }

    public static func tier(query: String, name: String) -> Tier {
        let queryName = foldedName(query)
        guard !queryName.compact.isEmpty else { return .none }
        return tier(queryKey: queryName.compact, strictQueryKey: queryName.strictCompact, name: name)
    }

    /// Best tier across the subject's title, original title and cached aliases.
    public static func tier(query: String, subject: Subject) -> Tier {
        let queryName = foldedName(query)
        guard !queryName.compact.isEmpty else { return .none }
        var best = Tier.none
        for name in subject.allNames {
            let candidate = tier(
                queryKey: queryName.compact,
                strictQueryKey: queryName.strictCompact,
                name: name
            )
            if candidate > best { best = candidate }
            if best == .exact { break }
        }
        return best
    }

    /// Local matches used by the search page's cached-alias backfill and by the
    /// "my followed anime" quick strip. Exact and word-boundary prefix matches
    /// are the safe defaults; contains matching is opt-in for the narrow strip.
    public static func matches(
        query: String,
        subjects: [Subject],
        limit: Int = 16,
        includeContains: Bool = false
    ) -> [Match] {
        let queryName = foldedName(query)
        guard !queryName.compact.isEmpty, limit > 0 else { return [] }
        let queryKey = queryName.compact
        let minimum: Tier = queryKey.count >= 2 ? (includeContains ? .contains : .prefix) : .exact
        var best: [String: Match] = [:]
        for subject in subjects {
            var bestTier = Tier.none
            var matchedName: String?
            for name in subject.allNames {
                let candidate = tier(
                    queryKey: queryKey,
                    strictQueryKey: queryName.strictCompact,
                    name: name
                )
                if candidate > bestTier {
                    bestTier = candidate
                    matchedName = name
                }
                if bestTier == .exact { break }
            }
            guard bestTier >= minimum else { continue }
            let match = Match(subject: subject, tier: bestTier, matchedName: matchedName)
            if let previous = best[subject.id] {
                if match.tier > previous.tier {
                    best[subject.id] = match
                }
            } else {
                best[subject.id] = match
            }
        }
        return Array(best.values.sorted(by: matchSortsBefore).prefix(limit))
    }

    /// Merge local/seed/remote candidates once per first page. Duplicate IDs
    /// keep the strongest literal tier (and the richer snapshot on a tie).
    public static func ranked(_ candidates: [Candidate]) -> [Subject] {
        var best: [String: Candidate] = [:]
        for candidate in candidates where !candidate.subject.id.isEmpty {
            guard let previous = best[candidate.subject.id] else {
                best[candidate.subject.id] = candidate
                continue
            }
            if candidate.tier > previous.tier {
                best[candidate.subject.id] = candidate
            } else if candidate.tier == previous.tier {
                if candidate.sequence < previous.sequence {
                    best[candidate.subject.id] = candidate
                } else if candidate.sequence == previous.sequence,
                          rich(candidate.subject) > rich(previous.subject) {
                    best[candidate.subject.id] = candidate
                }
            }
        }
        return best.values.sorted(by: candidateSortsBefore).map(\.subject)
    }

    // MARK: - Folded names

    private struct FoldedName {
        let folded: String
        let compact: String
        /// Diacritics are kept here so `Kón` is not treated as an exact spelling
        /// of `KON`; it remains a literal contains match instead.
        let strictCompact: String
        let compactToFolded: [String.Index]
    }

    private static let japaneseVariantToSimplified: [Character: Character] = [
        "亜": "亚", "悪": "恶", "圧": "压", "囲": "围", "為": "为", "隠": "隐",
        "栄": "荣", "営": "营", "衛": "卫", "塩": "盐", "円": "圆", "縁": "缘",
        "応": "应", "仮": "假", "価": "价", "懐": "怀", "絵": "绘", "壊": "坏",
        "拡": "扩", "殻": "壳", "覚": "觉", "楽": "乐", "勧": "劝", "歓": "欢",
        "観": "观", "関": "关", "顔": "颜", "気": "气", "帰": "归", "亀": "龟",
        "暁": "晓", "駆": "驱", "勲": "勋", "渓": "溪", "経": "经", "継": "继",
        "繋": "系", "軽": "轻", "芸": "艺", "撃": "击", "倹": "俭", "剣": "剑",
        "圏": "圈", "堅": "坚", "憲": "宪", "検": "检", "権": "权", "献": "献",
        "県": "县", "顕": "显", "験": "验", "厳": "严", "広": "广", "効": "效",
        "構": "构", "鉱": "矿", "黒": "黑", "砕": "碎", "済": "济", "斎": "齐",
        "斉": "齐", "剤": "剂", "桜": "樱", "殺": "杀", "雑": "杂", "惨": "惨",
        "桟": "栈", "賛": "赞", "残": "残", "糸": "丝", "歯": "齿", "児": "儿",
        "実": "实", "舎": "舍", "釈": "释", "従": "从", "渋": "涩", "獣": "兽",
        "縦": "纵", "処": "处", "焼": "烧", "証": "证", "乗": "乘", "譲": "让",
        "醸": "酿", "図": "图", "粋": "粹", "酔": "醉", "随": "随", "髄": "髓",
        "瀬": "濑", "摂": "摄", "節": "节", "専": "专", "戦": "战", "浅": "浅",
        "潜": "潜", "繊": "纤", "践": "践", "銭": "钱", "禅": "禅", "双": "双",
        "捜": "搜", "挿": "插", "巣": "巢", "総": "总", "聡": "聪", "騒": "骚",
        "増": "增", "臓": "脏", "蔵": "藏", "贈": "赠", "続": "续", "対": "对",
        "帯": "带", "滝": "泷", "択": "择", "沢": "泽", "単": "单", "担": "担",
        "胆": "胆", "団": "团", "弾": "弹", "断": "断", "遅": "迟", "鋳": "铸",
        "庁": "厅", "聴": "听", "鎮": "镇", "逓": "递", "鉄": "铁", "転": "转",
        "伝": "传", "党": "党", "闘": "斗", "徳": "德", "独": "独", "読": "读",
        "縄": "绳", "悩": "恼", "脳": "脑", "廃": "废", "拝": "拜", "売": "卖",
        "発": "发", "髪": "发", "抜": "拔", "浜": "滨", "仏": "佛", "変": "变",
        "辺": "边", "邉": "边", "弁": "辩", "穂": "穗", "宝": "宝", "豊": "丰",
        "毎": "每", "満": "满", "訳": "译", "薬": "药", "揺": "摇", "様": "样",
        "謡": "谣", "頼": "赖", "乱": "乱", "覧": "览", "竜": "龙", "両": "两",
        "猟": "猎", "緑": "绿", "涙": "泪", "励": "励", "礼": "礼", "霊": "灵",
        "齢": "龄", "暦": "历", "歴": "历", "練": "练", "錬": "炼", "労": "劳",
        "録": "录", "湾": "湾", "蛍": "萤", "鶏": "鸡", "恵": "惠", "郷": "乡",
        "響": "响", "駅": "站", "遥": "遥", "髙": "高", "﨑": "崎", "眞": "真"
    ]

        private static let simplifiedToJapaneseNameKanji: [Character: Character] = [
        "东": "東", "严": "厳", "丰": "豊", "丽": "麗", "义": "義", "乐": "楽", "习": "習", "乡": "郷",
        "书": "書", "买": "買", "云": "雲", "亚": "亜", "亲": "親", "仓": "倉", "优": "優", "伟": "偉",
        "传": "伝", "伦": "倫", "侦": "偵", "储": "儲", "儿": "児", "兰": "蘭", "关": "関", "兴": "興",
        "兹": "茲", "养": "養", "冈": "岡", "军": "軍", "农": "農", "冢": "塚", "冲": "沖", "决": "決",
        "净": "浄", "凉": "涼", "减": "減", "凤": "鳳", "凯": "凱", "刘": "劉", "则": "則", "刚": "剛",
        "创": "創", "剑": "剣", "剧": "劇", "劝": "勧", "务": "務", "动": "動", "劲": "勁", "劳": "労",
        "势": "勢", "勋": "勲", "华": "華", "协": "協", "单": "単", "卖": "売", "卫": "衛", "卷": "巻",
        "厂": "廠", "厅": "庁", "历": "歴", "压": "圧", "发": "発", "变": "変", "叶": "葉", "叹": "嘆",
        "后": "後", "听": "聴", "启": "啓", "吴": "呉", "员": "員", "咏": "詠", "响": "響", "园": "園",
        "围": "囲", "国": "國", "图": "図", "圆": "円", "圣": "聖", "场": "場", "块": "塊", "坚": "堅",
        "坛": "壇", "增": "増", "处": "処", "备": "備", "复": "復", "头": "頭", "夸": "誇", "夺": "奪",
        "奋": "奮", "奖": "奨", "姬": "姫", "娴": "嫻", "孙": "孫", "宁": "寧", "实": "実", "宠": "寵",
        "审": "審", "宪": "憲", "宫": "宮", "宽": "寛", "宾": "賓", "对": "対", "导": "導", "尔": "爾",
        "尧": "尭", "层": "層", "岁": "歳", "岂": "豈", "岗": "崗", "岛": "島", "岭": "嶺", "帅": "帥",
        "师": "師", "带": "帯", "广": "広", "庆": "慶", "库": "庫", "应": "応", "开": "開", "异": "異",
        "张": "張", "弹": "弾", "强": "強", "归": "帰", "录": "録", "彻": "徹", "德": "徳", "怀": "懐",
        "态": "態", "惊": "驚", "惠": "恵", "戏": "戯", "战": "戦", "户": "戸", "护": "護", "报": "報",
        "择": "択", "斋": "斎", "无": "無", "时": "時", "晓": "暁", "曾": "曽", "术": "術", "机": "機",
        "杨": "楊", "枪": "槍", "枫": "楓", "标": "標", "栋": "棟", "树": "樹", "样": "様", "桥": "橋",
        "梦": "夢", "樱": "櫻", "步": "歩", "汤": "湯", "泷": "滝", "泽": "澤", "洁": "潔", "涉": "渉",
        "涌": "湧", "涛": "濤", "润": "潤", "渊": "淵", "游": "遊", "溪": "渓", "满": "満", "滨": "浜",
        "濑": "瀬", "灵": "霊", "烧": "焼", "热": "熱", "焕": "煥", "爱": "愛", "犹": "猶", "猎": "猟",
        "玛": "瑪", "环": "環", "现": "現", "电": "電", "畅": "暢", "祯": "禎", "种": "種", "稻": "稲",
        "穗": "穂", "笃": "篤", "筱": "篠", "简": "簡", "红": "紅", "约": "約", "级": "級", "纪": "紀",
        "纯": "純", "纱": "紗", "纳": "納", "纵": "縦", "纷": "紛", "纸": "紙", "纹": "紋", "线": "線",
        "练": "練", "组": "組", "细": "細", "织": "織", "终": "終", "经": "経", "结": "結", "绘": "絵",
        "绚": "絢", "统": "統", "继": "継", "绪": "緒", "绫": "綾", "续": "続", "绮": "綺", "绯": "緋",
        "维": "維", "绵": "綿", "绿": "緑", "缅": "緬", "缓": "緩", "编": "編", "缘": "縁", "缚": "縛",
        "缨": "纓", "联": "聯", "聪": "聰", "胜": "勝", "腾": "騰", "艺": "芸", "节": "節", "苍": "蒼",
        "苏": "蘇", "范": "範", "荣": "栄", "药": "薬", "莲": "蓮", "莹": "蛍", "萧": "蕭", "萨": "薩",
        "蓝": "藍", "藏": "蔵", "补": "補", "见": "見", "观": "観", "规": "規", "视": "視", "览": "覧",
        "觉": "覚", "计": "計", "订": "訂", "认": "認", "讨": "討", "让": "譲", "训": "訓", "议": "議",
        "记": "記", "讲": "講", "许": "許", "论": "論", "设": "設", "访": "訪", "证": "証", "评": "評",
        "识": "識", "词": "詞", "译": "訳", "诗": "詩", "诚": "誠", "话": "話", "语": "語", "说": "説",
        "诸": "諸", "诹": "諏", "诺": "諾", "读": "読", "调": "調", "谈": "談", "谋": "謀", "谢": "謝",
        "谦": "謙", "谨": "謹", "谭": "譚", "贝": "貝", "贞": "貞", "负": "負", "贡": "貢", "财": "財",
        "贤": "賢", "质": "質", "贵": "貴", "贺": "賀", "资": "資", "赖": "頼", "赛": "賽", "赞": "賛",
        "赵": "趙", "跃": "躍", "车": "車", "轩": "軒", "转": "転", "轮": "輪", "轻": "軽", "辅": "輔",
        "辈": "輩", "辉": "輝", "边": "辺", "辽": "遼", "达": "達", "迁": "遷", "迈": "邁", "进": "進",
        "远": "遠", "连": "連", "迟": "遅", "邻": "隣", "郑": "鄭", "释": "釈", "针": "針", "钉": "釘",
        "钟": "鐘", "钦": "欽", "钧": "鈞", "铃": "鈴", "铭": "銘", "银": "銀", "铸": "鋳", "锐": "鋭",
        "错": "錯", "锡": "錫", "锦": "錦", "镇": "鎮", "镜": "鏡", "长": "長", "门": "門", "闪": "閃",
        "问": "問", "闲": "閑", "间": "間", "闷": "悶", "闻": "聞", "阁": "閣", "阳": "陽", "阴": "陰",
        "阵": "陣", "阶": "階", "陆": "陸", "陈": "陳", "隐": "隠", "难": "難", "雏": "雛", "雾": "霧",
        "霸": "覇", "页": "頁", "顺": "順", "须": "須", "顽": "頑", "顾": "顧", "顿": "頓", "颂": "頌",
        "领": "領", "颖": "穎", "颜": "顔", "风": "風", "飒": "颯", "飘": "飄", "飞": "飛", "马": "馬",
        "驰": "馳", "驱": "駆", "驳": "駁", "驹": "駒", "驻": "駐", "驾": "駕", "验": "験", "骏": "駿",
        "骑": "騎", "鱼": "魚", "鲁": "魯", "鲜": "鮮", "鲤": "鯉", "鸟": "鳥", "鸣": "鳴", "鸭": "鴨",
        "鸿": "鴻", "鹅": "鵝", "鹊": "鵲", "鹏": "鵬", "鹤": "鶴", "鹰": "鷹", "黑": "黒", "默": "黙",
        "齐": "斉", "龙": "竜", "龟": "亀"
    ]

    private static func normalizeJapaneseVariants(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        for ch in input {
            result.append(japaneseVariantToSimplified[ch] ?? ch)
        }
        return result
    }

    private static func foldedName(_ raw: String) -> FoldedName {
        let icuSimplified = raw.applyingTransform(
            StringTransform("Traditional-Simplified"),
            reverse: false
        ) ?? raw
        let simplified = normalizeJapaneseVariants(icuSimplified)
        let locale = Locale(identifier: "en_US_POSIX")
        let folded = simplified.folding(
            options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive],
            locale: locale
        )
        let strict = simplified.folding(
            options: [.caseInsensitive, .widthInsensitive],
            locale: locale
        )
        var compact = ""
        var compactToFolded: [String.Index] = []
        var index = folded.startIndex
        while index < folded.endIndex {
            let character = folded[index]
            if character.isLetter || character.isNumber {
                compact.append(character)
                compactToFolded.append(index)
            }
            index = folded.index(after: index)
        }
        let strictCompact = strict.filter { $0.isLetter || $0.isNumber }
        return FoldedName(
            folded: folded,
            compact: compact,
            strictCompact: strictCompact,
            compactToFolded: compactToFolded
        )
    }

    private static func tier(queryKey: String, strictQueryKey: String, name: String) -> Tier {
        let folded = foldedName(name)
        guard !folded.compact.isEmpty else { return .none }
        if folded.strictCompact == strictQueryKey { return .exact }
        // A diacritic-only variant (Kón vs KON) is a literal but not exact hit.
        if folded.compact == queryKey { return .contains }
        guard folded.compact.hasPrefix(queryKey) else {
            return folded.compact.contains(queryKey) ? .contains : .none
        }
        // CJK titles conventionally use substring prefixes ("轻音" -> "轻音少女");
        // Latin titles require a word boundary so "kong"/"konec" do not rank as
        // strongly as the punctuation-stripped alias "K-ON!".
        if containsCJK(queryKey) { return .prefix }
        guard queryKey.count <= folded.compactToFolded.count else { return .contains }
        let matchedEnd = folded.compactToFolded[queryKey.count - 1]
        var cursor = folded.folded.index(after: matchedEnd)
        if cursor == folded.folded.endIndex { return .prefix }
        var sawWhitespace = false
        while cursor < folded.folded.endIndex {
            let character = folded.folded[cursor]
            if character.isWhitespace {
                sawWhitespace = true
            } else if character.isLetter || character.isNumber {
                // "K-ON! 剧场版" is a token boundary, but "Kon`yakuhaki"
                // and "Kong" continue the same word.
                return sawWhitespace ? .prefix : .contains
            }
            cursor = folded.folded.index(after: cursor)
        }
        return .prefix
    }

    private static func containsCJK(_ value: String) -> Bool {
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
                 0xF900...0xFAFF, 0xAC00...0xD7AF:
                return true
            default:
                continue
            }
        }
        return false
    }

    // MARK: - Stable ordering

    private static func matchSortsBefore(_ lhs: Match, _ rhs: Match) -> Bool {
        if lhs.tier != rhs.tier { return lhs.tier > rhs.tier }
        return subjectSortsBefore(lhs.subject, rhs.subject)
    }

    private static func candidateSortsBefore(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.tier != rhs.tier { return lhs.tier > rhs.tier }
        if lhs.tier != .none {
            let left = subjectSortsBefore(lhs.subject, rhs.subject)
            let right = subjectSortsBefore(rhs.subject, lhs.subject)
            if left != right { return left }
        }
        return lhs.sequence < rhs.sequence
    }

    /// Exact/prefix results put the main TV entry first, then other TV seasons,
    /// then films/OVAs. Upstream fuzzy results never enter this comparison.
    private static func subjectSortsBefore(_ lhs: Subject, _ rhs: Subject) -> Bool {
        let leftTV = isTV(lhs)
        let rightTV = isTV(rhs)
        if leftTV != rightTV { return leftTV }

        let leftMain = lhs.seasonBadge == nil
        let rightMain = rhs.seasonBadge == nil
        if leftMain != rightMain { return leftMain }

        let leftRating = lhs.rating ?? -1
        let rightRating = rhs.rating ?? -1
        if leftRating != rightRating { return leftRating > rightRating }

        let leftYear = lhs.year > 0 ? lhs.year : Int.max
        let rightYear = rhs.year > 0 ? rhs.year : Int.max
        if leftYear != rightYear { return leftYear < rightYear }

        let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
        return lhs.id < rhs.id
    }

    private static func isTV(_ subject: Subject) -> Bool {
        subject.season.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("TV") == .orderedSame
    }

    private static func rich(_ subject: Subject) -> Int {
        (subject.aliases?.count ?? 0) * 2 + (subject.rating == nil ? 0 : 1)
    }
}
