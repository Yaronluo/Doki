import Foundation
import SwiftUI
import UIKit
import DokiCore
import DokiPlayback
import DokiUI
import DokiAppCore

@MainActor
private final class TVBackgroundTaskRunner: BackgroundTaskRunning {
    func run(name: String, operation: @escaping @MainActor () async -> Void) {
        var taskID: UIBackgroundTaskIdentifier = .invalid
        taskID = UIApplication.shared.beginBackgroundTask(withName: name) {
            if taskID != .invalid {
                UIApplication.shared.endBackgroundTask(taskID)
                taskID = .invalid
            }
        }
        Task { @MainActor in
            await operation()
            if taskID != .invalid {
                UIApplication.shared.endBackgroundTask(taskID)
                taskID = .invalid
            }
        }
    }
}

struct TVArtworkCacheController: ArtworkCacheControlling {
    @MainActor
    func installRouting(policy: BangumiRoutePolicy) {
        DokiArtworkRouting.install(policy: policy)
    }

    @MainActor
    func resetHostPreference() {
        DokiArtworkView.resetHostPreference()
    }

    @MainActor
    func prefetch(_ url: URL, pixelLimit: Int) async throws {
        try await DokiArtworkView.prefetch(url, pixelLimit: pixelLimit)
    }

    @MainActor
    func prefetch(_ url: URL, orientation: ArtworkOrientation) async throws {
        try await DokiArtworkView.prefetch(url, orientation: orientation)
    }

    @MainActor
    func prefetchTitleLogo(_ url: URL) async throws {
        try await DokiArtworkView.prefetchTitleLogo(url)
    }

    @MainActor
    func prefetchToDisk(_ url: URL) async {
        await DokiArtworkView.prefetchToDisk(url)
    }

    @MainActor
    func clearMemoryCache() {
        DokiArtworkView.clearMemoryCache()
    }
}

extension PlatformEnvironment {
    static func tvOS() -> PlatformEnvironment {
        PlatformEnvironment(
            credentialStore: KeychainCredentialStore.tvShared,
            artworkCache: TVArtworkCacheController(),
            resources: MainBundleResourceProvider(),
            snapshotWriter: AppGroupSnapshotWriter(),
            transportFactory: URLSessionBangumiTransportFactory(),
            mediaInspector: NativeSourceMediaInspectorAdapter(),
            clientTokenName: "Doki TV",
            builtInConfig: PlatformEnvironment.resolvedAppBuiltInConfig(),
            backgroundTaskRunner: TVBackgroundTaskRunner()
        )
    }
}

extension AppearanceMode {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}
