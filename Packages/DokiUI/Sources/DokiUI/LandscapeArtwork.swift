import SwiftUI
import DokiCore

/// Fills a landscape viewport with the work's wide artwork. While the canonical
/// 16:9 image is resolving or loading, it shows the Doki Cel shimmer instead of
/// flashing a vertical poster crop; a portrait is only used once the wide image
/// is confirmed unavailable or failed.
public struct DokiLandscapeArtwork: View {
    private let subject: Subject
    private let explicitRemoteURL: URL?
    private let usesExplicitSource: Bool
    private let wideState: WideArtworkState?
    private static let backdropPixelLimit = 780
    @State private var loadedBackdrop: (subjectID: String, image: PlatformImage)?
    @State private var loadedBackdropKey: String?
    @State private var landscapeLoadFailed = false
    @State private var landscapeFailureKey = ""
    @State private var revealSettled = false
    @Environment(\.dokiReduceMotion) private var reduceMotion

    public init(subject: Subject) {
        self.subject = subject
        self.explicitRemoteURL = nil
        self.usesExplicitSource = false
        self.wideState = nil
    }

    /// Uses an already-resolved 16:9 artwork source. `nil` means the caller is
    /// still resolving it, so the view shows the Cel shimmer instead of a
    /// second, different image.
    public init(subject: Subject, wideURL: URL?) {
        self.subject = subject
        self.explicitRemoteURL = wideURL
        self.usesExplicitSource = true
        self.wideState = nil
    }

    /// Takes the canonical wide-artwork decision directly.
    public init(subject: Subject, wideState: WideArtworkState) {
        self.subject = subject
        self.explicitRemoteURL = wideState.previewURL
        self.usesExplicitSource = true
        self.wideState = wideState
    }

    private var url: URL? {
        usesExplicitSource ? explicitRemoteURL : subject.backdropURL
    }

    public var body: some View {
        let url = self.url
        let loadKey = "\(subject.id)|\(url?.absoluteString ?? "none")"
        let cached = url.flatMap {
            DokiArtworkView.cachedImage(at: $0, pixelLimit: Self.backdropPixelLimit)
        }
        let previous = url != nil && loadedBackdropKey == loadKey && loadedBackdrop?.subjectID == subject.id
            ? loadedBackdrop?.image
            : nil
        let local = subject.backdropAsset.flatMap { PlatformImage.dokiNamed($0) }
        let backdrop = [cached, previous, local].compactMap { $0 }.first(where: Self.isLandscape)
        let loadFailed = landscapeLoadFailed && landscapeFailureKey == loadKey
        let isResolving = wideState == .resolving
        let showsShimmer = isResolving || (url != nil && !loadFailed)
        let asyncLoaded = previous != nil && loadedBackdropKey == loadKey
        let settled = !asyncLoaded || revealSettled || reduceMotion

        GeometryReader { geometry in
            ZStack {
                if let backdrop {
                    Image(platformImage: backdrop)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .scaleEffect(settled ? 1.0 : 1.02)
                        .opacity(settled ? 1.0 : 0.0)
                        .id(loadKey)
                        .transition(.opacity)
                        .onAppear {
                            guard asyncLoaded, !reduceMotion, !revealSettled else { return }
                            withAnimation(.easeOut(duration: 0.24)) {
                                revealSettled = true
                            }
                        }
                } else if showsShimmer {
                    DokiCelShimmerSurface(accentHex: subject.accentHex)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .transition(.opacity)
                } else {
                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        remoteURL: subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: DokiArtworkView.cardPosterPixelLimit
                    )
                    .id(subject.id)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
        .task(id: loadKey) {
            await loadBackdrop(url: url, key: loadKey, cached: cached)
        }
    }

    private func loadBackdrop(url: URL?, key: String, cached: PlatformImage?) async {
        if landscapeFailureKey != key {
            landscapeLoadFailed = false
            landscapeFailureKey = ""
        }
        if loadedBackdropKey != key {
            loadedBackdrop = nil
            loadedBackdropKey = nil
        }
        guard let url else { return }
        if let cached, Self.isLandscape(cached) { return }
        let replacement = try? await DokiArtworkView.loadImage(
            at: url,
            pixelLimit: Self.backdropPixelLimit
        )
        guard !Task.isCancelled else { return }
        guard let replacement, Self.isLandscape(replacement) else {
            landscapeLoadFailed = true
            landscapeFailureKey = key
            return
        }
        revealSettled = false
        if reduceMotion {
            loadedBackdrop = (subject.id, replacement)
            loadedBackdropKey = key
            revealSettled = true
        } else {
            withAnimation(.easeOut(duration: 0.24)) {
                loadedBackdrop = (subject.id, replacement)
                loadedBackdropKey = key
            }
        }
    }

    private static func isLandscape(_ image: PlatformImage) -> Bool {
        ArtworkOrientation.backdrop.accepts(width: image.size.width, height: image.size.height)
    }
}
