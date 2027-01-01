import Foundation

// MARK: - Bangumi BBCode Cleaner

public enum BangumiBBCodeCleaner {
    /// Converts Bangumi person/studio BBCode (`[url=...]label[/url]`, `[b]`,
    /// `[size=20]`, `[color=...]`, `[mask]`, `[quote]`, etc.) into clean,
    /// readable plain text paragraphs.
    public static func clean(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // Strip [img]...[/img] blocks completely.
        text = replacingRegex(#"\[img\][^\[]*\[/img\]"#, in: text, with: "")

        // [url=https://...]visible text[/url] -> visible text
        text = replacingRegex(#"\[url=[^\]]+\](.*?)\[/url\]"#, in: text, with: "$1")
        // [url]https://...[/url] -> https://...
        text = replacingRegex(#"\[url\](.*?)\[/url\]"#, in: text, with: "$1")

        // Remove common formatting open/close tags while keeping inner text.
        text = replacingRegex(
            #"\[/?(?:b|i|u|s|mask|quote|code|align|center|left|right|list|\*)(?:=[^\]]*)?\]"#,
            in: text,
            with: ""
        )
        text = replacingRegex(#"\[(?:size|color|font)=[^\]]*\]"#, in: text, with: "")
        text = replacingRegex(#"\[/(?:size|color|font)\]"#, in: text, with: "")

        // Collapse excessive blank lines & trim lines.
        let lines = text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var compacted: [String] = []
        var blankRun = 0
        for line in lines {
            if line.isEmpty {
                blankRun += 1
                if blankRun <= 1, !compacted.isEmpty {
                    compacted.append("")
                }
            } else {
                blankRun = 0
                compacted.append(line)
            }
        }
        while compacted.last == "" {
            compacted.removeLast()
        }
        return compacted.joined(separator: "\n")
    }

    /// Splits cleaned Bangumi prose into display paragraphs and rejoins the
    /// source's soft line breaks. Bangumi stores Japanese/Chinese biographies
    /// with hard wraps at the editor width; rendering every stored newline as a
    /// new visual line makes a desktop reading column look fragmented.
    public static func paragraphs(_ raw: String) -> [String] {
        let cleaned = clean(raw)
        guard !cleaned.isEmpty else { return [] }

        var result: [String] = []
        for block in cleaned.components(separatedBy: "\n\n") {
            let lines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }

            var merged = ""
            for line in lines {
                guard !merged.isEmpty else {
                    merged = line
                    continue
                }
                guard let previous = merged.last, let next = line.first else {
                    merged += line
                    continue
                }
                merged += needsSoftWrapSpace(between: previous, and: next) ? " " + line : line
            }
            result.append(merged)
        }
        return result
    }

    private static func needsSoftWrapSpace(between previous: Character, and next: Character) -> Bool {
        if previous.isWhitespace || next.isWhitespace { return false }
        if isCJK(previous) || isCJK(next) { return false }
        if previous == "-" || previous == "—" || previous == "–" { return false }
        return true
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x2E80...0x2FFF, 0x3000...0x30FF, 0x3100...0x312F,
             0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }

    public static func excerpt(from cleaned: String, maxLength: Int = 180) -> String {
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        // Take first substantial paragraph(s) up to maxLength.
        let paragraphs = trimmed
            .components(separatedBy: "\n\n")
            .map { $0.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let first = paragraphs.first else { return "" }
        var result = first
        if result.count < maxLength / 2, paragraphs.count > 1 {
            result += " " + paragraphs[1]
        }
        if result.count > maxLength {
            let cut = result.prefix(maxLength)
            if let lastPeriod = cut.lastIndex(where: { "。！？.!?".contains($0) }),
               result.distance(from: result.startIndex, to: lastPeriod) >= maxLength / 2 {
                return String(result[...lastPeriod])
            }
            return String(cut).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        return result
    }

    private static func replacingRegex(_ pattern: String, in input: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return input }
        let range = NSRange(input.startIndex..., in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: template)
    }
}

// MARK: - Subject Studio / Producer Extraction

public enum StudioCreditRole: Int, Hashable, Codable, Sendable, Comparable {
    case animationProduction = 0
    case producer = 1
    case secondaryOrg = 2

    public static func < (lhs: StudioCreditRole, rhs: StudioCreditRole) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var badgeTitle: String {
        switch self {
        case .animationProduction: "动画制作"
        case .producer: "出品 / 製作"
        case .secondaryOrg: "制作参与"
        }
    }
}

public struct SubjectStudioEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let personID: Int?
    public let curatedStudioID: String?
    public let name: String
    public let displayName: String
    public let role: StudioCreditRole
    public let roleLabel: String
    public let imageURL: URL?
    /// Secondary image candidate (for example Bangumi's studio image) used when
    /// a higher-priority TMDB override fails to load or is too low-resolution.
    public let fallbackImageURL: URL?
    public let tagline: String?
    public let accentHex: String?

    public init(
        id: String,
        personID: Int?,
        curatedStudioID: String?,
        name: String,
        displayName: String,
        role: StudioCreditRole,
        roleLabel: String,
        imageURL: URL? = nil,
        fallbackImageURL: URL? = nil,
        tagline: String? = nil,
        accentHex: String? = nil
    ) {
        self.id = id
        self.personID = personID
        self.curatedStudioID = curatedStudioID
        self.name = name
        self.displayName = displayName
        self.role = role
        self.roleLabel = roleLabel
        self.imageURL = imageURL
        self.fallbackImageURL = fallbackImageURL
        self.tagline = tagline
        self.accentHex = accentHex
    }

    public var isInteractive: Bool {
        curatedStudioID != nil || (personID ?? 0) > 0
    }

    public var isPrimaryProduction: Bool {
        role == .animationProduction
    }

    /// Ordered image candidates: primary (TMDB override / curated / Bangumi)
    /// first, then the preserved fallback image when distinct.
    public var logoURLs: [URL] {
        var urls: [URL] = []
        if let imageURL { urls.append(imageURL) }
        if let fallbackImageURL, !urls.contains(fallbackImageURL) {
            urls.append(fallbackImageURL)
        }
        return urls
    }

    /// Used when a TMDB company-logo lookup completes after the Bangumi entry
    /// was built. The studio identity/role/route stay unchanged; the original
    /// image stays as a fallback candidate.
    public func replacingImageURL(_ url: URL?) -> SubjectStudioEntry {
        let preservedFallback: URL? = {
            if let fallbackImageURL { return fallbackImageURL }
            guard let url, url != imageURL else { return nil }
            return imageURL
        }()
        return SubjectStudioEntry(
            id: id,
            personID: personID,
            curatedStudioID: curatedStudioID,
            name: name,
            displayName: displayName,
            role: role,
            roleLabel: roleLabel,
            imageURL: url,
            fallbackImageURL: preservedFallback,
            tagline: tagline,
            accentHex: accentHex
        )
    }
}

public enum SubjectStudioExtractor {
    public struct Result: Sendable {
        public let studios: [SubjectStudioEntry]
        public let people: [CatalogCredit]

        public init(studios: [SubjectStudioEntry], people: [CatalogCredit]) {
            self.studios = studios
            self.people = people
        }
    }

    private static let animationRelations: Set<String> = [
        "动画制作", "動畫製作", "animation production", "动画"
    ]

    private static let producerRelations: Set<String> = [
        "製作", "制作", "出品", "企画", "企划", "发行", "联合出品", "制作委员会", "製作委員会"
    ]

    public static func extract(
        from staff: [CatalogCredit],
        fallbackInfoboxStudios: [String] = [],
        maxProducers: Int = 6,
        imageURL: (CatalogCredit) -> URL? = { $0.imageURL }
    ) -> Result {
        var primary: [SubjectStudioEntry] = []
        var producers: [SubjectStudioEntry] = []
        var secondary: [SubjectStudioEntry] = []
        var people: [CatalogCredit] = []
        var seenPersonIDs = Set<Int>()
        var seenNames = Set<String>()

        for credit in staff {
            let relationTokens = splitRelations(credit.relation)
            let curated = DiscoveryCuration.studio(personID: credit.id)
                ?? DiscoveryCuration.studio(matchingName: credit.name)
            let isCompany = credit.type == 2

            let hasAnimationRole = relationTokens.contains { token in
                animationRelations.contains(token.lowercased()) || token.contains("动画制作") || token.contains("動畫製作")
            }
            let hasProducerRole = relationTokens.contains { token in
                producerRelations.contains(token)
            }

            if hasAnimationRole {
                guard seenPersonIDs.insert(credit.id).inserted else { continue }
                let label = formatRoleLabel(tokens: relationTokens, fallback: "动画制作")
                let entry = makeEntry(
                    credit: credit,
                    curated: curated,
                    role: .animationProduction,
                    roleLabel: label,
                    imageURL: imageURL(credit)
                )
                primary.append(entry)
                seenNames.insert(entry.name.lowercased())
                seenNames.insert(entry.displayName.lowercased())
            } else if hasProducerRole && (isCompany || curated != nil) {
                guard seenPersonIDs.insert(credit.id).inserted else { continue }
                let label = formatRoleLabel(tokens: relationTokens, fallback: "出品")
                let entry = makeEntry(
                    credit: credit,
                    curated: curated,
                    role: .producer,
                    roleLabel: label,
                    imageURL: imageURL(credit)
                )
                producers.append(entry)
                seenNames.insert(entry.name.lowercased())
                seenNames.insert(entry.displayName.lowercased())
            } else if isCompany {
                // Keep non-producer organizations (music label, background art,
                // recording studio, outsourcing) out of personal staff rails;
                // retain only as last-resort fallback if no primary/producer exists.
                if seenPersonIDs.insert(credit.id).inserted {
                    let label = formatRoleLabel(tokens: relationTokens, fallback: "制作参与")
                    secondary.append(
                        makeEntry(
                            credit: credit,
                            curated: curated,
                            role: .secondaryOrg,
                            roleLabel: label,
                            imageURL: imageURL(credit)
                        )
                    )
                }
            } else {
                people.append(credit)
            }
        }

        // If Bangumi /persons did not list any animation studio yet (or before
        // credits finish loading), fall back to infobox studio names.
        if primary.isEmpty && !fallbackInfoboxStudios.isEmpty {
            for rawName in fallbackInfoboxStudios {
                let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, seenNames.insert(trimmed.lowercased()).inserted else { continue }
                let curated = DiscoveryCuration.studio(matchingName: trimmed)
                primary.append(
                    SubjectStudioEntry(
                        id: curated.map { "curated-\($0.id)" } ?? "infobox-\(trimmed.lowercased())",
                        personID: curated.flatMap { $0.bangumiPersonID > 0 ? $0.bangumiPersonID : nil },
                        curatedStudioID: curated?.id,
                        name: trimmed,
                        displayName: curated?.name ?? trimmed,
                        role: .animationProduction,
                        roleLabel: "动画制作",
                        imageURL: CuratedStudioLogo.url(for: curated?.id),
                        tagline: curated?.tagline,
                        accentHex: curated?.accentHex
                    )
                )
            }
        }

        // Sort curated studios first within each tier while preserving order.
        let orderedPrimary = stableCuratedFirst(primary)
        let orderedProducers = Array(stableCuratedFirst(producers).prefix(maxProducers))

        var combined = orderedPrimary + orderedProducers
        if combined.isEmpty && !secondary.isEmpty {
            combined = Array(stableCuratedFirst(secondary).prefix(4))
        }

        let orderedPeople = rankPersonalStaff(people, imageURL: imageURL)

        return Result(studios: combined, people: orderedPeople)
    }

    /// Orders personal staff by core anime production importance (director / original creator /
    /// series composition / character design / music / key visual & episode directors / producers /
    /// other support roles), prefers members with portraits within the same role tier, and orders
    /// each person's merged role string so their highest-priority credit appears first.
    private static func rankPersonalStaff(
        _ people: [CatalogCredit],
        imageURL: (CatalogCredit) -> URL?
    ) -> [CatalogCredit] {
        guard people.count > 1 || people.first?.relation?.contains("/") == true else {
            return people
        }

        let annotated: [(index: Int, tier: Int, hasImage: Bool, credit: CatalogCredit)] = people
            .enumerated()
            .map { index, credit in
                let tokens = splitRelations(credit.relation)
                let orderedTokens: [String]
                let bestTier: Int
                if tokens.isEmpty {
                    orderedTokens = []
                    bestTier = Self.defaultStaffTier
                } else {
                    let scored = tokens.enumerated().map { tokenIndex, token in
                        (index: tokenIndex, tier: Self.staffRoleTier(token), token: token)
                    }
                    let sortedTokens = scored.sorted { lhs, rhs in
                        if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
                        return lhs.index < rhs.index
                    }
                    orderedTokens = sortedTokens.map(\.token)
                    bestTier = sortedTokens.first?.tier ?? Self.defaultStaffTier
                }

                let normalizedCredit: CatalogCredit
                if orderedTokens.count > 1,
                   let originalRelation = credit.relation,
                   let rejoined = Optional(orderedTokens.joined(separator: " / ")),
                   rejoined != originalRelation {
                    normalizedCredit = CatalogCredit(
                        id: credit.id,
                        name: credit.name,
                        type: credit.type,
                        relation: rejoined,
                        images: credit.images,
                        actors: credit.actors
                    )
                } else {
                    normalizedCredit = credit
                }

                let hasImage = imageURL(normalizedCredit) != nil
                return (index: index, tier: bestTier, hasImage: hasImage, credit: normalizedCredit)
            }

        return annotated
            .sorted { lhs, rhs in
                if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
                if lhs.hasImage != rhs.hasImage { return lhs.hasImage && !rhs.hasImage }
                return lhs.index < rhs.index
            }
            .map(\.credit)
    }

    private static let defaultStaffTier = 7

    private static let staffRoleTierMap: [String: Int] = [
        // Tier 0: Directors
        "总监督": 0, "総監督": 0, "总导演": 0, "主监督": 0, "首席导演": 0,
        "导演": 0, "监督": 0, "監督": 0, "director": 0,
        // Tier 1: Original creators
        "原作": 1, "原案": 1, "故事原案": 1, "角色原案": 1, "人物原案": 1,
        // Tier 2: Series composition & script
        "系列构成": 2, "シリーズ構成": 2, "总编剧": 2, "剧本": 2, "脚本": 2,
        // Tier 3: Character design & chief animation director
        "人物设定": 3, "角色设计": 3, "总作画监督": 3, "総作画監督": 3,
        "主动画师": 3, "机械设定": 3, "道具设计": 3,
        // Tier 4: Music & sound direction
        "音乐": 4, "音楽": 4, "配乐": 4, "音响监督": 4, "音響監督": 4,
        // Tier 5: Associate directors, visual leads, animation directors, episode direction & theme songs
        "副导演": 5, "副监督": 5, "助监督": 5, "系列导演": 5,
        "美术监督": 5, "色彩设计": 5, "摄影监督": 5, "剪辑": 5, "編集": 5,
        "作画监督": 5, "动作作画监督": 5, "分镜": 5, "演出": 5,
        "主题歌演出": 5, "主题歌作曲": 5, "主题歌作词": 5, "主题歌编曲": 5,
        // Tier 6: Producers, planning, CG direction & key animation
        "总制片人": 6, "执行制片人": 6, "企划制作人": 6, "制片人": 6,
        "企划": 6, "企画": 6, "3dcg 导演": 6, "cg 导演": 6, "原画": 6
    ]

    private static func staffRoleTier(_ token: String) -> Int {
        let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return staffRoleTierMap[normalized] ?? defaultStaffTier
    }

    private static func makeEntry(
        credit: CatalogCredit,
        curated: DiscoveryStudio?,
        role: StudioCreditRole,
        roleLabel: String,
        imageURL: URL?
    ) -> SubjectStudioEntry {
        SubjectStudioEntry(
            id: "person-\(credit.id)",
            personID: credit.id,
            curatedStudioID: curated?.id,
            name: credit.name,
            displayName: curated?.name ?? credit.name,
            role: role,
            roleLabel: roleLabel,
            imageURL: imageURL,
            tagline: curated?.tagline,
            accentHex: curated?.accentHex
        )
    }

    private static func stableCuratedFirst(_ list: [SubjectStudioEntry]) -> [SubjectStudioEntry] {
        let curated = list.filter { $0.curatedStudioID != nil }
        let rest = list.filter { $0.curatedStudioID == nil }
        return curated + rest
    }

    private static func splitRelations(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        return raw
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func formatRoleLabel(tokens: [String], fallback: String) -> String {
        guard !tokens.isEmpty else { return fallback }
        // Prioritize concise primary labels rather than verbose concatenated lists.
        if tokens.contains(where: { $0.contains("动画制作") || $0.contains("動畫製作") }) {
            let alsoProducer = tokens.contains { $0 == "製作" || $0 == "出品" }
            return alsoProducer ? "动画制作 · 出品" : "动画制作"
        }
        if tokens.contains("製作") || tokens.contains("出品") || tokens.contains("制作") {
            return "出品 / 製作"
        }
        return tokens.prefix(2).joined(separator: " · ")
    }
}

// MARK: - Studio Profile Facts & External Links

public struct StudioExternalLink: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let url: URL

    public init(id: String, title: String, systemImage: String, url: URL) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.url = url
    }
}

public struct StudioProfileFacts: Hashable, Sendable {
    public let personID: Int?
    public let curatedID: String?
    public let displayName: String
    public let subtitleName: String?
    public let tagline: String?
    public let accentHex: String
    public let logoURL: URL?
    public let cleanedSummary: String
    public let shortSummary: String
    public let founded: String?
    public let headquarters: String?
    public let leader: String?
    public let employeeCount: String?
    public let collectsCount: Int?
    public let links: [StudioExternalLink]

    public init(
        personID: Int?,
        curatedID: String?,
        displayName: String,
        subtitleName: String?,
        tagline: String?,
        accentHex: String,
        logoURL: URL?,
        cleanedSummary: String,
        shortSummary: String,
        founded: String?,
        headquarters: String?,
        leader: String?,
        employeeCount: String?,
        collectsCount: Int?,
        links: [StudioExternalLink]
    ) {
        self.personID = personID
        self.curatedID = curatedID
        self.displayName = displayName
        self.subtitleName = subtitleName
        self.tagline = tagline
        self.accentHex = accentHex
        self.logoURL = logoURL
        self.cleanedSummary = cleanedSummary
        self.shortSummary = shortSummary
        self.founded = founded
        self.headquarters = headquarters
        self.leader = leader
        self.employeeCount = employeeCount
        self.collectsCount = collectsCount
        self.links = links
    }

    /// Four-digit founding year extracted from `founded` (e.g. `"1985"` from `"1985年7月12日"`).
    public var foundedYear: String? {
        guard let founded else { return nil }
        let trimmed = founded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = trimmed.range(of: #"(19|20)\d{2}"#, options: .regularExpression) else {
            return nil
        }
        return String(trimmed[range])
    }

    /// Cleaned biography split into editorial reading paragraphs.
    public var cleanedParagraphs: [String] {
        BangumiBBCodeCleaner.paragraphs(cleanedSummary)
    }

    /// Concise subtitle line displayed beneath the studio crest or title.
    /// Avoids repeating a Latin-only brand name directly beneath a remote
    /// wordmark logo (e.g. `MOVIC` + `Movic`), while keeping localized Chinese/
    /// Japanese names and founding year metadata.
    public func editorialIdentityLine(hasRemoteLogo: Bool) -> String? {
        var parts: [String] = []
        if hasRemoteLogo {
            let hasLocalizedScript = displayName.unicodeScalars.contains { !$0.isASCII }
            if hasLocalizedScript {
                parts.append(displayName)
            }
            if let year = foundedYear {
                parts.append("创立于 \(year)")
            }
        } else {
            if let sub = subtitleName, !sub.isEmpty {
                parts.append(sub)
            }
            if let year = foundedYear {
                parts.append("创立于 \(year)")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Compact editorial eyebrow displayed above typographic hero fallbacks.
    /// Keeps the founding year solely in `editorialIdentityLine` so it never
    /// repeats on consecutive lines.
    public var editorialEyebrowLabel: String {
        curatedID != nil ? "ANIMATION STUDIO" : "STUDIO & PRODUCER"
    }

    public static func build(
        detail: CatalogPersonDetail?,
        curated: DiscoveryStudio?,
        fallbackName: String?,
        imageURL: (String?) -> URL? = { CatalogSubject.approvedImage($0) }
    ) -> StudioProfileFacts {
        let boxes = detail?.infobox ?? []

        func firstValue(matchingKeys keys: [String]) -> String? {
            for key in keys {
                if let match = boxes.first(where: { $0.key == key })?.value.firstString {
                    return match
                }
            }
            for key in keys {
                if let match = boxes.first(where: { $0.key.contains(key) })?.value.firstString {
                    return match
                }
            }
            return nil
        }

        let chineseName = firstValue(matchingKeys: ["简体中文名", "中文名"])
        let displayName = curated?.name
            ?? chineseName
            ?? detail?.name
            ?? fallbackName
            ?? "动画厂牌"

        var subtitleName: String? = curated?.englishName
        if subtitleName == nil {
            if let aliasBox = boxes.first(where: { $0.key == "别名" || $0.key == "別名" }) {
                if let english = aliasBox.value.pairs.first(where: { ($0.key ?? "").contains("英文") })?.value,
                   !english.isEmpty {
                    subtitleName = english
                }
            }
        }
        if subtitleName == nil, let rawName = detail?.name, rawName != displayName {
            subtitleName = rawName
        }
        if subtitleName?.lowercased() == displayName.lowercased() {
            if let rawName = detail?.name, rawName.lowercased() != displayName.lowercased() {
                subtitleName = rawName
            } else {
                subtitleName = nil
            }
        }

        let foundedRaw = firstValue(matchingKeys: ["成立时间", "创立时间", "设立", "成立日期", "创建日期", "生日", "成立"])
        let founded = foundedRaw.map { Self.normalizeFounded($0) }
        let headquarters = firstValue(matchingKeys: ["总部", "总部地点", "所在地", "本社", "地址", "国家/地区"])
        let leader = firstValue(matchingKeys: ["代表取締役 社长", "代表取缔役社长", "社长", "代表人", "创始人", "董事长"])
        let employeeCount = firstValue(matchingKeys: ["员工数", "职员数"])

        let rawLogo = [detail?.images?.large, detail?.images?.medium, detail?.images?.small]
            .compactMap { $0 }
            .first
        let logoURL = CuratedStudioLogo.url(for: curated?.id) ?? imageURL(rawLogo)

        let cleaned = BangumiBBCodeCleaner.clean(detail?.summary ?? "")
        let short = BangumiBBCodeCleaner.excerpt(from: cleaned, maxLength: 185)

        let links = extractLinks(from: boxes, personID: detail?.id ?? curated?.bangumiPersonID)
        let accent = curated?.accentHex ?? Self.deterministicAccentHex(for: displayName)

        return StudioProfileFacts(
            personID: detail?.id ?? (curated.flatMap { $0.bangumiPersonID > 0 ? $0.bangumiPersonID : nil }),
            curatedID: curated?.id,
            displayName: displayName,
            subtitleName: subtitleName,
            tagline: curated?.tagline,
            accentHex: accent,
            logoURL: logoURL,
            cleanedSummary: cleaned,
            shortSummary: short,
            founded: founded,
            headquarters: headquarters,
            leader: leader,
            employeeCount: employeeCount,
            collectsCount: detail?.stat?.collects,
            links: links
        )
    }

    private static func normalizeFounded(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 4, let year = Int(trimmed.prefix(4)), (1910...2100).contains(year) {
            return trimmed
        }
        return trimmed
    }

    private static func extractLinks(from boxes: [CatalogPersonInfoBox], personID: Int?) -> [StudioExternalLink] {
        var result: [StudioExternalLink] = []
        var seen = Set<String>()

        func appendLink(title: String, rawURL: String) {
            guard let url = sanitizeHTTPURL(rawURL) else { return }
            let key = url.absoluteString.lowercased()
            guard seen.insert(key).inserted else { return }
            let host = (url.host ?? "").lowercased()
            let (label, icon): (String, String)
            if title.contains("官网") || title.contains("官方") || title.lowercased() == "hp" || title.lowercased().contains("official") {
                (label, icon) = ("官网", "globe")
            } else if host.contains("x.com") || host.contains("twitter.com") || title.uppercased() == "X" || title.lowercased().contains("twitter") {
                (label, icon) = ("X", "at")
            } else if host.contains("youtube.com") || host.contains("youtu.be") || title.lowercased().contains("youtube") {
                (label, icon) = ("YouTube", "play.rectangle")
            } else if host.contains("wikipedia.org") || title.lowercased().contains("wiki") {
                (label, icon) = ("维基", "book.closed")
            } else {
                (label, icon) = (title.isEmpty ? "主页" : title, "arrow.up.right.square")
            }
            result.append(StudioExternalLink(id: key, title: label, systemImage: icon, url: url))
        }

        let linkBoxKeys: Set<String> = ["链接", "官网", "官方网站", "HP", "Website", "主页", "引用来源"]
        for box in boxes where linkBoxKeys.contains(box.key) || box.key.contains("链接") || box.key.contains("官网") {
            for pair in box.value.pairs {
                let rawTitle = pair.key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? box.key
                appendLink(title: rawTitle, rawURL: pair.value)
            }
        }

        // Prioritize official website, then X, YouTube, Wikipedia, and keep concise (max 4).
        let priority: (StudioExternalLink) -> Int = { link in
            switch link.title {
            case "官网": 0
            case "X": 1
            case "YouTube": 2
            case "维基": 3
            default: 4
            }
        }
        var sorted = result.sorted { priority($0) < priority($1) }
        if sorted.count > 3 {
            sorted = Array(sorted.prefix(3))
        }
        if let personID, personID > 0, let bgmURL = URL(string: "https://bgm.tv/person/\(personID)") {
            sorted.append(StudioExternalLink(id: "bgm-\(personID)", title: "Bangumi", systemImage: "safari", url: bgmURL))
        }
        return sorted
    }

    private static func sanitizeHTTPURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        let candidate: String
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            candidate = trimmed
        } else if trimmed.contains(".") {
            candidate = "https://\(trimmed)"
        } else {
            return nil
        }
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, host.contains(".") else { return nil }
        return url
    }

    private static func deterministicAccentHex(for name: String) -> String {
        let palette = [
            "3B82F6", "8B5CF6", "10B981", "EC4899",
            "F59E0B", "0EA5E9", "14B8A6", "6366F1",
            "E11D48", "0F766E"
        ]
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        return palette[abs(hash) % palette.count]
    }
}

// MARK: - Studio Browse Controls & Analytics

public enum StudioWorkRoleFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case animationProduction
    case producedOrOther

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "全部作品"
        case .animationProduction: "动画制作"
        case .producedOrOther: "出品与参与"
        }
    }
}

public enum StudioBrowseSort: String, CaseIterable, Identifiable, Hashable, Sendable {
    case score
    case heat
    case latest

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .score: "评分最高"
        case .heat: "热度最高"
        case .latest: "最新播出"
        }
    }

    public var discoverySort: DiscoveryStudioSort {
        switch self {
        case .score: .score
        case .heat: .heat
        case .latest: .latest
        }
    }
}

public enum StudioWorksViewMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case posterGrid
    case timeline

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .posterGrid: "海报墙"
        case .timeline: "编年史"
        }
    }

    public var systemImage: String {
        switch self {
        case .posterGrid: "square.grid.2x2"
        case .timeline: "calendar.day.timeline.left"
        }
    }

    /// Only the poster wall honors `StudioBrowseSort`. Chronological timelines
    /// always order by year (newest first), then rating within the same year.
    public var supportsSorting: Bool {
        switch self {
        case .posterGrid: true
        case .timeline: false
        }
    }

    /// Static ordering hint shown in place of the sort picker while the
    /// chronological timeline is active.
    public static let timelineOrderCaption = "按年份倒序 · 同年按评分"
}

public struct StudioTagStat: Identifiable, Hashable, Sendable {
    public var id: String { tag }
    public let tag: String
    public let count: Int

    public init(tag: String, count: Int) {
        self.tag = tag
        self.count = count
    }
}

public struct StudioDecadeGroup: Identifiable, Hashable, Sendable {
    public var id: String { label }
    public let label: String
    public let decadeStart: Int
    public let subjects: [Subject]

    public init(label: String, decadeStart: Int, subjects: [Subject]) {
        self.label = label
        self.decadeStart = decadeStart
        self.subjects = subjects
    }
}

public struct StudioPilgrimageProgress: Hashable, Sendable {
    public let completedCount: Int
    public let watchingCount: Int
    public let totalCount: Int
    public let averageUserRating: Double?

    public init(completedCount: Int, watchingCount: Int, totalCount: Int, averageUserRating: Double?) {
        self.completedCount = completedCount
        self.watchingCount = watchingCount
        self.totalCount = totalCount
        self.averageUserRating = averageUserRating
    }

    public var engagedCount: Int { completedCount + watchingCount }

    public var fraction: Double {
        guard totalCount > 0 else { return 0 }
        return min(1, max(0, Double(engagedCount) / Double(totalCount)))
    }

    public var percentage: Int {
        Int((fraction * 100).rounded())
    }
}

public struct StudioStatsSummary: Hashable, Sendable {
    public let totalLoaded: Int
    public let averageRating: Double?
    public let masterpieceCount: Int
    public let yearSpan: String?

    public init(totalLoaded: Int, averageRating: Double?, masterpieceCount: Int, yearSpan: String?) {
        self.totalLoaded = totalLoaded
        self.averageRating = averageRating
        self.masterpieceCount = masterpieceCount
        self.yearSpan = yearSpan
    }
}

public enum StudioAnalytics {
    public static func topGenreTags(
        from subjects: [Subject],
        excluding studioNames: [String] = [],
        limit: Int = 8
    ) -> [StudioTagStat] {
        let excluded = Set(studioNames.map { $0.lowercased() })
        var counts: [String: Int] = [:]
        for subject in subjects {
            var seenInSubject = Set<String>()
            for raw in subject.genres {
                let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !tag.isEmpty,
                      !excluded.contains(tag.lowercased()),
                      seenInSubject.insert(tag).inserted else { continue }
                counts[tag, default: 0] += 1
            }
        }
        return counts
            .map { StudioTagStat(tag: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.tag < rhs.tag
            }
            .prefix(limit)
            .map { $0 }
    }

    public static func statsSummary(from subjects: [Subject]) -> StudioStatsSummary {
        let ratings = subjects.compactMap(\.rating).filter { $0 > 0 }
        let average = ratings.isEmpty ? nil : ratings.reduce(0, +) / Double(ratings.count)
        let masterpieces = ratings.filter { $0 >= 8.0 }.count
        let years = subjects.map(\.year).filter { $0 >= 1950 && $0 <= 2100 }
        let yearSpan: String?
        if let minYear = years.min(), let maxYear = years.max() {
            yearSpan = minYear == maxYear ? "\(minYear)" : "\(minYear)–\(maxYear)"
        } else {
            yearSpan = nil
        }
        return StudioStatsSummary(
            totalLoaded: subjects.count,
            averageRating: average,
            masterpieceCount: masterpieces,
            yearSpan: yearSpan
        )
    }

    /// Selects 3–5 flagship masterpieces for the widescreen showcase rail when
    /// the studio catalog is substantial enough (>= 8 works).
    public static func featuredMasterpieces(from subjects: [Subject], limit: Int = 5) -> [Subject] {
        guard subjects.count >= 8 else { return [] }
        let ranked = subjects.sorted { lhs, rhs in
            let lScore = lhs.rating ?? 0
            let rScore = rhs.rating ?? 0
            if abs(lScore - rScore) > 0.05 { return lScore > rScore }
            let lCount = lhs.statistics?.ratingCount ?? 0
            let rCount = rhs.statistics?.ratingCount ?? 0
            if lCount != rCount { return lCount > rCount }
            return lhs.year > rhs.year
        }
        var picked: [Subject] = []
        var seenSeriesKey = Set<String>()
        for subject in ranked {
            // Avoid repeating 3 seasons of the exact same franchise in the 5-card showcase if possible.
            let key = normalizedFranchisePrefix(subject.title)
            if seenSeriesKey.insert(key).inserted {
                picked.append(subject)
            }
            if picked.count >= limit { break }
        }
        if picked.count < min(3, ranked.count) {
            for subject in ranked where !picked.contains(where: { $0.id == subject.id }) {
                picked.append(subject)
                if picked.count >= min(limit, ranked.count) { break }
            }
        }
        return picked
    }

    public static func decadeGroups(from subjects: [Subject]) -> [StudioDecadeGroup] {
        var buckets: [Int: [Subject]] = [:]
        var unknown: [Subject] = []

        for subject in subjects {
            if subject.year >= 1950 && subject.year <= 2100 {
                let decade = (subject.year / 10) * 10
                buckets[decade, default: []].append(subject)
            } else {
                unknown.append(subject)
            }
        }

        var groups: [StudioDecadeGroup] = buckets.keys.sorted(by: >).map { decade in
            let sorted = (buckets[decade] ?? []).sorted { lhs, rhs in
                if lhs.year != rhs.year { return lhs.year > rhs.year }
                return (lhs.rating ?? 0) > (rhs.rating ?? 0)
            }
            return StudioDecadeGroup(
                label: "\(decade)s",
                decadeStart: decade,
                subjects: sorted
            )
        }
        if !unknown.isEmpty {
            groups.append(StudioDecadeGroup(label: "年代待定", decadeStart: 0, subjects: unknown))
        }
        return groups
    }

    public static func pilgrimageProgress(
        subjects: [Subject],
        completedIDs: Set<String>,
        watchingIDs: Set<String>,
        userRates: [String: Int]
    ) -> StudioPilgrimageProgress {
        var completed = 0
        var watching = 0
        var ratedValues: [Double] = []
        for subject in subjects {
            if completedIDs.contains(subject.id) {
                completed += 1
            } else if watchingIDs.contains(subject.id) {
                watching += 1
            }
            if let rate = userRates[subject.id], rate > 0 {
                ratedValues.append(Double(rate))
            }
        }
        let avg = ratedValues.isEmpty ? nil : ratedValues.reduce(0, +) / Double(ratedValues.count)
        return StudioPilgrimageProgress(
            completedCount: completed,
            watchingCount: watching,
            totalCount: subjects.count,
            averageUserRating: avg
        )
    }

    private static func normalizedFranchisePrefix(_ title: String) -> String {
        let cleaned = title
            .replacingOccurrences(of: "第二季", with: "")
            .replacingOccurrences(of: "第三季", with: "")
            .replacingOccurrences(of: "剧场版", with: "")
            .replacingOccurrences(of: "Season 2", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(6)).lowercased()
    }
}
