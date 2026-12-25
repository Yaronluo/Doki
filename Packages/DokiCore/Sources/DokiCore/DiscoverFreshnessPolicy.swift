import Foundation

/// Freshness rule for persisted Discover ranking snapshots.
///
/// A snapshot is fresh only when it has a timestamp, is not older than two
/// hours, and belongs to the same Discovery calendar day as `now`.
public enum DiscoverFreshnessPolicy {
    public static let snapshotFreshLifetime: TimeInterval = 2 * 3600

    public static func isSnapshotFresh(_ updatedAt: Date?, at now: Date = .now) -> Bool {
        guard let updatedAt else { return false }
        let age = now.timeIntervalSince(updatedAt)
        guard age >= 0, age < snapshotFreshLifetime else { return false }
        return DiscoveryPolicy.day(updatedAt) == DiscoveryPolicy.day(now)
    }
}
