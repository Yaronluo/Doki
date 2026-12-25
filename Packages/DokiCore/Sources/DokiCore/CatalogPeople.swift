import Foundation

public struct CatalogPersonInfoBox: Decodable, Sendable, Hashable {
    public struct Pair: Decodable, Sendable, Hashable {
        public let key: String?
        public let value: String

        public init(key: String? = nil, value: String) {
            self.key = key
            self.value = value
        }

        private enum CodingKeys: String, CodingKey {
            case k, v
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.key = try container.decodeIfPresent(String.self, forKey: .k)
            self.value = try container.decode(String.self, forKey: .v)
        }
    }

    public enum Value: Decodable, Sendable, Hashable {
        case string(String)
        case pairs([Pair])

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .string(text)
                return
            }
            if var array = try? decoder.unkeyedContainer() {
                var parsed: [Pair] = []
                while !array.isAtEnd {
                    let entry = try array.superDecoder()
                    if let text = try? entry.singleValueContainer().decode(String.self) {
                        parsed.append(Pair(value: text))
                    } else if let pair = try? Pair(from: entry) {
                        parsed.append(pair)
                    }
                }
                self = .pairs(parsed)
                return
            }
            self = .pairs([])
        }

        public var firstString: String? {
            switch self {
            case .string(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            case .pairs(let pairs):
                return pairs.map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
            }
        }

        public var pairs: [Pair] {
            switch self {
            case .string(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? [] : [Pair(value: trimmed)]
            case .pairs(let pairs):
                return pairs
            }
        }
    }

    public let key: String
    public let value: Value

    public init(key: String, value: Value) {
        self.key = key
        self.value = value
    }
}

public struct CatalogPersonStat: Decodable, Sendable, Hashable {
    public let collects: Int?
    public let comments: Int?

    public init(collects: Int? = nil, comments: Int? = nil) {
        self.collects = collects
        self.comments = comments
    }
}

public struct CatalogPersonDetail: Decodable, Sendable {
    public let id: Int
    public let name: String
    public let summary: String
    public let images: CatalogCredit.Images?
    /// Bangumi person type: 1 = individual, 2 = company/organization, 3 = group.
    public let type: Int?
    public let career: [String]?
    public let infobox: [CatalogPersonInfoBox]?
    public let stat: CatalogPersonStat?

    public init(
        id: Int,
        name: String,
        summary: String,
        images: CatalogCredit.Images? = nil,
        type: Int? = nil,
        career: [String]? = nil,
        infobox: [CatalogPersonInfoBox]? = nil,
        stat: CatalogPersonStat? = nil
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.images = images
        self.type = type
        self.career = career
        self.infobox = infobox
        self.stat = stat
    }
}

// MARK: - Person Display Facts

public struct CatalogPersonDisplayFact: Identifiable, Hashable, Sendable {
    public let label: String
    public let value: String

    public var id: String { label }

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

public extension CatalogPersonDetail {
    /// Latin-script alias candidates taken from Bangumi's infobox, ordered
    /// English first. TMDB's company search only matches the company's own
    /// (usually English) name, so a studio whose Bangumi name is CJK — 東宝,
    /// 電通, 小学館集英社プロダクション — needs these aliases to find its
    /// `logo_path`. Keys are advisory: Bangumi sometimes swaps 英文名/日文名, so
    /// every alias-ish value is offered and the caller's name matching decides.
    var latinCompanyAliases: [String] {
        let aliasKeys = ["英文名", "英文简写", "罗马字", "昵称", "别名", "第二中文名", "日文名"]
        var result: [String] = []
        var seen = Set<String>()
        for box in infobox ?? [] where aliasKeys.contains(box.key) {
            for pair in box.value.pairs {
                let cleaned = BangumiBBCodeCleaner.clean(pair.value)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty, cleaned.count <= 64,
                      cleaned.unicodeScalars.contains(where: {
                          $0.isASCII && CharacterSet.letters.contains($0)
                      }) else { continue }
                let lowered = cleaned.lowercased()
                guard seen.insert(lowered).inserted else { continue }
                result.append(cleaned)
            }
        }
        return result
    }

    /// Short, human-readable facts from Bangumi's infobox. Reference links,
    /// aliases and image boxes are intentionally skipped; every value has
    /// BBCode removed and is collapsed to a single line.
    var displayFacts: [CatalogPersonDisplayFact] {
        let boxes = infobox ?? []
        let preferredLabels = ["生日", "出身", "所属", "职业", "血型", "星座", "身高", "学校", "性别"]
        var facts: [CatalogPersonDisplayFact] = []
        var seen = Set<String>()

        func append(_ box: CatalogPersonInfoBox) {
            guard let label = Self.displayFactLabel(for: box.key), !seen.contains(label) else { return }
            let raw = box.value.pairs
                .map(\.value)
                .joined(separator: " / ")
            let cleaned = BangumiBBCodeCleaner.clean(raw)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, cleaned.count <= 120 else { return }
            let lowercased = cleaned.lowercased()
            if lowercased.hasPrefix("http://") || lowercased.hasPrefix("https://") || lowercased.hasPrefix("www.") {
                return
            }
            seen.insert(label)
            facts.append(CatalogPersonDisplayFact(label: label, value: cleaned))
        }

        for label in preferredLabels {
            if let box = boxes.first(where: { Self.displayFactLabel(for: $0.key) == label }) {
                append(box)
            }
        }
        for box in boxes {
            append(box)
        }
        return Array(facts.prefix(6))
    }

    /// Localized Chinese career tags for display in profile headers and bio sheets.
    /// Maps Bangumi's raw English career keys (`director`, `seiyu`, `mangaka`, …)
    /// into crisp Chinese labels while preserving already-localized values.
    var localizedCareers: [String] {
        guard let career else { return [] }
        var result: [String] = []
        var seen = Set<String>()
        for raw in career {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let mapped = Self.localizedCareerLabel(for: trimmed)
            if seen.insert(mapped).inserted {
                result.append(mapped)
            }
        }
        return result
    }

    private static func localizedCareerLabel(for raw: String) -> String {
        switch raw.lowercased() {
        case "director": return "导演"
        case "producer": return "制片人"
        case "seiyu", "voice actor", "voice_actor": return "声优"
        case "mangaka": return "漫画家"
        case "artist", "musician": return "音乐人"
        case "writer", "screenwriter": return "编剧"
        case "illustrator": return "插画师"
        case "actor": return "演员"
        case "animator": return "原画师"
        default: return raw
        }
    }

    private static func displayFactLabel(for rawKey: String) -> String? {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        let lowercased = key.lowercased()
        let skipped: Set<String> = [
            "姓名", "简体中文名", "中文名", "别名", "別名", "罗马字", "罗马音",
            "引用来源", "官方网站", "官网", "链接", "hp", "website", "主页",
            "twitter", "x", "youtube", "维基", "wikipedia", "英文名",
            "日文名", "假名", "平假名", "片假名"
        ]
        if skipped.contains(key) || skipped.contains(lowercased) { return nil }
        if key.contains("来源") || key.contains("链接") || key.contains("官网") { return nil }
        if key.contains("生日") || key.contains("出生日期") || key.contains("出生年月") { return "生日" }
        if key.contains("出生地") || key.contains("出身") { return "出身" }
        if key.contains("所属") || key.contains("事务所") { return "所属" }
        if key.contains("职业") || lowercased == "career" { return "职业" }
        if key.contains("血型") { return "血型" }
        if key.contains("星座") { return "星座" }
        if key.contains("身高") { return "身高" }
        if key.contains("体重") { return "体重" }
        if key.contains("学校") { return "学校" }
        if key.contains("性别") { return "性别" }
        return key
    }
}

public struct CatalogPersonWork: Decodable, Sendable {
    public let id: Int
    public let type: Int
    public let name: String
    public let name_cn: String?
    public let image: String?
    public let staff: String?
    public init(id: Int, type: Int, name: String, name_cn: String? = nil, image: String? = nil, staff: String? = nil) {
        self.id = id
        self.type = type
        self.name = name
        self.name_cn = name_cn
        self.image = image
        self.staff = staff
    }
    public var catalogSubject: CatalogSubject {
        CatalogSubject(id: id, type: type, name: name, name_cn: name_cn, summary: nil, date: nil, air_date: nil,
            platform: nil, eps: nil, total_episodes: nil,
            images: .init(large: image, common: nil, medium: nil), rating: nil, collection: nil, tags: nil, nsfw: nil)
    }
}

/// One row from Bangumi `GET /v0/persons/{id}/characters`.
///
/// Each row links a character credited to this person to the subject that
/// character belongs to. `staff` carries the character's relation to the
/// subject (e.g. 主角/配角/客串); subject covers, dates, and ratings are not
/// included here and are enriched separately via `/v0/subjects/{id}`.
public struct CatalogPersonCharacter: Decodable, Sendable, Hashable {
    public let id: Int
    public let name: String
    public let subjectID: Int?
    public let subjectType: Int?
    public let subjectName: String?
    public let subjectNameCN: String?
    public let characterRole: String?

    private enum CodingKeys: String, CodingKey {
        case id, name
        case subjectID = "subject_id"
        case subjectType = "subject_type"
        case subjectName = "subject_name"
        case subjectNameCN = "subject_name_cn"
        case characterRole = "staff"
    }

    public init(
        id: Int,
        name: String,
        subjectID: Int? = nil,
        subjectType: Int? = nil,
        subjectName: String? = nil,
        subjectNameCN: String? = nil,
        characterRole: String? = nil
    ) {
        self.id = id
        self.name = name
        self.subjectID = subjectID
        self.subjectType = subjectType
        self.subjectName = subjectName
        self.subjectNameCN = subjectNameCN
        self.characterRole = characterRole
    }
}

// MARK: - Credit Role Normalization & Air Date Parsing

public struct CreditAirDateParts: Hashable, Sendable {
    public let year: Int?
    public let month: Int?
    public let day: Int?

    public init(year: Int?, month: Int? = nil, day: Int? = nil) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Monotonic integer for chronological descending sort (`YYYYMMDD`, `0` when unknown).
    public var sortKey: Int {
        guard let year, year > 0 else { return 0 }
        return year * 10000 + (month ?? 0) * 100 + (day ?? 0)
    }

    public var yearLabel: String {
        guard let year, year > 0 else { return "待定" }
        return String(year)
    }

    public var monthLabel: String? {
        guard let month, (1...12).contains(month) else { return nil }
        return "\(month)月"
    }

    public static func parse(airDate: String?, fallbackYear: Int) -> CreditAirDateParts {
        if let airDate {
            let trimmed = airDate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let parts = trimmed.split(whereSeparator: { $0 == "-" || $0 == "/" || $0 == "." })
                if let first = parts.first, let y = Int(first), y >= 1900 && y <= 2100 {
                    let m = parts.count > 1 ? Int(parts[1]).flatMap { (1...12).contains($0) ? $0 : nil } : nil
                    let d = parts.count > 2 ? Int(parts[2]).flatMap { (1...31).contains($0) ? $0 : nil } : nil
                    return CreditAirDateParts(year: y, month: m, day: d)
                }
            }
        }
        if fallbackYear >= 1900 && fallbackYear <= 2100 {
            return CreditAirDateParts(year: fallbackYear, month: nil, day: nil)
        }
        return CreditAirDateParts(year: nil, month: nil, day: nil)
    }
}

public enum CreditStaffRoleHelper {
    /// Priority weight for ordering a creator's credits on a single anime (lower = more prominent).
    public static func priority(for rawRole: String) -> Int {
        let role = rawRole.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !role.isEmpty else { return 99 }
        if role == "导演" || role == "监督" || role == "总导演" || role == "总监督" { return 0 }
        if role.contains("导演") || role.contains("监督") && !role.contains("作画") && !role.contains("摄影") && !role.contains("音响") && !role.contains("美术") { return 1 }
        if role == "原作" || role == "原案" || role == "主角" { return 2 }
        if role == "脚本" || role == "系列构成" || role == "编剧" || role == "配角" { return 3 }
        if role == "分镜" || role == "演出" || role.contains("配音") || role.contains("声优") { return 4 }
        if role.contains("角色设计") || role.contains("人物设定") || role.contains("总作画监督") { return 5 }
        if role == "音乐" || role.contains("主题歌") || role.contains("作曲") || role.contains("作词") { return 6 }
        if role.contains("作画") || role.contains("原画") || role.contains("美术") { return 7 }
        if role == "动画制作" || role == "制作" || role == "出品" { return 8 }
        if role == "客串" { return 9 }
        return 12
    }

    /// Deduplicates and sorts raw Bangumi staff labels for a single work.
    public static func prioritizedRoles(_ rawRoles: [String]) -> [String] {
        var unique: [String] = []
        var seen = Set<String>()
        for raw in rawRoles {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            unique.append(trimmed)
        }
        return unique.enumerated()
            .sorted { lhs, rhs in
                let lp = priority(for: lhs.element)
                let rp = priority(for: rhs.element)
                if lp != rp { return lp < rp }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// Coarser display bucket used by role filter menus so variants like
    /// `导演 / 总导演 / 副导演` or `角色设计 / 总作画监督` group cleanly.
    public static func filterBucket(for rawRole: String) -> String {
        let role = rawRole.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !role.isEmpty else { return "其他" }
        if role == "主角" { return "主角" }
        if role == "配角" { return "配角" }
        if role == "客串" { return "客串" }
        if role.contains("音响") || role == "音乐" || role.contains("主题歌") || role.contains("作曲") || role.contains("作词") || role.contains("演唱") {
            return "音乐 · 音响"
        }
        if role.contains("角色设计") || role.contains("人物设定") || role.contains("作画") || role.contains("原画") || role.contains("美术") {
            return "作画 · 美术"
        }
        if role.contains("导演") || role.contains("监督") {
            return "导演"
        }
        if role.contains("原作") || role.contains("原案") {
            return "原作"
        }
        if role.contains("脚本") || role.contains("系列构成") || role.contains("编剧") {
            return "脚本"
        }
        if role.contains("分镜") || role.contains("演出") {
            return "分镜 · 演出"
        }
        if role.contains("制作") || role.contains("企划") || role.contains("制片") {
            return "制片 · 企划"
        }
        return role
    }
}

extension CatalogClient {
    public func personDetail(_ id: Int, character: Bool, force: Bool = false) async throws -> CatalogPersonDetail {
        let kind = character ? "characters" : "persons"
        return try await request(CatalogPersonDetail.self, direct: "/v0/\(kind)/\(id)", proxy: "v1/\(kind)/\(id)", force: force)
    }
    public func personWorks(_ id: Int, character: Bool, force: Bool = false) async throws -> [CatalogPersonWork] {
        let kind = character ? "characters" : "persons"
        return try await request([CatalogPersonWork].self, direct: "/v0/\(kind)/\(id)/subjects", proxy: "v1/\(kind)/\(id)/subjects", force: force)
    }
    /// Character relations for a person. Bangumi's `/v0/persons/{id}/subjects`
    /// only returns staff credits (e.g. 主题歌演出/导演) and omits voice-acting
    /// roles, which live on character links.
    public func personCharacters(_ id: Int, force: Bool = false) async throws -> [CatalogPersonCharacter] {
        try await request([CatalogPersonCharacter].self, direct: "/v0/persons/\(id)/characters", proxy: "v1/persons/\(id)/characters", force: force)
    }
    public func characterActors(_ id: Int, force: Bool = false) async throws -> [CatalogCharacterCast] {
        try await request([CatalogCharacterCast].self, direct: "/v0/characters/\(id)/persons", proxy: "v1/characters/\(id)/persons", force: force)
    }
}
