import Foundation
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct PhoneMacArtworkCacheController: ArtworkCacheControlling {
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

extension AppearanceMode {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}
