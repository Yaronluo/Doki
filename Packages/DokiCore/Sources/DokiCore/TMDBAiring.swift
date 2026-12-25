import Foundation

/// TMDB airing snapshot fetched with episode stills (izuko `TmdbAiring`).
/// Bangumi remains the primary schedule; this corrects “未开播” when dates are missing.
public struct TMDBAiring: Codable, Sendable, Hashable {
    /// Calendar day the snapshot was taken (`YYYY-MM-DD`).
    public var fetchedOn: String?
    /// Show marked Ended / Canceled on TMDB.
    public var showEnded: Bool
    /// Air dates for the subject’s own season window (nullable slots preserved).
    public var seasonAirDates: [String?]?
    /// Next main-season premiere day, if known.
    public var nextSeasonAirDate: String?
    public var movie: Bool

    public init(
        fetchedOn: String? = nil,
        showEnded: Bool = false,
        seasonAirDates: [String?]? = nil,
        nextSeasonAirDate: String? = nil,
        movie: Bool = false
    ) {
        self.fetchedOn = fetchedOn
        self.showEnded = showEnded
        self.seasonAirDates = seasonAirDates
        self.nextSeasonAirDate = nextSeasonAirDate
        self.movie = movie
    }

    public enum Kind: String, Sendable, Hashable {
        case upcoming
        case onAir
        case completed

        public var title: String {
            switch self {
            case .upcoming: "未开播"
            case .onAir: "连载中"
            case .completed: "已完结"
            }
        }
    }

    private static let settleDays = 14
    private static let refreshDays = 3

    public static func todayString(now: Date = .now) -> String {
        dayFormatter.string(from: now)
    }

    /// Derive a display kind; nil means keep Bangumi’s conclusion.
    public func kind(today: String = todayString(), subjectEpisodeCount: Int) -> Kind? {
        if showEnded { return .completed }
        guard let season = seasonAirDates, !season.isEmpty else { return nil }
        func aired(_ date: String?) -> Bool {
            guard let date, date.count == 10 else { return false }
            return date <= today
        }
        if movie {
            guard let date = season.first else { return nil }
            return aired(date) ? .completed : .upcoming
        }
        if subjectEpisodeCount > season.count { return nil }
        let window = subjectEpisodeCount > 0 ? Array(season.prefix(subjectEpisodeCount)) : season
        let airedCount = window.filter(aired).count
        if airedCount == 0 {
            return window.contains(where: { $0 != nil }) ? .upcoming : nil
        }
        if aired(nextSeasonAirDate) { return .completed }
        if airedCount < window.count { return .onAir }
        if subjectEpisodeCount > 0 { return .completed }
        let distinct = Set(window.compactMap { $0 })
        if distinct.count == 1 { return .completed }
        if let newest = window.compactMap({ $0 }).max(),
           let settle = Self.shiftDay(today, by: -Self.settleDays),
           newest <= settle {
            return .completed
        }
        return .onAir
    }

    /// Refresh when we still cannot prove “already aired” and the snapshot is stale.
    public func needsRefresh(today: String = todayString()) -> Bool {
        if showEnded { return false }
        guard let season = seasonAirDates else { return false }
        if season.contains(where: { date in
            guard let date, date.count == 10 else { return false }
            return date <= today
        }) { return false }
        guard let fetched = fetchedOn, fetched.count == 10,
              let days = Self.dayDistance(from: fetched, to: today) else { return true }
        return days >= Self.refreshDays
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()

    private static func shiftDay(_ value: String, by days: Int) -> String? {
        guard let date = dayFormatter.date(from: value),
              let shifted = Calendar(identifier: .gregorian)
                .date(byAdding: .day, value: days, to: date) else { return nil }
        return dayFormatter.string(from: shifted)
    }

    private static func dayDistance(from: String, to: String) -> Int? {
        guard let left = dayFormatter.date(from: from),
              let right = dayFormatter.date(from: to) else { return nil }
        return Calendar(identifier: .gregorian).dateComponents([.day], from: left, to: right).day
    }
}
