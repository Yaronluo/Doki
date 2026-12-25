#if os(iOS)
import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

fileprivate struct IOSHeroBlend {
    let base: Int
    let incoming: Int
    let fraction: Double
}

/// Per-frame offsets are observed only by the artwork, page theme and rank fills.
@MainActor
@Observable
fileprivate final class IOSHeroPagerState {
    var activeHeroID: String?
    var scrollPosition: CGFloat?

    func activeIndex(in subjects: [Subject]) -> Int {
        subjects.firstIndex { $0.id == activeHeroID } ?? 0
    }

    func activeSubject(in subjects: [Subject]) -> Subject? {
        subjects.first { $0.id == activeHeroID } ?? subjects.first
    }

    func blend(in subjects: [Subject], reduceMotion: Bool) -> IOSHeroBlend? {
        guard !reduceMotion, subjects.count > 1, let scrollPosition else { return nil }
        let lower = Int(scrollPosition.rounded(.down))
        return IOSHeroBlend(
            base: lower % subjects.count,
            incoming: (lower + 1) % subjects.count,
            fraction: Double(scrollPosition - CGFloat(lower))
        )
    }
}

@MainActor
@Observable
private final class IOSDiscoverScrollState {
    var showScrollEdge = false

    func update(_ offset: CGFloat) {
        let next = offset > (showScrollEdge ? 196 : 220)
        if showScrollEdge != next { showScrollEdge = next }
    }
}

/// Keeps hero carousel tap targets free of UIKit/SwiftUI press dimming so
/// touching down to swipe horizontally never fades a dark logo into its glow.
private struct IOSHeroNoDimButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

private struct IOSDiscoverTopScrollEdgeModifier: ViewModifier {
    let scroll: IOSDiscoverScrollState

    func body(content: Content) -> some View {
        // Keep the top hero full-bleed with zero scroll-edge hollow cutout at
        // rest, then let iOS 26's native soft edge feather gently once scrolled
        // past the hero — matching Detail, Studio, Broadcast, Catalog, and My.
        content
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollEdgeEffectHidden(!scroll.showScrollEdge, for: .top)
    }
}

struct IOSDiscoverView: View {
    @Bindable var model: AppModel
    var zoomNamespace: Namespace.ID
    var zoomCoordinator: IOSZoomCoordinator
    var onOpenAIChat: () -> Void = {}

    // Discover shares the same always-immersive jewel-tone dark poster canvas
    // as Subject Detail so hero swipes and zoom transitions stay color-matched.
    private var scheme: ColorScheme { .dark }
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var heroPager = IOSHeroPagerState()
    @State private var scroll = IOSDiscoverScrollState()
    @State private var hasAppeared = false
    @State private var showRandomBox = false
    @State private var randomBoxPick: DiscoveryRandomPick?
    @State private var showLayoutEditor = false

    private var heroSubjects: [Subject] {
        model.discoverHeroSubjects
    }

    private var activeHeroSubject: Subject? {
        heroPager.activeSubject(in: heroSubjects)
    }

    var body: some View {
        GeometryReader { geometry in
            let heroHeight = IOSHeroArtworkMetrics.heroHeight(forWidth: geometry.size.width)
            let heroStageHeight = IOSHeroArtworkMetrics.discoverHeroStageHeight(forWidth: geometry.size.width)
            #if DEBUG
            if model.usesFixtures, ProcessInfo.processInfo.arguments.contains("--demo-reveal-dark-horses") {
                ScrollViewReader { proxy in
                    discoverContent(heroHeight: heroHeight, heroStageHeight: heroStageHeight)
                        .onAppear { proxy.scrollTo(DiscoverySectionID.darkHorses, anchor: .center) }
                }
            } else {
                discoverContent(heroHeight: heroHeight, heroStageHeight: heroStageHeight)
            }
            #else
            discoverContent(heroHeight: heroHeight, heroStageHeight: heroStageHeight)
            #endif
        }
    }

    private func discoverContent(heroHeight: CGFloat, heroStageHeight: CGFloat) -> some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: IOSMetrics.sectionSpacing) {
                    if heroSubjects.isEmpty {
                        if model.popularError == nil || model.isDiscoverFreshnessGating {
                            DokiCelHeroStage(isReady: false, failed: false, graceDuration: 0) {
                                Color.clear
                            }
                            .frame(height: heroStageHeight)
                            .mask {
                                LinearGradient(
                                    stops: [
                                        .init(color: .black, location: 0.0),
                                        .init(color: .black, location: 0.68),
                                        .init(color: .clear, location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                            .accessibilityHidden(true)
                        } else {
                            Color.clear.frame(height: 112)
                        }
                    } else {
                        ZStack(alignment: .top) {
                            IOSHeroArtworkBackground(model: model, subjects: heroSubjects, pager: heroPager)
                                .frame(height: heroHeight)
                                .visualEffect { content, proxy in
                                    let minY = proxy.frame(in: .scrollView).minY
                                    let pull = reduceMotion ? 0 : max(0, minY)
                                    let scale = heroHeight > 0 ? (1 + pull / heroHeight) : 1
                                    return content.scaleEffect(scale, anchor: .bottom)
                                }

                            IOSHeroPagerView(
                                model: model,
                                subjects: heroSubjects,
                                pager: heroPager,
                                height: heroStageHeight,
                                zoomCoordinator: zoomCoordinator
                            )
                        }
                        .frame(height: heroStageHeight)
                    }

                    IOSDiscoverSectionsView(
                        model: model,
                        zoomNamespace: zoomNamespace,
                        zoomCoordinator: zoomCoordinator,
                        pager: heroPager,
                        heroSubjects: heroSubjects,
                        onOpenRandomBox: {
                            randomBoxPick = model.pickDiscoveryRandomBox()
                            showRandomBox = true
                        },
                        onOpenLayoutEditor: {
                            showLayoutEditor = true
                        }
                    )
                }
                .padding(.bottom, 96)
            }
            .ignoresSafeArea(edges: .top)
            .modifier(IOSDiscoverTopScrollEdgeModifier(scroll: scroll))
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, offset in
                scroll.update(offset)
            }
            .background {
                IOSHeroThemeBackground(pager: heroPager, subjects: heroSubjects)
                    .ignoresSafeArea(.container, edges: .vertical)
                    .allowsHitTesting(false)
            }
        }
        // Keep the native navigation bar visible with a transparent background
        // so Discover matches Detail/Studio/Broadcast/Catalog/My: zero opaque
        // slab on scroll, native iOS 26 soft scroll-edge feathering, and stable
        // toolbar chrome across interactive push/pop zoom transitions.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                IOSAIToolbarButton(
                    persona: model.ai.activePersona,
                    isStreaming: model.ai.isStreaming,
                    accessibilityLabel: "看板娘",
                    accessibilityIdentifier: "ios-discover-open-ai-chat",
                    action: onOpenAIChat
                )
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("discover-root")
        .sheet(isPresented: $showRandomBox) {
            SharedRandomBoxSheet(model: model, initialPick: randomBoxPick) { subject in
                model.discoverPath.append(AppRoute.subject(subject.id))
            }
        }
        .sheet(isPresented: $showLayoutEditor) {
            SharedDiscoverLayoutSheet(model: model)
        }
        .task {
            if !hasAppeared {
                hasAppeared = true
                if model.usesFixtures {
                    await model.refreshDiscoveryCuration()
                }
            }
            if heroPager.activeHeroID == nil {
                heroPager.activeHeroID = heroSubjects.first?.id
            }
        }
        .task(id: model.popularSubjects.isEmpty) {
            guard !model.usesFixtures, !model.popularSubjects.isEmpty else { return }
            await model.refreshDiscoveryCuration()
        }
        .task(id: heroSubjects.map(\.id)) {
            let ids = heroSubjects.map(\.id)
            if heroPager.activeHeroID == nil || !ids.contains(heroPager.activeHeroID ?? "") {
                heroPager.activeHeroID = ids.first
            }
        }
        .task(id: activeHeroSubject?.id) {
            guard let activeHeroSubject else { return }
            async let artwork: Void = model.prepareDiscoveryArtwork(activeHeroSubject.id)
            await model.prepareDiscoveryPortrait(activeHeroSubject.id)
            await artwork
            if let logo = (model.subject(id: activeHeroSubject.id) ?? activeHeroSubject).titleLogoURL {
                try? await DokiArtworkView.prefetchTitleLogo(logo)
            }
            guard !Task.isCancelled, heroSubjects.count > 1 else { return }
            let idx = heroPager.activeIndex(in: heroSubjects)
            let neighborIndices = [
                (idx + 1) % heroSubjects.count,
                (idx - 1 + heroSubjects.count) % heroSubjects.count
            ]
            var seen: Set<String> = [activeHeroSubject.id]
            for neighborIndex in neighborIndices {
                guard !Task.isCancelled, heroSubjects.indices.contains(neighborIndex) else { return }
                let neighbor = heroSubjects[neighborIndex]
                guard seen.insert(neighbor.id).inserted else { continue }
                await model.prepareDiscoveryArtwork(neighbor.id)
                await model.prepareDiscoveryPortrait(neighbor.id)
                if let logo = (model.subject(id: neighbor.id) ?? neighbor).titleLogoURL {
                    try? await DokiArtworkView.prefetchTitleLogo(logo)
                }
            }
        }
        .task(id: "\(activeHeroSubject?.id ?? "")|\(model.tmdbLanguage)|\(model.serviceConfigurationRevision)") {
            guard let activeHeroSubject else { return }
            let ordered = [activeHeroSubject] + heroSubjects.filter { $0.id != activeHeroSubject.id }
            for subject in ordered {
                guard !Task.isCancelled else { return }
                guard model.needsChineseSynopsis(for: subject) else { continue }
                await model.enrichSubjectMetadataIfNeeded(subject.id)
            }
        }
    }

}

fileprivate struct IOSHeroThemeBackground: View {
    let pager: IOSHeroPagerState
    let subjects: [Subject]
    var pullDown: CGFloat = 0
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        let blend = pager.blend(in: subjects, reduceMotion: reduceMotion)
        IOSFullPageThemeBackground(
            subject: blend.map { subjects[$0.base] } ?? pager.activeSubject(in: subjects),
            incomingSubject: blend.map { subjects[$0.incoming] },
            transitionProgress: blend?.fraction ?? 0,
            pullDown: pullDown
        )
    }
}

fileprivate struct IOSHeroPagerView: View {
    let model: AppModel
    let subjects: [Subject]
    let pager: IOSHeroPagerState
    let height: CGFloat
    let zoomCoordinator: IOSZoomCoordinator

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiVisualEffectsLevel) private var effects
    @Environment(\.dokiLoadingAnimationStyle) private var loadingAnimationStyle
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        let current = pager.activeSubject(in: subjects) ?? subjects[0]
        let badgeByID = Dictionary(
            model.discoverHeroLineup.map { ($0.subject.id, $0.badge) },
            uniquingKeysWith: { first, _ in first }
        )
        IOSNativeHeroPager(
            pages: subjects.map {
                IOSHeroPage(
                    subject: $0,
                    synopsis: model.displaySynopsis(for: $0),
                    badge: badgeByID[$0.id],
                    isSynopsisLoading: model.isSynopsisResolving(for: $0)
                )
            },
            selection: current.id,
            appearance: IOSHeroAppearance(
                scheme: scheme,
                pureBlack: pureBlack,
                effects: effects,
                loadingAnimationStyle: loadingAnimationStyle
            ),
            reduceMotion: reduceMotion,
            onScroll: { pager.scrollPosition = $0 },
            onSelect: {
                pager.activeHeroID = $0
                pager.scrollPosition = nil
            },
            open: { subject in
                // Full-bleed edge-to-edge Hero uses native horizontal push/pop
                // rather than zoom so the feathered poster and overlay caption
                // never split or bounce into an artificial rounded clip.
                zoomCoordinator.clear(for: subject.id)
                model.discoverPath.append(AppRoute.subject(subject.id))
            }
        )
        .frame(height: height)
    }
}

struct IOSHeroPage: Equatable {
    let subject: Subject
    let synopsis: String
    let badge: String?
    let isSynopsisLoading: Bool
}

struct IOSHeroAppearance: Equatable {
    let scheme: ColorScheme
    let pureBlack: Bool
    let effects: DokiVisualEffectsLevel
    let loadingAnimationStyle: DokiLoadingAnimationStyle
}

struct IOSNativeHeroPager: UIViewRepresentable {
    let pages: [IOSHeroPage]
    let selection: String
    let appearance: IOSHeroAppearance
    let reduceMotion: Bool
    let onScroll: (CGFloat?) -> Void
    let onSelect: (String) -> Void
    let open: (Subject) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> IOSHeroPagingView {
        let view = IOSHeroPagingView()
        let coordinator = context.coordinator
        view.collection.dataSource = coordinator
        view.collection.delegate = coordinator
        view.pageControl.addTarget(coordinator, action: #selector(Coordinator.choosePage(_:)), for: .valueChanged)
        view.onResize = { [weak coordinator] in coordinator?.resize() }
        view.onMoveToWindow = { [weak coordinator] in coordinator?.settleIfInterrupted() }
        coordinator.view = view
        return view
    }

    func updateUIView(_ view: IOSHeroPagingView, context: Context) {
        context.coordinator.update(self)
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
        private var parent: IOSNativeHeroPager
        private var displayedPages: [IOSHeroPage] = []
        private var displayedAppearance: IOSHeroAppearance?
        private var selectedID: String
        private var programmaticScroll = false
        /// A drag or page-dot move is in flight until `settle` runs.
        private var moving = false
        /// The page that in-flight move is heading for (swipe target or dot page).
        private var heading: Int?
        private var aligning = false
        weak var view: IOSHeroPagingView?

        init(_ parent: IOSNativeHeroPager) {
            self.parent = parent
            selectedID = parent.selection
        }

        private var count: Int { displayedPages.count }
        private var itemCount: Int { count > 1 ? count * 3 : count }
        private var centerPage: Int {
            let index = displayedPages.firstIndex { $0.subject.id == selectedID } ?? 0
            return count > 1 ? count + index : index
        }

        func update(_ parent: IOSNativeHeroPager) {
            self.parent = parent
            applyContentIfIdle()
        }

        private func applyContentIfIdle(syncSelection: Bool = true) {
            guard let view, !view.collection.isDragging, !view.collection.isDecelerating, !programmaticScroll
            else { return }

            let pagesChanged = displayedPages != parent.pages
            let appearanceChanged = displayedAppearance != parent.appearance
            let identifiersChanged = displayedPages.map(\.subject.id) != parent.pages.map(\.subject.id)
            let requestedSelection = parent.selection
            let hasRequestedSelection = parent.pages.contains { $0.subject.id == requestedSelection }
            let externalSelectionChanged = syncSelection && hasRequestedSelection && requestedSelection != selectedID
            guard pagesChanged || appearanceChanged || externalSelectionChanged else { return }

            let previousPages = displayedPages
            displayedPages = parent.pages
            displayedAppearance = parent.appearance
            if !displayedPages.contains(where: { $0.subject.id == selectedID }) {
                selectedID = parent.selection
            } else if externalSelectionChanged {
                selectedID = requestedSelection
            }
            if identifiersChanged {
                view.pageControl.numberOfPages = count
                view.pageControl.currentPage = count > 0 ? centerPage % count : 0
                view.collection.isScrollEnabled = count > 1
                view.collection.reloadData()
                view.collection.layoutIfNeeded()
                resize()
            } else {
                if externalSelectionChanged {
                    align(view.collection, page: centerPage)
                    view.pageControl.currentPage = count > 0 ? centerPage % count : 0
                }
                for cell in view.collection.visibleCells {
                    guard let index = view.collection.indexPath(for: cell) else { continue }
                    let pageIndex = index.item % count
                    if appearanceChanged
                        || !previousPages.indices.contains(pageIndex)
                        || previousPages[pageIndex] != displayedPages[pageIndex] {
                        configure(cell, at: index)
                    }
                }
            }
            let ink: UIColor = parent.appearance.scheme == .dark ? .white : .black
            view.pageControl.currentPageIndicatorTintColor = ink
            view.pageControl.pageIndicatorTintColor = ink.withAlphaComponent(0.35)
        }

        func resize() {
            guard let view, count > 0, view.collection.bounds.width > 0 else { return }
            guard !view.collection.isDragging, !view.collection.isDecelerating else { return }
            programmaticScroll = false
            moving = false
            heading = nil
            align(view.collection, page: centerPage)
            view.pageControl.currentPage = centerPage % count
        }

        private func align(_ scrollView: UIScrollView, page: Int) {
            aligning = true
            defer { aligning = false }
            scrollView.setContentOffset(CGPoint(x: CGFloat(page) * scrollView.bounds.width, y: 0), animated: false)
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            itemCount
        }

        func collectionView(
            _ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath
        ) -> CGSize {
            collectionView.bounds.size
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "hero", for: indexPath)
            configure(cell, at: indexPath)
            return cell
        }

        private func configure(_ cell: UICollectionViewCell, at indexPath: IndexPath) {
            let page = displayedPages[indexPath.item % count]
            let appearance = parent.appearance
            cell.contentConfiguration = UIHostingConfiguration { [weak self] in
                Button {
                    self?.parent.open(page.subject)
                } label: {
                    IOSHeroCaption(page: page)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IOSHeroNoDimButtonStyle())
                .accessibilityLabel(page.subject.title)
                .accessibilityHint("查看详情")
                .accessibilityIdentifier("hero-detail-button")
                .environment(\.colorScheme, appearance.scheme)
                .environment(\.dokiPureBlackDark, appearance.pureBlack)
                .environment(\.dokiVisualEffectsLevel, appearance.effects)
                .environment(\.dokiLoadingAnimationStyle, appearance.loadingAnimationStyle)
            }
            .margins(.all, 0)
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            programmaticScroll = false
            moving = true
            heading = nil
        }

        func scrollViewWillEndDragging(
            _ scrollView: UIScrollView,
            withVelocity velocity: CGPoint,
            targetContentOffset: UnsafeMutablePointer<CGPoint>
        ) {
            guard scrollView.bounds.width > 0 else { return }
            heading = Int((targetContentOffset.pointee.x / scrollView.bounds.width).rounded())
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !aligning, count > 1, scrollView.bounds.width > 0,
                  scrollView.isDragging || scrollView.isDecelerating || programmaticScroll
            else { return }

            let position = scrollView.contentOffset.x / scrollView.bounds.width
            let bounded = min(max(position, 0), CGFloat(itemCount - 1))
            if !parent.reduceMotion { parent.onScroll(bounded) }
            if view?.pageControl.interactionState != .continuous {
                view?.pageControl.currentPage = Int(bounded.rounded()) % count
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settle(scrollView) }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle(scrollView) }
        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settle(scrollView) }

        private func settle(_ scrollView: UIScrollView) {
            guard count > 0, scrollView.bounds.width > 0 else {
                programmaticScroll = false
                moving = false
                heading = nil
                return
            }
            programmaticScroll = false
            moving = false
            heading = nil
            let offsetPage = Int((scrollView.contentOffset.x / scrollView.bounds.width).rounded())
            let index = min(max(0, offsetPage), itemCount - 1) % count
            selectedID = displayedPages[index].subject.id
            align(scrollView, page: centerPage)
            view?.pageControl.currentPage = index
            parent.onSelect(selectedID)
            // `parent` still holds the pre-selection snapshot until SwiftUI calls
            // `update`; do not let that stale value pull the pager back.
            applyContentIfIdle(syncSelection: false)
        }

        /// Finish a swipe or page-dot animation that UIKit cut short when the pager
        /// left the window. UIKit sends none of the end callbacks in that case, which
        /// left the pager between pages and blocked later content updates.
        func settleIfInterrupted() {
            guard let view else { return }
            let collection = view.collection
            guard count > 0, collection.bounds.width > 0, !collection.isTracking, !aligning else { return }
            let page = collection.contentOffset.x / collection.bounds.width
            guard moving || programmaticScroll || collection.isDecelerating || abs(page - page.rounded()) > 0.001
            else { return }
            let intended = heading ?? Int(page.rounded())
            let target = min(max(intended, 0), itemCount - 1)
            align(collection, page: target)
            settle(collection)
        }

        @objc func choosePage(_ control: UIPageControl) {
            guard let collection = view?.collection, count > 1, collection.bounds.width > 0,
                  displayedPages.indices.contains(control.currentPage)
            else { return }

            let roundedPosition = Int((collection.contentOffset.x / collection.bounds.width).rounded())
            let page = min(max(0, roundedPosition), itemCount - 1)
            var distance = control.currentPage - page % count
            if distance > count / 2 { distance -= count }
            if distance < -count / 2 { distance += count }
            let target = page + distance
            guard distance != 0 || programmaticScroll else { return }

            if parent.reduceMotion || control.interactionState == .continuous || !(0..<itemCount).contains(target) {
                align(collection, page: count + control.currentPage)
                settle(collection)
            } else {
                programmaticScroll = true
                moving = true
                heading = target
                collection.setContentOffset(
                    CGPoint(x: CGFloat(target) * collection.bounds.width, y: 0), animated: true
                )
            }
        }
    }
}

@MainActor
final class IOSHeroPagingView: UIView {
    let collection: UICollectionView
    let pageControl = UIPageControl()
    var onResize: (() -> Void)?
    var onMoveToWindow: (() -> Void)?
    private var pageSize: CGSize = .zero

    init() {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        collection = IOSHeroCollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)

        collection.backgroundColor = .clear
        collection.allowsSelection = false
        collection.isPagingEnabled = true
        collection.isDirectionalLockEnabled = true
        collection.alwaysBounceHorizontal = false
        collection.decelerationRate = .fast
        collection.showsHorizontalScrollIndicator = false
        collection.contentInsetAdjustmentBehavior = .never
        collection.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "hero")

        pageControl.hidesForSinglePage = true
        pageControl.allowsContinuousInteraction = true
        pageControl.accessibilityIdentifier = "hero-page-control"
        pageControl.accessibilityLabel = "横幅分页"

        collection.translatesAutoresizingMaskIntoConstraints = false
        pageControl.translatesAutoresizingMaskIntoConstraints = false
        addSubview(collection)
        addSubview(pageControl)
        NSLayoutConstraint.activate([
            collection.topAnchor.constraint(equalTo: topAnchor),
            collection.bottomAnchor.constraint(equalTo: bottomAnchor),
            collection.leadingAnchor.constraint(equalTo: leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: trailingAnchor),
            pageControl.centerXAnchor.constraint(equalTo: centerXAnchor),
            pageControl.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            pageControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onMoveToWindow?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != pageSize, bounds.width > 0 else { return }
        pageSize = bounds.size
        collection.collectionViewLayout.invalidateLayout()
        collection.layoutIfNeeded()
        onResize?()
    }
}

/// Let the surrounding vertical scroll view own vertical gestures over the Hero.
fileprivate final class IOSHeroCollectionView: UICollectionView {
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let velocity = panGestureRecognizer.velocity(in: self)
            if abs(velocity.y) > abs(velocity.x) { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

fileprivate struct IOSHeroCaption: View {
    let page: IOSHeroPage
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = IOSPosterColorExtractor.shared

    var body: some View {
        let featured = page.subject
        let ink: Color = scheme == .dark ? .white : Color(dokiHex: "111113")
        let palette = extractor.themePalette(for: featured, scheme: scheme, pureBlack: pureBlack)
        let genre = featured.genres.prefix(2).joined(separator: " / ")
        let date = featured.year > 0 ? String(featured.year) :
            (featured.totalEpisodes > 0 ? "共 \(featured.totalEpisodes) 话" : "")
        let metadata = [genre, date].filter { !$0.isEmpty }.joined(separator: " · ")

        GeometryReader { geometry in
            let titleHeight = min(112, geometry.size.height * 0.21)
            VStack(spacing: 6) {
                Spacer(minLength: 0)
                if let badge = page.badge, !badge.isEmpty {
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(ink.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(ink.opacity(scheme == .dark ? 0.14 : 0.08), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(ink.opacity(0.18), lineWidth: 0.5)
                        }
                }
                DokiTitleArtwork(
                    subject: featured,
                    width: geometry.size.width * 0.8,
                    height: titleHeight,
                    resolutionGraceMilliseconds: 0,
                    alignment: .center,
                    fallbackFontSize: 32,
                    fallbackFontWeight: .semibold,
                    fallbackColor: ink
                )
                .frame(height: titleHeight, alignment: .bottom)

                if !metadata.isEmpty {
                    Text(metadata)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(ink.opacity(0.84))
                        .lineLimit(1)
                }

                Group {
                    if page.isSynopsisLoading {
                        DokiSynopsisSkeleton()
                            .frame(width: 220)
                            .transition(.opacity)
                    } else if !page.synopsis.isEmpty {
                        Text(page.synopsis)
                            .font(.caption)
                            .foregroundStyle(ink.opacity(0.76))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: page.isSynopsisLoading)

                if let rating = featured.rating, rating > 0 {
                    HStack(spacing: 5) {
                        Text("Bangumi").foregroundStyle(palette.badgeTint)
                        Text(rating, format: .number.precision(.fractionLength(1))).foregroundStyle(ink)
                    }
                    .font(.caption.weight(.bold))
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 49)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

fileprivate struct IOSHeroArtworkBackground: View {
    let model: AppModel
    let subjects: [Subject]
    let pager: IOSHeroPagerState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = IOSPosterColorExtractor.shared
    @State private var posters: [String: IOSPreparedHeroPoster] = [:]
    @State private var failedIDs: Set<String> = []

    private func isAwaitingPortrait(_ key: IOSHeroPosterKey) -> Bool {
        if model.usesFixtures { return false }
        if key.portrait != nil { return true }
        guard key.isRealCatalog else { return false }
        return !model.discoveryPortraitAttemptedIDs.contains(key.id)
    }

    var body: some View {
        let keys = subjects.map { IOSHeroPosterKey($0) }
        let selected = pager.activeIndex(in: subjects)
        let blend = pager.blend(in: subjects, reduceMotion: reduceMotion)
        let base = blend?.base ?? selected
        let incoming = blend?.incoming
        let fraction = blend?.fraction ?? 0
        let visible: [Int] = if let incoming, incoming != base {
            [base, incoming]
        } else {
            [base]
        }
        let awaitingPortraitIDs = Set(keys.filter { isAwaitingPortrait($0) }.map(\.id))
        ZStack {
            ZStack {
                ForEach(visible, id: \.self) { index in
                    heroCover(keys[index], awaitingPortrait: awaitingPortraitIDs.contains(keys[index].id))
                        .opacity(index == base ? 1 : max(0.001, fraction))
                        .zIndex(index == base ? 0 : 1)
                }
            }
            .mask { IOSHeroArtworkMetrics.posterFadeMask }
            IOSHeroArtworkMetrics.statusBarScrim(for: scheme)
                .frame(height: 76)
                .frame(maxHeight: .infinity, alignment: .top)
                .zIndex(3)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: ArtworkRequest(
            keys: keys,
            selected: selected,
            soften: !reduceTransparency,
            awaitingPortraitIDs: awaitingPortraitIDs
        )) {
            await prepare(
                keys,
                selected: selected,
                soften: !reduceTransparency,
                awaitingPortraitIDs: awaitingPortraitIDs
            )
        }
    }

    private struct ArtworkRequest: Hashable {
        let keys: [IOSHeroPosterKey]
        let selected: Int
        let soften: Bool
        let awaitingPortraitIDs: Set<String>
    }

    private func prepare(
        _ keys: [IOSHeroPosterKey],
        selected: Int,
        soften: Bool,
        awaitingPortraitIDs: Set<String>
    ) async {
        let wanted = Set(keys.map(\.id))
        posters = posters.filter { wanted.contains($0.key) }
        failedIDs = failedIDs.filter { wanted.contains($0) }
        let key = keys[selected]
        let existing = posters[key.id]
        // While the TMDB portrait is still resolving, wait in the Cel stage
        // instead of painting the printed-title Bangumi cover first.
        if key.portrait == nil && awaitingPortraitIDs.contains(key.id) { return }
        failedIDs.remove(key.id)
        let neighbors = Set([(selected + keys.count - 1) % keys.count, (selected + 1) % keys.count])
            .subtracting([selected]).sorted().map { keys[$0] }
        let toWarm = neighbors.filter {
            !($0.portrait == nil && awaitingPortraitIDs.contains($0.id))
                && needsFullPoster($0, soften: soften)
        }
        let needsFull = needsFullPoster(key, soften: soften)
        let needsPreview = key.portrait == nil && existing == nil && !hasPreferredBitmap(key)

        await withTaskGroup(of: (String, IOSPreparedHeroPoster?).self) { group in
            if needsPreview { group.addTask { (key.id, await Self.preparePreview(key, soften: soften)) } }
            if needsFull { group.addTask { (key.id, await Self.prepareFull(key, soften: soften)) } }
            var warming = false
            if existing != nil {
                warming = true
                for neighbor in toWarm {
                    group.addTask { (neighbor.id, await Self.prepareFull(neighbor, soften: soften)) }
                }
            }
            for await (id, poster) in group {
                guard !Task.isCancelled else { return }
                guard let poster else { continue }
                let previous = posters[id]
                // Never swap an already-displayed Bangumi cover (thumbnail or
                // original) to the TMDB portrait, which is a different composition.
                if let previous, previous.quality != .tmdbPortrait, poster.quality == .tmdbPortrait {
                    continue
                }
                if previous?.soften != soften || poster.quality.rawValue > (previous?.quality.rawValue ?? -1) {
                    let transition = !reduceMotion && id == key.id && previous != nil && pager.blend(in: subjects, reduceMotion: reduceMotion) == nil
                    if let matchedKey = keys.first(where: { $0.id == id }) {
                        IOSHeroPosterCache.shared.store(poster, for: matchedKey)
                    }
                    withAnimation(transition ? .easeOut(duration: 0.22) : nil) {
                        posters[id] = poster
                        failedIDs.remove(id)
                        if let color = poster.color { extractor.rememberHeroColor(color, for: id) }
                    }
                }
                if id == key.id, !warming {
                    warming = true
                    for neighbor in toWarm {
                        group.addTask { (neighbor.id, await Self.prepareFull(neighbor, soften: soften)) }
                    }
                }
            }
        }
        if !Task.isCancelled && posters[key.id] == nil {
            failedIDs.insert(key.id)
        }
    }

    private func needsFullPoster(_ key: IOSHeroPosterKey, soften: Bool) -> Bool {
        let preferred: IOSHeroPosterQuality = key.portrait == nil ? .original : .tmdbPortrait
        guard let previous = posters[key.id] else { return true }
        if previous.quality != .tmdbPortrait && preferred == .tmdbPortrait { return false }
        if previous.quality == .tmdbPortrait && preferred == .original { return previous.soften != soften }
        return previous.soften != soften || previous.quality != preferred
    }

    private func hasPreferredBitmap(_ key: IOSHeroPosterKey) -> Bool {
        if let url = key.portrait ?? key.original {
            return DokiArtworkView.cachedImage(at: url, pixelLimit: 1200) != nil
        }
        return key.asset != nil
    }

    private static func preparePreview(_ key: IOSHeroPosterKey, soften: Bool) async -> IOSPreparedHeroPoster? {
        if let url = key.original, let cached = DokiArtworkView.cachedImage(at: url, pixelLimit: 1200)?.cgImage {
            return await IOSHeroPosterRenderer.shared.render(cached, quality: .original, soften: soften)
        }
        guard let url = key.thumbnail else { return nil }
        let image = if let cached = DokiArtworkView.cachedImage(at: url) { cached }
                    else { try? await DokiArtworkView.loadImage(at: url, pixelLimit: DokiArtworkView.cardPosterPixelLimit) }
        guard let source = image?.cgImage, !Task.isCancelled else { return nil }
        return await IOSHeroPosterRenderer.shared.render(source, quality: .thumbnail, soften: soften)
    }

    private static func prepareFull(_ key: IOSHeroPosterKey, soften: Bool) async -> IOSPreparedHeroPoster? {
        if let portrait = key.portrait {
            guard !Task.isCancelled else { return nil }
            if let source = try? await DokiArtworkView.loadImage(at: portrait, pixelLimit: 1200),
               let cgImage = source.cgImage,
               let poster = await IOSHeroPosterRenderer.shared.render(cgImage, quality: .tmdbPortrait, soften: soften) {
                return poster
            }
            guard !Task.isCancelled else { return nil }
            // Portrait confirmed failed to load: fall through to the original cover.
        }
        guard !Task.isCancelled else { return nil }
        if let url = key.original,
           let source = try? await DokiArtworkView.loadImage(at: url, pixelLimit: 1200),
           let cgImage = source.cgImage,
           let poster = await IOSHeroPosterRenderer.shared.render(cgImage, quality: .original, soften: soften) {
            return poster
        }
        guard !Task.isCancelled, let asset = key.asset, let source = UIImage(named: asset)?.cgImage else { return nil }
        return await IOSHeroPosterRenderer.shared.render(source, quality: .original, soften: soften)
    }

    private func resolvedPoster(for key: IOSHeroPosterKey, awaitingPortrait: Bool) -> IOSPreparedHeroPoster? {
        if let local = posters[key.id] {
            return local
        }
        guard !awaitingPortrait else { return nil }
        return IOSHeroPosterCache.shared.poster(for: key, soften: !reduceTransparency)
    }

    @ViewBuilder
    private func heroCover(_ key: IOSHeroPosterKey, awaitingPortrait: Bool) -> some View {
        let hasPoster = resolvedPoster(for: key, awaitingPortrait: awaitingPortrait) != nil
        let hasAsset = !awaitingPortrait && key.asset.flatMap { UIImage(named: $0) } != nil
        let hasFailed = !awaitingPortrait && !hasPoster && !hasAsset && failedIDs.contains(key.id)
        DokiCelHeroStage(
            isReady: hasPoster || hasAsset,
            failed: hasFailed,
            accentHex: key.accentHex
        ) {
            cover(key, awaitingPortrait: awaitingPortrait)
        }
    }

    private func cover(_ key: IOSHeroPosterKey, awaitingPortrait: Bool) -> some View {
        GeometryReader { geometry in
            if let poster = resolvedPoster(for: key, awaitingPortrait: awaitingPortrait) {
                Image(decorative: poster.image, scale: 1)
                    .resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                    .clipped()
                    .id(poster.quality)
            } else if !awaitingPortrait, let asset = key.asset, let image = UIImage(named: asset) {
                Image(uiImage: image)
                    .resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                    .clipped()
            }
        }
    }
}

fileprivate struct IOSHeroRankFill: View {
    let pager: IOSHeroPagerState
    let subjects: [Subject]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        let active = pager.activeSubject(in: subjects)
        let color = fill(for: active)

        Rectangle()
            .fill(color)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: color)
    }

    private func fill(for subject: Subject?) -> Color {
        IOSPosterColorExtractor.shared.themePalette(for: subject, scheme: scheme, pureBlack: pureBlack).pageMid
    }
}

fileprivate struct IOSDiscoverSectionsView: View {
    @Bindable var model: AppModel
    let zoomNamespace: Namespace.ID
    let zoomCoordinator: IOSZoomCoordinator
    let pager: IOSHeroPagerState
    let heroSubjects: [Subject]
    let onOpenRandomBox: () -> Void
    let onOpenLayoutEditor: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var heroPrimaryInk: Color {
        scheme == .dark ? .white : Color(dokiHex: "111113")
    }

    private var topTenSubjects: [Subject] {
        model.discoverPopularShelfSubjects
    }

    private func sectionVisible(_ id: DiscoverySectionID) -> Bool {
        model.discoverySectionLayout.isVisible(id)
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: IOSMetrics.sectionSpacing) {
            continueWatchingSection

            if sectionVisible(.schedule) {
                scheduleSection
            }

            if sectionVisible(.wishAlerts) {
                wishAlertsSection
            }

            if sectionVisible(.popularTopTen) {
                popularTopTenSection
            }

            if sectionVisible(.darkHorses) {
                darkHorsesSection
                    .id(DiscoverySectionID.darkHorses)
            }

            personalSection

            if sectionVisible(.editorialCollections) {
                editorialCollectionsSection
            }

            if sectionVisible(.studios) {
                studiosSection
            }

            if sectionVisible(.rankings) {
                rankingsSection
            }

            if sectionVisible(.genres) {
                genresSection
            }

            if sectionVisible(.creators) {
                creatorsSection
            }

            if sectionVisible(.changeTaste) {
                changeTasteSection
            }

            if !model.usesFixtures && model.curationLoading && model.discoverStudios.isEmpty && model.discoverCreators.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在加载更多策展栏目…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .accessibilityIdentifier("discover-curation-loading")
            }

            footerControlsSection
                .padding(.horizontal, IOSMetrics.horizontalPadding)
        }
    }

    @ViewBuilder
    private var continueWatchingSection: some View {
        let items = model.continueWatching
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("继续观看")
                    .font(.title3.weight(.bold))
                    .padding(.horizontal, IOSMetrics.horizontalPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(items) { item in
                            IOSContinueWatchingCard(
                                item: item,
                                model: model,
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator,
                                onPlay: { model.resume(item) },
                                onRestart: { model.presentPlayer(for: item.subject, episode: item.episode, startAt: 0) }
                            )
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
                .accessibilityIdentifier("discover-continue-shelf")
                .task(id: items.map(\.id)) { model.prepareContinueWatchingStills() }
            }
        }
    }

    @ViewBuilder
    private var popularTopTenSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("正在热播")
                    .font(.title3.weight(.bold))
                    .accessibilityIdentifier("discover-popular-title")
                Text("TOP 10")
                    .font(.caption2.weight(.black))
                    .foregroundStyle(IOSPalette.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(IOSPalette.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .padding(.horizontal, IOSMetrics.horizontalPadding)

            if topTenSubjects.isEmpty {
                if model.popularError != nil {
                    SharedBrowseStateView(
                        isLoading: model.activeRefreshKeys.contains(where: { $0.contains("popular") }) || model.popularIsProvisional,
                        error: model.popularError,
                        isEmpty: true,
                        emptyTitle: "暂无热播",
                        emptySystemImage: "sparkles",
                        emptyDescription: "内容会在后台自动更新，请稍后再看。",
                        retry: { Task { await model.refreshResource(.popular, force: true) } }
                    )
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                    .accessibilityIdentifier("discover-popular-error")
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(0..<4, id: \.self) { _ in
                                DokiCelShimmerSurface()
                                    .frame(width: 108, height: 162)
                                    .clipShape(RoundedRectangle(cornerRadius: IOSMetrics.posterRadius, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: IOSMetrics.posterRadius, style: .continuous)
                                            .strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.75)
                                    }
                            }
                        }
                        .padding(.horizontal, IOSMetrics.horizontalPadding)
                    }
                    .accessibilityIdentifier("discover-popular-loading")
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .bottom, spacing: 6) {
                        ForEach(Array(topTenSubjects.enumerated()), id: \.element.id) { index, subject in
                            IOSTopTenPosterCard(
                                rank: index + 1,
                                subject: subject,
                                model: model,
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator
                            ) {
                                IOSHeroRankFill(pager: pager, subjects: heroSubjects)
                            }
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
                .accessibilityIdentifier("discover-popular-grid")
            }
        }
    }

    @ViewBuilder
    private var scheduleSection: some View {
        let schedule = model.discoverSchedule
        if !schedule.items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    model.selectedTab = .calendar
                } label: {
                    HStack(alignment: .center, spacing: 6) {
                        Text(schedule.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, IOSMetrics.horizontalPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(schedule.items) { item in
                            IOSScheduleCard(
                                item: item,
                                model: model,
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator
                            )
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
            }
            .accessibilityIdentifier("discover-schedule-section")
        }
    }

    @ViewBuilder
    private var wishAlertsSection: some View {
        let alerts = model.discoverWishAlerts
        if !alerts.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("想看清单有动静")
                        .font(.title3.weight(.bold))
                    Text("\(alerts.count) 部可关注")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSPalette.accent)
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(alerts) { alert in
                            IOSWishAlertCard(
                                alert: alert,
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator
                            )
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
            }
            .accessibilityIdentifier("discover-wish-alerts-section")
        }
    }

    @ViewBuilder
    private var darkHorsesSection: some View {
        let horses = model.discoverDarkHorses
        if !horses.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink(value: AppRoute.discoveryDarkHorses) {
                    HStack(alignment: .center, spacing: 6) {
                        Text("本周口碑黑马")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, IOSMetrics.horizontalPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(horses) { subject in
                            IOSDarkHorseCard(
                                subject: subject,
                                model: model,
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator
                            )
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
            }
            .accessibilityIdentifier("discover-dark-horses-section")
        }
    }

    @ViewBuilder
    private var personalSection: some View {
        let visibleShelves = model.discoverPersonalShelves.filter { shelf in
            switch shelf.kind {
            case .seedForYou, .seedForYouB: return sectionVisible(.personalSeeds)
            case .seasonTaste, .season: return sectionVisible(.seasonForYou)
            case .forYouHighRated, .completed: return sectionVisible(.bingeComplete)
            default: return true
            }
        }
        if !visibleShelves.isEmpty {
            VStack(alignment: .leading, spacing: 20) {
                Text("为你精选")
                    .font(.title3.weight(.bold))
                    .padding(.horizontal, IOSMetrics.horizontalPadding)

                ForEach(visibleShelves) { shelf in
                    shelfRow(shelf)
                }
            }
        }
    }

    @ViewBuilder
    private var editorialCollectionsSection: some View {
        let collections = model.discoverEditorialCollections
        if !collections.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink(value: AppRoute.discoveryAllCollections) {
                    HStack(alignment: .center, spacing: 6) {
                        Text("Doki 策展特辑")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("全部")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    // The Spacer gap between title and「全部」is not hittable by
                    // default; make the whole header row open the grid.
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .accessibilityIdentifier("discover-all-collections-link")

                let covers = DiscoveryCuration.distinctCollectionCovers(for: collections.map(\.subjects))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(collections.enumerated()), id: \.element.collection.id) { index, entry in
                            IOSEditorialCollectionCard(
                                collection: entry.collection,
                                subjects: entry.subjects,
                                coverSubject: covers[index],
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator,
                                model: model
                            )
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
            }
        }
    }

    @ViewBuilder
    private var studiosSection: some View {
        let studios = model.discoverStudios
        if !studios.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("名门动画厂牌")
                    .font(.title3.weight(.bold))
                    .padding(.horizontal, IOSMetrics.horizontalPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(studios, id: \.studio.id) { entry in
                            IOSStudioBrandCard(studio: entry.studio, subjects: entry.subjects)
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
            }
            .accessibilityIdentifier("discover-studios-section")
        }
    }

    @ViewBuilder
    private var rankingsSection: some View {
        let rankings = model.discoverRankings
        if !rankings.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("殿堂榜单")
                    .font(.title3.weight(.bold))
                    .padding(.horizontal, IOSMetrics.horizontalPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(rankings, id: \.ranking.id) { entry in
                            IOSRankingMosaicCard(ranking: entry.ranking, subjects: entry.subjects)
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
            }
            .accessibilityIdentifier("discover-rankings-section")
        }
    }

    @ViewBuilder
    private var genresSection: some View {
        let genres = model.discoverGenres
        if !genres.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("按题材与氛围探索")
                    .font(.title3.weight(.bold))
                    .padding(.horizontal, IOSMetrics.horizontalPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    IOSGlassGroupContainer(spacing: 10) {
                        LazyHStack(alignment: .top, spacing: 10) {
                            ForEach(genres, id: \.genre.id) { entry in
                                IOSGenreFanCard(genre: entry.genre, posters: entry.posters) {
                                    model.openTagSearch(entry.genre.tag)
                                }
                            }
                        }
                        .padding(.horizontal, IOSMetrics.horizontalPadding)
                    }
                }
            }
            .accessibilityIdentifier("discover-genres-section")
        }
    }

    @ViewBuilder
    private var creatorsSection: some View {
        let creators = model.discoverCreators
        if !creators.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("焦点监督与声优")
                    .font(.title3.weight(.bold))
                    .padding(.horizontal, IOSMetrics.horizontalPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(creators, id: \.creator.personID) { entry in
                            IOSCreatorCircleCard(creator: entry.creator, avatarURL: entry.avatarURL)
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
            }
            .accessibilityIdentifier("discover-creators-section")
        }
    }

    @ViewBuilder
    private var changeTasteSection: some View {
        if let shelf = model.discoverChangeTasteShelf {
            shelfRow(shelf)
        }
    }

    @ViewBuilder
    private func shelfRow(_ shelf: DiscoveryShelf) -> some View {
        let subjects = shelf.picks.compactMap {
            model.subject(id: $0.subjectID) ?? model.catalogSubjects[$0.subjectID]
        }
        let canSeeAll = model.personalShelfHasMore(shelf.kind)
        if !subjects.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if canSeeAll {
                    NavigationLink(value: AppRoute.discoveryShelf(shelf.id)) {
                        HStack(alignment: .center, spacing: 6) {
                            Text(shelf.title)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                    .accessibilityIdentifier("shelf-more-\(shelf.id)")
                } else {
                    Text(shelf.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .padding(.horizontal, IOSMetrics.horizontalPadding)
                        .accessibilityIdentifier("shelf-title-\(shelf.id)")
                }

                IOSHorizontalPosterViewport(
                    cardWidth: IOSMetrics.shelfCardWidth,
                    cardHeight: IOSMetrics.shelfCardHeight,
                    includesSubtitle: false
                ) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(subjects) { subject in
                            IOSCleanPosterCard(
                                subject: subject,
                                width: IOSMetrics.shelfCardWidth,
                                height: IOSMetrics.shelfCardHeight,
                                model: model,
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator,
                                sourceID: "shelf-\(shelf.id)-\(subject.id)",
                                reservesTitleHeight: true
                            )
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                }
                .accessibilityIdentifier("discover-shelf-\(shelf.id)")
            }
        }
    }

    private var footerControlsSection: some View {
        IOSGlassGroupContainer(spacing: 12) {
            HStack(spacing: 12) {
                Button(action: onOpenRandomBox) {
                    Label("手气不错", systemImage: "dice.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .iosDetailGlassSurface(in: Capsule(), reduceTransparency: reduceTransparency, scheme: scheme)
                }
                .buttonStyle(IOSPressScaleButtonStyle())
                .accessibilityIdentifier("discover-random-button")

                Button(action: onOpenLayoutEditor) {
                    Label("自定义栏目", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .iosDetailGlassSurface(in: Capsule(), reduceTransparency: reduceTransparency, scheme: scheme)
                }
                .buttonStyle(IOSPressScaleButtonStyle())
                .accessibilityIdentifier("discover-edit-layout-button")
            }
        }
        .padding(.top, 6)
    }
}

struct IOSDiscoveryShelfView: View {
    @Bindable var model: AppModel
    let shelfID: String
    var zoomNamespace: Namespace.ID?
    var zoomCoordinator: IOSZoomCoordinator?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @State private var browse: DiscoveryBrowseModel?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let browse {
                    if browse.subjects.isEmpty {
                        SharedBrowseStateView(
                            isLoading: browse.isLoading,
                            error: browse.error,
                            isEmpty: true,
                            emptyTitle: "暂无内容",
                            emptySystemImage: "square.grid.2x2",
                            emptyDescription: "内容会在后台自动更新，请稍后再看。",
                            retry: { Task { await browse.loadMore() } }
                        )
                    } else {
                        IOSPosterGrid(
                            subjects: browse.subjects,
                            model: model,
                            subtitle: { subject in
                                guard let rating = subject.rating, rating > 0 else {
                                    return subject.year > 0 ? String(subject.year) : nil
                                }
                                return subject.year > 0
                                    ? String(format: "★ %.1f · %d", rating, subject.year)
                                    : String(format: "★ %.1f", rating)
                            },
                            sourcePrefix: "shelfdetail-\(shelfID)",
                            zoomNamespace: zoomNamespace,
                            zoomCoordinator: zoomCoordinator,
                            hasMore: browse.hasMore,
                            showsLoadingSkeletonRow: browse.isLoading,
                            onNearEnd: {
                                if let last = browse.subjects.last {
                                    browse.nearing(last.id)
                                }
                            }
                        )
                        if browse.isLoading {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                        }
                    }
                } else {
                    ProgressView("加载中…")
                        .frame(maxWidth: .infinity, minHeight: 240)
                }
            }
            .padding(.horizontal, IOSMetrics.horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, IOSMetrics.bottomScrollPadding)
        }
        .background(IOSPalette.background(for: scheme, pureBlack: pureBlack).ignoresSafeArea())
        .navigationTitle(browse?.title ?? "专题货架")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .accessibilityIdentifier("discovery-shelf-\(shelfID)")
        .task(id: shelfID) {
            let current: DiscoveryBrowseModel
            if let existing = browse, existing.shelfID == shelfID {
                current = existing
            } else {
                current = DiscoveryBrowseModel(app: model, shelfID: shelfID)
                browse = current
            }
            current.setColumns(IOSMetrics.gridColumns)
            await current.loadInitialIfNeeded()
        }
    }
}
#endif
