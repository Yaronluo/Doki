import Foundation

// MARK: - Search Scope

public enum SearchScope: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case all
    case subjects
    case studios
    case voiceActors
    case staff
    case characters

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "全部"
        case .subjects: "番剧"
        case .studios: "厂牌"
        case .voiceActors: "声优"
        case .staff: "制作人员"
        case .characters: "角色"
        }
    }

    public var compactTitle: String {
        switch self {
        case .all: "全部"
        case .subjects: "番剧"
        case .studios: "厂牌"
        case .voiceActors: "声优"
        case .staff: "制作"
        case .characters: "角色"
        }
    }

    public var systemImage: String {
        switch self {
        case .all: "sparkles"
        case .subjects: "tv"
        case .studios: "building.2"
        case .voiceActors: "mic"
        case .staff: "person.2"
        case .characters: "person.crop.square"
        }
    }

    public var unitLabel: String {
        switch self {
        case .all: "条"
        case .subjects: "部"
        case .studios: "家"
        case .voiceActors, .staff, .characters: "位"
        }
    }

    public var emptyTitle: String {
        switch self {
        case .all: "没有找到相关结果"
        case .subjects: "没有找到相关番剧"
        case .studios: "没有找到相关厂牌"
        case .voiceActors: "没有找到相关声优"
        case .staff: "没有找到相关制作人员"
        case .characters: "没有找到相关角色"
        }
    }

    public var emptyDescription: String {
        switch self {
        case .all: "试试中文名、日文原名或英文简称，或切换上方分类范围。"
        case .subjects: "换个关键词试试，或前往番剧库按题材与年份筛选。"
        case .studios: "试试厂牌中英文名或常见简称（如「京都动画」「京阿尼」「MAPPA」）。"
        case .voiceActors: "试试声优中文名或日文原名（如「花泽香菜」「神谷浩史」）。"
        case .staff: "试试监督、编剧、作曲或原作者姓名（如「新海诚」「泽野弘之」）。"
        case .characters: "试试角色中文名、日文原名或英文名（如「芙莉莲」「平泽唯」）。"
        }
    }

    public static let searchPrompt = "搜索番剧、声优、制作人员、厂牌或角色"
    public static let aiSearchPrompt = "AI 聚合搜索已开启 · 外号、中文名、描述"

    public var includesSubjects: Bool {
        self == .all || self == .subjects
    }

    public var includesEntities: Bool {
        self != .subjects
    }

    /// Bangumi `/v0/search/persons` career filter for this scope, if applicable.
    public var personSearchCareers: [String]? {
        switch self {
        case .voiceActors:
            return ["seiyu"]
        case .staff:
            return ["director", "producer", "writer", "artist", "mangaka", "illustrator", "actor", "animator"]
        case .all, .studios, .subjects, .characters:
            return nil
        }
    }
}

// MARK: - Bangumi Search Wire Models

public struct CatalogPersonSearchItem: Decodable, Sendable {
    public let id: Int
    public let name: String
    public let name_cn: String?
    /// Bangumi person type: 1 = individual, 2 = company/organization, 3 = group.
    public let type: Int?
    public let career: [String]?
    public let short_summary: String?
    public let summary: String?
    public let images: CatalogCredit.Images?
    public let infobox: [CatalogPersonInfoBox]?
    public let stat: CatalogPersonStat?

    private enum CodingKeys: String, CodingKey {
        case id, name, name_cn, type, career, short_summary, summary, images, infobox, stat
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(Int.self, forKey: .id)
        self.name = (try? container.decode(String.self, forKey: .name)) ?? ""
        self.name_cn = try? container.decodeIfPresent(String.self, forKey: .name_cn)
        self.type = try? container.decodeIfPresent(Int.self, forKey: .type)
        self.career = try? container.decodeIfPresent([String].self, forKey: .career)
        self.short_summary = try? container.decodeIfPresent(String.self, forKey: .short_summary)
        self.summary = try? container.decodeIfPresent(String.self, forKey: .summary)
        self.images = try? container.decodeIfPresent(CatalogCredit.Images.self, forKey: .images)
        self.infobox = try? container.decodeIfPresent([CatalogPersonInfoBox].self, forKey: .infobox)
        self.stat = try? container.decodeIfPresent(CatalogPersonStat.self, forKey: .stat)
    }

    public init(
        id: Int,
        name: String,
        name_cn: String? = nil,
        type: Int? = nil,
        career: [String]? = nil,
        short_summary: String? = nil,
        summary: String? = nil,
        images: CatalogCredit.Images? = nil,
        infobox: [CatalogPersonInfoBox]? = nil,
        stat: CatalogPersonStat? = nil
    ) {
        self.id = id
        self.name = name
        self.name_cn = name_cn
        self.type = type
        self.career = career
        self.short_summary = short_summary
        self.summary = summary
        self.images = images
        self.infobox = infobox
        self.stat = stat
    }

    public var resolvedChineseName: String? {
        if let cn = name_cn?.trimmingCharacters(in: .whitespacesAndNewlines), !cn.isEmpty {
            return cn
        }
        for key in ["简体中文名", "中文名"] {
            if let val = infobox?.first(where: { $0.key == key })?.value.firstString, !val.isEmpty {
                return val
            }
        }
        return nil
    }
}

public struct CatalogPersonSearchPage: Decodable, Sendable {
    public let total: Int
    public let limit: Int?
    public let offset: Int?
    public let data: [CatalogPersonSearchItem]

    private enum CodingKeys: String, CodingKey {
        case total, limit, offset, data
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var parsed: [CatalogPersonSearchItem] = []
        if var array = try? container.nestedUnkeyedContainer(forKey: .data) {
            while !array.isAtEnd {
                if let item = try? array.decode(CatalogPersonSearchItem.self) {
                    parsed.append(item)
                } else {
                    _ = try? array.decode(AnyDecodableSkip.self)
                }
            }
        }
        self.data = parsed
        self.total = (try? container.decodeIfPresent(Int.self, forKey: .total)) ?? parsed.count
        self.limit = try? container.decodeIfPresent(Int.self, forKey: .limit)
        self.offset = try? container.decodeIfPresent(Int.self, forKey: .offset)
    }

    public init(total: Int, limit: Int? = nil, offset: Int? = nil, data: [CatalogPersonSearchItem]) {
        self.total = total
        self.limit = limit
        self.offset = offset
        self.data = data
    }
}

public struct CatalogCharacterSearchItem: Decodable, Sendable {
    public let id: Int
    public let name: String
    public let name_cn: String?
    /// Bangumi character type: 1 = character, 2 = mecha, 3 = ship, 4 = organization.
    public let type: Int?
    public let summary: String?
    public let images: CatalogCredit.Images?
    public let infobox: [CatalogPersonInfoBox]?
    public let stat: CatalogPersonStat?

    private enum CodingKeys: String, CodingKey {
        case id, name, name_cn, type, summary, images, infobox, stat
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(Int.self, forKey: .id)
        self.name = (try? container.decode(String.self, forKey: .name)) ?? ""
        self.name_cn = try? container.decodeIfPresent(String.self, forKey: .name_cn)
        self.type = try? container.decodeIfPresent(Int.self, forKey: .type)
        self.summary = try? container.decodeIfPresent(String.self, forKey: .summary)
        self.images = try? container.decodeIfPresent(CatalogCredit.Images.self, forKey: .images)
        self.infobox = try? container.decodeIfPresent([CatalogPersonInfoBox].self, forKey: .infobox)
        self.stat = try? container.decodeIfPresent(CatalogPersonStat.self, forKey: .stat)
    }

    public init(
        id: Int,
        name: String,
        name_cn: String? = nil,
        type: Int? = nil,
        summary: String? = nil,
        images: CatalogCredit.Images? = nil,
        infobox: [CatalogPersonInfoBox]? = nil,
        stat: CatalogPersonStat? = nil
    ) {
        self.id = id
        self.name = name
        self.name_cn = name_cn
        self.type = type
        self.summary = summary
        self.images = images
        self.infobox = infobox
        self.stat = stat
    }

    public var resolvedChineseName: String? {
        if let cn = name_cn?.trimmingCharacters(in: .whitespacesAndNewlines), !cn.isEmpty {
            return cn
        }
        for key in ["简体中文名", "中文名"] {
            if let val = infobox?.first(where: { $0.key == key })?.value.firstString, !val.isEmpty {
                return val
            }
        }
        return nil
    }
}

public struct CatalogCharacterSearchPage: Decodable, Sendable {
    public let total: Int
    public let limit: Int?
    public let offset: Int?
    public let data: [CatalogCharacterSearchItem]

    private enum CodingKeys: String, CodingKey {
        case total, limit, offset, data
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var parsed: [CatalogCharacterSearchItem] = []
        if var array = try? container.nestedUnkeyedContainer(forKey: .data) {
            while !array.isAtEnd {
                if let item = try? array.decode(CatalogCharacterSearchItem.self) {
                    parsed.append(item)
                } else {
                    _ = try? array.decode(AnyDecodableSkip.self)
                }
            }
        }
        self.data = parsed
        self.total = (try? container.decodeIfPresent(Int.self, forKey: .total)) ?? parsed.count
        self.limit = try? container.decodeIfPresent(Int.self, forKey: .limit)
        self.offset = try? container.decodeIfPresent(Int.self, forKey: .offset)
    }

    public init(total: Int, limit: Int? = nil, offset: Int? = nil, data: [CatalogCharacterSearchItem]) {
        self.total = total
        self.limit = limit
        self.offset = offset
        self.data = data
    }
}

private struct AnyDecodableSkip: Decodable {}

// MARK: - Unified Entity Result

public struct SearchEntityResult: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable {
        case studio
        case voiceActor
        case staff
        case character

        public var badgeTitle: String {
            switch self {
            case .studio: "厂牌"
            case .voiceActor: "声优"
            case .staff: "制作人员"
            case .character: "角色"
            }
        }

        public var systemImage: String {
            switch self {
            case .studio: "building.2"
            case .voiceActor: "mic"
            case .staff: "person.2"
            case .character: "person.crop.square"
            }
        }

        public var defaultAccentHex: String {
            switch self {
            case .studio: "3B82F6"
            case .voiceActor: "EC4899"
            case .staff: "8B5CF6"
            case .character: "10B981"
            }
        }
    }

    public let id: String
    public let kind: Kind
    public let bangumiID: Int
    public let curatedStudioID: String?
    public let displayName: String
    public let originalName: String?
    public let subtitle: String
    public let careers: [String]
    public let summary: String
    public let imageURL: URL?
    public let accentHex: String
    public let collects: Int
    /// 3 = exact match, 2 = prefix match, 1 = contains/alias match, 0 = upstream match
    public let matchStrength: Int
    public let isCurated: Bool

    public init(
        id: String,
        kind: Kind,
        bangumiID: Int,
        curatedStudioID: String? = nil,
        displayName: String,
        originalName: String? = nil,
        subtitle: String,
        careers: [String] = [],
        summary: String = "",
        imageURL: URL? = nil,
        accentHex: String? = nil,
        collects: Int = 0,
        matchStrength: Int = 0,
        isCurated: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.bangumiID = bangumiID
        self.curatedStudioID = curatedStudioID
        self.displayName = displayName
        self.originalName = originalName
        self.subtitle = subtitle
        self.careers = careers
        self.summary = summary
        self.imageURL = imageURL
        self.accentHex = accentHex ?? kind.defaultAccentHex
        self.collects = collects
        self.matchStrength = matchStrength
        self.isCurated = isCurated
    }

    /// Concise 1–2 character monogram for avatarless person fallback badges.
    public var monogram: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        if !first.isASCII {
            return String(first)
        }
        let words = trimmed.split(whereSeparator: { $0.isWhitespace || $0 == "·" || $0 == "-" })
        if words.count >= 2, let a = words[0].first, let b = words[1].first {
            return String([a, b]).uppercased()
        }
        return String(trimmed.prefix(2)).uppercased()
    }

    public var isStudio: Bool { kind == .studio }
    public var isCharacter: Bool { kind == .character }

    public var kindBadge: String { kind.badgeTitle }

    public var hasDistinctOriginalName: Bool {
        guard let originalName else { return false }
        let trimmed = originalName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.caseInsensitiveCompare(displayName) != .orderedSame
    }

    public func matches(scope: SearchScope) -> Bool {
        switch scope {
        case .all:
            return true
        case .subjects:
            return false
        case .studios:
            return kind == .studio
        case .voiceActors:
            if kind == .studio || kind == .character { return false }
            return kind == .voiceActor || careers.contains { $0.lowercased() == "seiyu" }
        case .staff:
            if kind == .studio || kind == .character { return false }
            if kind == .staff { return true }
            return careers.contains {
                let c = $0.lowercased()
                return !c.isEmpty && c != "seiyu"
            }
        case .characters:
            return kind == .character
        }
    }
}

// MARK: - Entity Search Matcher & Normalizer

public enum EntitySearchMatcher {
    private static let staffCareerKeys: Set<String> = [
        "director", "producer", "writer", "screenwriter", "artist",
        "musician", "mangaka", "illustrator", "actor", "animator"
    ]

    public static func localizeCareer(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "director": "导演"
        case "producer": "制片人"
        case "seiyu", "voice actor", "voice_actor": "声优"
        case "mangaka": "漫画家"
        case "artist", "musician": "音乐人"
        case "writer", "screenwriter": "编剧"
        case "illustrator": "插画师"
        case "actor": "演员"
        case "animator": "原画师"
        default: raw
        }
    }

    /// 0ms local matches against curated studios (including nicknames like 京阿尼/飞碟社)
    /// and featured creators.
    public static func localCuratedMatches(
        for query: String,
        scope: SearchScope = .all,
        limit: Int = 12
    ) -> [SearchEntityResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, scope.includesEntities, limit > 0 else { return [] }

        var results: [SearchEntityResult] = []

        if scope == .all || scope == .studios {
            for hit in DiscoveryCuration.matchingStudios(for: trimmed, limit: limit) {
                let studio = hit.studio
                let original = studio.englishName.caseInsensitiveCompare(studio.name) == .orderedSame
                    ? nil : studio.englishName
                results.append(
                    SearchEntityResult(
                        id: "person-\(studio.bangumiPersonID > 0 ? String(studio.bangumiPersonID) : studio.id)",
                        kind: .studio,
                        bangumiID: studio.bangumiPersonID,
                        curatedStudioID: studio.id,
                        displayName: studio.name,
                        originalName: original,
                        subtitle: "动画厂牌 · \(studio.tagline)",
                        careers: ["producer"],
                        summary: studio.tagline,
                        imageURL: CuratedStudioLogo.url(for: studio.id),
                        accentHex: studio.accentHex,
                        collects: 0,
                        matchStrength: hit.strength,
                        isCurated: true
                    )
                )
            }
        }

        if scope == .all || scope == .voiceActors || scope == .staff {
            let needle = folded(trimmed)
            for creator in DiscoveryCuration.searchSpotlightCreators {
                let nameFolded = folded(creator.name)
                let strength: Int
                if nameFolded == needle {
                    strength = 3
                } else if nameFolded.hasPrefix(needle) {
                    strength = 2
                } else if nameFolded.contains(needle) || folded(creator.signature).contains(needle) {
                    strength = 1
                } else {
                    continue
                }
                let isSeiyu = creator.role.contains("声优")
                let kind: SearchEntityResult.Kind = isSeiyu ? .voiceActor : .staff
                let careers = isSeiyu ? ["seiyu"] : [inferredCareerKey(forRole: creator.role)]
                let entity = SearchEntityResult(
                    id: "person-\(creator.personID)",
                    kind: kind,
                    bangumiID: creator.personID,
                    curatedStudioID: nil,
                    displayName: creator.name,
                    originalName: nil,
                    subtitle: "\(creator.role) · \(creator.signature)",
                    careers: careers,
                    summary: creator.signature,
                    imageURL: creator.defaultAvatarURL.flatMap(CatalogCredit.approvedCreditImage),
                    accentHex: kind.defaultAccentHex,
                    collects: 0,
                    matchStrength: strength,
                    isCurated: true
                )
                if entity.matches(scope: scope) {
                    results.append(entity)
                }
            }
        }

        return Array(sort(results).prefix(limit))
    }

    public static func makeResult(
        from item: CatalogPersonSearchItem,
        query: String,
        resolveImage: (String?) -> URL? = { CatalogCredit.approvedCreditImage($0) }
    ) -> SearchEntityResult {
        let curatedStudio = DiscoveryCuration.studio(personID: item.id)
            ?? DiscoveryCuration.studio(matchingName: item.name)
            ?? item.resolvedChineseName.flatMap { DiscoveryCuration.studio(matchingName: $0) }
        let curatedCreator = DiscoveryCuration.searchSpotlightCreators.first { $0.personID == item.id }

        let rawCareers = (item.career ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }

        let isStudio = curatedStudio != nil || item.type == 2
        let isVoiceActor = !isStudio && (rawCareers.contains("seiyu") || (curatedCreator?.role.contains("声优") == true))
        let kind: SearchEntityResult.Kind = isStudio ? .studio : (isVoiceActor ? .voiceActor : .staff)

        let displayName = curatedStudio?.name
            ?? curatedCreator?.name
            ?? item.resolvedChineseName
            ?? item.name

        let originalName: String? = {
            if item.name.caseInsensitiveCompare(displayName) != .orderedSame {
                return item.name
            }
            if let eng = curatedStudio?.englishName, eng.caseInsensitiveCompare(displayName) != .orderedSame {
                return eng
            }
            return nil
        }()

        let localizedRoles = rawCareers.map(localizeCareer)
        let uniqueRoles = uniquePreservingOrder(localizedRoles)
        let subtitle: String
        if let curatedStudio {
            subtitle = "动画厂牌 · \(curatedStudio.tagline)"
        } else if isStudio {
            subtitle = "动画厂牌 / 制作公司"
        } else if !uniqueRoles.isEmpty {
            subtitle = uniqueRoles.prefix(3).joined(separator: " · ")
        } else if let curatedCreator {
            subtitle = "\(curatedCreator.role) · \(curatedCreator.signature)"
        } else if item.type == 3 {
            subtitle = "音乐团体 / 组合"
        } else {
            subtitle = "制作人员"
        }

        let rawSummary = item.short_summary ?? item.summary ?? curatedStudio?.tagline ?? curatedCreator?.signature ?? ""
        let cleanedSummary = BangumiBBCodeCleaner.excerpt(from: BangumiBBCodeCleaner.clean(rawSummary), maxLength: 120)

        let remoteImg = [item.images?.large, item.images?.medium, item.images?.small]
            .compactMap(resolveImage)
            .first
        let imageURL = curatedStudio.flatMap { CuratedStudioLogo.url(for: $0.id) }
            ?? remoteImg
            ?? curatedCreator?.defaultAvatarURL.flatMap(resolveImage)

        let strength = computeMatchStrength(
            query: query,
            candidates: [displayName, originalName, item.name, item.resolvedChineseName, curatedStudio?.bangumiTag]
                .compactMap { $0 }
                + (curatedStudio.map { DiscoveryCuration.studioAliases(for: $0.id) } ?? [])
        )

        return SearchEntityResult(
            id: "person-\(item.id)",
            kind: kind,
            bangumiID: item.id,
            curatedStudioID: curatedStudio?.id,
            displayName: displayName,
            originalName: originalName,
            subtitle: subtitle,
            careers: rawCareers,
            summary: cleanedSummary,
            imageURL: imageURL,
            accentHex: curatedStudio?.accentHex ?? kind.defaultAccentHex,
            collects: item.stat?.collects ?? 0,
            matchStrength: strength,
            isCurated: curatedStudio != nil || curatedCreator != nil
        )
    }

    public static func makeResult(
        from item: CatalogCharacterSearchItem,
        query: String,
        resolveImage: (String?) -> URL? = { CatalogCredit.approvedCreditImage($0) }
    ) -> SearchEntityResult {
        let displayName = item.resolvedChineseName ?? item.name
        let originalName: String? = item.name.caseInsensitiveCompare(displayName) == .orderedSame ? nil : item.name
        let roleLabel: String = switch item.type {
        case 2: "机体 / 载具"
        case 3: "舰船"
        case 4: "组织"
        default: "动画角色"
        }
        let cleanedSummary = BangumiBBCodeCleaner.excerpt(
            from: BangumiBBCodeCleaner.clean(item.summary ?? ""),
            maxLength: 120
        )
        let imageURL = [item.images?.large, item.images?.medium, item.images?.small]
            .compactMap(resolveImage)
            .first
        let strength = computeMatchStrength(
            query: query,
            candidates: [displayName, originalName, item.name].compactMap { $0 }
        )

        return SearchEntityResult(
            id: "character-\(item.id)",
            kind: .character,
            bangumiID: item.id,
            curatedStudioID: nil,
            displayName: displayName,
            originalName: originalName,
            subtitle: roleLabel,
            careers: [],
            summary: cleanedSummary,
            imageURL: imageURL,
            accentHex: SearchEntityResult.Kind.character.defaultAccentHex,
            collects: item.stat?.collects ?? 0,
            matchStrength: strength,
            isCurated: false
        )
    }

    /// Merges local curated results and remote results, deduplicating by ID while
    /// keeping richer image/summary/collects from remote when available.
    public static func merge(
        local: [SearchEntityResult],
        remote: [SearchEntityResult],
        scope: SearchScope
    ) -> [SearchEntityResult] {
        var byID: [String: SearchEntityResult] = [:]
        var orderedIDs: [String] = []

        func ingest(_ entry: SearchEntityResult) {
            guard entry.matches(scope: scope) else { return }
            if let existing = byID[entry.id] {
                let merged = SearchEntityResult(
                    id: existing.id,
                    kind: existing.isCurated ? existing.kind : entry.kind,
                    bangumiID: existing.bangumiID > 0 ? existing.bangumiID : entry.bangumiID,
                    curatedStudioID: existing.curatedStudioID ?? entry.curatedStudioID,
                    displayName: existing.isCurated ? existing.displayName : entry.displayName,
                    originalName: existing.originalName ?? entry.originalName,
                    subtitle: existing.isCurated ? existing.subtitle : (entry.subtitle.isEmpty ? existing.subtitle : entry.subtitle),
                    careers: uniquePreservingOrder(existing.careers + entry.careers),
                    summary: existing.summary.count >= entry.summary.count ? existing.summary : entry.summary,
                    imageURL: existing.imageURL ?? entry.imageURL,
                    accentHex: existing.isCurated ? existing.accentHex : entry.accentHex,
                    collects: max(existing.collects, entry.collects),
                    matchStrength: max(existing.matchStrength, entry.matchStrength),
                    isCurated: existing.isCurated || entry.isCurated
                )
                byID[entry.id] = merged
            } else {
                byID[entry.id] = entry
                orderedIDs.append(entry.id)
            }
        }

        for entry in local { ingest(entry) }
        for entry in remote { ingest(entry) }

        return sort(orderedIDs.compactMap { byID[$0] })
    }

    public static func sort(_ results: [SearchEntityResult]) -> [SearchEntityResult] {
        results.sorted { lhs, rhs in
            if lhs.matchStrength != rhs.matchStrength { return lhs.matchStrength > rhs.matchStrength }
            if lhs.isCurated != rhs.isCurated { return lhs.isCurated && !rhs.isCurated }
            if lhs.collects != rhs.collects { return lhs.collects > rhs.collects }
            return lhs.bangumiID < rhs.bangumiID
        }
    }

    /// True when the entity results contain an exact/prefix/curated hit strong enough
    /// to promote the entity spotlight rail above anime subjects in `.all` scope.
    public static func shouldPromoteEntities(
        entities: [SearchEntityResult],
        subjects: [Subject],
        query: String
    ) -> Bool {
        guard !entities.isEmpty else { return false }
        if subjects.isEmpty { return true }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let topEntity = entities[0]
        // Exact match on an anime title keeps subjects first unless the top entity
        // is also an exact match (e.g. a studio/character sharing the name) with strong signal.
        let topSubjectExact = subjects.prefix(3).contains { subject in
            SubjectSearch.tier(query: trimmed, name: subject.title) == .exact
                || SubjectSearch.tier(query: trimmed, name: subject.originalTitle) == .exact
        }
        if topEntity.matchStrength >= 3 {
            return true
        }
        if topEntity.isCurated && topEntity.matchStrength >= 2 && !topSubjectExact {
            return true
        }
        if topEntity.matchStrength >= 2 && topEntity.collects >= 200 && !topSubjectExact {
            return true
        }
        return false
    }

    /// Featured idle quick-jump entities (curated studios + top creators) with zero network calls,
    /// combining live seasonal/followed signals with daily strided rotation across the full curated
    /// pools (and optional manual `rotationSeed` for "换一批"), interleaved so both studios and
    /// voice actors / directors appear in the initial viewport.
    public static func featuredIdleEntities(
        studioLimit: Int = 6,
        creatorLimit: Int = 6,
        at date: Date = .now,
        rotationSeed: Int = 0,
        activeStudios: [SearchEntityResult] = [],
        activeCreators: [SearchEntityResult] = []
    ) -> [SearchEntityResult] {
        let dayIndex = DiscoveryPolicy.calendar.ordinality(of: .day, in: .era, for: date) ?? 0
        let studioOffset = positiveModulo(dayIndex * 3 + rotationSeed * max(1, studioLimit), max(1, DiscoveryCuration.studios.count))
        let creatorOffset = positiveModulo(dayIndex * 5 + rotationSeed * max(1, creatorLimit), max(1, DiscoveryCuration.searchSpotlightCreators.count))

        var studios: [SearchEntityResult] = []
        var seenStudioIDs = Set<String>()
        var seenStudioNames = Set<String>()

        func appendStudio(_ entity: SearchEntityResult) {
            guard studios.count < studioLimit else { return }
            let nameKey = folded(entity.displayName)
            guard seenStudioIDs.insert(entity.id).inserted,
                  seenStudioNames.insert(nameKey).inserted else { return }
            studios.append(entity)
        }

        // Prioritize up to 2–3 dynamic studios from current season / popular / followed anime
        // that have verified artwork (shifted by rotationSeed so "换一批" also rotates).
        let eligibleActiveStudios = activeStudios.filter { $0.imageURL != nil }
        if !eligibleActiveStudios.isEmpty {
            let activeQuota = min(max(1, studioLimit / 2), eligibleActiveStudios.count)
            let start = positiveModulo(dayIndex + rotationSeed * activeQuota, eligibleActiveStudios.count)
            for step in 0..<eligibleActiveStudios.count where studios.count < activeQuota {
                appendStudio(eligibleActiveStudios[(start + step) % eligibleActiveStudios.count])
            }
        }

        let curatedStudios = DiscoveryCuration.studios
        let studioStride = 3
        for step in 0..<curatedStudios.count where studios.count < studioLimit {
            let studio = curatedStudios[(studioOffset + step * studioStride) % curatedStudios.count]
            appendStudio(SearchEntityResult(
                id: "person-\(studio.bangumiPersonID)",
                kind: .studio,
                bangumiID: studio.bangumiPersonID,
                curatedStudioID: studio.id,
                displayName: studio.name,
                originalName: studio.englishName.caseInsensitiveCompare(studio.name) == .orderedSame ? nil : studio.englishName,
                subtitle: "动画厂牌",
                careers: ["producer"],
                summary: studio.tagline,
                imageURL: CuratedStudioLogo.url(for: studio.id),
                accentHex: studio.accentHex,
                collects: 0,
                matchStrength: 0,
                isCurated: true
            ))
        }
        // Fallback pass in case stride skipped items when pool size shares a factor with stride.
        for studio in curatedStudios where studios.count < studioLimit {
            appendStudio(SearchEntityResult(
                id: "person-\(studio.bangumiPersonID)",
                kind: .studio,
                bangumiID: studio.bangumiPersonID,
                curatedStudioID: studio.id,
                displayName: studio.name,
                originalName: studio.englishName.caseInsensitiveCompare(studio.name) == .orderedSame ? nil : studio.englishName,
                subtitle: "动画厂牌",
                careers: ["producer"],
                summary: studio.tagline,
                imageURL: CuratedStudioLogo.url(for: studio.id),
                accentHex: studio.accentHex,
                collects: 0,
                matchStrength: 0,
                isCurated: true
            ))
        }

        var creators: [SearchEntityResult] = []
        var seenCreatorIDs = Set<String>()

        func appendCreator(_ entity: SearchEntityResult) {
            guard creators.count < creatorLimit else { return }
            guard seenCreatorIDs.insert(entity.id).inserted else { return }
            creators.append(entity)
        }

        let eligibleActiveCreators = activeCreators.filter { $0.imageURL != nil }
        if !eligibleActiveCreators.isEmpty {
            let activeQuota = min(max(1, creatorLimit / 2), eligibleActiveCreators.count)
            let start = positiveModulo(dayIndex + rotationSeed * activeQuota, eligibleActiveCreators.count)
            for step in 0..<eligibleActiveCreators.count where creators.count < activeQuota {
                appendCreator(eligibleActiveCreators[(start + step) % eligibleActiveCreators.count])
            }
        }

        // Balance voice actors and directors/composers while rotating daily & per-shuffle.
        let seiyuuPool = DiscoveryCuration.searchSpotlightCreators.filter { $0.role.contains("声优") }
        let staffPool = DiscoveryCuration.searchSpotlightCreators.filter { !$0.role.contains("声优") }
        var balancedPool: [DiscoveryCreator] = []
        let maxPair = max(seiyuuPool.count, staffPool.count)
        for i in 0..<maxPair {
            if i < seiyuuPool.count { balancedPool.append(seiyuuPool[i]) }
            if i < staffPool.count { balancedPool.append(staffPool[i]) }
        }

        let creatorStride = 5
        let poolCount = max(1, balancedPool.count)
        let effectiveCreatorOffset = positiveModulo(creatorOffset, poolCount)
        func creatorEntity(_ creator: DiscoveryCreator) -> SearchEntityResult {
            let isSeiyu = creator.role.contains("声优")
            let kind: SearchEntityResult.Kind = isSeiyu ? .voiceActor : .staff
            return SearchEntityResult(
                id: "person-\(creator.personID)",
                kind: kind,
                bangumiID: creator.personID,
                curatedStudioID: nil,
                displayName: creator.name,
                originalName: nil,
                subtitle: creator.role,
                careers: isSeiyu ? ["seiyu"] : [inferredCareerKey(forRole: creator.role)],
                summary: creator.signature,
                imageURL: creator.defaultAvatarURL.flatMap(CatalogCredit.approvedCreditImage),
                accentHex: kind.defaultAccentHex,
                collects: 0,
                matchStrength: 0,
                isCurated: true
            )
        }
        for step in 0..<balancedPool.count where creators.count < creatorLimit {
            let creator = balancedPool[(effectiveCreatorOffset + step * creatorStride) % poolCount]
            appendCreator(creatorEntity(creator))
        }
        for creator in balancedPool where creators.count < creatorLimit {
            appendCreator(creatorEntity(creator))
        }

        var interleaved: [SearchEntityResult] = []
        let count = max(studios.count, creators.count)
        for idx in 0..<count {
            if idx < studios.count { interleaved.append(studios[idx]) }
            if idx < creators.count { interleaved.append(creators[idx]) }
        }
        return interleaved
    }

    private static func positiveModulo(_ value: Int, _ modulus: Int) -> Int {
        guard modulus > 0 else { return 0 }
        let rem = value % modulus
        return rem >= 0 ? rem : rem + modulus
    }

    public static func computeMatchStrength(query: String, candidates: [String]) -> Int {
        let needle = folded(query)
        guard !needle.isEmpty else { return 0 }
        var best = 0
        for raw in candidates {
            let candidate = folded(raw)
            guard !candidate.isEmpty else { continue }
            if candidate == needle {
                return 3
            } else if candidate.hasPrefix(needle) {
                best = max(best, 2)
            } else if candidate.contains(needle) {
                best = max(best, 1)
            }
        }
        return best
    }

    private static func folded(_ value: String) -> String {
        SubjectSearch.key(value)
    }

    private static func inferredCareerKey(forRole role: String) -> String {
        if role.contains("监督") || role.contains("导演") { return "director" }
        if role.contains("脚本") || role.contains("编剧") { return "writer" }
        if role.contains("音乐") || role.contains("作曲") { return "artist" }
        if role.contains("声优") { return "seiyu" }
        return "producer"
    }

    private static func uniquePreservingOrder(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }
}
