import Foundation
import Testing
@testable import DokiCore

@Suite("Discover freshness policy")
struct DiscoverFreshnessPolicyTests {
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        DiscoveryPolicy.calendar.date(
            from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        )!
    }

    @Test func freshOnlyWithinTwoHoursAndSameDiscoveryDay() {
        let now = date(2026, 12, 15, 10, 0)

        #expect(DiscoverFreshnessPolicy.isSnapshotFresh(nil, at: now) == false)
        #expect(DiscoverFreshnessPolicy.isSnapshotFresh(now, at: now) == true)
        #expect(DiscoverFreshnessPolicy.isSnapshotFresh(now.addingTimeInterval(-7199), at: now) == true)
        #expect(DiscoverFreshnessPolicy.isSnapshotFresh(now.addingTimeInterval(-7200), at: now) == false)
        #expect(DiscoverFreshnessPolicy.isSnapshotFresh(now.addingTimeInterval(-86400), at: now) == false)
        #expect(DiscoverFreshnessPolicy.isSnapshotFresh(now.addingTimeInterval(1), at: now) == false)

        // One hour old, but yesterday in the Asia/Shanghai Discovery calendar.
        let justAfterMidnight = date(2026, 12, 15, 0, 30)
        let previousDay = date(2026, 12, 14, 23, 30)
        #expect(DiscoverFreshnessPolicy.isSnapshotFresh(previousDay, at: justAfterMidnight) == false)
    }
}
