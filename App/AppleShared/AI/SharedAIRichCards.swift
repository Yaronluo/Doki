#if os(iOS) || os(macOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Renders inline actionable native panels under AI replies:
/// - Grouped entity panel (Subject / Studio / Character & Staff)
/// - Multi-select Verified Subscription Candidate panel
/// - Source Doctor diagnostic & one-tap keyword re-search panel
/// - Series roadmap, cast overlap, review draft and watch report panels
///
/// Every rich card shares one grammar: a single Liquid Glass panel with a quiet
/// section header, full-width rows that grow with Dynamic Type, and at most one
/// accent-filled primary action. There is no nested card outline and no
/// horizontal mixed-width rail that clips the next card.
struct SharedAIRichCardsRail: View {
    @Bindable var model: AppModel
    let cards: [AIRichCard]
    let scheme: ColorScheme
    var messageID: String = ""
    #if os(iOS)
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil
    #endif
    let onNavigate: (AppRoute) -> Void
    let onPlaySubject: (Subject) -> Void
    var onPreviewSubscriptions: (([AISourceCandidateCardData]) -> Void)? = nil
    var onRetrySourceKeyword: ((String, String) -> Void)? = nil
    var onRequestSourceSearch: ((String) -> Void)? = nil
    var onApplyReviewDraft: ((AIReviewDraftCardData) -> Void)? = nil

    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private var subjectCards: [AISubjectCardData] {
        cards.compactMap {
            if case .subject(let data) = $0 { return data }
            return nil
        }
    }

    private struct SubjectCardGroup: Identifiable {
        let section: AISubjectCardSection
        let label: String?
        let cards: [AISubjectCardData]
        var id: String {
            section.rawValue + "|" + (label ?? "")
        }
    }

    /// Groups subject cards by the tool/source that produced them so search
    /// results, studio works, catalog picks and recommendations never collapse
    /// into one misleading "相关番剧" list. First-appearance order is preserved.
    private var subjectCardGroups: [SubjectCardGroup] {
        var order: [String] = []
        var buckets: [String: (AISubjectCardSection, String?, [AISubjectCardData])] = [:]
        for card in subjectCards {
            let section = card.section ?? .related
            let label = card.groupLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = section.rawValue + "|" + (label ?? "")
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = (section, label?.isEmpty == false ? label : nil, [])
            }
            buckets[key]?.2.append(card)
        }
        return order.compactMap { key in
            guard let bucket = buckets[key] else { return nil }
            return SubjectCardGroup(section: bucket.0, label: bucket.1, cards: bucket.2)
        }
    }

    private var studioCards: [AIStudioCardData] {
        cards.compactMap {
            if case .studio(let data) = $0 { return data }
            return nil
        }
    }

    private var creditCards: [AICreditCardData] {
        cards.compactMap {
            if case .credit(let data) = $0 { return data }
            return nil
        }
    }

    private var sourceCandidates: [AISourceCandidateCardData] {
        cards.compactMap {
            if case .sourceCandidate(let data) = $0 { return data }
            return nil
        }
    }

    private var doctorCards: [AISourceDoctorCardData] {
        cards.compactMap {
            if case .sourceDoctor(let data) = $0 { return data }
            return nil
        }
    }

    private var roadmapCards: [AISeriesRoadmapCardData] {
        cards.compactMap {
            if case .seriesRoadmap(let data) = $0 { return data }
            return nil
        }
    }

    private var castOverlapCards: [AICastOverlapCardData] {
        cards.compactMap {
            if case .castOverlap(let data) = $0 { return data }
            return nil
        }
    }

    private var reviewDraftCards: [AIReviewDraftCardData] {
        cards.compactMap {
            if case .reviewDraft(let data) = $0 { return data }
            return nil
        }
    }

    private var watchReportCards: [AIWatchReportCardData] {
        cards.compactMap {
            if case .watchReport(let data) = $0 { return data }
            return nil
        }
    }

    private var actionProposalCards: [AIActionProposalCardData] {
        cards.compactMap {
            if case .actionProposal(let data) = $0 { return data }
            return nil
        }
    }

    private enum EntityPanelItem: Identifiable {
        case integratedCredit(AICreditCardData, SubjectCardGroup)
        case integratedStudio(AIStudioCardData, SubjectCardGroup)
        case credit([AICreditCardData])
        case studio([AIStudioCardData])
        case subject(SubjectCardGroup)

        var id: String {
            switch self {
            case .integratedCredit(let c, let group): return "panel:integrated-credit:\(c.id):\(group.id)"
            case .integratedStudio(let st, let group): return "panel:integrated-studio:\(st.id):\(group.id)"
            case .credit: return "panel:credit"
            case .studio: return "panel:studio"
            case .subject(let group): return "panel:subject:\(group.id)"
            }
        }
    }

    /// Preserves the natural entity order produced by tools while fusing a single
    /// primary person/character or studio profile directly with its attached works
    /// into ONE clean archive card instead of stacking fragmented panels.
    private var orderedEntityPanels: [EntityPanelItem] {
        var items: [EntityPanelItem] = []
        var emittedCredit = false
        var emittedStudio = false
        var emittedSubjectKeys = Set<String>()
        let groupsByID = Dictionary(uniqueKeysWithValues: subjectCardGroups.map { ($0.id, $0) })

        let soleCredit: AICreditCardData? = creditCards.count == 1 ? creditCards.first : nil
        let soleCreditWorksGroup: SubjectCardGroup? = {
            guard let credit = soleCredit else { return nil }
            let creditKey = SubjectSearch.key(credit.name)
            return subjectCardGroups.first { group in
                group.section == .credit && (
                    group.label == nil
                    || SubjectSearch.key(group.label ?? "") == creditKey
                )
            }
        }()

        let soleStudio: AIStudioCardData? = studioCards.count == 1 ? studioCards.first : nil
        let soleStudioWorksGroup: SubjectCardGroup? = {
            guard let studio = soleStudio else { return nil }
            let studioKey = SubjectSearch.key(studio.name)
            return subjectCardGroups.first { group in
                group.section == .studio && (
                    group.label == nil
                    || SubjectSearch.key(group.label ?? "") == studioKey
                )
            }
        }()

        for card in cards {
            switch card {
            case .credit:
                if !emittedCredit && !creditCards.isEmpty {
                    emittedCredit = true
                    if let credit = soleCredit, let group = soleCreditWorksGroup {
                        emittedSubjectKeys.insert(group.id)
                        items.append(.integratedCredit(credit, group))
                    } else {
                        items.append(.credit(creditCards))
                    }
                }
            case .studio:
                if !emittedStudio && !studioCards.isEmpty {
                    emittedStudio = true
                    if let studio = soleStudio, let group = soleStudioWorksGroup {
                        emittedSubjectKeys.insert(group.id)
                        items.append(.integratedStudio(studio, group))
                    } else {
                        items.append(.studio(studioCards))
                    }
                }
            case .subject(let data):
                let section = data.section ?? .related
                let label = data.groupLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = section.rawValue + "|" + (label?.isEmpty == false ? label! : "")
                if section == .credit && !emittedCredit && !creditCards.isEmpty {
                    emittedCredit = true
                    if let credit = soleCredit, let group = soleCreditWorksGroup {
                        emittedSubjectKeys.insert(group.id)
                        items.append(.integratedCredit(credit, group))
                        continue
                    } else {
                        items.append(.credit(creditCards))
                    }
                } else if section == .studio && !emittedStudio && !studioCards.isEmpty {
                    emittedStudio = true
                    if let studio = soleStudio, let group = soleStudioWorksGroup {
                        emittedSubjectKeys.insert(group.id)
                        items.append(.integratedStudio(studio, group))
                        continue
                    } else {
                        items.append(.studio(studioCards))
                    }
                }
                if emittedSubjectKeys.insert(key).inserted, let group = groupsByID[key] {
                    items.append(.subject(group))
                }
            default:
                break
            }
        }
        return items
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(actionProposalCards) { proposal in
                SharedAIActionProposalCard(
                    model: model,
                    messageID: messageID,
                    proposal: proposal,
                    scheme: scheme,
                    isCompactDark: false
                )
            }

            ForEach(orderedEntityPanels) { panel in
                switch panel {
                case .integratedCredit(let credit, let group):
                    integratedCreditArchivePanel(credit: credit, group: group)
                case .integratedStudio(let studio, let group):
                    integratedStudioArchivePanel(studio: studio, group: group)
                case .credit:
                    creditPanel
                case .studio:
                    studioPanel
                case .subject(let group):
                    subjectPanel(section: group.section, label: group.label, cards: group.cards)
                }
            }

            if !sourceCandidates.isEmpty {
                SharedAISourceCandidatesCard(
                    model: model,
                    candidates: sourceCandidates,
                    scheme: scheme,
                    onPreviewSelected: { selected in
                        onPreviewSubscriptions?(selected)
                    }
                )
            }

            ForEach(doctorCards) { doctor in
                SharedAISourceDoctorCard(
                    data: doctor,
                    scheme: scheme,
                    onRetryKeyword: { keyword in
                        if let subjectID = doctor.subjectID {
                            onRetrySourceKeyword?(subjectID, keyword)
                        }
                    },
                    onFindNewSources: {
                        onRequestSourceSearch?(doctor.subjectTitle)
                    },
                    onOpenSourceSettings: {
                        onNavigate(.sourceSubscription)
                    }
                )
            }

            ForEach(roadmapCards) { roadmap in
                #if os(iOS)
                SharedAISeriesRoadmapCard(
                    model: model,
                    data: roadmap,
                    scheme: scheme,
                    messageID: messageID,
                    zoomNamespace: zoomNamespace,
                    zoomCoordinator: zoomCoordinator,
                    onNavigate: onNavigate
                )
                #else
                SharedAISeriesRoadmapCard(
                    model: model,
                    data: roadmap,
                    scheme: scheme,
                    messageID: messageID,
                    onNavigate: onNavigate
                )
                #endif
            }

            ForEach(castOverlapCards) { overlap in
                #if os(iOS)
                SharedAICastOverlapCard(
                    data: overlap,
                    scheme: scheme,
                    messageID: messageID,
                    zoomNamespace: zoomNamespace,
                    zoomCoordinator: zoomCoordinator,
                    onNavigate: onNavigate
                )
                #else
                SharedAICastOverlapCard(
                    data: overlap,
                    scheme: scheme,
                    messageID: messageID,
                    onNavigate: onNavigate
                )
                #endif
            }

            ForEach(reviewDraftCards) { draft in
                SharedAIReviewDraftCard(
                    data: draft,
                    scheme: scheme,
                    onFillReview: { onApplyReviewDraft?(draft) }
                )
            }

            ForEach(watchReportCards) { report in
                SharedAIWatchReportCard(
                    data: report,
                    scheme: scheme
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios-ai-rich-cards-rail")
    }

    // MARK: - Entity Panels

    private func subjectPanelTitle(section: AISubjectCardSection, label: String?, cards: [AISubjectCardData]) -> String {
        if let customHeadline = cards.compactMap(\.listHeadline).first(where: { !$0.isEmpty }) {
            return label.map { "\(customHeadline) · \($0)" } ?? customHeadline
        }
        if section == .search && cards.count <= 2 {
            // Once exploratory search results converge to 1-2 confirmed hits, show a clean
            // reader-facing header instead of exposing the model's internal search tokens.
            return "相关作品"
        }
        return label.map { "\(section.title) · \($0)" } ?? section.title
    }

    private func archiveSubheader(title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text("\(count) 部")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.top, 9)
        .padding(.bottom, 2)
    }

    private func integratedCreditArchivePanel(credit: AICreditCardData, group: SubjectCardGroup) -> some View {
        let groupAction = group.cards.compactMap(\.groupAction).first
        let headline = group.cards.compactMap(\.listHeadline).first(where: { !$0.isEmpty }) ?? "代表作品"
        return SharedAIPanel {
            creditRow(credit)
            SharedAIPanelDivider(leadingInset: 14)
            archiveSubheader(title: headline, count: group.cards.count)
            ForEach(Array(group.cards.enumerated()), id: \.element.id) { index, data in
                if index > 0 { SharedAIPanelDivider(leadingInset: 78) }
                subjectRow(data, zoomSourceID: "ai-subj-\(messageID)-credit-\(index)-\(data.id)")
            }
            if let groupAction {
                SharedAIPanelDivider(leadingInset: 16)
                subjectGroupActionRow(groupAction, section: .credit, fallbackLabel: credit.name)
            }
        }
        .accessibilityIdentifier("ios-ai-integrated-credit-archive")
    }

    private func integratedStudioArchivePanel(studio: AIStudioCardData, group: SubjectCardGroup) -> some View {
        let groupAction = group.cards.compactMap(\.groupAction).first
        let headline = group.cards.compactMap(\.listHeadline).first(where: { !$0.isEmpty }) ?? "代表作品"
        return SharedAIPanel {
            studioRow(studio)
            SharedAIPanelDivider(leadingInset: 14)
            archiveSubheader(title: headline, count: group.cards.count)
            ForEach(Array(group.cards.enumerated()), id: \.element.id) { index, data in
                if index > 0 { SharedAIPanelDivider(leadingInset: 78) }
                subjectRow(data, zoomSourceID: "ai-subj-\(messageID)-studio-\(index)-\(data.id)")
            }
            if let groupAction {
                SharedAIPanelDivider(leadingInset: 16)
                subjectGroupActionRow(groupAction, section: .studio, fallbackLabel: studio.name)
            }
        }
        .accessibilityIdentifier("ios-ai-integrated-studio-archive")
    }

    private func subjectPanel(section: AISubjectCardSection, label: String?, cards: [AISubjectCardData]) -> some View {
        let groupAction = cards.compactMap(\.groupAction).first
        return SharedAIPanel {
            SharedAIPanelHeader(
                icon: "tv",
                title: subjectPanelTitle(section: section, label: label, cards: cards),
                detail: "\(cards.count) 部"
            )
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, data in
                if index > 0 { SharedAIPanelDivider(leadingInset: 78) }
                subjectRow(data, zoomSourceID: "ai-subj-\(messageID)-\(section.rawValue)-\(index)-\(data.id)")
            }
            if let groupAction {
                SharedAIPanelDivider(leadingInset: 16)
                subjectGroupActionRow(groupAction, section: section, fallbackLabel: label)
            }
        }
    }

    private func subjectGroupActionRow(
        _ action: AISubjectGroupAction,
        section: AISubjectCardSection,
        fallbackLabel: String?
    ) -> some View {
        Button {
            switch action.kind {
            case .credit:
                if let creditID = action.creditID, creditID > 0 {
                    onNavigate(.credit(creditID, action.isCharacter ?? false))
                }
            case .studio:
                if let curated = action.curatedStudioID, !curated.isEmpty {
                    onNavigate(.discoveryStudio(curated))
                } else if let personID = action.studioPersonID, personID > 0 {
                    onNavigate(.studioPerson(personID: personID, fallbackName: action.studioName ?? fallbackLabel ?? "动画厂牌"))
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(action.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(SharedAITheme.accent)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(SharedAITheme.accent.opacity(0.75))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(SharedAIPressableStyle())
        .accessibilityIdentifier("ios-ai-subject-group-action-\(section.rawValue)")
    }

    private var studioPanel: some View {
        SharedAIPanel {
            SharedAIPanelHeader(icon: "building.2.fill", title: "动画厂牌", detail: "\(studioCards.count) 家")
            ForEach(Array(studioCards.enumerated()), id: \.element.id) { index, data in
                if index > 0 { SharedAIPanelDivider(leadingInset: 74) }
                studioRow(data)
            }
        }
    }

    private var creditPanel: some View {
        SharedAIPanel {
            SharedAIPanelHeader(icon: "person.2.fill", title: "角色与影人", detail: "\(creditCards.count) 位")
            ForEach(Array(creditCards.enumerated()), id: \.element.id) { index, data in
                if index > 0 { SharedAIPanelDivider(leadingInset: 80) }
                creditRow(data)
            }
        }
    }

    // MARK: - Subject Row

    @ViewBuilder
    private func subjectRow(_ data: AISubjectCardData, zoomSourceID: String) -> some View {
        let subject = model.subject(id: data.id)
        let followState = subject.map { model.resolvedFollowState(for: $0.id) }
        let isFollowed = subject.map { model.hasCollection(for: $0) } ?? false
        let watchAction = subject.map { model.subjectWatchAction(for: $0) } ?? .unavailable
        let episodesLoaded = subject.map { !model.episodes(for: $0).isEmpty } ?? false
        // Episodes may not be hydrated yet for search/studio cards; allow the
        // async play path to load them first, but keep clearly upcoming or
        // finished states honest once episodes are known.
        let canPlay = subject != nil && (watchAction.episode != nil || watchAction == .completed || !episodesLoaded)

        HStack(spacing: 10) {
            Button {
                #if os(iOS)
                zoomCoordinator?.register(sourceID: zoomSourceID, for: data.id)
                #endif
                onNavigate(.subject(data.id))
            } label: {
                HStack(spacing: 12) {
                    posterThumb(urlString: data.posterURL, fallbackIcon: "tv", alignment: .center)
                        .frame(width: 52, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .modifier(SharedOptionalZoomSourceModifier(sourceID: zoomSourceID, namespace: zoomNamespaceIfAvailable))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(data.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        HStack(spacing: 7) {
                            if let rating = data.rating {
                                HStack(spacing: 2) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(SharedAITheme.ratingGold)
                                    Text(String(format: "%.1f", rating))
                                        .font(.footnote.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                            }
                            if let year = data.year, year > 0 {
                                Text(String(year))
                                    .font(.footnote.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if let eps = data.totalEpisodes, eps > 0 {
                                Text("\(eps) 话")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if let subtitle = data.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        if isFollowed, let followState {
                            HStack(spacing: 3) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                Text(followState.title)
                                    .font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(SharedAITheme.accent)
                        }
                    }

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(SharedAIPressableStyle())
            .accessibilityIdentifier("ios-ai-subject-row-\(data.id)")

            if let subject {
                Button {
                    onPlaySubject(subject)
                } label: {
                    Image(systemName: watchAction == .completed ? "arrow.counterclockwise" : "play.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(canPlay ? SharedAITheme.accent : Color.secondary)
                        .frame(width: 36, height: 36)
                        .background(
                            Circle()
                                .fill(
                                    reduceTransparency
                                        ? SharedAITheme.secondaryCTABackground(for: scheme)
                                        : (scheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.82))
                                )
                                .overlay(
                                    Circle().strokeBorder(
                                        scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.06),
                                        lineWidth: 0.6
                                    )
                                )
                        )
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SharedAIPressableStyle(pressedScale: 0.90))
                .disabled(!canPlay)
                .accessibilityLabel(watchAction.title)
                .accessibilityValue(canPlay ? "可播放" : "暂不可播放")
                .accessibilityIdentifier("ios-ai-subject-play-\(data.id)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contextMenu {
            subjectContextMenu(data, subject: subject, isFollowed: isFollowed, followState: followState)
        }
    }

    @ViewBuilder
    private func subjectContextMenu(
        _ data: AISubjectCardData,
        subject: Subject?,
        isFollowed: Bool,
        followState: Subject.FollowState?
    ) -> some View {
        if let subject {
            Section("追番状态") {
                ForEach([Subject.FollowState.watching, .planned, .completed], id: \.rawValue) { state in
                    Button {
                        model.setFollowState(subject, state: state)
                    } label: {
                        if isFollowed && followState == state {
                            Label(state.title, systemImage: "checkmark")
                        } else {
                            Text(state.title)
                        }
                    }
                }
            }
        }
        Button {
            onNavigate(.subject(data.id))
        } label: {
            Label("查看详情", systemImage: "info.circle")
        }
        Button {
            SharedAIClipboard.copy(data.title)
        } label: {
            Label("复制标题", systemImage: "doc.on.doc")
        }
    }

    // MARK: - Studio Row

    private func studioRow(_ data: AIStudioCardData) -> some View {
        let canOpen = (data.curatedStudioID?.isEmpty == false) || ((data.bangumiPersonID ?? 0) > 0)
        return Button {
            if let curated = data.curatedStudioID, !curated.isEmpty {
                onNavigate(.discoveryStudio(curated))
            } else if let personID = data.bangumiPersonID, personID > 0 {
                onNavigate(.studioPerson(personID: personID, fallbackName: data.name))
            }
        } label: {
            HStack(spacing: 12) {
                studioArtwork(data)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(data.name)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitle = data.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if canOpen {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(SharedAIPressableStyle())
        .disabled(!canOpen)
    }

    @ViewBuilder
    private func studioArtwork(_ data: AIStudioCardData) -> some View {
        if let urlString = data.artworkURL, let url = URL(string: urlString) {
            DokiArtworkView(
                assetName: nil,
                title: data.name,
                accentHex: "3B82F6",
                contentMode: .fill,
                remoteURL: url,
                pixelLimit: 200,
                placeholderStyle: .poster
            )
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(scheme == .dark ? 0.10 : 0.06))
                Image(systemName: "building.2.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Credit Row

    private func creditRow(_ data: AICreditCardData) -> some View {
        Button {
            onNavigate(.credit(data.bangumiID, data.isCharacter))
        } label: {
            HStack(spacing: 12) {
                posterThumb(
                    urlString: data.avatarURL,
                    fallbackIcon: data.isCharacter ? "person.fill" : "mic.fill",
                    alignment: .top
                )
                .frame(width: 54, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(data.isCharacter ? "角色档案" : "影人 / 声优")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(data.name)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitle = data.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(SharedAIPressableStyle())
    }

    // MARK: - Artwork Helper

    @ViewBuilder
    private func posterThumb(urlString: String?, fallbackIcon: String, alignment: Alignment) -> some View {
        if let urlString, let url = URL(string: urlString) {
            DokiArtworkView(
                assetName: nil,
                title: "",
                accentHex: "FB7299",
                contentMode: .fill,
                remoteURL: url,
                imageAlignment: alignment,
                pixelLimit: 240,
                placeholderStyle: fallbackIcon == "tv" ? .poster : .personBust
            )
        } else {
            ZStack {
                Color.primary.opacity(scheme == .dark ? 0.10 : 0.06)
                Image(systemName: fallbackIcon)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Verified Subscription Candidate Multi-Select Panel

private struct SharedAISourceCandidatesCard: View {
    @Bindable var model: AppModel
    let candidates: [AISourceCandidateCardData]
    let scheme: ColorScheme
    let onPreviewSelected: ([AISourceCandidateCardData]) -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var selectedURLs: Set<String> = []
    @State private var didInitSelection = false

    private func isSubscribedLive(_ candidate: AISourceCandidateCardData) -> Bool {
        candidate.alreadySubscribed
            || model.sourceSubscriptions.contains(where: { $0.url == candidate.url })
    }

    private var selectedCandidates: [AISourceCandidateCardData] {
        candidates.filter { selectedURLs.contains($0.url) }
    }

    var body: some View {
        SharedAIPanel {
            SharedAIPanelHeader(
                icon: "checkmark.shield.fill",
                title: "本地实测通过的订阅",
                detail: "\(candidates.count) 项"
            )

            VStack(spacing: 0) {
                ForEach(Array(candidates.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { SharedAIPanelDivider(leadingInset: 56) }
                    candidateRow(item)
                }
            }

            Button {
                onPreviewSelected(selectedCandidates)
            } label: {
                Label(
                    selectedCandidates.isEmpty
                        ? "预览并添加"
                        : "预览并添加（已选 \(selectedCandidates.count) 项）",
                    systemImage: "doc.text.magnifyingglass"
                )
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(SharedAITheme.accent)
            .disabled(selectedCandidates.isEmpty)
            .accessibilityIdentifier("ios-ai-source-preview-add-button")
            .padding(.horizontal, 16)
            .padding(.top, 6)

            Text("绝不静默添加：点击后会打开标准订阅预览页，由你逐项核对站点并确认。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 14)
        }
        .onAppear {
            guard !didInitSelection else { return }
            didInitSelection = true
            let unsubscribed = candidates.filter { !isSubscribedLive($0) }
            if let first = unsubscribed.first ?? candidates.first {
                selectedURLs = [first.url]
            }
        }
        .accessibilityIdentifier("ios-ai-source-candidates-card")
    }

    private func candidateRow(_ item: AISourceCandidateCardData) -> some View {
        let isSelected = selectedURLs.contains(item.url)
        let subscribed = isSubscribedLive(item)

        return Button {
            withAnimation(SharedAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                if isSelected {
                    selectedURLs.remove(item.url)
                } else {
                    selectedURLs.insert(item.url)
                }
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? SharedAITheme.accent : Color.secondary.opacity(0.45))
                    .contentTransition(.symbolEffect(.replace))
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.suggestedName)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if subscribed {
                            Text("已订阅")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.green)
                        }
                    }

                    HStack(spacing: 5) {
                        Text("\(item.usableRuleCount) 个可用站点")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.green)
                            .layoutPriority(2)
                        Text("·")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                        Text(item.formatSummary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .layoutPriority(1)
                            .lineLimit(1)
                        if !item.discoveryOrigin.isEmpty {
                            Text("· \(item.discoveryOrigin)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                    }

                    if !item.sampleSiteNames.isEmpty {
                        Text("包含：\(item.sampleSiteNames.joined(separator: "、"))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if let skipped = item.skippedSummary, !skipped.isEmpty {
                        Text(skipped)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? SharedAITheme.accent.opacity(scheme == .dark ? 0.14 : 0.08) : Color.clear)
                    .padding(.horizontal, 8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(SharedAIPressableStyle())
        .sensoryFeedback(.selection, trigger: selectedURLs)
        .accessibilityIdentifier("ios-ai-source-candidate-row")
    }
}

// MARK: - Source Doctor Diagnostic & One-Tap Keyword Retry Panel

private struct SharedAISourceDoctorCard: View {
    let data: AISourceDoctorCardData
    let scheme: ColorScheme
    let onRetryKeyword: (String) -> Void
    let onFindNewSources: () -> Void
    let onOpenSourceSettings: () -> Void

    private var severityTint: Color {
        switch data.severity {
        case .healthy: .green
        case .warning: .orange
        case .missingSubscriptions: SharedAITheme.accent
        }
    }

    private var severityIcon: String {
        switch data.severity {
        case .healthy: "checkmark.circle.fill"
        case .warning: "stethoscope"
        case .missingSubscriptions: "antenna.radiowaves.left.and.right.slash"
        }
    }

    var body: some View {
        SharedAIPanel {
            SharedAIPanelHeader(
                icon: severityIcon,
                title: "片源医生",
                detail: data.subjectTitle,
                iconTint: severityTint
            )

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(data.headline)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("启用 \(data.activeRuleCount) 站 · \(data.availableCount) 可用 · \(data.failedCount) 未命中")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Text(data.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                if data.subjectID != nil, !data.suggestedKeywords.isEmpty, data.activeRuleCount > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("一键改词重搜")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(data.suggestedKeywords, id: \.self) { kw in
                                    Button {
                                        onRetryKeyword(kw)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "magnifyingglass")
                                                .font(.system(size: 11, weight: .semibold))
                                            Text(kw)
                                                .font(.footnote.weight(.medium))
                                        }
                                        .foregroundStyle(SharedAITheme.accent)
                                        .padding(.vertical, 8)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("ios-ai-doctor-keyword-button")
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 12) {
                    if data.canTriggerSourceSearch {
                        Button(action: onFindNewSources) {
                            Label("帮我找新片源", systemImage: "globe")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .tint(SharedAITheme.accent)
                        .accessibilityIdentifier("ios-ai-doctor-find-sources-button")
                    }

                    Button(action: onOpenSourceSettings) {
                        Label("管理订阅", systemImage: "slider.horizontal.3")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
        .accessibilityIdentifier("ios-ai-source-doctor-card")
    }
}

// MARK: - Series Roadmap Panel

private struct SharedAISeriesRoadmapCard: View {
    @Bindable var model: AppModel
    let data: AISeriesRoadmapCardData
    let scheme: ColorScheme
    var messageID: String = ""
    #if os(iOS)
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil
    #endif
    let onNavigate: (AppRoute) -> Void

    var body: some View {
        SharedAIPanel {
            SharedAIPanelHeader(icon: "map.fill", title: "系列入坑路线", detail: "\(data.steps.count) 部")

            Text(data.seriesTitle)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            VStack(spacing: 0) {
                ForEach(Array(data.steps.enumerated()), id: \.element.id) { index, step in
                    if index > 0 { SharedAIPanelDivider(leadingInset: 44) }
                    stepRow(step, index: index)
                }
            }
            .padding(.bottom, 4)
        }
        .accessibilityIdentifier("ios-ai-series-roadmap-card")
    }

    private func stepRow(_ step: AISeriesRoadmapCardData.Step, index: Int) -> some View {
        let zoomSourceID = "ai-road-\(messageID)-\(index)-\(step.id)"
        return Button {
            #if os(iOS)
            zoomCoordinator?.register(sourceID: zoomSourceID, for: step.id)
            #endif
            onNavigate(.subject(step.id))
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Text("\(index + 1)")
                    .font(.footnote.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, alignment: .trailing)

                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 5) {
                        if let year = step.year {
                            Text(String(year))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if let note = step.note, !note.isEmpty {
                            Text(step.year == nil ? note : "· \(note)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 4)

                Text(step.status.badgeText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusColor(step.status))
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .modifier(SharedOptionalZoomSourceModifier(sourceID: zoomSourceID, namespace: zoomNamespaceIfAvailable))
        }
        .buttonStyle(SharedAIPressableStyle())
    }

    private func statusColor(_ status: AISeriesRoadmapCardData.WatchStatus) -> Color {
        switch status {
        case .completed: .green
        case .watching: SharedAITheme.accent
        case .planned: .orange
        case .unwatched: .secondary
        }
    }
}

// MARK: - Cast & Staff Bond Overlap Panel

private struct SharedAICastOverlapCard: View {
    let data: AICastOverlapCardData
    let scheme: ColorScheme
    var messageID: String = ""
    #if os(iOS)
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil
    #endif
    let onNavigate: (AppRoute) -> Void

    var body: some View {
        SharedAIPanel {
            SharedAIPanelHeader(
                icon: "person.2.wave.2.fill",
                title: "声优与班底羁绊",
                detail: data.subjectTitle
            )

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(data.items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { SharedAIPanelDivider(leadingInset: 16) }
                    itemBlock(item)
                }
            }
            .padding(.bottom, 6)
        }
        .accessibilityIdentifier("ios-ai-cast-overlap-card")
    }

    private func itemBlock(_ item: AICastOverlapCardData.OverlapItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                onNavigate(.credit(item.personID, false))
            } label: {
                HStack(spacing: 6) {
                    Text(item.personName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(item.roleLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !item.sharedWorks.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(item.sharedWorks.enumerated()), id: \.element.id) { workIndex, work in
                        let zoomSourceID = "ai-overlap-\(messageID)-\(item.personID)-\(workIndex)-\(work.id)"
                        Button {
                            #if os(iOS)
                            zoomCoordinator?.register(sourceID: zoomSourceID, for: work.id)
                            #endif
                            onNavigate(.subject(work.id))
                        } label: {
                            HStack(spacing: 6) {
                                Text("看过")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                Text(work.title)
                                    .font(.footnote)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .modifier(SharedOptionalZoomSourceModifier(sourceID: zoomSourceID, namespace: zoomNamespaceIfAvailable))
                        }
                        .buttonStyle(SharedAIPressableStyle())
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// MARK: - Bangumi Short Review Draft Panel (<= 380 chars)

private struct SharedAIReviewDraftCard: View {
    let data: AIReviewDraftCardData
    let scheme: ColorScheme
    let onFillReview: () -> Void

    var body: some View {
        SharedAIPanel {
            SharedAIPanelHeader(
                icon: "star.bubble.fill",
                title: "Bangumi 短评草稿",
                detail: "\(data.draftText.count)/380"
            )

            Text(data.subjectTitle)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            Text(data.draftText)
                .font(.subheadline)
                .lineSpacing(4)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)

            HStack(spacing: 10) {
                if let rate = data.suggestedRate {
                    HStack(spacing: 3) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                        Text("建议 \(rate) 分")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
                ForEach(data.tags.prefix(3), id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            Button(action: onFillReview) {
                Label("一键填入 Bangumi 短评框", systemImage: "square.and.pencil")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(SharedAITheme.accent)
            .disabled(data.subjectID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("ios-ai-fill-review-button")
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
        .accessibilityIdentifier("ios-ai-review-draft-card")
    }
}

// MARK: - Monthly / Personal Otaku Watch Report Panel

private struct SharedAIWatchReportCard: View {
    let data: AIWatchReportCardData
    let scheme: ColorScheme

    var body: some View {
        SharedAIPanel {
            SharedAIPanelHeader(
                icon: "chart.bar.xaxis",
                title: data.periodTitle,
                detail: data.averageRating.map { String(format: "均分 %.1f", $0) }
            )

            VStack(alignment: .leading, spacing: 12) {
                Text(data.headline)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 0) {
                    metric("已看", value: data.completedCount)
                    metricDivider
                    metric("在追", value: data.watchingCount)
                    metricDivider
                    metric("想看", value: data.plannedCount)
                }

                if !data.topGenres.isEmpty {
                    Text(data.topGenres.map { "#\($0)" }.joined(separator: "   "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .accessibilityIdentifier("ios-ai-watch-report-card")
    }

    private func metric(_ title: String, value: Int) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.title3.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(scheme == .dark ? 0.10 : 0.08))
            .frame(width: 0.5, height: 30)
    }
}

private extension SharedAIRichCardsRail {
    var zoomNamespaceIfAvailable: Namespace.ID? {
        #if os(iOS)
        zoomNamespace
        #else
        nil
        #endif
    }
}

private extension SharedAISeriesRoadmapCard {
    var zoomNamespaceIfAvailable: Namespace.ID? {
        #if os(iOS)
        zoomNamespace
        #else
        nil
        #endif
    }
}

private extension SharedAICastOverlapCard {
    var zoomNamespaceIfAvailable: Namespace.ID? {
        #if os(iOS)
        zoomNamespace
        #else
        nil
        #endif
    }
}

private struct SharedOptionalZoomSourceModifier: ViewModifier {
    let sourceID: String
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        #if os(iOS)
        content.modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: namespace))
        #else
        content
        #endif
    }
}

/// Inline HITL confirmation & one-tap undo card for AI-proposed in-app actions.
struct SharedAIActionProposalCard: View {
    @Bindable var model: AppModel
    let messageID: String
    let proposal: AIActionProposalCardData
    let scheme: ColorScheme
    var isCompactDark: Bool = false

    @State private var isExecuting = false

    private var kindIcon: String {
        switch proposal.kind {
        case .updateCollection: "heart.text.square.fill"
        case .markEpisodeProgress: "checkmark.circle.badge.plus"
        case .startPlayback: "play.circle.fill"
        case .toggleReminder: "bell.badge.fill"
        case .updateMemory: "brain.head.profile"
        }
    }

    private var primaryButtonTitle: String {
        switch proposal.kind {
        case .startPlayback: "立即播放"
        default: "确认执行"
        }
    }

    private var statusBadge: (text: String, color: Color, icon: String) {
        switch proposal.status {
        case .pending:
            return ("待你确认", SharedAITheme.accent, "hand.tap.fill")
        case .executed:
            return ("已生效", .green, "checkmark.circle.fill")
        case .undone:
            return ("已撤销", .secondary, "arrow.uturn.backward.circle.fill")
        case .cancelled:
            return ("已取消", .secondary, "xmark.circle.fill")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompactDark ? 8 : 10) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: kindIcon)
                    .font(isCompactDark ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .foregroundStyle(SharedAITheme.accent)
                    .frame(width: isCompactDark ? 24 : 28, height: isCompactDark ? 24 : 28)
                    .background(Circle().fill(SharedAITheme.accent.opacity(0.16)))

                VStack(alignment: .leading, spacing: 1) {
                    Text(proposal.title)
                        .font(isCompactDark ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                        .foregroundStyle(isCompactDark ? .white : .primary)
                        .lineLimit(2)
                    Text(proposal.summary)
                        .font(.caption)
                        .foregroundStyle(isCompactDark ? Color.white.opacity(0.72) : .secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Label(statusBadge.text, systemImage: statusBadge.icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusBadge.color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(statusBadge.color.opacity(0.14)))
            }

            // Before -> After diff pill
            VStack(alignment: .leading, spacing: 3) {
                if let before = proposal.beforeSummary, !before.isEmpty {
                    Text(before)
                        .font(.caption2)
                        .foregroundStyle(isCompactDark ? Color.white.opacity(0.58) : .secondary)
                        .lineLimit(2)
                }
                HStack(spacing: 5) {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(SharedAITheme.accent)
                    Text(proposal.afterSummary)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isCompactDark ? Color.white.opacity(0.92) : .primary)
                        .lineLimit(2)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isCompactDark
                        ? Color.white.opacity(0.06)
                        : Color.primary.opacity(scheme == .dark ? 0.06 : 0.04)
                    )
            )

            // Action row
            switch proposal.status {
            case .pending:
                HStack(spacing: 8) {
                    Button {
                        guard !isExecuting else { return }
                        isExecuting = true
                        Task { @MainActor in
                            _ = await model.executeAIActionProposal(messageID: messageID, proposalID: proposal.id)
                            isExecuting = false
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if isExecuting {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: proposal.kind == .startPlayback ? "play.fill" : "checkmark")
                                    .font(.caption.weight(.bold))
                            }
                            Text(primaryButtonTitle)
                                .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: isCompactDark ? .infinity : nil)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(SharedAITheme.accent)
                    .controlSize(isCompactDark ? .small : .regular)
                    .disabled(isExecuting)
                    .accessibilityIdentifier("ai-action-proposal-confirm-\(proposal.id)")

                    Button("取消") {
                        model.cancelAIActionProposal(messageID: messageID, proposalID: proposal.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(isCompactDark ? .small : .regular)
                    .disabled(isExecuting)
                    .accessibilityIdentifier("ai-action-proposal-cancel-\(proposal.id)")

                    Spacer(minLength: 0)
                }

            case .executed:
                HStack(spacing: 8) {
                    if let note = proposal.resultMessage, !note.isEmpty {
                        Label(note, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    if proposal.canUndo {
                        Button {
                            guard !isExecuting else { return }
                            isExecuting = true
                            Task { @MainActor in
                                _ = await model.undoAIActionProposal(messageID: messageID, proposalID: proposal.id)
                                isExecuting = false
                            }
                        } label: {
                            Label("撤销", systemImage: "arrow.uturn.backward")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isExecuting)
                        .accessibilityIdentifier("ai-action-proposal-undo-\(proposal.id)")
                    }
                }

            case .undone, .cancelled:
                if let note = proposal.resultMessage, !note.isEmpty {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(isCompactDark ? Color.white.opacity(0.62) : .secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(isCompactDark ? 10 : 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: isCompactDark ? 12 : 16, style: .continuous)
                .fill(
                    isCompactDark
                    ? Color.white.opacity(0.08)
                    : Color.primary.opacity(scheme == .dark ? 0.065 : 0.035)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: isCompactDark ? 12 : 16, style: .continuous)
                .strokeBorder(
                    proposal.status == .pending
                    ? SharedAITheme.accent.opacity(isCompactDark ? 0.45 : 0.35)
                    : Color.primary.opacity(isCompactDark ? 0.12 : 0.09),
                    lineWidth: proposal.status == .pending ? 1 : 0.6
                )
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai-action-proposal-card")
    }
}

#endif
