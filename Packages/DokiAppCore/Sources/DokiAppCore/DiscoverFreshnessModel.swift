import Foundation
import DokiCore

public extension AppModel {
    /// Arms the short freshness gate window when stale yesterday rankings were
    /// staged during restore. Fixture runs never gate.
    func armDiscoverFreshnessGateIfNeeded() {
        guard !usesFixtures, isDiscoverFreshnessGating else { return }
        guard discoverFreshnessGateTask == nil else { return }
        let window = discoverFreshnessGateWindow
        discoverFreshnessGateTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: window)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.discoverFreshnessGateTask = nil
            self.releaseStaleDiscoverBackups()
        }
    }

    /// Fresh popular IDs arrived: publish them and discard every stale staged backup.
    func completeDiscoverFreshnessGateWithFreshPopular() {
        guard !usesFixtures else {
            clearDiscoverFreshnessGate()
            return
        }
        discoverFreshnessGateTask?.cancel()
        discoverFreshnessGateTask = nil
        stalePopularBackup = nil
        staleDiscoveryShelvesBackup = nil
        staleDarkHorseBackup = nil
        isDiscoverFreshnessGating = false
    }

    /// Timeout or popular failure: release any staged stale rankings that were
    /// not already replaced by fresh data so offline users still see cached lists.
    func releaseStaleDiscoverBackups() {
        discoverFreshnessGateTask?.cancel()
        discoverFreshnessGateTask = nil
        guard !usesFixtures else {
            stalePopularBackup = nil
            staleDiscoveryShelvesBackup = nil
            staleDarkHorseBackup = nil
            isDiscoverFreshnessGating = false
            return
        }
        if catalogPopular.isEmpty, let backup = stalePopularBackup, !backup.isEmpty {
            for id in backup { applyDiscoveryArtworkSeed(id) }
            catalogPopular = backup
        }
        if discoveryShelves.isEmpty, let backup = staleDiscoveryShelvesBackup, !backup.isEmpty {
            discoveryShelves = backup
        }
        if curatedDarkHorseIDs.isEmpty, let backup = staleDarkHorseBackup, !backup.isEmpty {
            curatedDarkHorseIDs = backup
        }
        stalePopularBackup = nil
        staleDiscoveryShelvesBackup = nil
        staleDarkHorseBackup = nil
        isDiscoverFreshnessGating = false
    }

    /// Popular refresh failed before the timeout: release cached lists immediately.
    func failDiscoverFreshnessGateIfNeeded() {
        guard isDiscoverFreshnessGating else { return }
        releaseStaleDiscoverBackups()
    }

    func clearDiscoverFreshnessGate() {
        discoverFreshnessGateTask?.cancel()
        discoverFreshnessGateTask = nil
        stalePopularBackup = nil
        staleDiscoveryShelvesBackup = nil
        staleDarkHorseBackup = nil
        isDiscoverFreshnessGating = false
    }
}
