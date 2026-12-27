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

    private var dynamicAmbientTint: Color {
        if let hex = data.collageWorks.first?.accentHex {
            let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).uppercased()
            if cleaned.count == 6, cleaned != "8BB8C8" {
                return Color(dokiHex: cleaned)
            }
        }
        return character ? TVDesignTokens.accent(for: scheme) : Color(dokiHex: "6B8CFF")
    }

    private var watchedCount: Int {
        data.watchedCount(model: model)
    }

    var body: some View {
        let baseBG = DokiTheme.pageBackground(for: scheme, pureBlack: pureBlack)
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                DokiBackground().ignoresSafeArea()
                TVAmbientHeaderBackdrop(tint: dynamicAmbientTint)
                if !data.collageWorks.isEmpty {
                    DokiCreditCollageBackdrop(
                        works: data.collageWorks,
                        baseColor: baseBG,
                        style: .wideRightFeathered,
                        usesFixtures: model.usesFixtures,
                        darkCanvas: scheme == .dark
                    )
                    .frame(height: 460)
                    .ignoresSafeArea(edges: .top)
                }
                TVContentWall(sections: sections(viewport: geometry.size), active: model.selectedNavigationPath.last == .credit(creditID, character) && !reading,
                              focusID: focusID ?? "person-summary", horizontalInset: 80, onFocus: { id in
                                  focusID = id
                                  if let sid = personWorkFocusSubjectID(id),
                                     let work = data.works.first(where: { $0.id == sid }),
                                     (work.airDate ?? "").isEmpty, work.year == 0 {
                                      data.enrichNextBatchIfNeeded(model: model)
                                  }
                              }, onBoundary: { _ in })
            }
        }
        .ignoresSafeArea().toolbar(.hidden, for: .navigationBar)
        .task(id: model.catalogReadIdentity) {
            guard !skipAutoLoad else { return }
            await data.load(model: model, id: creditID, character: character)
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
            let sheetPortraitShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        HStack(alignment: .center, spacing: 28) {
                            DokiPersonAvatarView(
                                title: data.detail?.name ?? "人物简介",
                                remoteURL: model.usesFixtures ? nil : avatarURL,
                                minimumShortEdge: 320,
                                pixelLimit: 500,
                                animateTransition: false
                            )
                            .frame(width: 112, height: 148)
                            .clipShape(sheetPortraitShape)
                            .overlay {
                                sheetPortraitShape.strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 9) {
                                    Circle().fill(profileAccent).frame(width: 8, height: 8)
                                    Text(profileRoleLabel)
                                        .font(.system(size: 18, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                Text(data.detail?.name ?? "人物简介")
                                    .font(DokiType.pageTitle)
                                    .accessibilityIdentifier("person-reading-title")
                                if let facts = profileFactsLine {
                                    Text(facts)
                                        .font(.system(size: 19, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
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
                                    label: "AI 翻译简介"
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

    private var profileFactsLine: String? {
        var parts: [String] = []
        if !data.works.isEmpty {
            parts.append(character ? "登场 \(data.works.count) 部动画" : "参与 \(data.works.count) 部动画")
        }
        if watchedCount > 0 {
            parts.append("在追/已看 \(watchedCount) 部")
        }
        parts.append(contentsOf: data.displayFacts.prefix(3).map { "\($0.label) \($0.value)" })
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
        let factsHeight: CGFloat = profileFactsLine == nil ? 0 : 26
        let estimatedLines = min(4, max(1, Int(ceil(Double(profileSummaryText.count) / 42.0))))
        let summaryHeight = CGFloat(estimatedLines) * 31
        let buttonHeight: CGFloat = hasProfileSummary ? 48 + 14 : 0
        let textHeight = 30 + 62 + factsHeight + summaryHeight + buttonHeight + 14 * 4
        return max(326, min(396, textHeight))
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
    private func profileSummary(focused: Bool) -> some View {
        HStack(alignment: .top, spacing: 40) {
            DokiPersonAvatarView(
                title: data.detail?.name ?? "",
                remoteURL: model.usesFixtures ? nil : avatarURL,
                minimumShortEdge: 448,
                pixelLimit: 600,
                animateTransition: false
            )
            .frame(width: 224, height: 296)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(scheme == .dark ? 0.24 : 0.72), lineWidth: 1.2)
            }
            .shadow(color: .black.opacity(scheme == .dark ? 0.48 : 0.16), radius: 22, y: 10)

            VStack(alignment: .leading, spacing: 14) {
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

                if let facts = profileFactsLine {
                    Text(facts)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.primary.opacity(scheme == .dark ? 0.68 : 0.72))
                        .lineLimit(1)
                }

                if data.loading {
                    ProgressView().tint(TVDesignTokens.accent(for: scheme))
                }

                Text(profileSummaryText)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(.primary.opacity(scheme == .dark ? 0.86 : 0.84))
                    .lineSpacing(8)
                    .lineLimit(4)
                    .frame(maxWidth: 720, alignment: .leading)

                if hasProfileSummary {
                    HStack(spacing: 9) {
                        Text("阅读人物简介")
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
    private func sections(viewport: CGSize) -> [TVWallSection] {
        var result = [TVWallSection(id: "person-header", headerHeight: 48,
            size: CGSize(width: max(400, viewport.width - 160), height: profileHeaderHeight), spacing: 40, items: [
                TVWallItem(id: "person-summary", label: (data.detail?.name ?? "人物") + "，人物简介",
                    focusScale: 1.012,
                    content: { focused in AnyView(profileSummary(focused: focused)) }, select: { if hasProfileSummary { reading = true } })
            ])]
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
                    return TVWallItem(id: "person-actor-\(actor.id)",
                        label: detail.isEmpty ? actor.name : "\(actor.name)，\(detail)",
                        focusScale: 1.065,
                        content: { focused in AnyView(DetailCreditCard(
                            credit: actor,
                            imageURL: actor.imageURL.flatMap { model.bangumiRoutePolicy.imageURL($0.absoluteString) },
                            focused: focused,
                            subtitleOverride: detail
                        )) },
                        select: { model.pushSubjectRoute(.credit(actor.id, false)) })
                }))
        }
        if !data.works.isEmpty {
            let chronological = data.sortedWorks(data.works, mode: .newest)
            if data.works.count >= 12, !data.featuredMasterpieces.isEmpty {
                let featured = data.featuredMasterpieces
                result.append(TVWallSection(
                    id: "person-works",
                    header: AnyView(creditSectionHeader("代表作精选", count: featured.count)),
                    headerHeight: 74,
                    items: personWorkItems(featured, prefix: "person-work")))
                result.append(TVWallSection(
                    id: "person-works-chron",
                    header: AnyView(creditSectionHeader(character ? "全部登场作品 · 按年份" : "全部作品 · 按年份", count: chronological.count)),
                    headerHeight: 74,
                    items: personWorkItems(chronological, prefix: "person-chron", includesEnrichmentControl: true)))
            } else {
                result.append(TVWallSection(
                    id: "person-works",
                    header: AnyView(creditSectionHeader(character ? "登场作品 · 按年份" : "参与作品 · 按年份", count: chronological.count)),
                    headerHeight: 74,
                    items: personWorkItems(chronological, prefix: "person-work", includesEnrichmentControl: true)))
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
                detail: data.cardSubtitle(for: work, roleLimit: 1),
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
                Text("\(count)")
                    .font(.system(size: 16, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(TVDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency), in: Capsule())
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
