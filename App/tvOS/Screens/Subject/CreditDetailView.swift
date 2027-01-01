import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

struct CreditDetailView: View {
    @Bindable var model: AppModel
    let creditID: Int
    let character: Bool
    @State private var data: CreditDetailModel
    @State private var focusID: String?
    @State private var reading = false
    @State private var showPortraitViewer = false
    @State private var showFilterSheet = false
    @State private var extractor = SubjectPosterColorExtractor.shared
    #if DEBUG
    @State private var didAutoOpenReading = false
    #endif
    private let skipAutoLoad: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    init(model: AppModel, creditID: Int, character: Bool, seededData: CreditDetailModel? = nil) {
        self._model = Bindable(model)
        self.creditID = creditID
        self.character = character
        self.skipAutoLoad = seededData != nil
        self._data = State(initialValue: seededData ?? CreditDetailModel())
    }

    private var themeAnchorSubject: Subject? {
        data.collageWorks.first ?? data.works.first
    }

    private var usesWideStillStage: Bool {
        DokiCreditStagePolicy.usesWideStillStage(workCount: data.works.count)
    }

    private var wideAnchorState: WideArtworkState? {
        guard usesWideStillStage, let anchor = themeAnchorSubject else { return nil }
        let resolved = model.subject(id: anchor.id) ?? anchor
        return model.wideArtworkState(for: resolved)
    }

    private var dynamicAmbientTint: Color {
        if let anchor = themeAnchorSubject {
            return extractor.themePalette(for: anchor, scheme: scheme, pureBlack: pureBlack).badgeTint
        }
        return character ? TVDesignTokens.accent(for: scheme) : Color(dokiHex: "6B8CFF")
    }

    private var watchedCount: Int {
        data.watchedCount(model: model)
    }

    private var hasModalPresented: Bool {
        reading || showPortraitViewer || showFilterSheet
    }

    private var profileTitle: String {
        data.detail?.name
            ?? DiscoveryCuration.creators.first { $0.personID == creditID }?.name
            ?? (character ? "角色详情" : "人物详情")
    }

    var body: some View {
        let baseBG = DokiTheme.pageBackground(for: scheme, pureBlack: pureBlack)
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                DokiBackground().ignoresSafeArea()
                TVAmbientHeaderBackdrop(tint: dynamicAmbientTint)
                backdropStage(baseBG: baseBG)
                TVContentWall(
                    sections: sections(viewport: geometry.size),
                    active: model.selectedNavigationPath.last == .credit(creditID, character) && !hasModalPresented,
                    focusID: focusID ?? "person-summary",
                    horizontalInset: 80,
                    onFocus: { id in
                        focusID = id
                        if let sid = personWorkFocusSubjectID(id),
                           let work = data.works.first(where: { $0.id == sid }),
                           (work.airDate ?? "").isEmpty, work.year == 0 {
                            data.enrichNextBatchIfNeeded(model: model)
                        }
                    },
                    onBoundary: { _ in }
                )
            }
        }
        .ignoresSafeArea().toolbar(.hidden, for: .navigationBar)
        .task(id: model.catalogReadIdentity) {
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
        #if DEBUG
        .task(id: "auto-open-reading-\(creditID)") {
            guard ProcessInfo.processInfo.arguments.contains("--demo-open-reading"), !didAutoOpenReading else { return }
            didAutoOpenReading = true
            try? await Task.sleep(for: .seconds(2))
            reading = true
        }
        #endif
        .sheet(isPresented: $reading) {
            readingSheet
        }
        .sheet(isPresented: $showPortraitViewer) {
            DokiCreditPortraitViewer(
                title: profileTitle,
                roleLabel: profileRoleLabel,
                remoteURL: model.usesFixtures ? nil : avatarURL,
                themeSubject: themeAnchorSubject
            )
        }
        .sheet(isPresented: $showFilterSheet) {
            TVCreditFilterSheet(
                title: profileTitle,
                data: data,
                watchedCount: watchedCount
            ) {
                showFilterSheet = false
            }
        }
    }

    @ViewBuilder
    private func backdropStage(baseBG: Color) -> some View {
        if usesWideStillStage, let anchor = themeAnchorSubject {
            let resolved = model.subject(id: anchor.id) ?? anchor
            let wideState = wideAnchorState
            let hasWideArtwork: Bool = {
                if model.usesFixtures {
                    return resolved.backdropAsset.flatMap(PlatformImage.dokiNamed) != nil
                }
                return wideState?.previewURL != nil
                    || resolved.backdropURL != nil
                    || resolved.backdropAsset.flatMap(PlatformImage.dokiNamed) != nil
            }()

            if hasWideArtwork {
                DokiHeroBackdrop(
                    subject: resolved,
                    wideState: model.usesFixtures ? nil : wideState,
                    contentOpacity: 0.92,
                    clearHeight: 560,
                    progressive: true
                )
                .ignoresSafeArea()
            } else if !data.collageWorks.isEmpty {
                DokiCreditCollageBackdrop(
                    works: data.collageWorks,
                    baseColor: baseBG,
                    style: .wideRightFeathered,
                    usesFixtures: model.usesFixtures,
                    darkCanvas: scheme == .dark
                )
                .frame(height: 540)
                .ignoresSafeArea(edges: .top)
            }
        } else if !data.collageWorks.isEmpty {
            DokiCreditCollageBackdrop(
                works: data.collageWorks,
                baseColor: baseBG,
                style: .wideRightFeathered,
                usesFixtures: model.usesFixtures,
                darkCanvas: scheme == .dark
            )
            .frame(height: 560)
            .ignoresSafeArea(edges: .top)
        }
    }

    private var readingSheet: some View {
        let sheetPortraitShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    HStack(alignment: .center, spacing: 28) {
                        ZStack {
                            Color(dokiHex: "191E28")
                            DokiPersonAvatarView(
                                title: profileTitle,
                                remoteURL: model.usesFixtures ? nil : avatarURL,
                                minimumShortEdge: 320,
                                pixelLimit: 500,
                                animateTransition: false
                            )
                        }
                        .frame(width: 112, height: 148)
                        .clipShape(sheetPortraitShape)
                        .overlay {
                            sheetPortraitShape.strokeBorder(
                                DokiCinemaSurfaces.specularRimGradient(hovering: false),
                                lineWidth: 1.0
                            )
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 9) {
                                Circle().fill(profileAccent).frame(width: 8, height: 8)
                                Text(profileRoleLabel)
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            Text(data.detail?.name ?? (character ? "角色档案" : "影人档案"))
                                .font(DokiType.pageTitle)
                                .accessibilityIdentifier("person-reading-title")

                            if !data.works.isEmpty || watchedCount > 0 {
                                HStack(spacing: 10) {
                                    if !data.works.isEmpty {
                                        Text(character ? "登场 \(data.works.count) 部动画" : "参与 \(data.works.count) 部动画")
                                            .foregroundStyle(.secondary)
                                    }
                                    if watchedCount > 0 {
                                        Text("·").foregroundStyle(.tertiary)
                                        Text("在追/已看 \(watchedCount) 部")
                                            .foregroundStyle(profileAccent)
                                            .fontWeight(.semibold)
                                    }
                                }
                                .font(.system(size: 19, weight: .medium))
                            }

                            if !data.displayFacts.isEmpty {
                                HStack(spacing: 10) {
                                    ForEach(Array(data.displayFacts.prefix(4))) { fact in
                                        HStack(spacing: 5) {
                                            Text(fact.label).foregroundStyle(.secondary)
                                            Text(fact.value).foregroundStyle(.primary).fontWeight(.medium)
                                        }
                                        .font(.system(size: 17))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(
                                            TVDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                                            in: Capsule()
                                        )
                                    }
                                }
                            }
                        }

                        Spacer()

                        if !data.cleanedSummary.isEmpty {
                            TVAIMetadataTranslateButton(
                                ai: model.ai,
                                entityType: character ? .characterBio : .personBio,
                                entityID: "\(character ? "char" : "person")-\(creditID)",
                                sourceText: data.cleanedSummary,
                                glossary: TVAITranslationHelper.glossary(
                                    forCreditName: data.detail?.name ?? "",
                                    originalName: data.detail?.name,
                                    works: data.works
                                ),
                                label: "AI 翻译档案"
                            )
                        }
                    }

                    ForEach(Array(displayedParagraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph).font(DokiType.body).lineSpacing(10).focusable()
                    }
                }.padding(60)
            }.background(DokiBackground())
        }.dokiReadingPresentation(text: data.cleanedSummary, minimumHeight: 520)
    }

    private var displayedSummaryText: String {
        guard !data.cleanedSummary.isEmpty else { return "" }
        return TVAITranslationHelper.displayedText(
            ai: model.ai,
            entityType: character ? .characterBio : .personBio,
            entityID: "\(character ? "char" : "person")-\(creditID)",
            sourceText: data.cleanedSummary
        )
    }

    private var displayedParagraphs: [String] {
        let translated = displayedSummaryText
        if translated != data.cleanedSummary && !translated.isEmpty {
            return BangumiBBCodeCleaner.paragraphs(translated)
        }
        return paragraphs
    }

    private var castEntries: [CharacterCastEntry] {
        if data.hasCastMetadata { return data.voiceActors }
        return data.actors.map { CharacterCastEntry(credit: $0) }
    }

    private var castNote: String? {
        guard data.hasCastMetadata, data.voiceActors.count > 1 else { return nil }
        return "同一角色的幼年、成年或不同配音版本可能由不同声优饰演。"
    }

    private var profileRoleLabel: String {
        if character { return "登场角色" }
        let careers = data.localizedCareers
        return careers.isEmpty ? "声优 · 制作人员" : careers.prefix(3).joined(separator: " · ")
    }

    private var profileAccent: Color {
        dynamicAmbientTint
    }

    private var avatarURL: URL? {
        let raw = [data.detail?.images?.large, data.detail?.images?.medium, data.detail?.images?.small]
            .compactMap(CatalogSubject.approvedImage)
            .first
            .flatMap { model.bangumiRoutePolicy.imageURL($0.absoluteString) ?? $0 }
        let curated = model.curatedCreatorAvatars[creditID]
            ?? DiscoveryCuration.creators.first { $0.personID == creditID }?
                .defaultAvatarURL
                .flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
        return raw ?? (character ? nil : curated)
    }

    private var visibleFacts: [CatalogPersonDisplayFact] {
        Array(data.displayFacts.prefix(3))
    }

    private var profileSummaryText: String {
        let translated = displayedSummaryText
        if !translated.isEmpty {
            return translated.replacingOccurrences(of: "\n", with: " ")
        }
        let summary = data.summaryParagraphs.prefix(2).joined(separator: " ")
        return summary.isEmpty ? "暂无简介" : summary
    }

    private var hasProfileSummary: Bool {
        !data.summaryParagraphs.isEmpty
    }

    private var profileHeaderHeight: CGFloat {
        let statsHeight: CGFloat = (!data.works.isEmpty || watchedCount > 0) ? 28 : 0
        let factsHeight: CGFloat = visibleFacts.isEmpty ? 0 : 40
        let estimatedLines = min(3, max(1, Int(ceil(Double(profileSummaryText.count) / 42.0))))
        let summaryHeight = CGFloat(estimatedLines) * 32
        let buttonHeight: CGFloat = hasProfileSummary ? 48 + 14 : 0
        let textHeight = 30 + 62 + statsHeight + factsHeight + summaryHeight + buttonHeight + 14 * 4
        return max(330, min(414, textHeight))
    }

    private var paragraphs: [String] {
        var result: [String] = []
        for paragraph in data.summaryParagraphs {
            let chars = Array(paragraph)
            if chars.count <= 260 {
                result.append(paragraph)
            } else {
                for start in stride(from: 0, to: chars.count, by: 260) {
                    result.append(String(chars[start..<min(start + 260, chars.count)]))
                }
            }
        }
        return result
    }

    private func statusLine(for subject: Subject) -> String? {
        let tracked = model.followOverrides[subject.id] != nil
            || model.accountCollectionIDs.contains(subject.id)
            || model.usesFixtures
        guard tracked else { return nil }
        return model.resolvedFollowState(for: subject.id).title
    }

    private var filterButtonTitle: String {
        var parts: [String] = []
        if let role = data.roleFilter {
            parts.append(role)
        }
        if data.watchedOnly {
            parts.append("在追/已看")
        }
        if data.sortMode != .newest {
            parts.append(data.sortMode.title)
        }
        return parts.isEmpty ? "排序与筛选" : parts.joined(separator: " · ")
    }

    private var hasNonDefaultWorkQuery: Bool {
        data.hasActiveFilters || data.sortMode != .newest
    }

    private func profileSummary(focused: Bool) -> some View {
        let portraitShape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return HStack(alignment: .top, spacing: 40) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            stops: [
                                .init(color: profileAccent.opacity(scheme == .dark ? 0.24 : 0.14), location: 0.0),
                                .init(color: .clear, location: 1.0)
                            ],
                            center: .center,
                            startRadius: 30,
                            endRadius: 170
                        )
                    )
                    .frame(width: 340, height: 340)
                    .allowsHitTesting(false)

                ZStack {
                    Color(dokiHex: "191E28")
                    DokiPersonAvatarView(
                        title: data.detail?.name ?? "",
                        remoteURL: model.usesFixtures ? nil : avatarURL,
                        minimumShortEdge: 448,
                        pixelLimit: 600,
                        animateTransition: false
                    )
                }
                .frame(width: 224, height: 296)
                .clipShape(portraitShape)
                .overlay {
                    portraitShape.strokeBorder(
                        DokiCinemaSurfaces.specularRimGradient(hovering: focused),
                        lineWidth: focused ? 1.5 : 1.1
                    )
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.50 : 0.18), radius: 24, y: 12)
            }
            .frame(width: 224, height: 296)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(profileAccent)
                        .frame(width: 8, height: 8)
                    Text(profileRoleLabel)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.secondary)
                }

                Text(data.detail?.name ?? (character ? "角色" : "制作人员"))
                    .font(.system(size: 52, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if !data.works.isEmpty || watchedCount > 0 {
                    HStack(spacing: 10) {
                        if !data.works.isEmpty {
                            Text(character ? "登场 \(data.works.count) 部动画" : "参与 \(data.works.count) 部动画")
                                .foregroundStyle(.primary.opacity(scheme == .dark ? 0.72 : 0.74))
                        }
                        if watchedCount > 0 {
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text("在追/已看 \(watchedCount) 部")
                                .foregroundStyle(profileAccent)
                                .fontWeight(.semibold)
                        }
                    }
                    .font(.system(size: 19, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                }

                if !visibleFacts.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(visibleFacts) { fact in
                            HStack(spacing: 5) {
                                Text(fact.label)
                                    .foregroundStyle(.secondary)
                                Text(fact.value)
                                    .foregroundStyle(.primary.opacity(0.92))
                                    .fontWeight(.medium)
                            }
                            .font(.system(size: 16.5))
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                reduceTransparency
                                    ? TVDesignTokens.surface2(for: scheme, reduceTransparency: true)
                                    : (scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule().strokeBorder(
                                    scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                                    lineWidth: 0.8
                                )
                            }
                        }
                    }
                }

                if data.loading {
                    ProgressView().tint(TVDesignTokens.accent(for: scheme))
                }

                Text(profileSummaryText)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(.primary.opacity(scheme == .dark ? 0.86 : 0.84))
                    .lineSpacing(8)
                    .lineLimit(3)
                    .frame(maxWidth: 740, alignment: .leading)

                if hasProfileSummary {
                    HStack(spacing: 9) {
                        Text("阅读完整档案")
                            .font(.system(size: 20, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .foregroundStyle(focused ? TVDesignTokens.focusText(for: scheme) : Color.primary)
                    .padding(.horizontal, 22)
                    .frame(height: 48)
                    .background(
                        focused ? TVDesignTokens.focusFill(for: scheme) : TVDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency),
                        in: Capsule()
                    )
                    .overlay {
                        if !focused {
                            Capsule().strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                        }
                    }
                    .shadow(color: TVDesignTokens.focusShadow(for: scheme, focused: focused), radius: focused ? 16 : 0, y: focused ? 6 : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func creditGlassActionPill(
        _ id: String,
        title: String,
        symbol: String,
        width: CGFloat,
        accented: Bool = false,
        bottomAlignedInHeader: Bool = false,
        action: @escaping () -> Void
    ) -> TVWallItem {
        TVWallItem(
            id: id,
            label: title,
            revision: AnyHashable("\(id)|\(title)|\(accented)|\(bottomAlignedInHeader)"),
            focusScale: bottomAlignedInHeader ? 1.0 : 1.055,
            width: width,
            content: { focused in
                let unfocusedFill: Color = {
                    if bottomAlignedInHeader {
                        if scheme == .dark {
                            return reduceTransparency
                                ? Color(dokiHex: "171C26")
                                : Color(dokiHex: "10141D").opacity(0.80)
                        } else {
                            return reduceTransparency
                                ? Color.white
                                : Color.white.opacity(0.88)
                        }
                    }
                    return accented
                        ? profileAccent.opacity(scheme == .dark ? 0.24 : 0.14)
                        : TVDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency)
                }()

                let pill = HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .font(.system(size: 19, weight: .semibold))
                    Text(title)
                        .font(.system(size: 20, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(
                    focused
                        ? TVDesignTokens.focusText(for: scheme)
                        : (accented ? profileAccent : Color.primary)
                )
                .frame(maxWidth: .infinity)
                .frame(height: bottomAlignedInHeader ? 56 : 64)
                .background {
                    if focused {
                        Capsule().fill(TVDesignTokens.focusFill(for: scheme))
                    } else if bottomAlignedInHeader {
                        ZStack {
                            if !reduceTransparency {
                                Capsule().fill(.ultraThinMaterial)
                            }
                            Capsule().fill(unfocusedFill)
                            if accented {
                                Capsule().fill(profileAccent.opacity(scheme == .dark ? 0.24 : 0.14))
                            }
                        }
                    } else {
                        Capsule().fill(unfocusedFill)
                    }
                }
                .overlay {
                    if !focused {
                        if accented {
                            Capsule().strokeBorder(profileAccent.opacity(0.65), lineWidth: 1.1)
                        } else if bottomAlignedInHeader {
                            Capsule().strokeBorder(
                                scheme == .dark ? Color.white.opacity(0.24) : Color.black.opacity(0.12),
                                lineWidth: 1.0
                            )
                        } else {
                            Capsule().strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1.0)
                        }
                    }
                }
                .shadow(
                    color: focused
                        ? TVDesignTokens.focusShadow(for: scheme, focused: true)
                        : (bottomAlignedInHeader
                            ? Color.black.opacity(scheme == .dark ? 0.45 : 0.10)
                            : .clear),
                    radius: focused ? 18 : (bottomAlignedInHeader ? 12 : 0),
                    y: focused ? 8 : (bottomAlignedInHeader ? 5 : 0)
                )
                .scaleEffect(bottomAlignedInHeader && focused ? 1.06 : 1.0)

                if bottomAlignedInHeader {
                    return AnyView(
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            pill
                                .padding(.bottom, 12)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    )
                } else {
                    return AnyView(pill)
                }
            },
            select: action
        )
    }

    private func sections(viewport: CGSize) -> [TVWallSection] {
        let summaryWidth = min(1030, max(520, viewport.width - 160))
        var headerItems: [TVWallItem] = [
            TVWallItem(
                id: "person-summary",
                label: (data.detail?.name ?? "人物") + "，人物简介",
                focusScale: 1.012,
                width: summaryWidth,
                content: { focused in AnyView(profileSummary(focused: focused)) },
                select: { if hasProfileSummary { reading = true } }
            ),
            creditGlassActionPill(
                "person-portrait-viewer",
                title: "高清肖像",
                symbol: "photo.on.rectangle.angled",
                width: 210,
                bottomAlignedInHeader: true
            ) {
                showPortraitViewer = true
            }
        ]
        if data.works.count >= 4 {
            headerItems.append(
                creditGlassActionPill(
                    "person-filter-button",
                    title: filterButtonTitle,
                    symbol: hasNonDefaultWorkQuery
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle",
                    width: hasNonDefaultWorkQuery ? 320 : 236,
                    accented: hasNonDefaultWorkQuery,
                    bottomAlignedInHeader: true
                ) {
                    showFilterSheet = true
                }
            )
        }

        var result = [
            TVWallSection(
                id: "person-header",
                headerHeight: 44,
                size: CGSize(width: summaryWidth, height: profileHeaderHeight),
                gap: 24,
                spacing: 42,
                items: headerItems
            )
        ]

        if let error = data.error {
            result.append(TVWallSection(id: "person-error", size: CGSize(width: 600, height: 80), items: [
                .control("person-retry", title: error, symbol: "arrow.clockwise") { Task { await data.load(model: model, id: creditID, character: character, force: true) } }
            ]))
        }
        if !castEntries.isEmpty {
            let note = castNote
            result.append(TVWallSection(
                id: "person-actors",
                header: AnyView(creditSectionHeader("配音声优", count: castEntries.count, note: note)),
                headerHeight: note == nil ? 74 : 108,
                size: DetailCreditCard.size,
                items: castEntries.map { entry in
                    let actor = entry.credit
                    let detail = entry.detail
                    return TVWallItem(
                        id: "person-actor-\(actor.id)",
                        label: detail.isEmpty ? actor.name : "\(actor.name)，\(detail)",
                        focusScale: 1.065,
                        content: { focused in
                            AnyView(DetailCreditCard(
                                credit: actor,
                                imageURL: actor.imageURL.flatMap { model.bangumiRoutePolicy.imageURL($0.absoluteString) },
                                focused: focused,
                                subtitleOverride: detail
                            ))
                        },
                        select: { model.pushSubjectRoute(.credit(actor.id, false)) }
                    )
                }
            ))
        }
        if !data.works.isEmpty {
            let filteredWorks = data.filteredWorks(model: model)
            if hasNonDefaultWorkQuery {
                if filteredWorks.isEmpty {
                    result.append(TVWallSection(
                        id: "person-filtered-empty",
                        header: AnyView(creditSectionHeader("筛选结果", count: 0, note: "当前筛选条件下没有作品")),
                        headerHeight: 108,
                        size: CGSize(width: 260, height: 64),
                        items: [
                            creditGlassActionPill("person-reset-filters", title: "重置筛选", symbol: "arrow.counterclockwise", width: 220, accented: true) {
                                data.resetFilters()
                                data.sortMode = .newest
                            }
                        ]
                    ))
                } else {
                    result.append(TVWallSection(
                        id: "person-works",
                        header: AnyView(creditSectionHeader("\(character ? "登场作品" : "参与作品") · \(filterButtonTitle)", count: filteredWorks.count)),
                        headerHeight: 74,
                        items: personWorkItems(filteredWorks, prefix: "person-work", includesEnrichmentControl: true)
                    ))
                }
            } else {
                let chronological = data.sortedWorks(data.works, mode: .newest)
                if data.works.count >= 12, !data.featuredMasterpieces.isEmpty {
                    let featured = data.featuredMasterpieces
                    result.append(TVWallSection(
                        id: "person-works",
                        header: AnyView(creditSectionHeader("代表作精选", count: featured.count)),
                        headerHeight: 74,
                        items: personWorkItems(featured, prefix: "person-work")
                    ))
                    result.append(TVWallSection(
                        id: "person-works-chron",
                        header: AnyView(creditSectionHeader(character ? "全部登场作品 · 按年份" : "全部作品 · 按年份", count: chronological.count)),
                        headerHeight: 74,
                        items: personWorkItems(chronological, prefix: "person-chron", includesEnrichmentControl: true)
                    ))
                } else {
                    result.append(TVWallSection(
                        id: "person-works",
                        header: AnyView(creditSectionHeader(character ? "登场作品 · 按年份" : "参与作品 · 按年份", count: chronological.count)),
                        headerHeight: 74,
                        items: personWorkItems(chronological, prefix: "person-work", includesEnrichmentControl: true)
                    ))
                }
            }
        } else if !data.loading && data.error == nil {
            result.append(TVWallSection(id: "person-no-works", header: AnyView(Text("暂无关联动画作品").font(DokiType.body).foregroundStyle(.secondary).padding(80)), headerHeight: 140))
        }
        return result
    }

    private func personWorkItems(
        _ list: [Subject],
        prefix: String,
        includesEnrichmentControl: Bool = false
    ) -> [TVWallItem] {
        var items: [TVWallItem] = list.map { work in
            .poster(
                work,
                prefix: prefix,
                detail: data.cardSubtitle(for: work, followTitle: statusLine(for: work), roleLimit: 1),
                rating: work.rating,
                focusRing: TVDesignTokens.adaptivePosterFocusRing
            ) { model.pushSubjectRoute(.subject(work.id)) }
        }
        if includesEnrichmentControl, data.hasPendingEnrichment {
            let title = data.isEnrichingMetadata
                ? "正在补全更早作品资料…"
                : "加载更早作品资料（剩余 \(data.pendingEnrichmentCount) 部）"
            items.append(.control("person-enrich-more", title: title, symbol: "clock.arrow.circlepath") {
                _ = data.enrichNextBatchIfNeeded(model: model)
            })
        }
        return items
    }

    private func personWorkFocusSubjectID(_ focusID: String) -> String? {
        for prefix in ["person-chron-", "person-work-"] where focusID.hasPrefix(prefix) {
            return String(focusID.dropFirst(prefix.count))
        }
        return nil
    }

    private func creditSectionHeader(_ title: String, count: Int, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(title)
                    .font(DokiType.sectionTitle)
                    .foregroundStyle(.primary)
                DokiShelfBadgePill(
                    text: "\(count)",
                    accent: profileAccent,
                    scale: .tv
                )
                Spacer(minLength: 0)
            }
            if let note {
                Text(note)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 80)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 10-Foot Sort & Filter Sheet for Multi-Work Credits

private struct TVCreditFilterSheet: View {
    let title: String
    @Bindable var data: CreditDetailModel
    let watchedCount: Int
    let onClose: () -> Void

    private var hasNonDefault: Bool {
        data.hasActiveFilters || data.sortMode != .newest
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    HStack(alignment: .center, spacing: 20) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("排序与筛选")
                                .font(.system(size: 40, weight: .bold))
                            Text(title)
                                .font(DokiType.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if hasNonDefault {
                            Button {
                                data.resetFilters()
                                data.sortMode = .newest
                            } label: {
                                Label("重置全部", systemImage: "arrow.counterclockwise")
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(DokiButtonStyle())
                            .accessibilityIdentifier("credit-filter-reset")
                        }
                        Button {
                            onClose()
                        } label: {
                            Label("完成", systemImage: "checkmark")
                                .padding(.horizontal, 22)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(DokiButtonStyle(prominent: true))
                        .accessibilityIdentifier("credit-filter-done")
                    }

                    filterSection("排序方式") {
                        HStack(spacing: 18) {
                            ForEach(CreditWorksSort.allCases) { sort in
                                let selected = data.sortMode == sort
                                Button {
                                    data.sortMode = sort
                                } label: {
                                    HStack(spacing: 10) {
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 20, weight: .bold))
                                        }
                                        Text(sort.title)
                                            .font(.system(size: 22, weight: .semibold))
                                    }
                                    .padding(.horizontal, 26)
                                    .padding(.vertical, 15)
                                }
                                .buttonStyle(DokiButtonStyle(prominent: selected))
                                .accessibilityIdentifier("credit-sort-\(sort.rawValue)")
                            }
                        }
                    }

                    if watchedCount > 0 || data.watchedOnly {
                        filterSection("追番状态（在追 / 已看 \(watchedCount) 部）") {
                            HStack(spacing: 18) {
                                Button {
                                    data.watchedOnly.toggle()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: data.watchedOnly ? "checkmark.circle.fill" : "eye")
                                            .font(.system(size: 20, weight: .semibold))
                                        Text("仅看在追 / 已看")
                                            .font(.system(size: 22, weight: .semibold))
                                    }
                                    .padding(.horizontal, 26)
                                    .padding(.vertical, 15)
                                }
                                .buttonStyle(DokiButtonStyle(prominent: data.watchedOnly))
                                .accessibilityIdentifier("credit-filter-watched-only")
                            }
                        }
                    }

                    if !data.availableRoleFilters.isEmpty {
                        filterSection("按职务筛选") {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 16) {
                                    Button {
                                        data.roleFilter = nil
                                    } label: {
                                        HStack(spacing: 8) {
                                            if data.roleFilter == nil {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 18, weight: .bold))
                                            }
                                            Text("全部职务")
                                                .font(.system(size: 21, weight: .semibold))
                                        }
                                        .padding(.horizontal, 24)
                                        .padding(.vertical, 14)
                                    }
                                    .buttonStyle(DokiButtonStyle(prominent: data.roleFilter == nil))

                                    ForEach(data.availableRoleFilters, id: \.self) { bucket in
                                        let selected = data.roleFilter == bucket
                                        Button {
                                            data.roleFilter = bucket
                                        } label: {
                                            HStack(spacing: 8) {
                                                if selected {
                                                    Image(systemName: "checkmark")
                                                        .font(.system(size: 18, weight: .bold))
                                                }
                                                Text(bucket)
                                                    .font(.system(size: 21, weight: .semibold))
                                            }
                                            .padding(.horizontal, 24)
                                            .padding(.vertical, 14)
                                        }
                                        .buttonStyle(DokiButtonStyle(prominent: selected))
                                    }
                                }
                                .padding(.vertical, 8)
                            }
                        }
                    }
                }
                .padding(64)
            }
            .background(DokiBackground().ignoresSafeArea())
        }
    }

    private func filterSection<Content: View>(_ heading: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(heading)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.secondary)
            content()
        }
    }
}
