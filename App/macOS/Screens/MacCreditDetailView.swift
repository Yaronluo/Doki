import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

// MARK: - Pure Layout & Stage Logic

enum MacCreditCinemaLogic {
    /// Characters (often 1–3 works) look repetitive as a 12-tile poster wall;
    /// switch automatically to the representative work's 16:9 widescreen still
    /// bokeh stage (with an editorial 3-frame fallback when no still exists).
    static func usesWideStillStage(workCount: Int) -> Bool {
        workCount > 0 && workCount < 4
    }

    static func stageHeight(for viewportWidth: CGFloat, wideStillMode: Bool) -> CGFloat {
        let clamped = max(720, viewportWidth)
        if wideStillMode {
            return min(400, max(310, (clamped * 0.30).rounded()))
        }
        return min(440, max(340, (clamped * 0.33).rounded()))
    }

    /// Positions the 124×162 portrait right across the lower breath-line of the
    /// backdrop stage so ~60% overlaps the feathered collage/still and the first
    /// chronicle work card is visible above the fold on standard Mac windows.
    static func portraitTopPadding(for stageHeight: CGFloat) -> CGFloat {
        max(106, (stageHeight - 138).rounded())
    }

    static func readingColumnWidth(for viewportWidth: CGFloat) -> CGFloat {
        min(820, max(560, viewportWidth - 112))
    }

    static func bioColumnWidth(for viewportWidth: CGFloat) -> CGFloat {
        min(700, max(480, viewportWidth - 140))
    }

    static func posterWallWidth(for viewportWidth: CGFloat) -> CGFloat {
        min(1180, max(620, viewportWidth - 72))
    }
}

// MARK: - Permanent Jewel-Tone Cinema Person / Character Monograph

struct MacCreditDetailView: View {
    @Bindable var model: AppModel
    let creditID: Int
    let character: Bool
    private let skipAutoLoad: Bool
    private let overrideViewMode: CreditWorksViewMode?

    @AppStorage("doki.mac.credit.viewMode") private var storedViewMode = CreditWorksViewMode.timeline.rawValue
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiOpenAIContext) private var openAIContext

    @State private var data: CreditDetailModel
    @State private var showBio = false
    @State private var showPortraitViewer = false
    @State private var portraitHovering = false
    @State private var measuredWidth: CGFloat = 1140
    @State private var widthDebounceTask: Task<Void, Never>?
    @State private var hasMeasuredWidth = false
    @State private var extractor = SubjectPosterColorExtractor.shared
    #if DEBUG
    @State private var didAutoOpenBio = false
    #endif

    init(
        model: AppModel,
        creditID: Int,
        character: Bool,
        seededData: CreditDetailModel? = nil,
        overrideViewMode: CreditWorksViewMode? = nil
    ) {
        self._model = Bindable(model)
        self.creditID = creditID
        self.character = character
        self.skipAutoLoad = seededData != nil
        self.overrideViewMode = overrideViewMode
        self._data = State(initialValue: seededData ?? CreditDetailModel())
    }

    private var viewMode: CreditWorksViewMode {
        overrideViewMode ?? CreditWorksViewMode(rawValue: storedViewMode) ?? .timeline
    }

    private var profileTitle: String {
        data.detail?.name
            ?? DiscoveryCuration.creators.first { $0.personID == creditID }?.name
            ?? (character ? "角色详情" : "创作者详情")
    }

    private var profileRoleLabel: String {
        if character { return "登场角色" }
        let careers = data.localizedCareers
        return careers.isEmpty ? "声优 · 制作人员" : careers.prefix(3).joined(separator: " · ")
    }

    private var watchedCount: Int {
        data.watchedCount(model: model)
    }

    private var castEntries: [CharacterCastEntry] {
        if data.hasCastMetadata { return data.voiceActors }
        return data.actors.map { CharacterCastEntry(credit: $0) }
    }

    private var castNote: String? {
        guard data.hasCastMetadata, data.voiceActors.count > 1 else { return nil }
        return "同一角色的幼年、成年或不同配音版本可能由不同声优饰演。"
    }

    private var themeAnchorSubject: Subject? {
        data.collageWorks.first ?? data.works.first
    }

    private var usesWideStillStage: Bool {
        MacCreditCinemaLogic.usesWideStillStage(workCount: data.works.count)
    }

    private var wideAnchorState: WideArtworkState? {
        guard usesWideStillStage, let anchor = themeAnchorSubject else { return nil }
        let resolved = model.subject(id: anchor.id) ?? anchor
        return model.wideArtworkState(for: resolved)
    }

    private var avatarURL: URL? {
        let rawImage = [data.detail?.images?.large, data.detail?.images?.medium, data.detail?.images?.small]
            .compactMap(CatalogSubject.approvedImage)
            .first?
            .absoluteString
        let creatorFallback = model.curatedCreatorAvatars[creditID]
            ?? DiscoveryCuration.creators.first { $0.personID == creditID }?
                .defaultAvatarURL
                .flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
        return rawImage.flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
            ?? (character ? nil : creatorFallback)
    }

    private var cinemaPalette: SubjectThemePalette {
        extractor.themePalette(for: themeAnchorSubject, scheme: .dark, pureBlack: pureBlack)
    }

    private var aiPageContext: AIPageContext {
        model.aiPageContext(
            forCreditID: creditID,
            isCharacter: character,
            name: profileTitle,
            workCount: data.works.count,
            watchedCount: watchedCount
        )
    }

    private var aiContextKey: String {
        "\(creditID)|\(character)|\(profileTitle)|\(data.works.count)|\(watchedCount)"
    }

    var body: some View {
        let palette = cinemaPalette
        let meltColor = pureBlack ? Color.black : palette.heroMelt
        let stageHeight = MacCreditCinemaLogic.stageHeight(for: measuredWidth, wideStillMode: usesWideStillStage)
        let portraitTopPad = MacCreditCinemaLogic.portraitTopPadding(for: stageHeight)
        let readingWidth = MacCreditCinemaLogic.readingColumnWidth(for: measuredWidth)
        let filteredWorks = data.filteredWorks(model: model)
        let timelineEntries = data.timelineEntries(model: model)

        ScrollView {
            ZStack(alignment: .top) {
                // 1. Adaptive Full-Bleed Cinema Backdrop Stage
                backdropStage(
                    stageHeight: stageHeight,
                    meltColor: meltColor
                )

                // 2. Centered Monograph Editorial Column
                VStack(alignment: .center, spacing: 22) {
                    profileHeader(
                        palette: palette,
                        portraitTopPad: portraitTopPad
                    )

                    if character && !castEntries.isEmpty {
                        voiceActorsSection(palette: palette, readingWidth: readingWidth)
                    }

                    if let error = data.error {
                        SharedBrowseStateView(
                            isLoading: false,
                            error: error,
                            isEmpty: data.works.isEmpty,
                            emptyTitle: "加载失败",
                            emptySystemImage: "wifi.exclamationmark",
                            emptyDescription: error,
                            retry: { Task { await data.load(model: model, id: creditID, character: character, force: true) } }
                        )
                        .frame(maxWidth: readingWidth)
                    } else if data.loading && data.works.isEmpty {
                        ProgressView("正在加载作品…")
                            .tint(.white)
                            .foregroundStyle(.white.opacity(0.76))
                            .frame(maxWidth: readingWidth, minHeight: 220)
                    } else if !data.works.isEmpty {
                        worksSection(
                            palette: palette,
                            filteredWorks: filteredWorks,
                            timelineEntries: timelineEntries,
                            readingWidth: readingWidth
                        )
                    } else {
                        ContentUnavailableView("暂无关联动画作品", systemImage: "person.fill")
                            .frame(maxWidth: readingWidth, minHeight: 200)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.bottom, 108)
                .frame(maxWidth: .infinity)
            }
        }
        .macPreserveScrollOffset()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
            guard newWidth > 120 else { return }
            if !hasMeasuredWidth {
                hasMeasuredWidth = true
                measuredWidth = newWidth
                return
            }
            guard abs(measuredWidth - newWidth) >= 16 else { return }
            widthDebounceTask?.cancel()
            widthDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                measuredWidth = newWidth
            }
        }
        .dokiScrollActivity()
        .background {
            SharedFullPageThemeBackground(
                subject: themeAnchorSubject,
                preferBackdrop: usesWideStillStage,
                wideURL: wideAnchorState?.previewURL,
                allowLegacyBackdrop: false
            )
            .environment(\.colorScheme, .dark)
            .modifier(MacDetailBackgroundExtensionModifier())
        }
        .overlay(alignment: .bottomTrailing) {
            if !data.works.isEmpty {
                floatingControlOrb(palette: palette)
                    .padding(.trailing, 28)
                    .padding(.bottom, 26)
            }
        }
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea(.container, edges: .top)
        .modifier(
            MacCreditScrollChromeModifier(
                subject: themeAnchorSubject,
                title: profileTitle,
                threshold: max(180, stageHeight - 36),
                aiButton: {
                    MacAIToolbarButton(
                        persona: model.ai.activePersona,
                        isStreaming: model.ai.isStreaming,
                        helpText: "结合当前\(character ? "角色" : "影人")向 \(model.ai.activePersona.name) 提问 (⌘J)",
                        accessibilityIdentifier: "credit-ask-ai"
                    ) {
                        let ctx = aiPageContext
                        if let openAIContext {
                            openAIContext(ctx)
                        } else {
                            NotificationCenter.default.post(name: .dokiMacOpenAIContext, object: ctx)
                        }
                    }
                }
            )
        )
        .accessibilityIdentifier("credit-detail-root")
        .task(id: "\(creditID)-\(character)-\(model.catalogReadIdentity)") {
            guard !skipAutoLoad else { return }
            await data.load(model: model, id: creditID, character: character)
        }
        .task(id: "\(themeAnchorSubject?.id ?? "none")|\(usesWideStillStage)|\(model.wideArtworkTriggerKey(for: themeAnchorSubject?.id ?? ""))") {
            guard let anchor = themeAnchorSubject else { return }
            if usesWideStillStage && !model.usesFixtures {
                if model.subject(id: anchor.id) == nil {
                    model.catalogSubjects[anchor.id] = anchor
                }
                await model.prepareWideArtwork(anchor.id)
            }
            await extractor.primeIfNeeded(
                for: anchor,
                preferBackdrop: usesWideStillStage,
                wideURL: wideAnchorState?.previewURL,
                allowLegacyBackdrop: false
            )
        }
        .onAppear {
            NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: aiPageContext)
        }
        .onChange(of: aiContextKey) { _, _ in
            NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: aiPageContext)
        }
        .onDisappear {
            widthDebounceTask?.cancel()
            widthDebounceTask = nil
            NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: nil)
        }
        #if DEBUG
        .task(id: "auto-open-bio-\(creditID)") {
            guard ProcessInfo.processInfo.arguments.contains("--demo-open-bio"), !didAutoOpenBio else { return }
            didAutoOpenBio = true
            try? await Task.sleep(for: .seconds(2))
            showBio = true
        }
        #endif
        .sheet(isPresented: $showBio) {
            MacCreditBioSheet(
                model: model,
                creditID: creditID,
                character: character,
                detail: data.detail,
                worksCount: data.works.count,
                watchedCount: watchedCount,
                fallbackName: DiscoveryCuration.creators.first { $0.personID == creditID }?.name ?? (character ? "角色" : "创作者"),
                themeSubject: themeAnchorSubject
            )
        }
        .sheet(isPresented: $showPortraitViewer) {
            MacCreditPortraitViewer(
                title: profileTitle,
                roleLabel: profileRoleLabel,
                remoteURL: model.usesFixtures ? nil : avatarURL,
                themeSubject: themeAnchorSubject
            )
        }
    }

    // MARK: - 1. Adaptive Backdrop Stage

    @ViewBuilder
    private func backdropStage(stageHeight: CGFloat, meltColor: Color) -> some View {
        if usesWideStillStage, let anchor = themeAnchorSubject {
            MacCreditWideStillStage(
                subject: anchor,
                wideState: wideAnchorState ?? .unavailable,
                heroHeight: stageHeight,
                activeMelt: meltColor,
                fallbackWorks: data.collageWorks,
                usesFixtures: model.usesFixtures
            )
        } else {
            DokiCreditCollageBackdrop(
                works: data.collageWorks,
                baseColor: meltColor,
                style: .wideFullBleedCentered,
                usesFixtures: model.usesFixtures,
                darkCanvas: true
            )
            .frame(maxWidth: .infinity)
            .frame(height: stageHeight)
            .macScrollParallaxHeader(baseHeight: stageHeight, maxPullScale: 0.14, parallaxFactor: 0.20)
            .clipped()
        }
    }

    // MARK: - 2. Centered Ceremony Header

    private func profileHeader(palette: SubjectThemePalette, portraitTopPad: CGFloat) -> some View {
        let name = profileTitle
        let summary = data.summaryParagraphs.prefix(2).joined(separator: " ")
        let facts = Array(data.displayFacts.prefix(4))
        let bioWidth = MacCreditCinemaLogic.bioColumnWidth(for: measuredWidth)
        let portraitShape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        return VStack(alignment: .center, spacing: 14) {
            // Centered collector portrait card with ambient halo & tap-to-inspect
            Button {
                showPortraitViewer = true
            } label: {
                ZStack {
                    // Ambient jewel halo softens white-backed anime character illustrations
                    Circle()
                        .fill(
                            RadialGradient(
                                stops: [
                                    .init(color: palette.badgeTint.opacity(0.24), location: 0.0),
                                    .init(color: palette.heroMelt.opacity(0.32), location: 0.45),
                                    .init(color: .clear, location: 1.0)
                                ],
                                center: .center,
                                startRadius: 24,
                                endRadius: 122
                            )
                        )
                        .frame(width: 244, height: 244)
                        .allowsHitTesting(false)

                    ZStack(alignment: .bottomTrailing) {
                        Color(dokiHex: "191E28")
                        DokiPersonAvatarView(
                            title: name,
                            remoteURL: model.usesFixtures ? nil : avatarURL,
                            minimumShortEdge: 380,
                            pixelLimit: 600
                        )

                        if portraitHovering {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(.black.opacity(0.56), in: Circle())
                                .overlay {
                                    Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.6)
                                }
                                .padding(8)
                                .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        }
                    }
                    .frame(width: 126, height: 168)
                    .clipShape(portraitShape)
                    .overlay {
                        portraitShape.strokeBorder(
                            DokiCinemaSurfaces.specularRimGradient(hovering: portraitHovering),
                            lineWidth: portraitHovering ? 1.25 : 0.9
                        )
                    }
                    .shadow(color: .black.opacity(0.52), radius: 26, y: 14)
                    .shadow(color: .black.opacity(0.26), radius: 8, y: 4)
                    .scaleEffect(portraitHovering && !reduceMotion ? 1.028 : 1.0)
                }
                .frame(width: 126, height: 168)
            }
            .buttonStyle(.plain)
            .onHover { inside in
                if reduceMotion {
                    portraitHovering = inside
                } else {
                    withAnimation(MacMotion.micro) {
                        portraitHovering = inside
                    }
                }
            }
            .help("点击赏析高清肖像")
            .accessibilityLabel("\(name) 肖像，点击查看大图")
            .accessibilityIdentifier("credit-portrait-button")
            .padding(.top, portraitTopPad)

            // Centered Name & Condensed Role / Stats Line
            VStack(alignment: .center, spacing: 7) {
                Text(name)
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-0.5)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.32), radius: 10, y: 3)

                HStack(spacing: 7) {
                    Text(profileRoleLabel)
                        .lineLimit(1)
                    if !data.works.isEmpty {
                        Text("·")
                            .opacity(0.48)
                        Text(character ? "登场 \(data.works.count) 部动画" : "\(data.works.count) 部作品")
                            .monospacedDigit()
                    }
                    if watchedCount > 0 {
                        Text("·")
                            .opacity(0.48)
                        Text("在追/已看 \(watchedCount) 部")
                            .foregroundStyle(palette.badgeTint)
                            .fontWeight(.semibold)
                            .monospacedDigit()
                    }
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(1)

                // Airy dark-glass character/person fact micro-tags
                if !facts.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(facts) { fact in
                            HStack(spacing: 4) {
                                Text(fact.label)
                                    .foregroundStyle(.white.opacity(0.50))
                                Text(fact.value)
                                    .foregroundStyle(.white.opacity(0.88))
                                    .fontWeight(.medium)
                            }
                            .font(.system(size: 12))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                reduceTransparency ? Color(white: 0.16) : Color.white.opacity(0.075),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule().strokeBorder(Color.white.opacity(0.11), lineWidth: 0.55)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }

            // Comfortable centered-measure bio prose + inline archive & AI translate actions
            if !summary.isEmpty {
                let fullBio = data.summaryParagraphs.joined(separator: "\n\n")
                let creditEntityType: AITranslationEntityType = character ? .characterBio : .personBio
                let creditEntityKey = "\(character ? "char" : "person")-\(creditID)"
                let creditGlossary = AITranslationGlossaryBuilder.forCredit(
                    name: name,
                    originalName: data.detail?.name,
                    works: data.works
                )
                let displayedBio: String = {
                    if model.ai.isShowingTranslatedMetadata(
                        entityType: creditEntityType,
                        entityID: creditEntityKey,
                        sourceText: fullBio
                    ),
                       let translated = model.ai.cachedTranslation(
                        entityType: creditEntityType,
                        entityID: creditEntityKey,
                        sourceText: fullBio
                       ) {
                        return translated.components(separatedBy: "\n\n").prefix(2).joined(separator: " ")
                    }
                    return summary
                }()

                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        showBio = true
                    } label: {
                        Text(displayedBio)
                            .font(.system(size: 14.5))
                            .lineSpacing(5.5)
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 14) {
                        Button {
                            showBio = true
                        } label: {
                            HStack(spacing: 4) {
                                Text("阅读完整档案")
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.badgeTint)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("credit-read-full-bio")

                        SharedAIMetadataTranslatePill(
                            ai: model.ai,
                            entityType: creditEntityType,
                            entityID: creditEntityKey,
                            sourceText: fullBio,
                            glossary: creditGlossary,
                            compactLabel: "译简介",
                            inlineError: false
                        )
                    }

                    if !model.ai.isTranslatingMetadata(entityType: creditEntityType, entityID: creditEntityKey, sourceText: fullBio),
                       let err = model.ai.translationError(entityType: creditEntityType, entityID: creditEntityKey, sourceText: fullBio) {
                        SharedAIMetadataTranslationErrorRow(
                            ai: model.ai,
                            entityType: creditEntityType,
                            entityID: creditEntityKey,
                            sourceText: fullBio,
                            glossary: creditGlossary,
                            errorText: err
                        )
                    }
                }
                .frame(maxWidth: bioWidth, alignment: .leading)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("credit-profile-header")
    }

    // MARK: - 3. Character Voice Actors (Centered Dark Glass Pills)

    private func voiceActorsSection(palette: SubjectThemePalette, readingWidth: CGFloat) -> some View {
        VStack(alignment: .center, spacing: 11) {
            HStack(spacing: 7) {
                Text("配音声优")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.68))
                Text("\(castEntries.count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.56))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.09), in: Capsule())
            }
            .accessibilityAddTraits(.isHeader)

            if let castNote {
                Text(castNote)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.56))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: readingWidth)
            }

            if castEntries.count <= 3 {
                HStack(spacing: 12) {
                    ForEach(castEntries) { entry in
                        MacCreditActorGlassPill(
                            actor: entry.credit,
                            detail: entry.compactDetail.isEmpty ? entry.detail : entry.compactDetail,
                            model: model,
                            badgeTint: palette.badgeTint
                        )
                    }
                }
                .frame(maxWidth: readingWidth)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(castEntries) { entry in
                            MacCreditActorGlassPill(
                                actor: entry.credit,
                                detail: entry.compactDetail.isEmpty ? entry.detail : entry.compactDetail,
                                model: model,
                                badgeTint: palette.badgeTint
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollClipDisabled()
                .frame(maxWidth: readingWidth)
            }
        }
        .accessibilityIdentifier("credit-actors-rail")
    }

    // MARK: - 4. Works Chronicle Timeline & Clean Specular Poster Wall

    @ViewBuilder
    private func worksSection(
        palette: SubjectThemePalette,
        filteredWorks: [Subject],
        timelineEntries: [CreditTimelineEntry],
        readingWidth: CGFloat
    ) -> some View {
        let posterWallMaxWidth = MacCreditCinemaLogic.posterWallWidth(for: measuredWidth)
        let activeContainerWidth = viewMode == .timeline ? readingWidth : posterWallMaxWidth

        VStack(alignment: .leading, spacing: 16) {
            if data.hasActiveFilters || data.sortMode != .newest || viewMode != .timeline {
                activeFilterStrip(palette: palette, shownCount: filteredWorks.count)
            }

            if filteredWorks.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 28))
                        .foregroundStyle(.white.opacity(0.5))
                    Text("当前筛选条件下没有作品")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.76))
                    Button("重置筛选") {
                        data.resetFilters()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.white, in: Capsule())
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else if viewMode == .timeline {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(timelineEntries.enumerated()), id: \.element.id) { index, entry in
                        let needsEnrichment = (entry.subject.airDate ?? "").isEmpty && entry.subject.year == 0
                        MacCreditCinemaTimelineRow(
                            entry: entry,
                            isFirst: index == 0,
                            isLast: index == timelineEntries.count - 1,
                            model: model,
                            reduceTransparency: reduceTransparency,
                            reduceMotion: reduceMotion,
                            badgeTint: palette.badgeTint
                        )
                        .modifier(MacCreditEnrichmentTaskModifier(
                            needsEnrichment: needsEnrichment,
                            tick: data.enrichmentTick,
                            action: { _ = data.enrichNextBatchIfNeeded(model: model) }
                        ))
                    }
                    if data.hasPendingEnrichment {
                        enrichmentFooter
                    }
                }
                .accessibilityIdentifier("credit-works-timeline")
            } else {
                let metrics = MacCatalogLogic.cardSize(for: posterWallMaxWidth)
                let rows = MacGridRows.chunk(filteredWorks, columns: metrics.columns)
                let centerSingleRow = rows.count == 1 && filteredWorks.count < metrics.columns

                LazyVStack(alignment: centerSingleRow ? .center : .leading, spacing: 20) {
                    ForEach(rows) { row in
                        let shouldPrefetch = row.items.contains {
                            ($0.airDate ?? "").isEmpty && $0.year == 0
                        }
                        HStack(alignment: .top, spacing: 18) {
                            ForEach(row.items) { subject in
                                MacPosterCard(
                                    subject: subject,
                                    width: metrics.width,
                                    height: metrics.height,
                                    model: model,
                                    subtitle: data.cardSubtitle(for: subject, followTitle: statusLine(for: subject)),
                                    isFollowed: isWatching(subject),
                                    showsRatingBadge: false,
                                    cinemaStyle: true
                                )
                            }
                            if !centerSingleRow {
                                Spacer(minLength: 0)
                            }
                        }
                        .task(id: shouldPrefetch ? data.enrichmentTick : -1) {
                            if shouldPrefetch {
                                _ = data.enrichNextBatchIfNeeded(model: model)
                            }
                        }
                    }
                    if data.hasPendingEnrichment {
                        enrichmentFooter
                    }
                }
                .frame(maxWidth: .infinity, alignment: centerSingleRow ? .center : .leading)
                .accessibilityIdentifier("credit-works-grid")
            }
        }
        .frame(maxWidth: activeContainerWidth, alignment: .leading)
    }

    private func activeFilterStrip(palette: SubjectThemePalette, shownCount: Int) -> some View {
        HStack(spacing: 8) {
            filterChip(
                title: "\(viewMode.title) · \(data.sortMode.title)",
                active: false,
                tint: palette.badgeTint
            )
            if let role = data.roleFilter {
                Button {
                    data.roleFilter = nil
                } label: {
                    filterChip(title: "\(role) ×", active: true, tint: palette.badgeTint)
                }
                .buttonStyle(.plain)
            }
            if data.watchedOnly {
                Button {
                    data.watchedOnly = false
                } label: {
                    filterChip(title: "在追 / 已看 ×", active: true, tint: palette.badgeTint)
                }
                .buttonStyle(.plain)
            }
            Text("\(shownCount) / \(data.works.count) 部")
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.56))
            Spacer(minLength: 0)
            if data.hasActiveFilters {
                Button("重置") {
                    data.resetFilters()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.badgeTint)
            }
        }
    }

    private func filterChip(title: String, active: Bool, tint: Color) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(active ? .white : .white.opacity(0.84))
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(
                active ? tint.opacity(0.30) : Color.white.opacity(0.095),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    active ? tint.opacity(0.55) : Color.white.opacity(0.15),
                    lineWidth: 0.6
                )
            }
    }

    private func statusLine(for subject: Subject) -> String? {
        if model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id) {
            return model.resolvedFollowState(for: subject.id).title
        }
        return nil
    }

    private func isWatching(_ subject: Subject) -> Bool {
        guard model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id) else {
            return false
        }
        return model.resolvedFollowState(for: subject.id) == .watching
    }

    private var enrichmentFooter: some View {
        HStack(spacing: 8) {
            if data.isEnrichingMetadata {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text("正在补全更早作品的封面与年份…")
            } else {
                Image(systemName: "clock.arrow.circlepath")
                Text("继续下滑补全剩余 \(data.pendingEnrichmentCount) 部作品资料")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.white.opacity(0.68))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .task(id: data.enrichmentTick) {
            _ = data.enrichNextBatchIfNeeded(model: model)
        }
        .accessibilityIdentifier("credit-enrichment-footer")
    }

    // MARK: - 5. Floating Liquid Glass Menu Orb (Bottom-Trailing)

    private func floatingControlOrb(palette: SubjectThemePalette) -> some View {
        let hasBadge = data.hasActiveFilters || data.sortMode != .newest || viewMode != .timeline

        return Menu {
            Section("展示方式") {
                ForEach(CreditWorksViewMode.allCases) { mode in
                    Button {
                        storedViewMode = mode.rawValue
                    } label: {
                        Label(
                            mode.title,
                            systemImage: viewMode == mode ? "checkmark" : mode.systemImage
                        )
                    }
                }
            }

            Section("排序") {
                ForEach(CreditWorksSort.allCases) { sort in
                    Button {
                        data.sortMode = sort
                    } label: {
                        if data.sortMode == sort {
                            Label(sort.title, systemImage: "checkmark")
                        } else {
                            Text(sort.title)
                        }
                    }
                }
            }

            Section("筛选") {
                if watchedCount > 0 || data.watchedOnly {
                    Button {
                        data.watchedOnly.toggle()
                    } label: {
                        Label(
                            "仅看在追 / 已看",
                            systemImage: data.watchedOnly ? "checkmark.circle.fill" : "eye"
                        )
                    }
                }

                if !data.availableRoleFilters.isEmpty {
                    Menu("按职务筛选") {
                        Button {
                            data.roleFilter = nil
                        } label: {
                            if data.roleFilter == nil {
                                Label("全部职务", systemImage: "checkmark")
                            } else {
                                Text("全部职务")
                            }
                        }
                        ForEach(data.availableRoleFilters, id: \.self) { bucket in
                            Button {
                                data.roleFilter = bucket
                            } label: {
                                if data.roleFilter == bucket {
                                    Label(bucket, systemImage: "checkmark")
                                } else {
                                    Text(bucket)
                                }
                            }
                        }
                    }
                }

                if data.hasActiveFilters {
                    Button(role: .destructive) {
                        data.resetFilters()
                    } label: {
                        Label("重置筛选", systemImage: "arrow.counterclockwise")
                    }
                }
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .modifier(MacCinemaCircleGlassModifier(reduceTransparency: reduceTransparency))
                    .shadow(color: .black.opacity(0.36), radius: 14, y: 6)

                if hasBadge {
                    Circle()
                        .fill(palette.badgeTint)
                        .frame(width: 9, height: 9)
                        .overlay {
                            Circle().strokeBorder(Color.black.opacity(0.50), lineWidth: 1.5)
                        }
                        .offset(x: -3, y: 3)
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("切换编年史 / 海报墙、排序与筛选")
        .accessibilityLabel("切换视图、排序与筛选作品")
        .accessibilityIdentifier("credit-filter-menu")
    }
}

// MARK: - Few-Work Widescreen Still Bokeh Stage (with 3-Frame Collector Fallback)

private struct MacCreditWideStillStage: View {
    let subject: Subject
    let wideState: WideArtworkState
    let heroHeight: CGFloat
    let activeMelt: Color
    let fallbackWorks: [Subject]
    let usesFixtures: Bool

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var extractor = SubjectPosterColorExtractor.shared
    @State private var renderedBitmap: PlatformImage?
    @State private var renderedSourceKey: String?
    @State private var loadFailed = false

    private struct ArtworkLoadKey: Equatable {
        let subjectID: String
        let stateKey: String
    }

    private var stateKey: String {
        switch wideState {
        case .resolving: return "resolving"
        case let .ready(wide): return "ready:\(wide.fullURL.absoluteString)"
        case let .mapFallback(url): return "map:\(url.absoluteString)"
        case .unavailable: return "unavailable"
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let renderedBitmap {
                GeometryReader { geometry in
                    Image(platformImage: renderedBitmap)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .center)
                }
                .frame(maxWidth: .infinity)
                .frame(height: heroHeight)
                .macScrollParallaxHeader(baseHeight: heroHeight, maxPullScale: 0.14, parallaxFactor: 0.22)
                .clipped()

                // Subtle top scrim for floating Liquid Glass toolbar
                LinearGradient(
                    colors: [Color.black.opacity(0.32), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 82)
                .frame(maxHeight: .infinity, alignment: .top)

                // Soft bottom vignette & centered portrait halo
                LinearGradient(
                    stops: [
                        .init(color: activeMelt.opacity(0.86), location: 0.00),
                        .init(color: Color.black.opacity(0.36), location: 0.34),
                        .init(color: Color.black.opacity(0.10), location: 0.62),
                        .init(color: .clear, location: 0.84)
                    ],
                    startPoint: .bottom,
                    endPoint: .top
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: activeMelt)
            } else {
                // Editorial 3-frame collector showcase when wide still is unavailable or loading
                MacCreditTriFrameFallbackBackdrop(
                    works: fallbackWorks.isEmpty ? [subject] : fallbackWorks,
                    heroHeight: heroHeight,
                    activeMelt: activeMelt,
                    usesFixtures: usesFixtures,
                    reduceTransparency: reduceTransparency
                )
            }
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.00),
                    .init(color: .black, location: 0.56),
                    .init(color: .black.opacity(0.74), location: 0.74),
                    .init(color: .black.opacity(0.24), location: 0.89),
                    .init(color: .clear, location: 0.99),
                    .init(color: .clear, location: 1.00)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: ArtworkLoadKey(subjectID: subject.id, stateKey: stateKey)) {
            await loadAndRender()
        }
    }

    private func applyRendered(_ source: PlatformImage, sourceKey: String) async {
        guard let cg = source.dokiCGImage else {
            renderedBitmap = source
            renderedSourceKey = sourceKey
            return
        }
        if let prepared = await MacHeroBackdropRenderer.shared.render(cg, soften: true) {
            guard !Task.isCancelled else { return }
            let image = PlatformImage.dokiFromCGImage(prepared.image)
            if reduceMotion || renderedBitmap != nil {
                renderedBitmap = image
            } else {
                withAnimation(.easeOut(duration: 0.28)) {
                    renderedBitmap = image
                }
            }
            renderedSourceKey = sourceKey
            if let color = prepared.color {
                extractor.rememberHeroColor(color, for: subject.id)
            }
        } else {
            renderedBitmap = source
            renderedSourceKey = sourceKey
        }
    }

    private func loadAndRender() async {
        let targetKey = "\(subject.id)|\(stateKey)"
        if renderedBitmap != nil, renderedSourceKey == targetKey {
            return
        }
        loadFailed = false

        if usesFixtures {
            if let asset = subject.backdropAsset, let bundled = PlatformImage.dokiNamed(asset) {
                await applyRendered(bundled, sourceKey: targetKey)
                return
            }
            return
        }

        switch wideState {
        case .resolving:
            if let asset = subject.backdropAsset, let bundled = PlatformImage.dokiNamed(asset) {
                await applyRendered(bundled, sourceKey: "\(targetKey)|bundled")
            }
            return
        case let .ready(wide):
            if renderedBitmap == nil,
               let preview = DokiArtworkView.cachedImage(at: wide.previewURL, pixelLimit: 1_600)
                ?? DokiArtworkView.cachedImage(at: wide.previewURL) {
                await applyRendered(preview, sourceKey: "\(targetKey)|preview")
            } else if renderedBitmap == nil,
                      let loadedPreview = try? await DokiArtworkView.loadImage(at: wide.previewURL, pixelLimit: 1_600),
                      !Task.isCancelled {
                await applyRendered(loadedPreview, sourceKey: "\(targetKey)|preview")
            }
            if let full = try? await DokiArtworkView.loadImage(at: wide.fullURL, pixelLimit: 2_560),
               !Task.isCancelled {
                await applyRendered(full, sourceKey: targetKey)
                return
            }
            if renderedBitmap == nil && !Task.isCancelled {
                loadFailed = true
            }
        case let .mapFallback(url):
            if let cached = DokiArtworkView.cachedImage(at: url, pixelLimit: 2_560)
                ?? DokiArtworkView.cachedImage(at: url) {
                await applyRendered(cached, sourceKey: targetKey)
                return
            }
            if let loaded = try? await DokiArtworkView.loadImage(at: url, pixelLimit: 2_560),
               !Task.isCancelled {
                await applyRendered(loaded, sourceKey: targetKey)
                return
            }
            if let asset = subject.backdropAsset, let bundled = PlatformImage.dokiNamed(asset) {
                await applyRendered(bundled, sourceKey: targetKey)
                return
            }
            if !Task.isCancelled { loadFailed = true }
        case .unavailable:
            if let asset = subject.backdropAsset, let bundled = PlatformImage.dokiNamed(asset) {
                await applyRendered(bundled, sourceKey: targetKey)
            }
        }
    }
}

/// Bespoke 3-frame angled collector showcase used when a few-work character has
/// no 16:9 TMDB still available — avoids repeating the same poster 12 times.
private struct MacCreditTriFrameFallbackBackdrop: View {
    let works: [Subject]
    let heroHeight: CGFloat
    let activeMelt: Color
    let usesFixtures: Bool
    let reduceTransparency: Bool

    var body: some View {
        let primary = works.first
        let secondary = works.count > 1 ? works[1] : primary
        let tertiary = works.count > 2 ? works[2] : secondary

        ZStack {
            // Soft blurred atmosphere extracted from the anchor cover
            if let primary {
                DokiBlurredArtworkView(
                    assetName: primary.posterAsset,
                    title: primary.title,
                    accentHex: primary.accentHex,
                    remoteURL: usesFixtures ? nil : (primary.preferredHeroPosterURL ?? primary.preferredCardPosterURL),
                    pixelLimit: 180,
                    blurRadius: 44
                )
                .scaleEffect(1.22)
                .opacity(reduceTransparency ? 0.34 : 0.62)
            }

            // Three large, staggered floating poster frames with refined depth
            HStack(spacing: 34) {
                if let secondary {
                    collectorFrame(subject: secondary, width: 176, height: 256, angle: -9, opacity: 0.56)
                        .offset(y: 18)
                }
                if let primary {
                    collectorFrame(subject: primary, width: 204, height: 296, angle: -3.5, opacity: 0.78)
                        .offset(y: -16)
                }
                if let tertiary {
                    collectorFrame(subject: tertiary, width: 176, height: 256, angle: 7.5, opacity: 0.54)
                        .offset(y: 22)
                }
            }
            .offset(y: -12)

            RadialGradient(
                stops: [
                    .init(color: activeMelt.opacity(0.60), location: 0.0),
                    .init(color: activeMelt.opacity(0.26), location: 0.48),
                    .init(color: .clear, location: 0.84)
                ],
                center: UnitPoint(x: 0.5, y: 0.78),
                startRadius: 24,
                endRadius: 340
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .clipped()
    }

    private func collectorFrame(subject: Subject, width: CGFloat, height: CGFloat, angle: Double, opacity: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return DokiArtworkView(
            assetName: subject.posterAsset,
            title: subject.title,
            accentHex: subject.accentHex,
            contentMode: .fill,
            remoteURL: usesFixtures ? nil : subject.preferredCardPosterURL,
            retainWhileLoading: true,
            pixelLimit: 360
        )
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.42), radius: 22, y: 12)
        .rotationEffect(.degrees(angle))
        .opacity(opacity)
    }
}

// MARK: - Voice Actor Dark Glass Pill

private struct MacCreditActorGlassPill: View {
    let actor: CatalogCredit
    let detail: String
    let model: AppModel
    let badgeTint: Color

    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var avatarURL: URL? {
        actor.imageURL.flatMap { model.bangumiRoutePolicy.imageURL($0.absoluteString) ?? $0 }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        NavigationLink(value: AppRoute.credit(actor.id, false)) {
            HStack(spacing: 12) {
                ZStack {
                    Color(dokiHex: "1C222D")
                    DokiPersonAvatarView(
                        title: actor.name,
                        remoteURL: model.usesFixtures ? nil : avatarURL,
                        minimumShortEdge: 220,
                        pixelLimit: 360
                    )
                }
                .frame(width: 48, height: 48)
                .clipShape(Circle())
                .overlay {
                    Circle().strokeBorder(
                        hovering ? badgeTint.opacity(0.82) : Color.white.opacity(0.20),
                        lineWidth: hovering ? 1.35 : 0.75
                    )
                }
                .scaleEffect(hovering && !reduceMotion ? 1.05 : 1.0)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(actor.name)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(detail.isEmpty ? "声优 · 人物资料" : detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.64))
                        .lineLimit(1)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white.opacity(hovering ? 0.86 : 0.42))
                    .offset(x: hovering && !reduceMotion ? 2.5 : 0)
                    .padding(.leading, 4)
            }
            .padding(.leading, 11)
            .padding(.trailing, 16)
            .padding(.vertical, 9)
            .background(
                reduceTransparency
                    ? Color(white: hovering ? 0.20 : 0.14)
                    : Color.white.opacity(hovering ? 0.145 : 0.085),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    DokiCinemaSurfaces.specularRimGradient(hovering: hovering),
                    lineWidth: hovering ? 1.0 : 0.65
                )
            }
            .shadow(color: .black.opacity(hovering ? 0.34 : 0.16), radius: hovering ? 14 : 6, y: hovering ? 5 : 2)
            .contentShape(shape)
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.978))
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
        .accessibilityLabel(actor.name)
        .accessibilityValue(detail)
        .accessibilityIdentifier("credit-actor-\(actor.id)")
    }
}

// MARK: - Movie Chronicle Timeline Row

private struct MacCreditEnrichmentTaskModifier: ViewModifier {
    let needsEnrichment: Bool
    let tick: Int
    let action: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if needsEnrichment {
            content.task(id: tick) { action() }
        } else {
            content
        }
    }
}

private struct MacCreditCinemaTimelineRow: View {
    let entry: CreditTimelineEntry
    let isFirst: Bool
    let isLast: Bool
    let model: AppModel
    let reduceTransparency: Bool
    let reduceMotion: Bool
    let badgeTint: Color

    @State private var hovering = false

    private var trackedFollowState: Subject.FollowState? {
        let tracked = model.followOverrides[entry.subject.id] != nil
            || model.accountCollectionIDs.contains(entry.subject.id)
        guard tracked else { return nil }
        return model.resolvedFollowState(for: entry.subject.id)
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let posterShape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        HStack(alignment: .top, spacing: 14) {
            // Left year & month gutter
            VStack(alignment: .trailing, spacing: 3) {
                if entry.showYearLabel {
                    Text(entry.dateParts.yearLabel)
                        .font(.system(size: 18, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.94))
                        .lineLimit(1)
                }
                if let month = entry.dateParts.monthLabel {
                    Text(month)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.56))
                        .lineLimit(1)
                }
            }
            .frame(width: 58, alignment: .trailing)
            .padding(.top, 6)

            // Center optical timeline rail & glowing node dot
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color.white.opacity(isFirst ? 0 : 0.18))
                    .frame(width: 1.5, height: 12)

                Circle()
                    .fill(entry.showYearLabel ? Color.white : Color.white.opacity(0.52))
                    .frame(width: entry.showYearLabel ? 8 : 6, height: entry.showYearLabel ? 8 : 6)
                    .shadow(color: entry.showYearLabel ? .white.opacity(0.45) : .clear, radius: 5)

                Rectangle()
                    .fill(Color.white.opacity(isLast ? 0 : 0.18))
                    .frame(width: 1.5)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 12)

            // Right translucent dark-glass work card
            NavigationLink(value: AppRoute.subject(entry.subject.id)) {
                HStack(alignment: .top, spacing: 16) {
                    DokiArtworkView(
                        assetName: entry.subject.posterAsset,
                        title: entry.subject.title,
                        accentHex: entry.subject.accentHex,
                        contentMode: .fill,
                        remoteURL: model.usesFixtures ? nil : entry.subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 280
                    )
                    .frame(width: 68, height: 96)
                    .clipShape(posterShape)
                    .overlay {
                        posterShape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
                    }
                    .shadow(color: .black.opacity(0.32), radius: 8, y: 4)
                    .scaleEffect(hovering && !reduceMotion ? 1.03 : 1.0)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(entry.subject.title)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 4)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white.opacity(hovering ? 0.72 : 0.0))
                                .offset(x: hovering || reduceMotion ? 0 : -4)
                        }

                        if let meta = entry.metadataSummary {
                            Text(meta)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.white.opacity(0.60))
                                .lineLimit(1)
                        }

                        if let role = entry.roleSummary {
                            Text(role)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.86))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 2)

                        if entry.subject.rating != nil || trackedFollowState != nil {
                            HStack(spacing: 12) {
                                if let rating = entry.subject.rating, rating > 0 {
                                    HStack(spacing: 5) {
                                        Text("BGM")
                                            .font(.system(size: 9.5, weight: .heavy))
                                            .tracking(0.3)
                                            .foregroundStyle(.white.opacity(0.82))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        Text(String(format: "%.1f", rating))
                                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                                            .foregroundStyle(Color(dokiHex: "F5A623"))
                                    }
                                }

                                if let follow = trackedFollowState {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(followColor(for: follow))
                                            .frame(width: 6.5, height: 6.5)
                                        Text(follow.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.white.opacity(0.82))
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                }
                .padding(12)
                .background(
                    reduceTransparency
                        ? Color(white: hovering ? 0.19 : 0.14)
                        : Color.white.opacity(hovering ? 0.135 : 0.082),
                    in: cardShape
                )
                .overlay {
                    cardShape.strokeBorder(
                        DokiCinemaSurfaces.specularRimGradient(hovering: hovering),
                        lineWidth: hovering ? 1.0 : 0.6
                    )
                }
                .shadow(color: .black.opacity(hovering ? 0.30 : 0.12), radius: hovering ? 14 : 6, y: hovering ? 5 : 2)
                .contentShape(cardShape)
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.988))
            .onHover { inside in
                if reduceMotion {
                    hovering = inside
                } else {
                    withAnimation(MacMotion.micro) {
                        hovering = inside
                    }
                }
            }
            .padding(.bottom, isLast ? 0 : 14)
            .accessibilityIdentifier("credit-timeline-work-\(entry.subject.id)")
        }
    }

    private func followColor(for state: Subject.FollowState) -> Color {
        switch state {
        case .watching: return DokiTheme.accent
        case .completed: return Color(dokiHex: "30D158")
        case .planned: return badgeTint
        case .paused: return Color(dokiHex: "F5A623")
        case .dropped: return .white.opacity(0.45)
        }
    }
}

// MARK: - Transparent Cinema Toolbar Chrome

private struct MacCreditScrolledTopFade: View {
    let subject: Subject?
    let visible: Bool

    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = SubjectPosterColorExtractor.shared

    var body: some View {
        let melt = extractor.themePalette(for: subject, scheme: .dark, pureBlack: pureBlack).heroMelt

        LinearGradient(
            stops: [
                .init(color: melt.opacity(0.94), location: 0.00),
                .init(color: melt.opacity(0.76), location: 0.44),
                .init(color: melt.opacity(0.26), location: 0.80),
                .init(color: .clear, location: 1.00)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 76)
        .ignoresSafeArea(edges: .top)
        .opacity(visible ? 1.0 : 0.0)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: visible)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: melt)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct MacCreditScrollChromeModifier<StandaloneAI: View>: ViewModifier {
    let subject: Subject?
    let title: String
    let threshold: CGFloat
    @ViewBuilder let aiButton: () -> StandaloneAI

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var isScrolledPastHeader = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                MacCreditScrolledTopFade(subject: subject, visible: isScrolledPastHeader)
            }
            .onScrollGeometryChange(for: Bool.self) { geo in
                (geo.contentOffset.y + geo.contentInsets.top) > threshold
            } action: { _, scrolled in
                guard isScrolledPastHeader != scrolled else { return }
                DispatchQueue.main.async {
                    guard isScrolledPastHeader != scrolled else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.20)) {
                        isScrolledPastHeader = scrolled
                    }
                }
            }
            .navigationTitle(isScrolledPastHeader ? title : "")
            .toolbarBackground(.hidden, for: .windowToolbar)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollEdgeEffectHidden(!isScrolledPastHeader, for: .top)
            .toolbar {
                ToolbarSpacer(.flexible)
                ToolbarItem(placement: .primaryAction) {
                    aiButton()
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}

// MARK: - High-Resolution Collector Portrait Viewer

struct MacCreditPortraitViewer: View {
    let title: String
    let roleLabel: String
    let remoteURL: URL?
    var themeSubject: Subject? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color(dokiHex: "0B0C0E").ignoresSafeArea()

            if let themeSubject {
                DokiBlurredArtworkView(
                    assetName: themeSubject.posterAsset,
                    title: themeSubject.title,
                    accentHex: themeSubject.accentHex,
                    remoteURL: themeSubject.preferredHeroPosterURL ?? themeSubject.preferredCardPosterURL,
                    pixelLimit: 180,
                    blurRadius: 48
                )
                .scaleEffect(1.24)
                .opacity(0.56)
                .ignoresSafeArea()
            }

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.32), location: 0),
                    .init(color: .black.opacity(0.60), location: 0.55),
                    .init(color: .black.opacity(0.86), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(roleLabel)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.56))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("关闭") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                GeometryReader { geo in
                    let maxH = max(240, geo.size.height)
                    let maxW = max(180, geo.size.width)
                    let portraitH = min(maxH, maxW * 1.36)
                    let portraitW = portraitH / 1.36
                    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

                    ZStack {
                        Color(dokiHex: "191E28")
                        DokiPersonAvatarView(
                            title: title,
                            remoteURL: remoteURL,
                            minimumShortEdge: 720,
                            pixelLimit: 1_280
                        )
                    }
                    .frame(width: portraitW, height: portraitH)
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(
                            DokiCinemaSurfaces.specularRimGradient(hovering: true),
                            lineWidth: 1.0
                        )
                    }
                    .shadow(color: .black.opacity(0.60), radius: 34, y: 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                Text("高清人物肖像赏析 · 按 Esc 关闭")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.46))
            }
            .padding(24)
        }
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 560, idealWidth: 680, minHeight: 540, idealHeight: 680)
        .accessibilityIdentifier("credit-portrait-viewer")
    }
}

// MARK: - Dark Cinema Editorial Person / Character Bio Sheet

struct MacCreditBioSheet: View {
    @Bindable var model: AppModel
    let creditID: Int
    let character: Bool
    let detail: CatalogPersonDetail?
    let worksCount: Int
    let watchedCount: Int
    let fallbackName: String
    var themeSubject: Subject? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var name: String {
        detail?.name ?? fallbackName
    }

    private var avatarURL: URL? {
        let rawImage = [detail?.images?.large, detail?.images?.medium, detail?.images?.small]
            .compactMap(CatalogSubject.approvedImage)
            .first?
            .absoluteString
        return rawImage.flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
            ?? model.curatedCreatorAvatars[creditID]
            ?? DiscoveryCuration.creators.first { $0.personID == creditID }?
                .defaultAvatarURL
                .flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
    }

    private var paragraphs: [String] {
        BangumiBBCodeCleaner.paragraphs(detail?.summary ?? "")
    }

    private var facts: [MacSheetFact] {
        (detail?.displayFacts ?? []).map { MacSheetFact(label: $0.label, value: $0.value) }
    }

    private var chips: [String] {
        var values: [String] = []
        if !careerChips.isEmpty {
            values.append(contentsOf: careerChips)
        }
        if worksCount > 0 {
            values.append(character ? "登场 \(worksCount) 部动画" : "参与 \(worksCount) 部动画")
        }
        if watchedCount > 0 {
            values.append("在追/已看 \(watchedCount) 部")
        }
        return values
    }

    private var careerChips: [String] {
        detail?.localizedCareers ?? []
    }

    private var bangumiURL: URL? {
        guard creditID > 0 else { return nil }
        return URL(string: "https://bgm.tv/\(character ? "character" : "person")/\(creditID)")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    MacSheetIdentityHeader(
                        title: name,
                        subtitle: nil,
                        chips: chips,
                        titleSize: 30
                    ) {
                        let sheetPortraitShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                        ZStack {
                            Color(dokiHex: "191E28")
                            DokiPersonAvatarView(
                                title: name,
                                remoteURL: model.usesFixtures ? nil : avatarURL,
                                minimumShortEdge: 340,
                                pixelLimit: 520
                            )
                        }
                        .frame(width: 86, height: 114)
                        .clipShape(sheetPortraitShape)
                        .overlay {
                            sheetPortraitShape.strokeBorder(
                                DokiCinemaSurfaces.specularRimGradient(hovering: false),
                                lineWidth: 0.9
                            )
                        }
                        .shadow(color: .black.opacity(0.42), radius: 16, y: 8)
                    }

                    Divider().opacity(0.22)

                    if paragraphs.isEmpty {
                        Text("暂无简介")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.56))
                    } else {
                        let fullBio = paragraphs.joined(separator: "\n\n")
                        let creditEntityType: AITranslationEntityType = character ? .characterBio : .personBio
                        let creditEntityKey = "\(character ? "char" : "person")-\(creditID)"
                        let creditGlossary = AITranslationGlossaryBuilder.forCredit(
                            name: name,
                            originalName: detail?.name,
                            works: []
                        )
                        let displayedParagraphs: [String] = {
                            if model.ai.isShowingTranslatedMetadata(
                                entityType: creditEntityType,
                                entityID: creditEntityKey,
                                sourceText: fullBio
                            ),
                               let translated = model.ai.cachedTranslation(
                                   entityType: creditEntityType,
                                   entityID: creditEntityKey,
                                   sourceText: fullBio
                               ) {
                                return BangumiBBCodeCleaner.paragraphs(translated)
                            }
                            return paragraphs
                        }()
                        SharedAIMetadataTranslatePill(
                            ai: model.ai,
                            entityType: creditEntityType,
                            entityID: creditEntityKey,
                            sourceText: fullBio,
                            glossary: creditGlossary,
                            compactLabel: "译简介"
                        )
                        MacSheetProse(paragraphs: displayedParagraphs)
                    }

                    if !facts.isEmpty {
                        Divider().opacity(0.22)
                        VStack(alignment: .leading, spacing: 12) {
                            MacSheetSectionLabel(title: "档案")
                            MacSheetFactGrid(facts: facts)
                        }
                    }

                    if let bangumiURL {
                        Divider().opacity(0.22)
                        Link(destination: bangumiURL) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption.weight(.semibold))
                                Text("在 Bangumi 查看")
                                    .font(.caption.weight(.semibold))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(.white.opacity(0.68))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background {
                if let themeSubject {
                    SharedFullPageThemeBackground(subject: themeSubject)
                        .environment(\.colorScheme, .dark)
                } else {
                    Color(dokiHex: pureBlack ? "000000" : "12141B")
                        .overlay(
                            LinearGradient(
                                stops: [
                                    .init(color: Color(dokiHex: "362134").opacity(reduceTransparency ? 0.16 : 0.34), location: 0.0),
                                    .init(color: .clear, location: 0.56)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .ignoresSafeArea()
                }
            }
            .navigationTitle(character ? "角色档案" : "影人档案")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .macSheetNeutralActions()
        }
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 600, idealWidth: 700, maxWidth: 780, minHeight: 460, idealHeight: 580)
    }
}
