#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Persona management, Tea Party partner selection, JSON import/export, and one-click
/// Bangumi character contracting sheet for macOS (parity with `IOSAIPersonaSheet`).
struct MacAIPersonaSheet: View {
    @Bindable var model: AppModel
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var scheme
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
            headerBar
            Divider()
            searchBar
            Divider().opacity(0.6)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !trimmedSearch.isEmpty {
                        characterSearchSection
                    } else {
                        contractedPersonasSection
                        teaPartySection
                        quickTipsSection
                    }
                }
                .padding(18)
            }
        }
        .frame(minWidth: 520, idealWidth: 580, minHeight: 500, idealHeight: 620)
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
        .sheet(item: $editingPersona) { persona in
            MacAIPersonaEditorSheet(ai: ai, initial: persona, isNew: false)
        }
        .sheet(isPresented: $showCreateCustom) {
            MacAIPersonaEditorSheet(
                ai: ai,
                initial: AIPersona(name: "", userAddressing: "前辈"),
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-ai-persona-sheet")
    }

    // MARK: - Header & Search

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("看板娘与角色契约")
                    .font(.headline.weight(.bold))
                Text("切换常驻看板娘、搜 Bangumi 角色缔结契约，或开启双人茶话会")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                showImporter = true
            } label: {
                Label("导入 JSON", systemImage: "square.and.arrow.down")
            }
            .controlSize(.small)
            .accessibilityIdentifier("mac-ai-persona-import")

            Button {
                showCreateCustom = true
            } label: {
                Label("自定义", systemImage: "plus")
            }
            .controlSize(.small)
            .accessibilityIdentifier("mac-ai-persona-create")

            Button("完成", action: onDismiss)
                .keyboardShortcut(.cancelAction)
                .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索 Bangumi 角色缔结契约（如 芙莉莲、后藤一里、千早爱音）…", text: $searchText)
                .textFieldStyle(.plain)
                .onSubmit {
                    immediateSearchRequested = true
                    searchTrigger += 1
                }
                .accessibilityIdentifier("mac-ai-persona-search-field")

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(scheme == .dark ? 0.05 : 0.03))
    }

    // MARK: - Bangumi Character Search

    private var characterSearchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Bangumi 角色检索")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if isSearching {
                    ProgressView().controlSize(.small)
                }
            }

            if let searchError, searchResults.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(searchError)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("重试") {
                        immediateSearchRequested = true
                        searchTrigger += 1
                    }
                    .controlSize(.small)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if !isSearching && searchResults.isEmpty && lastSearchedQuery == trimmedSearch {
                Text("未找到与「\(trimmedSearch)」匹配的 Bangumi 角色，可尝试日文名或全名。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                VStack(spacing: 8) {
                    ForEach(searchResults) { entity in
                        characterResultRow(entity)
                    }
                }
            }
        }
    }

    private func characterResultRow(_ entity: SearchEntityResult) -> some View {
        let alreadyContracted = ai.personas.contains { $0.sourceCharacterID == entity.bangumiID }
        let isContracting = contractingEntityID == entity.id

        return HStack(spacing: 12) {
            DokiPersonAvatarView(
                title: entity.displayName,
                remoteURL: entity.imageURL,
                minimumShortEdge: 120,
                pixelLimit: 180
            )
            .frame(width: 44, height: 44)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(entity.displayName)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                if !entity.subtitle.isEmpty {
                    Text(entity.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Button {
                guard contractingEntityID == nil else { return }
                contractingEntityID = entity.id
                contractTask?.cancel()
                contractTask = Task {
                    let persona = await ai.contractCharacter(entity)
                    guard !Task.isCancelled else { return }
                    ai.selectPersona(persona.id)
                    contractingEntityID = nil
                    searchText = ""
                }
            } label: {
                if isContracting {
                    ProgressView().controlSize(.mini)
                        .frame(width: 64)
                } else {
                    Text(alreadyContracted ? "已契约 · 切换" : "缔结契约")
                        .font(.caption.weight(.semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(alreadyContracted ? SharedAITheme.accent.opacity(0.75) : SharedAITheme.accent)
            .controlSize(.small)
            .disabled(contractingEntityID != nil)
        }
        .padding(12)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Contracted Personas & Tea Party

    private var contractedPersonasSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("已契约看板娘（\(ai.personas.count)）")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                ForEach(ai.personas) { persona in
                    personaRow(persona)
                }
            }
        }
    }

    private func personaRow(_ persona: AIPersona) -> some View {
        let isActive = persona.id == ai.activePersonaID
        let isTeaPartner = persona.id == ai.teaPartySecondPersonaID

        return HStack(spacing: 12) {
            Button {
                ai.selectPersona(persona.id)
                if ai.teaPartySecondPersonaID == persona.id {
                    ai.teaPartySecondPersonaID = nil
                }
            } label: {
                HStack(spacing: 12) {
                    SharedAIAvatar(persona: persona, size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(persona.name)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                            if isActive {
                                Text("当前主看板娘")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(SharedAITheme.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(SharedAITheme.accent.opacity(0.14), in: Capsule())
                            }
                            if isTeaPartner {
                                Text("茶话会搭档")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.purple)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.purple.opacity(0.14), in: Capsule())
                            }
                        }
                        Text(personaSubtitle(persona))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                editingPersona = persona
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("编辑人设与头像")

            if !persona.isBuiltIn {
                Button(role: .destructive) {
                    if ai.teaPartySecondPersonaID == persona.id {
                        ai.teaPartySecondPersonaID = nil
                    }
                    ai.deletePersona(persona.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("解除契约")
            }
        }
        .padding(12)
        .background(
            isActive
                ? MacDesignTokens.accent(for: scheme).opacity(scheme == .dark ? 0.15 : 0.08)
                : MacAIStyle.cardFill(for: scheme),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    MacAIStyle.cardBorder(for: scheme, accented: isActive),
                    lineWidth: isActive ? 1 : 0.7
                )
        }
        .shadow(color: MacAIStyle.cardShadow(for: scheme), radius: 4, y: 1.5)
    }

    private var teaPartySection: some View {
        let candidates = ai.personas.filter { $0.id != ai.activePersonaID }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("双人茶话会模式", systemImage: "person.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if ai.teaPartySecondPersonaID != nil {
                    Button("关闭茶话会") {
                        ai.teaPartySecondPersonaID = nil
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                }
            }

            if candidates.isEmpty {
                Text("再契约或自定义一位看板娘后，即可开启双看板娘同屏接力吐槽的「茶话会」模式。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(candidates) { partner in
                            let selected = ai.teaPartySecondPersonaID == partner.id
                            Button {
                                ai.teaPartySecondPersonaID = selected ? nil : partner.id
                            } label: {
                                HStack(spacing: 6) {
                                    SharedAIAvatar(persona: partner, size: 22)
                                    Text(partner.name)
                                        .font(.caption.weight(.semibold))
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(SharedAITheme.accent)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? SharedAITheme.accent.opacity(0.16) : cardBackground,
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule().strokeBorder(
                                        selected ? SharedAITheme.accent.opacity(0.5) : Color.primary.opacity(0.10),
                                        lineWidth: 0.8
                                    )
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var quickTipsSection: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .foregroundStyle(SharedAITheme.accent)
            Text("契约角色会自动拉取 Bangumi 设定与性格特征，并支持导出 JSON 角色卡在 iPhone 与 Mac 之间分享。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var cardBackground: Color {
        MacAIStyle.cardFill(for: scheme)
    }

    private func personaSubtitle(_ persona: AIPersona) -> String {
        var parts: [String] = []
        if let work = persona.workTitle, !work.isEmpty { parts.append(work) }
        if !persona.userAddressing.isEmpty && persona.userAddressing != "你" {
            parts.append("称呼你「\(persona.userAddressing)」")
        }
        if parts.isEmpty {
            return persona.isBuiltIn ? "Doki 默认看板娘 · 懂番剧也懂你的追番记录" : "自定义人设"
        }
        return parts.joined(separator: " · ")
    }

    private func runCharacterSearch() async {
        let query = trimmedSearch
        guard !query.isEmpty else { return }
        isSearching = true
        searchError = nil
        do {
            let items = try await ai.searchCharactersForContract(query: query)
            guard !Task.isCancelled, trimmedSearch == query else { return }
            searchResults = items
            lastSearchedQuery = query
            isSearching = false
        } catch {
            guard !Task.isCancelled, trimmedSearch == query else { return }
            searchError = error.localizedDescription
            isSearching = false
        }
    }

    private func handlePersonaImport(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let imported = try ai.importPersonaJSON(data)
                ai.selectPersona(imported.id)
                importNotice = "已成功导入并切换至「\(imported.name)」。"
            } catch {
                importNotice = "导入失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            importNotice = "无法读取文件：\(error.localizedDescription)"
        }
    }
}

// MARK: - Persona Editor & JSON Export

private struct MacAIPersonaJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct MacAIPersonaEditorSheet: View {
    @Bindable var ai: AICompanionModel
    @State var draft: AIPersona
    let isNew: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var showAvatarPicker = false
    @State private var exportDocument: MacAIPersonaJSONDocument?
    @State private var showExporter = false

    init(ai: AICompanionModel, initial: AIPersona, isNew: Bool) {
        self.ai = ai
        self._draft = State(initialValue: initial)
        self.isNew = isNew
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(isNew ? "创建自定义看板娘" : "编辑「\(draft.name)」")
                    .font(.headline)
                Spacer()
                if !isNew {
                    Button {
                        if let data = try? ai.exportPersonaJSON(draft) {
                            exportDocument = MacAIPersonaJSONDocument(data: data)
                            showExporter = true
                        }
                    } label: {
                        Label("导出 JSON", systemImage: "square.and.arrow.up")
                    }
                    .controlSize(.small)
                }
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.small)
                Button("保存") {
                    ai.upsertPersona(draft, activate: true)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(SharedAITheme.accent)
                .controlSize(.small)
                .disabled(!canSave)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            Divider()

            Form {
                Section("头像与身份") {
                    HStack(spacing: 14) {
                        SharedAIAvatar(persona: draft, size: 54)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Button("选择本地头像…") {
                                    showAvatarPicker = true
                                }
                                .controlSize(.small)
                                if draft.customAvatarData != nil {
                                    Button("清除自定义头像", role: .destructive) {
                                        draft.customAvatarData = nil
                                    }
                                    .controlSize(.small)
                                }
                            }
                            Text("支持 PNG / JPEG / WebP，自动裁切为圆形头像")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    TextField("角色名称", text: $draft.name, prompt: Text("例如 芙莉莲 / Doki 酱"))
                    TextField("对你的称呼", text: $draft.userAddressing, prompt: Text("如 前辈 / 同学 / 主人"))
                    TextField(
                        "所属作品",
                        text: Binding(
                            get: { draft.workTitle ?? "" },
                            set: { draft.workTitle = $0.isEmpty ? nil : $0 }
                        ),
                        prompt: Text("可选")
                    )
                }

                Section("性格、互动分寸与口癖") {
                    Picker("互动分寸", selection: $draft.banterIntensity) {
                        ForEach(AIBanterIntensity.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    TextField("角色简介", text: $draft.summary, prompt: Text("角色背景或性格简介（可选）"))
                    TextField("说话风格", text: $draft.speechStyle, prompt: Text("如 毒舌但温柔、考据狂"))
                }

                Section("自定义人设补充指令") {
                    TextEditor(text: $draft.customPrompt)
                        .font(.body)
                        .frame(minHeight: 110)
                }
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 480, idealWidth: 520, minHeight: 500, idealHeight: 580)
        .fileImporter(
            isPresented: $showAvatarPicker,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let raw = try? Data(contentsOf: url),
               let square = SharedAIImageCodec.makeSquareAvatarJPEG(from: raw) {
                draft.customAvatarData = square
            }
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "\(draft.name.isEmpty ? "doki-persona" : draft.name).json"
        ) { _ in }
    }
}
#endif
