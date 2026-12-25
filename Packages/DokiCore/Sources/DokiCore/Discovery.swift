import Foundation

public enum DiscoveryKind: String, Codable, CaseIterable, Sendable {
    /// Personal shelves (PersonalDiscovery). Editorial Bangumi search follows.
    case seedForYou, seedForYouB, forYouHighRated, seasonTaste, changeTaste, todayForYou
    case season, today, completed, classics, movies, overlooked, themeA, themeB
    public var title: String {
        switch self {
        case .seedForYou, .seedForYouB: "看过的人还看了"
        case .forYouHighRated: "符合你口味的高分动画"
        case .seasonTaste: "本季你可能会喜欢"
        case .changeTaste: "换换口味"
        case .todayForYou: "今日与你有关"
        case .season: "本季值得追"
        case .today: "今日放送"
        case .completed: "近期完结佳作"
        case .classics: "经典补番"
        case .movies: "动画电影"
        case .overlooked: "值得被看见"
        case .themeA, .themeB: "本周专题"
        }
    }
    public var isPersonal: Bool { PersonalDiscovery.personalKinds.contains(self) }
    /// Editorial Bangumi search shelves only; personal / factual today excluded.
    public var isEditorialSearch: Bool {
        switch self {
        case .seedForYou, .seedForYouB, .forYouHighRated, .seasonTaste, .changeTaste, .todayForYou, .today: false
        default: true
        }
    }
}

public struct DiscoveryQuery: Codable, Sendable {
    public struct Filter: Codable, Sendable {
        public var type = [2]
        public var nsfw = false
        public var air_date: [String]?
        public var rating: [String]?
        public var rating_count: [String]?
        public var tag: [String]?
        public var meta_tags: [String]?
        public init(type: [Int] = [2], nsfw: Bool = false, air_date: [String]? = nil,
                    rating: [String]? = nil, rating_count: [String]? = nil, tag: [String]? = nil,
                    meta_tags: [String]? = nil) {
            self.type = type; self.nsfw = nsfw; self.air_date = air_date
            self.rating = rating; self.rating_count = rating_count; self.tag = tag
            self.meta_tags = meta_tags
        }
    }
    public var keyword = ""
    public var sort: String
    public var filter: Filter
    public init(sort: String, filter: Filter) { self.sort = sort; self.filter = filter }
}

public struct DiscoveryPick: Codable, Hashable, Sendable, Identifiable {
    public let subjectID: String
    public let reason: String
    public let prerequisite: String?
    public let family: Int
    public var id: String { subjectID }
    public init(subjectID: String, reason: String, prerequisite: String? = nil, family: Int) {
        self.subjectID = subjectID; self.reason = reason; self.prerequisite = prerequisite; self.family = family
    }
}
public struct DiscoveryShelf: Codable, Sendable, Identifiable {
    public let kind: DiscoveryKind
    public let title: String
    public let day: String
    public let picks: [DiscoveryPick]
    public var id: String { kind.rawValue }
    public init(kind: DiscoveryKind, title: String, day: String, picks: [DiscoveryPick]) {
        self.kind = kind; self.title = title; self.day = day; self.picks = picks
    }
}
public struct CatalogRelation: Decodable, Sendable {
    public let id: Int
    public let type: Int?
    public let relation: String
    public let name: String
    public let name_cn: String?
}
public struct DiscoveryCandidate: Sendable {
    public let subject: CatalogSubject
    public let relations: [CatalogRelation]
    public let completed: Bool
    public init(subject: CatalogSubject, relations: [CatalogRelation], completed: Bool = false) {
        self.subject = subject; self.relations = relations; self.completed = completed
    }
}
public struct DiscoveryBatch: Sendable {
    public let shelf: DiscoveryShelf
    public let subjects: [CatalogSubject]
}

/// One selection policy for Hub-backed and direct tvOS browsing. The Hub owns
/// transport/cache, never a second, subtly different recommendation algorithm.
public enum DiscoveryPolicy {
    public static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }
    public static func day(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    public static func quarter(_ date: Date) -> (start: String, end: String) {
        let c = calendar.dateComponents([.year, .month], from: date)
        let start = calendar.date(from: DateComponents(year: c.year!, month: (c.month! - 1) / 3 * 3 + 1, day: 1))!
        return (day(start), day(calendar.date(byAdding: .month, value: 3, to: start)!))
    }
    // Unix weeks are anchored to Monday, independent of device locale/week-year.
    public static func week(_ date: Date) -> Int { Int(floor((date.timeIntervalSince1970 + 8 * 3600) / 86400 + 3)) / 7 }

    /// Whole days since 1970-01-01 in Asia/Shanghai. `week` is `(dayIndex + 3) / 7`.
    public static func dayIndex(_ date: Date) -> Int {
        Int(floor((date.timeIntervalSince1970 + 8 * 3600) / 86400))
    }
    private static let themes: [(String, String)] = [("轻松一点", "搞笑"), ("悬疑与推理", "悬疑"), ("温柔的日常", "治愈"), ("想象力远行", "科幻"), ("原创的魅力", "原创"), ("青春与成长", "青春")]
    public static func theme(_ kind: DiscoveryKind, at date: Date) -> (title: String, tag: String) {
        let offset = kind == .themeB ? 3 : 0
        let value = themes[(week(date) + offset) % themes.count]
        return (value.0, value.1)
    }
    public static func query(_ kind: DiscoveryKind, at date: Date) -> DiscoveryQuery {
        var filter = DiscoveryQuery.Filter()
        let today = day(date)
        filter.air_date = ["<=\(today)"]
        var sort = "score"
        switch kind {
        case .season:
            let range = quarter(date)
            filter.air_date = [">=\(range.start)", "<\(range.end)", "<=\(today)"]
            sort = "heat"
        case .completed:
            filter.air_date = [">=\(day(calendar.date(byAdding: .year, value: -1, to: date)!))", "<=\(today)"]
            filter.rating = [">=6.8"]; filter.rating_count = [">=200"]
        case .classics:
            filter.air_date = ["<\(day(calendar.date(byAdding: .year, value: -5, to: date)!))"]
            filter.rating = [">=7.5"]; filter.rating_count = [">=3000"]
        case .movies:
            filter.tag = ["剧场版"]; filter.rating = [">=7"]; filter.rating_count = [">=500"]
        case .overlooked:
            filter.rating = [">=7.2"]; filter.rating_count = [">=200", "<5000"]
        case .themeA, .themeB:
            filter.tag = [theme(kind, at: date).tag]; filter.rating = [">=7"]; filter.rating_count = [">=500"]
        case .today, .seedForYou, .seedForYouB, .forYouHighRated, .seasonTaste, .changeTaste, .todayForYou: break
        }
        return DiscoveryQuery(sort: sort, filter: filter)
    }
    public static func eligible(_ subject: CatalogSubject, for kind: DiscoveryKind, at date: Date) -> Bool {
        guard !kind.isPersonal else { return false }
        guard subject.type == 2, subject.nsfw != true, subject.id > 0 else { return false }
        let tags = Set((subject.tags ?? []).map { $0.name.lowercased() })
        let rejected: Set<String> = ["广告", "广告片", "pv", "cm", "总集篇", "总集编", "音乐视频", "mv", "特别篇", "番外篇", "特典"]
        guard tags.isDisjoint(with: rejected), !["广告", "音乐"].contains(subject.platform ?? ""),
              !subject.name.contains("総集編"), !subject.name.contains("总集篇") else { return false }
        guard let air = subject.date ?? subject.air_date, validDate(air), air <= day(date) else { return false }
        let movie = ["剧场版", "映画", "Movie"].contains(subject.platform ?? "")
        if kind == .movies { guard movie else { return false } }
        else { guard !movie, ["TV", "WEB", "OVA"].contains(subject.platform ?? "") else { return false } }
        let score = subject.rating?.score ?? 0, votes = subject.rating?.total ?? 0
        switch kind {
        case .season:
            let q = quarter(date)
            return air >= q.start && air < q.end && (votes < 50 || score >= 6)
        case .today: return true
        case .completed:
            return air >= day(calendar.date(byAdding: .year, value: -1, to: date)!) && score >= 6.8 && votes >= 200
        case .classics: return air < day(calendar.date(byAdding: .year, value: -5, to: date)!) && score >= 7.5 && votes >= 3000
        case .movies: return score >= 7 && votes >= 500
        case .overlooked: return score >= 7.2 && votes >= 200 && votes < 5000
        case .themeA, .themeB: return score >= 7 && votes >= 500 && tags.contains(theme(kind, at: date).tag)
        case .seedForYou, .seedForYouB, .forYouHighRated, .seasonTaste, .changeTaste, .todayForYou: return false
        }
    }
    static func validDate(_ value: String) -> Bool {
        guard value.count == 10 else { return false }
        let p = value.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let date = calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return false }
        return day(date) == value
    }
    /// Positive episode count alone is not completion. Every expected main
    /// episode must exist with a valid, past broadcast date; unknown stays out.
    public static func isCompleted(_ subject: CatalogSubject, episodes: [CatalogEpisode], at date: Date) -> Bool {
        let count = subject.total_episodes.flatMap { $0 > 0 ? $0 : nil } ?? subject.eps ?? 0
        guard count > 0, count <= 100, episodes.count >= count else { return false }
        let main = episodes.filter { $0.sort.rounded(.down) == $0.sort && $0.sort >= 1 && $0.sort <= Double(count) }
        guard Set(main.map(\.sort)).count == count else { return false }
        // Only completed calendar days count; today's episode might air tonight.
        return main.allSatisfy { ep in ep.airdate.map { validDate($0) && $0 < day(date) } ?? false }
    }
    public static func quality(_ subject: CatalogSubject) -> Double {
        let votes = Double(max(0, subject.rating?.total ?? 0))
        return ((subject.rating?.score ?? 0) * votes + 6.8 * 300) / (votes + 300)
    }
    private static func hash(_ value: String) -> UInt64 {
        value.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
    }
    public static func ordered(_ subjects: [CatalogSubject], kind: DiscoveryKind, at date: Date) -> [CatalogSubject] {
        subjects.filter { eligible($0, for: kind, at: date) }.sorted { a, b in
            func score(_ item: CatalogSubject) -> Double {
                let votes = item.rating?.total ?? 0
                let watching = Double(max(0, item.collection?.doing ?? 0))
                let quality = Self.quality(item)
                // Reserve discovery opportunities for early, low-vote shows;
                // new shows are not held to the mature catalog's vote floor.
                let base = kind == .season ? quality + min(1.3, log10(watching + 1) * 0.22) + (votes < 50 ? 0.25 : 0) : quality
                let seed = (kind == .themeA || kind == .themeB) ? String(week(date)) : day(date)
                return base + Double(hash("\(seed):\(item.id)") % 1000) / 1000 * 0.18
            }
            let sa = score(a), sb = score(b)
            return sa == sb ? a.id < b.id : sa > sb
        }
    }
    public static func shelf(_ kind: DiscoveryKind, candidates: [DiscoveryCandidate], at date: Date) -> DiscoveryShelf {
        let lookup = Dictionary(candidates.map { ($0.subject.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = ordered(candidates.map(\.subject), kind: kind, at: date)
        var seen = Set<Int>(), families = Set<Int>()
        let familyRelations: Set<String> = ["前传", "续集", "续篇", "番外篇", "总集篇", "不同演绎", "不同版本"]
        // Connected components among fetched animation relations handle chains
        // and alternate titles; original books/games never merge anime families.
        var links: [Int: Set<Int>] = [:]
        for candidate in candidates {
            let id = candidate.subject.id
            for relation in candidate.relations where relation.type == 2 && familyRelations.contains(relation.relation) {
                links[id, default: []].insert(relation.id); links[relation.id, default: []].insert(id)
            }
        }
        func family(_ id: Int) -> Int {
            var pending = [id], visited = Set<Int>()
            while let next = pending.popLast() { if visited.insert(next).inserted { pending.append(contentsOf: links[next] ?? []) } }
            return visited.min() ?? id
        }
        var picks: [DiscoveryPick] = []
        for subject in ordered {
            guard seen.insert(subject.id).inserted, let candidate = lookup[subject.id], kind != .completed || candidate.completed else { continue }
            let previous = candidate.relations.first { $0.type == 2 && $0.relation == "前传" }
            // Classics introduce a series at its entry point. Other shelves may
            // recommend a sequel, but never imply it is independent viewing.
            if kind == .classics, previous != nil { continue }
            let key = family(subject.id)
            guard families.insert(key).inserted else { continue }
            let reason = subject.subject().catalogFacts ?? ""
            picks.append(DiscoveryPick(subjectID: "bgm-\(subject.id)", reason: reason,
                prerequisite: previous.map { "建议先看：\($0.name_cn?.isEmpty == false ? $0.name_cn! : $0.name)" }, family: key))
        }
        return DiscoveryShelf(kind: kind, title: [.themeA, .themeB].contains(kind) ? theme(kind, at: date).title : kind.title, day: day(date), picks: picks)
    }
    /// Recommendations are capped; today remains the complete factual schedule.
    /// Personal shelves never repeat picks already shown in earlier shelves;
    /// editorial shelves prefer distinct works and backfill from the same scope.
    public static func homepage(_ shelves: [DiscoveryShelf], followed: Set<String> = [], featured: Set<String> = []) -> [DiscoveryShelf] {
        var appearances: [String: Int] = [:]
        return DiscoveryKind.allCases.compactMap { kind in
            guard let shelf = shelves.first(where: { $0.kind == kind }) else { return nil }
            var picks = shelf.picks
            if kind == .today { picks.sort { followed.contains($0.subjectID) && !followed.contains($1.subjectID) } }
            var unique = Set<String>()
            picks = picks.filter { unique.insert($0.subjectID).inserted }
            let fresh = picks.filter { appearances[$0.subjectID, default: 0] == 0 }
            let selected: [DiscoveryPick]
            if kind == .today || kind == .todayForYou {
                selected = picks
            } else if kind.isPersonal {
                let distinct = fresh.filter { !featured.contains($0.subjectID) }
                let fill = fresh.filter { featured.contains($0.subjectID) }.prefix(max(0, 4 - distinct.count))
                selected = Array((distinct + fill).prefix(PersonalDiscovery.homepageLimit))
            } else {
                let repeats = picks.filter { appearances[$0.subjectID, default: 0] > 0 }
                let distinct = fresh.filter { !featured.contains($0.subjectID) }
                let fill = fresh.filter { featured.contains($0.subjectID) } + repeats
                selected = Array((distinct + fill.prefix(featured.isEmpty ? 12 : max(0, 4 - distinct.count))).prefix(12))
            }
            // 今日栏与「今日与你有关」按事实交集展示，可少至 1；其余推荐栏至少 4。
            let floor = (kind == .today || kind == .todayForYou) ? 1 : 4
            guard selected.count >= floor else { return nil }
            for pick in selected { appearances[pick.subjectID, default: 0] += 1 }
            return DiscoveryShelf(kind: kind, title: shelf.title, day: shelf.day, picks: selected)
        }
    }
}
