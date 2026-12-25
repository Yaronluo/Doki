#if os(iOS)
import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Persona management & one-tap Bangumi character contract sheet.
struct IOSAIPersonaSheet: View {
    @Bindable var model: AppModel
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var searchText = ""
    @State private var searchTrigger = 0
    @State private var immediateSearchRequested = false
    @State private var lastSearchedQuery = ""
    @State private var searchResults: [SearchEntityResult] = []
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var contractingEntityID: String?
    @State private var contractTask: Task<Void, Never>?
    @State private var contractSuccessHaptic = 0

    @State private var editingPersona: AIPersona?
    @State private var showCreateCustom = false
    @State private var showImporter = false
    @State private var importNotice: String?

    private var ai: AICompanionModel { model.ai }
    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            searchField

            List {
                if !trimmedSearch.isEmpty {
                    characterSearchSection
                } else {
                    contractedPersonasSection
                    quickTipsSection
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .animation(IOSAIMotion.animation(.smooth, reduceMotion: reduceMotion), value: trimmedSearch.isEmpty)
            .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: contractingEntityID)
            .sensoryFeedback(.success, trigger: contractSuccessHaptic)
            .task(id: "\(searchText)|\(searchTrigger)") {
                let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    immediateSearchRequested = false
                    searchResults = []
                    lastSearchedQuery = ""
                    searchError = nil
                    isSearching = false
                    return
                }
                if immediateSearchRequested {
                    immediateSearchRequested = false
                } else {
                    try? await Task.sleep(for: .milliseconds(320))
                }
                guard !Task.isCancelled else { return }
                await runCharacterSearch()
            }
            .onDisappear {
                contractTask?.cancel()
                contractTask = nil
                contractingEntityID = nil
            }
        }
        .background(
            IOSAIGlassStage(
                scheme: scheme,
                pureBlack: pureBlack,
                reduceTransparency: reduceTransparency
            )
        )
        .sheet(item: $editingPersona) { persona in
            IOSAIPersonaEditorSheet(ai: ai, initial: persona, isNew: false)
        }
        .sheet(isPresented: $showCreateCustom) {
            IOSAIPersonaEditorSheet(
                ai: ai,
                initial: AIPersona(
                    name: "",
                    userAddressing: "前辈"
                ),
                isNew: true
            )
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handlePersonaImport(result)
        }
        .alert("角色卡导入", isPresented: Binding(
            get: { importNotice != nil },
            set: { if !$0 { importNotice = nil } }
        )) {
            Button("好", role: .cancel) { importNotice = nil }
        } message: {
            Text(importNotice ?? "")
        }
        .tint(Color.primary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios-ai-persona-sheet")
    }

    // MARK: - Header & Search

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
            .iosDetailGlassSurface(
                in: Circle(),
                interactive: true,
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
            .accessibilityLabel("关闭")
            .accessibilityIdentifier("ios-ai-persona-close-button")

            VStack(alignment: .leading, spacing: 2) {
                Text("角色契约")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)
                Text("选择一位陪你聊番的看板娘")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Menu {
                Button {
                    showCreateCustom = true
                } label: {
                    Label("新建原创角色", systemImage: "person.badge.plus")
                }
                Button {
                    showImporter = true
                } label: {
                    Label("导入 JSON 角色卡…", systemImage: "square.and.arrow.down")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .iosDetailGlassSurface(
                        in: Circle(),
                        interactive: true,
                        reduceTransparency: reduceTransparency,
                        scheme: scheme
                    )
            }
            .accessibilityLabel("新增或导入角色")
            .accessibilityIdentifier("ios-ai-persona-add-menu")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            TextField("搜 Bangumi 角色（如 芙莉莲）", text: $searchText)
                .font(.callout)
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit {
                    immediateSearchRequested = true
                    searchTrigger &+= 1
                }
                .accessibilityIdentifier("ios-ai-persona-search-field")

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .iosDetailGlassSurface(
            in: RoundedRectangle(cornerRadius: 20, style: .continuous),
            interactive: false,
            reduceTransparency: reduceTransparency,
            scheme: scheme
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private var rowCardBackground: Color {
        IOSAICardTone.row(scheme: scheme, reduceTransparency: reduceTransparency)
    }

    // MARK: - Search Bangumi Characters

    private var characterSearchSection: some View {
        Section {
            if isSearching && searchResults.isEmpty {
                searchStatusRow {
                    IOSAIAnimatedToolStatusLabel(status: "正在检索 Bangumi 角色库…", font: .subheadline)
                }
            } else if let searchError, searchResults.isEmpty {
                searchStatusRow {
                    Text(searchError)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if searchResults.isEmpty {
                searchStatusRow {
                    Text("未找到匹配的番剧角色，换个关键词或原名试试。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ForEach(Array(searchResults.enumerated()), id: \.element.id) { index, entity in
                    VStack(spacing: 0) {
                        characterSearchRow(entity)
                        if index < searchResults.count - 1 {
                            IOSAIPanelDivider(leadingInset: 76)
                                .padding(.trailing, 6)
                        }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(rowCardBackground)
                    .listRowSeparator(.hidden)
                }
            }
        } header: {
            Text("Bangumi 角色库 · 一键契约")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(nil)
        } footer: {
            Text("契约后会自动读取该角色的官方简介、代表作与声优，生成专属看板娘设定。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    private func searchStatusRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .listRowInsets(EdgeInsets())
            .listRowBackground(rowCardBackground)
            .listRowSeparator(.hidden)
    }

    private func characterSearchRow(_ entity: SearchEntityResult) -> some View {
        let alreadyContracted = ai.personas.contains(where: { $0.sourceCharacterID == entity.bangumiID })
        return HStack(spacing: 12) {
            entityAvatar(entity, size: 48)

            VStack(alignment: .leading, spacing: 3) {
                Text(entity.displayName)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !entity.subtitle.isEmpty {
                    Text(entity.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }

            Spacer(minLength: 8)

            if contractingEntityID == entity.id {
                ProgressView().controlSize(.small)
                    .frame(width: 44, height: 34)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                Button {
                    contractTask?.cancel()
                    contractTask = Task { await performContract(entity) }
                } label: {
                    Text(alreadyContracted ? "切换" : "契约")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(alreadyContracted ? IOSPalette.accent : .white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(
                                    alreadyContracted
                                        ? IOSPalette.accent.opacity(0.14)
                                        : IOSPalette.accent
                                )
                        )
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.92))
                .disabled(contractingEntityID != nil)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    // MARK: - Contracted Personas List

    private var contractedPersonasSection: some View {
        Section {
            ForEach(Array(ai.personas.enumerated()), id: \.element.id) { index, persona in
                let isActive = persona.id == ai.activePersona.id
                VStack(spacing: 0) {
                    personaRow(persona)
                    if index < ai.personas.count - 1 {
                        IOSAIPanelDivider(leadingInset: 74)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(
                    IOSAICardTone.rowBackground(
                        isHighlighted: isActive,
                        scheme: scheme,
                        reduceTransparency: reduceTransparency
                    )
                )
                .listRowSeparator(.hidden)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    if !persona.isBuiltIn {
                        Button(role: .destructive) {
                            ai.deletePersona(persona.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        .tint(.red)
                    }
                }
            }
        } header: {
            Text("我的看板娘 · \(ai.personas.count)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(nil)
        }
    }

    private func personaRow(_ persona: AIPersona) -> some View {
        let isActive = persona.id == ai.activePersona.id
        let sub = personaSubtitle(persona)

        return HStack(spacing: 6) {
            Button {
                ai.selectPersona(persona.id)
                onDismiss()
            } label: {
                HStack(spacing: 12) {
                    IOSAIAvatar(persona: persona, size: 48)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(persona.name)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if persona.isBuiltIn {
                                Text("默认")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if !sub.isEmpty {
                            Text(sub)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 4)

                    if isActive {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(IOSPalette.accent)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(IOSAIPressableStyle())
            .accessibilityLabel(
                isActive
                    ? "\(persona.name)\(sub.isEmpty ? "" : "，\(sub)")，当前看板娘"
                    : "\(persona.name)\(sub.isEmpty ? "" : "，\(sub)")"
            )

            Button {
                editingPersona = persona
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IOSAIPressableStyle(pressedScale: 0.88))
            .accessibilityLabel("编辑 \(persona.name)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var quickTipsSection: some View {
        Section {
            VStack(spacing: 0) {
                tipRow(
                    icon: "sparkles",
                    text: "在顶部搜索框输入任意番剧角色名，一键契约为你的专属看板娘。"
                )
                IOSAIPanelDivider(leadingInset: 52)
                    .padding(.trailing, 6)
                tipRow(
                    icon: "slider.horizontal.3",
                    text: "点击右侧微调图标，可修改称呼、口癖、吐槽烈度或导出分享 JSON 角色卡。"
                )
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(rowCardBackground)
            .listRowSeparator(.hidden)
        }
    }

    private func tipRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(IOSPalette.accent)
                .frame(width: 20)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func entityAvatar(_ entity: SearchEntityResult, size: CGFloat) -> some View {
        if let url = entity.imageURL {
            DokiArtworkView(
                assetName: nil,
                title: entity.displayName,
                accentHex: "FB7299",
                contentMode: .fill,
                remoteURL: url,
                imageAlignment: .top,
                pixelLimit: 240,
                placeholderStyle: .personBust
            )
            .frame(width: size, height: size)
            .clipShape(Circle())
        } else {
            ZStack {
                Circle()
                    .fill(IOSPalette.accent.opacity(0.14))
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(IOSPalette.accent)
            }
            .frame(width: size, height: size)
        }
    }

    // MARK: - Actions

    private func runCharacterSearch() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        if query != lastSearchedQuery {
            searchResults = []
            lastSearchedQuery = query
        }
        isSearching = true
        searchError = nil
        do {
            let results = try await ai.searchCharactersForContract(query: query)
            guard !Task.isCancelled,
                  searchText.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
            searchResults = results
            isSearching = false
        } catch is CancellationError {
            isSearching = false
        } catch {
            guard !Task.isCancelled,
                  searchText.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
            searchResults = []
            searchError = "角色检索失败：\(error.localizedDescription)"
            isSearching = false
        }
    }

    private func performContract(_ entity: SearchEntityResult) async {
        guard contractingEntityID == nil else { return }
        if let existing = ai.personas.first(where: { $0.sourceCharacterID == entity.bangumiID }) {
            ai.selectPersona(existing.id)
            onDismiss()
            return
        }
        contractingEntityID = entity.id
        let contracted = await ai.contractCharacter(entity)
        contractingEntityID = nil
        guard !Task.isCancelled else { return }
        _ = contracted
        contractSuccessHaptic &+= 1
        onDismiss()
    }

    private func handlePersonaImport(_ result: Result<[URL], any Error>) {
        let message: String
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let imported = try ai.importPersonaJSON(data)
                message = "已成功导入并切换至「\(imported.name)」。"
            } catch {
                message = "导入失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            message = "未能读取文件：\(error.localizedDescription)"
        }
        // Delay alert until UIDocumentPickerViewController finishes dismissing so UIKit does not drop it.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            importNotice = message
        }
    }

    private func personaSubtitle(_ persona: AIPersona) -> String {
        var parts: [String] = []
        if let work = persona.workTitle, !work.isEmpty { parts.append("《\(work)》") }
        if let va = persona.voiceActor, !va.isEmpty { parts.append("CV \(va)") }
        if parts.isEmpty {
            parts.append(persona.isBuiltIn ? "默认看板娘" : persona.banterIntensity.title)
        } else {
            parts.append(persona.banterIntensity.title)
        }
        return parts.joined(separator: " · ")
    }

}

// MARK: - Persona Detail / Custom Editor

private struct IOSAIPersonaEditorSheet: View {
    @Bindable var ai: AICompanionModel
    @State var draft: AIPersona
    let isNew: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var exportedFileURL: URL?
    @State private var avatarPickerItem: PhotosPickerItem?
    @State private var avatarFeedback: String?

    init(ai: AICompanionModel, initial: AIPersona, isNew: Bool) {
        self.ai = ai
        _draft = State(initialValue: initial)
        self.isNew = isNew
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        IOSAIAvatar(persona: draft, size: 64)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("角色头像")
                                .font(.subheadline.weight(.medium))
                            Text("圆形显示，可从相册选一张图片替换。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 4)

                        PhotosPicker(selection: $avatarPickerItem, matching: .images, photoLibrary: .shared()) {
                            Text(draft.customAvatarData == nil ? "选择照片" : "更换照片")
                                .font(.footnote.weight(.semibold))
                        }
                        .accessibilityIdentifier("ios-ai-persona-avatar-picker")
                    }
                    .padding(.vertical, 2)

                    if draft.customAvatarData != nil {
                        Button("恢复默认头像", role: .destructive) {
                            draft.customAvatarData = nil
                            avatarFeedback = nil
                        }
                        .accessibilityIdentifier("ios-ai-persona-avatar-reset")
                    }
                } header: {
                    Text("头像")
                } footer: {
                    if let avatarFeedback {
                        Text(avatarFeedback)
                    }
                }

                Section("基本设定") {
                    LabeledContent("角色名称") {
                        TextField("如 芙莉莲", text: $draft.name)
                            .multilineTextAlignment(.trailing)
                            .disabled(draft.isBuiltIn)
                    }
                    LabeledContent("出自作品") {
                        TextField("可选", text: Binding(
                            get: { draft.workTitle ?? "" },
                            set: { draft.workTitle = $0.isEmpty ? nil : $0 }
                        ))
                        .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("对你的称呼") {
                        TextField("如 前辈 / 指挥官", text: $draft.userAddressing)
                            .multilineTextAlignment(.trailing)
                    }
                }

                Section("语气与性格") {
                    TextField("口癖与说话风格（可选）", text: $draft.speechStyle, axis: .vertical)
                        .lineLimit(1...3)

                    Picker("吐槽烈度", selection: $draft.banterIntensity) {
                        ForEach(AIBanterIntensity.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                }

                Section("角色背景与补充人设") {
                    TextField("角色简介（契约时自动填充，可随时微调）", text: $draft.summary, axis: .vertical)
                        .lineLimit(3...6)
                    TextField("额外补充指令（可选）", text: $draft.customPrompt, axis: .vertical)
                        .lineLimit(2...5)
                }

                if !isNew {
                    Section("分享与管理") {
                        if let exportedFileURL {
                            ShareLink(item: exportedFileURL) {
                                Label("导出 JSON 角色卡", systemImage: "square.and.arrow.up")
                            }
                        }
                        if !draft.isBuiltIn {
                            Button("删除该角色", role: .destructive) {
                                ai.deletePersona(draft.id)
                                dismiss()
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "新建角色" : "微调人设")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !draft.name.isEmpty else { return }
                        ai.upsertPersona(draft, activate: true)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                prepareExportFile()
            }
            .onDisappear {
                if let url = exportedFileURL {
                    try? FileManager.default.removeItem(at: url)
                    exportedFileURL = nil
                }
            }
            .onChange(of: draft) { _, _ in
                prepareExportFile()
            }
            .onChange(of: avatarPickerItem) { _, item in
                guard let item else { return }
                Task { @MainActor in
                    defer { avatarPickerItem = nil }
                    guard let raw = try? await item.loadTransferable(type: Data.self),
                          let prepared = Self.preparedAvatarData(from: raw) else {
                        avatarFeedback = "无法读取这张照片，换一张再试试。"
                        return
                    }
                    draft.customAvatarData = prepared
                    avatarFeedback = nil
                }
            }
        }
        .tint(Color.primary)
    }

    /// Center-crops the picked image into a square, downsizes it to 512px and
    /// encodes JPEG so the persona payload and SQLite rows stay small.
    private static func preparedAvatarData(from data: Data) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
            return nil
        }
        let maxSourceSide: CGFloat = 1024
        let downscale = min(1, maxSourceSide / max(image.size.width, image.size.height))
        let sourceSize = CGSize(width: image.size.width * downscale, height: image.size.height * downscale)
        let source = image.preparingThumbnail(of: sourceSize) ?? image

        let side: CGFloat = 512
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let normalized = renderer.image { context in
            UIColor(red: 0.98, green: 0.94, blue: 0.96, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let scale = max(side / source.size.width, side / source.size.height)
            let width = source.size.width * scale
            let height = source.size.height * scale
            source.draw(in: CGRect(x: (side - width) / 2, y: (side - height) / 2, width: width, height: height))
        }
        return normalized.jpegData(compressionQuality: 0.82)
    }

    private func prepareExportFile() {
        guard !isNew, let data = try? ai.exportPersonaJSON(draft) else { return }
        let safeName = draft.name
            .replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-persona-\(safeName.isEmpty ? "card" : safeName).json")
        if let previous = exportedFileURL, previous != url {
            try? FileManager.default.removeItem(at: previous)
        }
        if (try? data.write(to: url, options: .atomic)) != nil {
            exportedFileURL = url
        }
    }
}
#endif
