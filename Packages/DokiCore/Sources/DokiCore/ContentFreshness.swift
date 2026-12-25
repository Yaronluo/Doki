import Foundation

public enum ContentResource: String, Sendable, CaseIterable, Hashable {
    case popular, recommendations, calendar, account, detail, search
    public var lifetime: TimeInterval {
        switch self {
        case .popular, .detail: 3600
        case .recommendations: 12 * 3600
        case .calendar: 6 * 3600
        case .account, .search: 300
        }
    }
    public static func retryDelay(failures: Int) -> TimeInterval {
        min(300, 5 * pow(2, Double(min(6, max(0, failures - 1)))))
    }
    public static func responseLifetime(path: String) -> TimeInterval {
        if path.contains("calendar") { return 6 * 3600 }
        if path.contains("discover/search") { return 6 * 3600 }
        if path.contains("search") { return 300 }
        if path.contains("persons") || path.contains("characters") { return 86400 }
        return 3600
    }
    public func isFresh(_ date: Date?, at now: Date) -> Bool {
        guard let date else { return false }
        let age = now.timeIntervalSince(date)
        guard age >= 0, age < lifetime else { return false }
        if self == .calendar { return DiscoveryPolicy.day(date) == DiscoveryPolicy.day(now) }
        return true
    }
}

/// Request context follows structured child tasks, so one failing resource does
/// not invalidate the freshness of unrelated concurrent reads.
public enum CatalogReadScope {
    @TaskLocal public static var resource: ContentResource?
}
