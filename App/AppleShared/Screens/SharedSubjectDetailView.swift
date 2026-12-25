import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct FollowStatusChoices: View {
    let model: AppModel
    let subject: Subject
    var accessibilityIDPrefix: String? = "detail-follow-state"
    var onSelect: () -> Void = {}

    @MainActor
    static func checkedState(for subject: Subject, in model: AppModel) -> Subject.FollowState? {
        guard model.hasCollection(for: subject) else { return nil }
        if model.followOverrides[subject.id] != nil || model.accountCollectionTypes[subject.id] != nil {
            return model.resolvedFollowState(for: subject.id)
        }
        return !subject.isRealCatalog ? subject.followState : model.resolvedFollowState(for: subject.id)
    }

    var body: some View {
        let checked = Self.checkedState(for: subject, in: model)
        ForEach(Subject.FollowState.allCases, id: \.self) { state in
            if let accessibilityIDPrefix {
                choiceButton(for: state, checked: checked)
                    .accessibilityIdentifier("\(accessibilityIDPrefix)-\(state.rawValue)")
            } else {
                choiceButton(for: state, checked: checked)
            }
        }
    }

    @ViewBuilder
    private func choiceButton(for state: Subject.FollowState, checked: Subject.FollowState?) -> some View {
        #if os(macOS)
        Toggle(
            state.title,
            isOn: Binding(
                get: { checked == state },
                set: { _ in
                    model.setFollowState(subject, state: state)
                    onSelect()
                }
            )
        )
        #else
        Button {
            model.setFollowState(subject, state: state)
            onSelect()
        } label: {
            if checked == state {
                Label(state.title, systemImage: "checkmark")
            } else {
                Text(state.title)
            }
        }
        #endif
    }
}

struct SharedCollectionEditorSheet: View {
    @Bindable var model: AppModel
    let subject: Subject
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(\.colorScheme) private var scheme
    #endif
    @FocusState private var commentFocused: Bool
    #if os(macOS)
    private enum MacReviewField: Hashable {
        case comment, tags
    }
    @FocusState private var macFocusedField: MacReviewField?
    #endif
    @State private var draft: CollectionEditorDraft
    @State private var original: CollectionEditorDraft
    @State private var chooseFollowState = false
    @State private var scope: String
    #if os(macOS)
    @State private var usesTwoColumns = false
    #endif

    init(
        model: AppModel,
        subject: Subject,
        prefilledComment: String? = nil,
        prefilledRate: Int? = nil,
        prefilledTags: [String]? = nil
    ) {
        self.model = model
        self.subject = subject
        let base = model.collectionEditorDraft(for: subject)
        var initial = base
        if let prefilledComment, !prefilledComment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            initial.comment = String(prefilledComment.prefix(380))
        }
        if let prefilledRate, (1...10).contains(prefilledRate), initial.rate == 0 {
            initial.rate = prefilledRate
        }
        if let prefilledTags, !prefilledTags.isEmpty {
            var merged = initial.tags
            for tag in prefilledTags where !merged.contains(tag) {
                merged.append(tag)
            }
            initial.tagsText = Array(merged.prefix(10)).joined(separator: "，")
        }
        _draft = State(initialValue: initial)
        _original = State(initialValue: base)
        _scope = State(initialValue: model.collectionReviewScope)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    #if os(iOS)
                    iPhoneReviewContent
                    #else
                    VStack(alignment: .leading, spacing: 18) {
                        #if os(macOS)
                        MacSheetIdentityHeader(
                            title: subject.title,
                            subtitle: "个人收藏评价",
                            chips: reviewChips,
                            titleSize: 22
                        ) {
                            DokiArtworkView(
                                assetName: subject.posterAsset,
                                title: subject.title,
                                accentHex: subject.accentHex,
                                remoteURL: subject.preferredCardPosterURL,
                                retainWhileLoading: true,
                                imageAlignment: .top,
                                pixelLimit: 240
                            )
                            .frame(width: 64, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(MacDesignTokens.hairline(for: scheme), lineWidth: 0.6)
                            }
                        }
                        .accessibilityAddTraits(.isHeader)
                        #else
                        Text(subject.title)
                            .font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        #endif
                        Divider()
                        #if os(macOS)
                        if usesTwoColumns {
                            HStack(alignment: .top, spacing: 22) {
                                ratingSection.frame(width: 240, alignment: .leading)
                                writingSection.frame(maxWidth: .infinity)
                            }
                        } else {
                            stackedFields
                        }
                        #else
                        stackedFields
                        #endif
                        Divider()
                        Toggle("整个收藏仅自己可见", isOn: $draft.isPrivate)
                            .accessibilityIdentifier("detail-collection-private")
                            #if os(macOS)
                            .toggleStyle(.switch)
                            #endif
                        if let state = model.collectionReviewSync(for: subject) {
                            LabeledContent {
                                if state == .failed {
                                    Button("重试") { Task { await model.retryCollectionReviewSync(for: subject) } }
                                }
                            } label: {
                                Text(state.label).foregroundStyle(.secondary)
                            }
                            .font(.footnote)
                            .accessibilityIdentifier("collection-review-sync")
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: 660, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    #endif
                }
                .scrollDismissesKeyboard(.interactively)
                #if os(iOS)
                .background(Color(uiColor: .systemGroupedBackground))
                #elseif os(macOS)
                .background(MacEditorialSheetBackground(accentHex: subject.accentHex))
                #endif
                #if os(macOS)
                .onGeometryChange(for: Bool.self) { geometry in
                    geometry.size.width >= 560
                } action: { wideEnough in
                    usesTwoColumns = wideEnough
                }
                #elseif os(iOS)
                .task(id: commentFocused) {
                    guard commentFocused else { return }
                    try? await Task.sleep(for: .milliseconds(280))
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .default) { scroll.scrollTo("review-comment", anchor: .center) }
                }
                #endif
            }
            .navigationTitle("我的评价")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!draft.hasChanges(comparedTo: original) || draft.validationError(comparedTo: original) != nil)
                        .accessibilityIdentifier("collection-editor-save")
                }
            }
            .confirmationDialog("先加入追番", isPresented: $chooseFollowState, titleVisibility: .visible) {
                FollowStatusChoices(model: model, subject: subject)
                Button("取消", role: .cancel) {}
            } message: {
                Text("请选择追番状态。你的评价会留在这里。")
            }
            .task {
                #if os(macOS)
                await Task.yield()
                macFocusedField = nil
                #endif
                guard let remote = await model.refreshCollectionEditorDraft(for: subject) else { return }
                draft.refreshUneditedFields(from: remote, original: original)
                original = remote
            }
            .onChange(of: model.collectionReviewScope) {
                if model.collectionReviewScope != scope { dismiss() }
            }
        }
        #if os(iOS)
        .tint(DokiTheme.accent)
        #endif
        #if os(macOS)
        .macSheetNeutralActions()
        .frame(minWidth: 600, idealWidth: 660, maxWidth: 720, minHeight: 480, idealHeight: 540)
        #endif
    }

    #if os(macOS)
    private var reviewChips: [String] {
        var chips: [String] = []
        if subject.year > 0 { chips.append(String(subject.year)) }
        if let rating = subject.rating, rating > 0 {
            chips.append(String(format: "★ %.1f", rating))
        }
        if subject.totalEpisodes > 0 {
            chips.append("全 \(subject.totalEpisodes) 话")
        } else if !subject.genres.isEmpty {
            chips.append(contentsOf: subject.genres.prefix(2))
        }
        return chips
    }
    #endif

    #if os(iOS)
    private var iPhoneReviewContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                Capsule()
                    .fill(DokiTheme.accent)
                    .frame(width: 4, height: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text(subject.title)
                        .font(.title3.weight(.bold))
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    Text("个人收藏评价")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                iPhoneRatingBlock
                    .padding(18)
                Divider()
                    .padding(.leading, 18)
                iPhoneCommentBlock
                    .padding(18)
                Divider()
                    .padding(.leading, 18)
                iPhoneTagsBlock
                    .padding(18)
            }
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )

            HStack(spacing: 12) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("仅自己可见")
                        .font(.body.weight(.medium))
                    Text("仅影响这一条收藏")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Toggle("整个收藏仅自己可见", isOn: $draft.isPrivate)
                    .labelsHidden()
                    .accessibilityIdentifier("detail-collection-private")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )

            if let state = model.collectionReviewSync(for: subject) {
                HStack(spacing: 9) {
                    Image(systemName: state == .failed ? "exclamationmark.circle.fill" : "arrow.triangle.2.circlepath")
                        .foregroundStyle(state == .failed ? Color.orange : Color.secondary)
                    Text(state.label)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    if state == .failed {
                        Button("重试") {
                            Task { await model.retryCollectionReviewSync(for: subject) }
                        }
                        .font(.footnote.weight(.semibold))
                    }
                }
                .padding(.horizontal, 4)
                .accessibilityIdentifier("collection-review-sync")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 24)
    }

    private var iPhoneRatingBlock: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text("我的评分")
                    .font(.headline)
                Spacer()
                Text(draft.rate > 0 ? "\(draft.rate) 分" : "未评分")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(draft.rate > 0 ? DokiTheme.accent : Color.secondary)
                    .accessibilityIdentifier("collection-review-score")
            }
            ReviewStarRating(rate: $draft.rate)
            if draft.rate > 0 {
                Button("清除评分") { draft.rate = 0 }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(DokiTheme.accent)
                    .accessibilityIdentifier("collection-review-clear-rating")
            }
        }
    }

    private var iPhoneCommentBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("短评")
                    .font(.headline)
                Spacer()
                Text("\(draft.commentCount) / \(CollectionEditorDraft.commentLimit)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(draft.commentCount > CollectionEditorDraft.commentLimit ? Color.red : .secondary)
                    .accessibilityIdentifier("collection-review-comment-count")
            }
            TextField("写下你的感受…", text: $draft.comment, axis: .vertical)
                .lineLimit(4...7)
                .textFieldStyle(.plain)
                .focused($commentFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                .background(
                    Color(uiColor: .tertiarySystemFill),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .accessibilityLabel("短评")
                .accessibilityIdentifier("detail-collection-comment")
        }
        .id("review-comment")
    }

    private var iPhoneTagsBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("标签")
                .font(.headline)
            HStack(spacing: 9) {
                Image(systemName: "tag")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
                TextField("添加标签，用逗号分隔", text: $draft.tagsText)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("标签")
                    .accessibilityIdentifier("detail-collection-tags")
            }
            .padding(.vertical, 8)
            Divider()
            if !draft.tags.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(draft.tags.prefix(CollectionEditorDraft.tagLimit), id: \.self) { tag in
                        Text(tag)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if let error = draft.validationError(comparedTo: original) {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("collection-review-validation")
            }
        }
    }
    #endif

    private var stackedFields: some View {
        VStack(alignment: .leading, spacing: 18) {
            ratingSection
            writingSection
        }
    }

    private var ratingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("我的评分")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(draft.rate > 0 ? "\(draft.rate) 分" : "未评分")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("collection-review-score")
            }
            ReviewStarRating(rate: $draft.rate)
            if draft.rate > 0 {
                Button("清除评分") { draft.rate = 0 }
                    .font(.footnote)
                    .accessibilityIdentifier("collection-review-clear-rating")
            }
        }
    }

    private var writingSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("短评").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text("\(draft.commentCount) / \(CollectionEditorDraft.commentLimit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(draft.commentCount > CollectionEditorDraft.commentLimit ? Color.red : .secondary)
                        .accessibilityIdentifier("collection-review-comment-count")
                }
                #if os(macOS)
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $draft.comment)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .focused($macFocusedField, equals: .comment)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 6)
                        .frame(minHeight: 112, maxHeight: 148)
                        .accessibilityLabel("短评")
                        .accessibilityIdentifier("detail-collection-comment")
                    if draft.comment.isEmpty {
                        Text("写下你的感受…")
                            .font(.body)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .allowsHitTesting(false)
                    }
                }
                .background(
                    Color(nsColor: .textBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            macFocusedField == .comment
                                ? Color.accentColor.opacity(0.85)
                                : Color(nsColor: .separatorColor),
                            lineWidth: macFocusedField == .comment ? 2 : 0.75
                        )
                }
                #else
                TextField("写下你的感受…", text: $draft.comment, axis: .vertical)
                    .lineLimit(3...6)
                    .textFieldStyle(.roundedBorder)
                    .focused($commentFocused)
                    .accessibilityLabel("短评")
                    .accessibilityIdentifier("detail-collection-comment")
                #endif
            }
            .id("review-comment")
            VStack(alignment: .leading, spacing: 6) {
                Text("标签").font(.headline).accessibilityAddTraits(.isHeader)
                TextField("添加标签，用逗号分隔", text: $draft.tagsText)
                    .textFieldStyle(.roundedBorder)
                    #if os(macOS)
                    .focused($macFocusedField, equals: .tags)
                    #endif
                    .accessibilityLabel("标签")
                    .accessibilityIdentifier("detail-collection-tags")
                if !draft.tags.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 5)], alignment: .leading, spacing: 5) {
                        ForEach(draft.tags.prefix(CollectionEditorDraft.tagLimit), id: \.self) { tag in
                            Text(tag)
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.quaternary, in: Capsule())
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            if let error = draft.validationError(comparedTo: original) {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("collection-review-validation")
            }
        }
    }

    private func save() {
        guard scope == model.collectionReviewScope else { return }
        if !model.hasCollection(for: subject) {
            chooseFollowState = true
        } else if model.saveCollectionEditorDraft(draft, original: original, subject: subject) {
            dismiss()
        }
    }
}

private struct ReviewStarRating: View {
    @Binding var rate: Int

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<5) { index in
                let fraction = Double(min(2, max(0, rate - index * 2))) / 2
                HStack(spacing: 0) {
                    hitTarget(index * 2 + 1)
                    hitTarget(index * 2 + 2)
                }
                .background {
                    ZStack {
                        Image(systemName: "star").foregroundStyle(.secondary)
                        Image(systemName: "star.fill")
                            .foregroundStyle(.orange)
                            .frame(width: 30)
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: 30 * fraction)
                            }
                    }
                    .font(.system(size: 27))
                    .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("星级评分")
        .accessibilityValue(rate > 0 ? "\(rate) 分" : "未评分")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: rate = min(10, rate + 1)
            case .decrement: rate = max(0, rate - 1)
            @unknown default: break
            }
        }
    }

    private func hitTarget(_ value: Int) -> some View {
        Button {
            rate = value
        } label: {
            Color.clear
                .frame(width: 23, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(value) 分")
        .accessibilityAddTraits(rate == value ? .isSelected : [])
        .accessibilityIdentifier("collection-review-score-\(value)")
    }
}

struct SharedCommentAvatarView: View {
    let comment: CatalogComment
    let avatarURL: URL?
    var size: CGFloat = 24
    @Environment(\.colorScheme) private var scheme

    @MainActor
    static func resolvedURL(for comment: CatalogComment, in model: AppModel) -> URL? {
        let raw = comment.user.avatar?.medium ?? comment.user.avatar?.small ?? comment.user.avatar?.large
        guard let raw, !raw.isEmpty else { return nil }
        return model.bangumiRoutePolicy.imageURL(raw) ?? CatalogSubject.approvedImage(raw)
    }

    var body: some View {
        Group {
            if let avatarURL {
                DokiArtworkView(
                    assetName: nil,
                    title: "",
                    accentHex: "8BB8C8",
                    remoteURL: avatarURL,
                    retainWhileLoading: true,
                    pixelLimit: 96,
                    animateTransition: true
                )
            } else {
                ZStack {
                    Color.primary.opacity(scheme == .dark ? 0.14 : 0.08)
                    Text(String(comment.authorName.prefix(1)).uppercased())
                        .font(.system(size: max(10, size * 0.44), weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            Circle()
                .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.16 : 0.10), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

struct SharedDanmakuMatchSheet: View {
    @Bindable var model: AppModel
    let subject: Subject?
    let episode: Episode
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    @Environment(\.colorScheme) private var scheme
    #endif
    @State private var query: String = ""

    var body: some View {
        NavigationStack {
            Group {
                #if os(macOS)
                VStack(spacing: 0) {
                    macEpisodeHeader
                    Divider()
                    formContent
                }
                #else
                formContent
                #endif
            }
            .navigationTitle("\(model.episodeMatchingLabel(for: episode, in: subject)) · 弹幕匹配")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                query = subject?.title ?? ""
            }
        }
        #if os(macOS)
        .macSheetNeutralActions()
        .frame(minWidth: 500, idealWidth: 560, maxWidth: 620, minHeight: 540, idealHeight: 620)
        #endif
    }

    private var formContent: some View {
        Form {
            Section("当前绑定") {
                if let mapping = model.danmakuMappings[episode.id] {
                    LabeledContent("弹幕库", value: mapping.title)
                    LabeledContent("来源", value: mapping.provenance)
                    Button("清除匹配", role: .destructive) {
                        model.clearDanmakuMapping(for: episode)
                    }
                } else {
                    Text("尚未绑定弹幕库")
                        .foregroundStyle(.secondary)
                }
            }

            Section("搜索弹弹play库") {
                TextField("番剧关键词", text: $query)
                Button("搜索并刷新候选") {
                    Task {
                        await model.searchRealDanmaku(
                            episode,
                            query: query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : query,
                            autoConfirm: false
                        )
                    }
                }
                if let error = model.danmakuErrors[episode.id] {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            Section("候选弹幕") {
                let list = model.danmakuCandidates(for: episode)
                if model.isDanmakuLoading(episode) {
                    ProgressView("搜索中…")
                } else if list.isEmpty {
                    Text("暂无候选项，请调整关键词后搜索")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(list) { candidate in
                        Button {
                            model.confirmDanmaku(candidate, for: episode)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(candidate.title)
                                    Text(candidate.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if model.danmakuMappings[episode.id]?.danmakuEpisodeID == candidate.danmakuEpisodeID {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(DokiTheme.accent)
                                }
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    #if os(macOS)
    private var macEpisodeHeader: some View {
        let accent = Color(dokiHex: subject?.accentHex ?? "8BB8C8")
        let mapping = model.danmakuMappings[episode.id]
        return HStack(spacing: 14) {
            MacStillThumb(
                title: subject?.title ?? model.episodeMatchingLabel(for: episode, in: subject),
                accentHex: subject?.accentHex ?? "8BB8C8",
                stillURL: subject.flatMap { model.episodeStillURL(subjectID: $0.id, episode: episode) },
                posterFallbackURL: subject?.preferredCardPosterURL,
                posterAsset: subject?.posterAsset,
                episodeNumber: max(1, Int(episode.sort.rounded())),
                width: 104,
                height: 58,
                cornerRadius: 7
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(model.episodeMatchingLabel(for: episode, in: subject))
                    .font(.system(size: 18, weight: .bold))
                    .lineLimit(1)
                Text(subject?.title ?? "弹幕匹配")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let mapping {
                        Label("已匹配", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(MacDesignTokens.accent(for: scheme))
                        Text(mapping.title)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Label("尚未匹配", systemImage: "circle.dashed")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption2.weight(.semibold))
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background {
            LinearGradient(
                colors: [
                    accent.opacity(scheme == .dark ? 0.20 : 0.10),
                    .clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
    #endif
}
