import Foundation

/// The public bgmlist on-air feed. It supplies a weekly broadcast clock keyed by
/// stable site IDs; it does not supply per-episode release guarantees.
public struct BgmlistSchedule: Codable, Sendable {
    public struct Item: Codable, Sendable {
        public struct Site: Codable, Sendable {
            public let site: String
            public let id: String

            public init(site: String, id: String) {
                self.site = site
                self.id = id
            }
        }

        public let title: String?
        public let titleTranslate: [String: [String]]?
        public let type: String?
        public let begin: String?
        public let broadcast: String?
        public let end: String?
        public let sites: [Site]?

        public init(
            title: String? = nil,
            titleTranslate: [String: [String]]? = nil,
            type: String? = nil,
            begin: String? = nil,
            broadcast: String? = nil,
            end: String? = nil,
            sites: [Site]? = nil
        ) {
            self.title = title
            self.titleTranslate = titleTranslate
            self.type = type
            self.begin = begin
            self.broadcast = broadcast
            self.end = end
            self.sites = sites
        }
    }

    public let items: [Item]

    public init(items: [Item]) {
        self.items = items
    }

    /// Merges two schedules (e.g. `onair` + seasonal `archive/{YYYYqN}`).
    /// Downstream `airings()`, `beginDates()`, and `endDates()` resolve duplicates
    /// per Bangumi subject ID by picking the newest anchor.
    public func merged(with other: BgmlistSchedule) -> BgmlistSchedule {
        BgmlistSchedule(items: items + other.items)
    }

    /// Complete on-air entries parsed from bgmlist so the broadcast calendar can
    /// render independently when Bangumi `/calendar` is unreachable.
    public func onAirEntries(
        asOf date: Date = .now,
        includeEnded: Bool = false,
        timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai")!
    ) -> [BgmlistOnAirEntry] {
        var entriesByKey: [String: BgmlistOnAirEntry] = [:]
        var orderedKeys: [String] = []
        let dayFormatter = DateFormatter()
        dayFormatter.calendar = Calendar(identifier: .gregorian)
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.timeZone = timeZone
        dayFormatter.dateFormat = "yyyy-MM-dd"

        for item in items {
            if !includeEnded, let end = item.end, let ended = Self.parseDate(end), ended <= date {
                continue
            }
            guard let broadcast = item.broadcast else { continue }
            let parts = broadcast.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[0] == "R", parts[2] == "P7D",
                  let anchor = Self.parseDate(String(parts[1])) else { continue }

            let bgmID = (item.sites ?? [])
                .first(where: { $0.site == "bangumi" })
                .flatMap { Int($0.id) }
                .flatMap { $0 > 0 ? $0 : nil }

            let rawOriginal = item.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let zhHans = (item.titleTranslate?["zh-Hans"] ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let zhHant = (item.titleTranslate?["zh-Hant"] ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let enTitles = (item.titleTranslate?["en"] ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let displayTitle = zhHans.first ?? zhHant.first ?? (rawOriginal.isEmpty ? enTitles.first : rawOriginal) ?? ""
            guard !displayTitle.isEmpty else { continue }

            var aliasSeen = Set<String>([displayTitle.lowercased(), rawOriginal.lowercased()])
            var aliases: [String] = []
            for candidate in zhHans + zhHant + enTitles where aliasSeen.insert(candidate.lowercased()).inserted {
                aliases.append(candidate)
            }

            let platform: String = switch (item.type ?? "").lowercased() {
            case "movie": "剧场版"
            case "web": "WEB"
            case "ova": "OVA"
            default: "TV"
            }
            let airDate = item.begin.flatMap(Self.parseDate).map { dayFormatter.string(from: $0) }
                ?? dayFormatter.string(from: anchor)
            let airing = BgmlistAiring(
                anchor: anchor,
                begin: item.begin.flatMap(Self.parseDate),
                end: item.end.flatMap(Self.parseDate),
                timeZone: timeZone
            )
            let key = bgmID.map { "bgm-\($0)" } ?? "bgmlist-\(rawOriginal.isEmpty ? displayTitle : rawOriginal)"
            let entry = BgmlistOnAirEntry(
                bgmSubjectID: bgmID,
                title: displayTitle,
                originalTitle: rawOriginal.isEmpty ? displayTitle : rawOriginal,
                aliases: aliases,
                platform: platform,
                airDate: airDate,
                airing: airing
            )
            if let existing = entriesByKey[key] {
                if existing.airing.anchor <= anchor {
                    entriesByKey[key] = entry
                }
            } else {
                entriesByKey[key] = entry
                orderedKeys.append(key)
            }
        }
        return orderedKeys.compactMap { entriesByKey[$0] }
    }

    /// Bangumi subject ID -> weekly airing clock. Only `R/<anchor>/P7D` items
    /// with a positive `bangumi` site ID are accepted. Ended items are hidden
    /// unless the caller explicitly asks for them (reminders).
    public func airings(asOf date: Date = .now,
                        includeEnded: Bool = false,
                        timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai")!) -> [Int: BgmlistAiring] {
        var result: [Int: BgmlistAiring] = [:]
        for item in items {
            if !includeEnded, let end = item.end, let ended = Self.parseDate(end), ended <= date {
                continue
            }
            guard let broadcast = item.broadcast else { continue }
            let parts = broadcast.split(separator: "/", omittingEmptySubsequences: false)
            // Never infer a repeating clock from a premiere date or an unknown cadence.
            guard parts.count == 3, parts[0] == "R", parts[2] == "P7D",
                  let anchor = Self.parseDate(String(parts[1])) else { continue }
            for site in item.sites ?? [] where site.site == "bangumi" {
                guard let id = Int(site.id), id > 0 else { continue }
                if let previous = result[id], previous.anchor > anchor { continue }
                result[id] = BgmlistAiring(anchor: anchor,
                                           begin: item.begin.flatMap(Self.parseDate),
                                           end: item.end.flatMap(Self.parseDate),
                                           timeZone: timeZone)
            }
        }
        return result
    }

    /// Bangumi subject ID -> explicit `begin` premiere timestamp reported by bgmlist.
    /// Useful for filtering not-yet-premiered seasonal shows and showing upcoming premieres.
    public func beginDates() -> [Int: Date] {
        var latestByID: [Int: (anchor: Date, begin: Date?)] = [:]
        for item in items {
            let parsedBegin = item.begin.flatMap(Self.parseDate)
            let anchor: Date
            if let broadcast = item.broadcast {
                let parts = broadcast.split(separator: "/", omittingEmptySubsequences: false)
                if parts.count == 3, parts[0] == "R", parts[2] == "P7D",
                   let parsed = Self.parseDate(String(parts[1])) {
                    anchor = parsed
                } else {
                    anchor = parsedBegin ?? .distantPast
                }
            } else {
                anchor = parsedBegin ?? .distantPast
            }
            for site in item.sites ?? [] where site.site == "bangumi" {
                guard let id = Int(site.id), id > 0 else { continue }
                if let previous = latestByID[id], previous.anchor > anchor { continue }
                latestByID[id] = (anchor, parsedBegin)
            }
        }
        return latestByID.compactMapValues(\.begin)
    }

    /// Bangumi subject ID -> explicit `end` timestamp reported by bgmlist.
    /// When multiple records share a Bangumi ID, the record with the newest
    /// anchor wins so an ended older run never shadows a newer active one.
    public func endDates() -> [Int: Date] {
        var latestByID: [Int: (anchor: Date, end: Date?)] = [:]
        for item in items {
            let anchor: Date
            if let broadcast = item.broadcast {
                let parts = broadcast.split(separator: "/", omittingEmptySubsequences: false)
                if parts.count == 3, parts[0] == "R", parts[2] == "P7D",
                   let parsed = Self.parseDate(String(parts[1])) {
                    anchor = parsed
                } else if let begin = item.begin, let parsed = Self.parseDate(begin) {
                    anchor = parsed
                } else {
                    anchor = .distantPast
                }
            } else if let begin = item.begin, let parsed = Self.parseDate(begin) {
                anchor = parsed
            } else {
                anchor = .distantPast
            }
            let parsedEnd = item.end.flatMap(Self.parseDate)
            for site in item.sites ?? [] where site.site == "bangumi" {
                guard let id = Int(site.id), id > 0 else { continue }
                if let previous = latestByID[id], previous.anchor > anchor { continue }
                latestByID[id] = (anchor, parsedEnd)
            }
        }
        return latestByID.compactMapValues(\.end)
    }

    private static func parseDate(_ value: String) -> Date? {
        guard !value.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

/// A full on-air schedule entry parsed from bgmlist for Bangumi-free calendar fallback.
public struct BgmlistOnAirEntry: Equatable, Sendable {
    public let bgmSubjectID: Int?
    public let title: String
    public let originalTitle: String
    public let aliases: [String]
    public let platform: String
    public let airDate: String?
    public let airing: BgmlistAiring

    /// Calendar weekday matching Apple `Calendar` (1 = Sunday ... 7 = Saturday).
    public var appleWeekday: Int { airing.weekday % 7 + 1 }

    public init(
        bgmSubjectID: Int?,
        title: String,
        originalTitle: String,
        aliases: [String] = [],
        platform: String = "TV",
        airDate: String? = nil,
        airing: BgmlistAiring
    ) {
        self.bgmSubjectID = bgmSubjectID
        self.title = title
        self.originalTitle = originalTitle
        self.aliases = aliases
        self.platform = platform
        self.airDate = airDate
        self.airing = airing
    }
}

/// One weekly slot from bgmlist, expressed in the requested display timezone.
/// `weekday` is 1=Monday ... 7=Sunday.
public struct BgmlistAiring: Equatable, Sendable {
    public let anchor: Date
    public let begin: Date?
    public let end: Date?
    public let timeZone: TimeZone

    public init(anchor: Date,
                begin: Date? = nil,
                end: Date? = nil,
                timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai")!) {
        self.anchor = anchor
        self.begin = begin
        self.end = end
        self.timeZone = timeZone
    }

    private var components: DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.weekday, .hour, .minute], from: anchor)
    }

    /// 1=Monday ... 7=Sunday, matching the Friday/Saturday convention used by
    /// Bgmori and by Bangumi's `air_weekday` conversion.
    public var weekday: Int {
        guard let raw = components.weekday else { return 1 }
        return ((raw + 5) % 7) + 1
    }

    public var clockTime: String {
        String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
    }

    public var weekdayName: String {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        return names[max(0, min(6, weekday - 1))]
    }

    /// Full label used under a title. If the local display weekday differs from
    /// the Bangumi calendar day, the actual weekday is written out instead of
    /// moving the item or inventing a 24:xx notation.
    public func label(for calendarWeekday: Int) -> String {
        weekday == calendarWeekday ? "\(clockTime) 播出" : "\(weekdayName) \(clockTime) 播出"
    }

    /// Compact label for the poster corner.
    public func shortLabel(for calendarWeekday: Int) -> String {
        weekday == calendarWeekday ? clockTime : "\(weekdayName) \(clockTime)"
    }

    /// Sort within a broadcast day. After-midnight slots sort after late-evening
    /// slots; a rare previous-day local slot sorts before the day's first slot.
    public func sortMinutes(for calendarWeekday: Int) -> Int {
        let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        let delta = (weekday - calendarWeekday + 7) % 7
        switch delta {
        case 1: return minutes + 24 * 60
        case 6: return minutes - 24 * 60
        default: return minutes
        }
    }

    public var isEnded: Bool {
        guard let end else { return false }
        return end <= .now
    }
}

public struct DirectBgmlistClient: Sendable {
    public static let endpoint = URL(string: "https://bgmlist.com/api/v1/bangumi/onair")!
    private let http: DirectHTTP

    public init(http: DirectHTTP = DirectHTTP()) {
        self.http = http
    }

    /// Returns the `(year, quarter)` (1..4) in Beijing time for `date`.
    public static func seasonCode(
        for date: Date,
        timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai")!
    ) -> (year: Int, quarter: Int) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month], from: date)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1
        let quarter = ((max(1, min(12, month)) - 1) / 3) + 1
        return (year, quarter)
    }

    public static func archiveEndpoint(year: Int, quarter: Int) -> URL {
        URL(string: "https://bgmlist.com/api/v1/bangumi/archive/\(year)q\(quarter)")!
    }

    /// Archive endpoints relevant around `date`: always the current quarter,
    /// plus the next quarter during the final 18 days of a quarter (for upcoming
    /// season premieres) and the previous quarter during the first 14 days (for
    /// carryover cour-2 shows).
    public static func relevantArchiveEndpoints(
        for date: Date,
        timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai")!
    ) -> [URL] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        let quarter = ((max(1, min(12, month)) - 1) / 3) + 1

        var urls: [URL] = [archiveEndpoint(year: year, quarter: quarter)]
        let quarterStartMonth = (quarter - 1) * 3 + 1
        let quarterEndMonth = quarterStartMonth + 2

        if month == quarterStartMonth && day <= 14 {
            let prevQ = quarter == 1 ? 4 : quarter - 1
            let prevY = quarter == 1 ? year - 1 : year
            urls.append(archiveEndpoint(year: prevY, quarter: prevQ))
        }
        if month == quarterEndMonth && day >= 13 {
            let nextQ = quarter == 4 ? 1 : quarter + 1
            let nextY = quarter == 4 ? year + 1 : year
            urls.append(archiveEndpoint(year: nextY, quarter: nextQ))
        }
        return urls
    }

    public func schedule() async throws -> BgmlistSchedule {
        let data = try await http.get(Self.endpoint, maxBytes: 2 * 1024 * 1024)
        return try JSONDecoder().decode(BgmlistSchedule.self, from: data)
    }

    /// Fetches the live `onair` feed together with the current (and adjacent
    /// transition-window) seasonal archives so newly announced / upcoming
    /// seasonal shows get full broadcast clocks and premiere timestamps even
    /// before their first episode airs.
    public func fullSchedule(asOf date: Date = .now) async throws -> BgmlistSchedule {
        let endpoints = [Self.endpoint] + Self.relevantArchiveEndpoints(for: date)
        let http = self.http
        let results: [(index: Int, schedule: BgmlistSchedule?, error: (any Error)?)] = await withTaskGroup(
            of: (Int, BgmlistSchedule?, (any Error)?).self
        ) { group in
            for (index, url) in endpoints.enumerated() {
                group.addTask {
                    do {
                        let data = try await http.get(url, maxBytes: 4 * 1024 * 1024)
                        let decoded = try JSONDecoder().decode(BgmlistSchedule.self, from: data)
                        return (index, decoded, nil)
                    } catch {
                        return (index, nil, error)
                    }
                }
            }
            var collected: [(Int, BgmlistSchedule?, (any Error)?)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        let schedules = results.compactMap(\.schedule)
        if let first = schedules.first {
            return schedules.dropFirst().reduce(first) { $0.merged(with: $1) }
        }
        throw results.compactMap(\.error).first ?? DirectServiceError("无法获取放送时刻表。")
    }
}
