import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct TVSubjectFollowChoices: View {
    let model: AppModel
    let subject: Subject
    var onSelect: () -> Void = {}

    var body: some View {
        ForEach(Subject.FollowState.allCases, id: \.self) { state in
            Button(model.resolvedFollowState(for: subject.id) == state && model.hasCollection(for: subject)
                   ? state.title + "  ✓" : state.title) {
                model.setFollowState(subject, state: state)
                onSelect()
            }
            .accessibilityIdentifier("detail-follow-state-\(state.rawValue)")
        }
    }
}

struct DetailCollectionEditorSheet: View {
    private enum CollectionEditorFacet: Hashable {
        case personalRating, followStatus, commentEditor, tagsEditor
    }

    private enum ReviewField: Hashable {
        case comment, tags
    }

    @Bindable var model: AppModel
    let subject: Subject

    @Environment(\.dismiss) private var dismiss
    @State private var path: [CollectionEditorFacet] = []
    @State private var draft: CollectionEditorDraft
    @State private var original: CollectionEditorDraft
    @State private var scope: String

    init(model: AppModel, subject: Subject) {
        self.model = model
        self.subject = subject
        let initial = model.collectionEditorDraft(for: subject)
        _draft = State(initialValue: initial)
        _original = State(initialValue: initial)
        _scope = State(initialValue: model.collectionReviewScope)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(alignment: .center, spacing: 24) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(subject.title)
                                .font(.system(size: 42, weight: .bold))
                                .lineLimit(2)
                                .accessibilityAddTraits(.isHeader)
                            Text("个人收藏评价")
                                .font(DokiType.caption)
                                .foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        Button(action: save) {
                            Label("保存", systemImage: "checkmark")
                                .padding(.horizontal, 22)
                                .padding(.vertical, 12)
                        }
                            .buttonStyle(DokiButtonStyle(prominent: true))
                            .disabled(!draft.hasChanges(comparedTo: original)
                                || draft.validationError(comparedTo: original) != nil)
                            .accessibilityIdentifier("detail-collection-save")
                    }

                    VStack(spacing: 0) {
                        ratingRow
                        Divider().opacity(0.35)
                        commentEditor
                        Divider().opacity(0.35)
                        tagsEditor
                        Divider().opacity(0.35)
                        privacyRow
                    }

                    if let error = draft.validationError(comparedTo: original) {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(DokiType.caption)
                            .foregroundStyle(.red)
                    }

                    if let sync = model.collectionReviewSync(for: subject) {
                        HStack(spacing: 18) {
                            Label(sync.label, systemImage: sync == .failed ? "exclamationmark.circle" : "arrow.triangle.2.circlepath")
                                .font(DokiType.micro)
                                .foregroundStyle(Color.secondary)
                            if sync == .failed {
                                Button("重试同步") {
                                    Task { await model.retryCollectionReviewSync(for: subject) }
                                }
                                .buttonStyle(DokiButtonStyle())
                            }
                        }
                    }
                }
                .padding(.horizontal, 64)
                .padding(.vertical, 42)
                .frame(maxWidth: 1_100, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(DokiBackground())
            .interactiveDismissDisabled(!path.isEmpty)
            .navigationTitle("我的评价")
            .navigationDestination(for: CollectionEditorFacet.self) { facet in
                Group {
                    switch facet {
                    case .personalRating:
                        CollectionPersonalRatingList(rate: $draft.rate)
                    case .followStatus:
                        Form {
                            Section("请选择追番状态。你的评价会留在这里。") {
                                TVSubjectFollowChoices(model: model, subject: subject, onSelect: pop)
                            }
                        }
                        .navigationTitle("先加入追番")
                    case .commentEditor:
                        TVReviewTextEditor(
                            title: "编辑短评",
                            heading: "短评",
                            placeholder: "写下你的感受…",
                            text: $draft.comment,
                            limit: CollectionEditorDraft.commentLimit
                        )
                    case .tagsEditor:
                        TVReviewTextEditor(
                            title: "编辑标签",
                            heading: "标签",
                            placeholder: "添加标签，用逗号分隔",
                            text: $draft.tagsText,
                            limit: nil
                        )
                    }
                }
                .dokiSubmenuEscapePop(isActive: !path.isEmpty, onBack: pop)
            }
        }
        .task {
            guard let remote = await model.refreshCollectionEditorDraft(for: subject) else { return }
            draft.refreshUneditedFields(from: remote, original: original)
            original = remote
        }
        .onChange(of: model.collectionReviewScope) {
            if model.collectionReviewScope != scope { dismiss() }
        }
        .frame(minWidth: 1_080, idealWidth: 1_200, maxWidth: 1_280, minHeight: 700, idealHeight: 760)
    }

    private var ratingRow: some View {
        Button {
            path.append(.personalRating)
        } label: {
            HStack(spacing: 18) {
                Image(systemName: "star.fill")
                    .foregroundStyle(.orange)
                    .frame(width: 30)
                Text("评分")
                    .font(DokiType.body)
                Spacer()
                Text(draft.rate > 0 ? "\(draft.rate) 分" : "未评分")
                    .font(DokiType.body)
                    .foregroundStyle(Color.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.secondary)
            }
            .padding(.vertical, 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(DokiContentButtonStyle())
        .accessibilityIdentifier("detail-collection-rate")
        .accessibilityValue(draft.rate > 0 ? "\(draft.rate) 分" : "未评分")
    }

    private var commentEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("短评")
                    .font(DokiType.sectionTitle)
                Spacer()
                Text("\(draft.commentCount) / \(CollectionEditorDraft.commentLimit)")
                    .font(DokiType.caption.monospacedDigit())
                    .foregroundStyle(
                        draft.commentCount > CollectionEditorDraft.commentLimit ? Color.red : Color.secondary
                    )
                    .accessibilityIdentifier("collection-review-comment-count")
            }
            Button {
                path.append(.commentEditor)
            } label: {
                HStack(spacing: 14) {
                    Text(draft.comment.isEmpty ? "写下你的感受…" : draft.comment)
                        .foregroundStyle(draft.comment.isEmpty ? Color.secondary : Color.primary)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "square.and.pencil")
                        .foregroundStyle(Color.secondary)
                }
                .font(DokiType.body)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(DokiContentButtonStyle())
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.primary.opacity(0.16))
                    .frame(height: 1)
            }
            .accessibilityLabel("编辑短评")
            .accessibilityValue(draft.comment.isEmpty ? "空" : draft.comment)
            .accessibilityIdentifier("detail-collection-comment")
        }
        .padding(.vertical, 18)
    }

    private var tagsEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("标签")
                    .font(DokiType.sectionTitle)
                Spacer()
                if !draft.tags.isEmpty {
                    Text(draft.tags.prefix(CollectionEditorDraft.tagLimit).joined(separator: " · "))
                        .font(DokiType.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }
            Button {
                path.append(.tagsEditor)
            } label: {
                HStack(spacing: 14) {
                    Text(draft.tagsText.isEmpty ? "添加标签，用逗号分隔" : draft.tagsText)
                        .foregroundStyle(draft.tagsText.isEmpty ? Color.secondary : Color.primary)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "square.and.pencil")
                        .foregroundStyle(Color.secondary)
                }
                .font(DokiType.body)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(DokiContentButtonStyle())
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.primary.opacity(0.16))
                    .frame(height: 1)
            }
            .accessibilityLabel("编辑标签")
            .accessibilityValue(draft.tagsText.isEmpty ? "空" : draft.tagsText)
            .accessibilityIdentifier("detail-collection-tags")
        }
        .padding(.vertical, 18)
    }

    private var privacyRow: some View {
        Button {
            draft.isPrivate.toggle()
        } label: {
            HStack(spacing: 18) {
                Image(systemName: draft.isPrivate ? "lock.fill" : "lock.open")
                    .foregroundStyle(Color.secondary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text("整个收藏仅自己可见")
                        .font(DokiType.body)
                    Text("仅影响这一条收藏")
                        .font(DokiType.micro)
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
                Text(draft.isPrivate ? "打开" : "关闭")
                    .font(DokiType.body)
                    .foregroundStyle(Color.secondary)
            }
            .padding(.vertical, 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(DokiContentButtonStyle())
        .accessibilityIdentifier("detail-collection-private")
        .accessibilityValue(draft.isPrivate ? "打开" : "关闭")
        .accessibilityAddTraits(draft.isPrivate ? [.isSelected] : [])
    }

    private func save() {
        guard scope == model.collectionReviewScope else { return }
        if !model.hasCollection(for: subject) {
            path.append(.followStatus)
        } else if model.saveCollectionEditorDraft(draft, original: original, subject: subject) {
            dismiss()
        }
    }

    private func pop() {
        if !path.isEmpty { path.removeLast() }
    }
}

private struct TVReviewTextEditor: View {
    let title: String
    let heading: String
    let placeholder: String
    @Binding var text: String
    let limit: Int?

    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(heading)
                    .font(.system(size: 38, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(4...8)
                    .textFieldStyle(.plain)
                    .font(DokiType.body)
                    .focused($focused)
                    .focusEffectDisabled()
                    .padding(.vertical, 16)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(focused ? DokiTheme.accent : Color.primary.opacity(0.18))
                            .frame(height: focused ? 3 : 1)
                    }
                    .accessibilityIdentifier("detail-collection-text-input")
                HStack {
                    if let limit {
                        Text("\(text.trimmingCharacters(in: .whitespacesAndNewlines).count) / \(limit)")
                            .font(DokiType.caption.monospacedDigit())
                            .foregroundStyle(Color.secondary)
                    } else {
                        Text("多个标签使用逗号分隔")
                            .font(DokiType.caption)
                            .foregroundStyle(Color.secondary)
                    }
                    Spacer()
                    Text("按 Menu 返回评价")
                        .font(DokiType.micro)
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(.horizontal, 88)
            .padding(.vertical, 44)
            .frame(maxWidth: 1_080, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(DokiBackground())
        .navigationTitle(title)
    }
}

private struct CollectionPersonalRatingList: View {
    @Binding var rate: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                ratingRow(id: "detail-collection-rate-0", title: "未评分", value: 0)
            }
            Section {
                ForEach(1...10, id: \.self) { score in
                    ratingRow(id: "detail-collection-rate-\(score)", title: "\(score) 分", value: score)
                }
            }
        }
        .navigationTitle("个人评分")
    }

    private func ratingRow(id: String, title: String, value: Int) -> some View {
        Button {
            rate = value
            dismiss()
        } label: {
            HStack {
                Text(title)
                    .foregroundStyle(Color.primary)
                Spacer()
                if rate == value {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(id)
    }
}
