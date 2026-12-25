import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAppCore

/// Shared by the SwiftUI facts layer and the UIKit wall's interruptible spring.
enum PosterPreviewMotion {
    static let duration = 0.42
    static let damping = 0.88
    static var transition: AnyTransition { .opacity.combined(with: .offset(y: 20)) }
    static func animation(reduced: Bool) -> Animation? {
        reduced ? nil : .spring(response: duration, dampingFraction: damping)
    }
}

/// One presentation and input contract for ordinary work posters. The native
/// wall continues to own focus and viewport; this layer adds read-only facts.
struct PosterPreviewWall: View {
    @Bindable var model: AppModel
    let tab: AppTab
    var sections: [TVWallSection]
    var active: Bool
    var focusID: String?
    var systemUp = false
    var prefersInitialFocus = true
    var bottomReserve: CGFloat = 50
    var normalTopInset: CGFloat = 90
    var fixedViewport = false
    var localPreview: Binding<String?>? = nil
    var drawsBackdrop = false
    var onFocus: (String) -> Void
    var onBoundary: (TVWallNavigation.Direction) -> Void
    var onViewport: (Bool) -> Void = { _ in }

    private var previewID: String? {
        if let localPreview { return localPreview.wrappedValue }
        return model.posterPreviewIDs[tab]
    }
    private var subject: Subject? { previewID.flatMap { model.subject(id: $0) } }

    var body: some View {
        // Keep the page wall out of the focus graph while the rail owns input.
        // Closing Right otherwise redistributes onto a nearby upper cell.
        let wallActive = active && !model.navigationExpanded
        ZStack(alignment: .topLeading) {
            if drawsBackdrop {
                DokiHeroBackdrop(
                    subject: subject,
                    wideState: subject.map { model.wideArtworkState(for: $0) },
                    frosted: subject == nil
                ).ignoresSafeArea()
            }
            TVContentWall(sections: subject == nil ? sections : sections.posterPreviewSections, active: wallActive, focusID: focusID,
                preview: subject != nil, systemUp: systemUp && subject == nil,
                prefersInitialFocus: prefersInitialFocus, bottomReserve: bottomReserve,
                normalTopInset: normalTopInset,
                fixedViewport: fixedViewport && subject == nil,
                onFocus: { id in
                    onFocus(id)
                    guard previewID != nil else { return }
                    let target = sections.lazy.flatMap(\.items).first { $0.id == id }?.previewSubjectID
                    setPreview(target)
                }, onBoundary: { direction in
                    // At the first poster row Up stays in the preview. Down
                    // can still request the next page through the page owner.
                    if previewID != nil && direction == .up { return }
                    onBoundary(direction)
                }, onViewport: onViewport)
            if let subject {
                PosterPreviewStage(
                    subject: subject,
                    synopsis: model.displaySynopsis(for: subject),
                    isSynopsisLoading: model.isSynopsisResolving(for: subject),
                    identifierPrefix: "\(tab.rawValue)-preview"
                )
                    .allowsHitTesting(false)
                    .transition(PosterPreviewMotion.transition)
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .onExitCommand(perform: previewID != nil && !model.navigationExpanded
            ? { setPreview(nil) } : nil)
        .task(id: previewID) {
            guard let subject, subject.isRealCatalog else { return }
            await model.preparePosterPreview(subject.id)
        }
        .task(id: subject.map { "\($0.id)|\(model.wideArtworkTriggerKey(for: $0.id))" } ?? "") {
            guard let subject, subject.isRealCatalog else { return }
            await model.prepareWideArtwork(subject.id)
        }
        .task(id: subject.map { "\($0.id)|\(model.tmdbLanguage)" } ?? "") {
            guard let subject, model.needsChineseSynopsis(for: subject) else { return }
            await model.enrichSubjectMetadataIfNeeded(subject.id)
        }
        .onChange(of: sections.flatMap(\.items).compactMap(\.previewSubjectID)) { _, ids in
            if let previewID, !ids.contains(previewID), active {
                setPreview(nil)
            }
        }
    }

    private func setPreview(_ id: String?) {
        if let localPreview {
            let reduced = UIAccessibility.isReduceMotionEnabled
                || ProcessInfo.processInfo.arguments.contains("--demo-reduce-motion")
            withAnimation(PosterPreviewMotion.animation(reduced: reduced)) { localPreview.wrappedValue = id }
        } else { model.setPosterPreview(id, in: tab) }
    }
}

extension AppModel {
    func setPosterPreview(_ id: String?, in tab: AppTab) {
        guard posterPreviewIDs[tab] != id else { return }
        let reduced = UIAccessibility.isReduceMotionEnabled
            || ProcessInfo.processInfo.arguments.contains("--demo-reduce-motion")
        withAnimation(PosterPreviewMotion.animation(reduced: reduced)) {
            posterPreviewIDs[tab] = id
            if tab == .search { searchRestoresPosterFocus = true }
        }
    }

    func selectPoster(_ subject: Subject, in tab: AppTab) {
        guard posterPreviewIDs[tab] != nil else {
            setPosterPreview(subject.id, in: tab)
            return
        }
        posterPreviewIDs[tab] = subject.id
        transitionSourceID = nil
        var transaction = Transaction(); transaction.disablesAnimations = true
        withTransaction(transaction) {
            switch tab {
            case .library: libraryPath.append(.subject(subject.id))
            case .calendar: calendarPath.append(.subject(subject.id))
            case .search: searchPath.append(.subject(subject.id))
            case .profile: profilePath.append(.subject(subject.id))
            case .discover: discoverPath.append(.subject(subject.id))
            case .catalog: catalogPath.append(.subject(subject.id))
            case .settings: break
            }
        }
    }
}

// Keep every logical poster row available to the shared UIKit focus host.
// Page controls and their decorative backgrounds belong to the normal wall.
extension Array where Element == TVWallSection {
    var posterPreviewSections: [TVWallSection] {
        compactMap { section in
            var preview = section
            preview.items = section.items.filter { $0.previewSubjectID != nil }
            guard !preview.items.isEmpty else { return nil }
            preview.background = nil
            preview.header = nil
            preview.headerHeight = 0
            return preview
        }
    }
}
