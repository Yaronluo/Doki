import Foundation
import DokiCore
import DokiUI

/// Configures Bangumi image routing for tvOS / iOS / macOS shells.
@MainActor
enum DokiArtworkRouting {
    static func install(policy: BangumiRoutePolicy) {
        DokiArtworkView.primaryImageURLProvider = { policy.preferredImageURL($0) }
        DokiArtworkView.alternateImageURLProvider = { policy.alternateImageURL($0) }
        DokiArtworkView.strictPrimaryImageRouting = { url in
            guard policy.currentMode == .official,
                  let host = url.host?.lowercased(),
                  policy.knownImageHosts.contains(host) else { return false }
            return true
        }
        DokiArtworkView.additionalImageCandidatesProvider = nil
        DokiArtworkView.imageTransportProvider = nil
    }
}
