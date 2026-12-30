#if os(iOS) || os(macOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Subtle inline pill for translating foreign/Japanese metadata text into
/// Simplified Chinese, with zero visual noise when the source text is already Chinese.
struct SharedAIMetadataTranslatePill: View {
    @Bindable var ai: AICompanionModel
    let entityType: AITranslationEntityType
    let entityID: String
    let sourceText: String
    let glossary: [AITranslationGlossaryEntry]
    var shortTitleMode: Bool = false
    var onDarkCinemaSurface: Bool = false
    var compactLabel: String = "译"
    var inlineError: Bool = true

    @Environment(\.colorScheme) private var scheme
    #if os(macOS)
    @State private var isHovering = false
    #endif

    private var needsTranslation: Bool {
        AITranslationLanguageDetector.needsTranslation(sourceText, shortTitleMode: shortTitleMode)
    }

    private var isTranslating: Bool {
        ai.isTranslatingMetadata(entityType: entityType, entityID: entityID, sourceText: sourceText)
    }

    private var cachedText: String? {
        ai.cachedTranslation(entityType: entityType, entityID: entityID, sourceText: sourceText)
    }

    private var isShowingTranslated: Bool {
        ai.isShowingTranslatedMetadata(entityType: entityType, entityID: entityID, sourceText: sourceText)
    }

    private var errorText: String? {
        ai.translationError(entityType: entityType, entityID: entityID, sourceText: sourceText)
    }

    var body: some View {
        if needsTranslation {
            VStack(alignment: .leading, spacing: 5) {
                Button {
                    if cachedText != nil {
                        ai.toggleMetadataTranslationDisplay(
                            entityType: entityType,
                            entityID: entityID,
                            sourceText: sourceText
                        )
                    } else {
                        Task {
                            await ai.translateMetadata(
                                entityType: entityType,
                                entityID: entityID,
                                sourceText: sourceText,
                                glossary: glossary
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if isTranslating {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(onDarkCinemaSurface ? .white : SharedAITheme.accent)
                        } else {
                            Image(systemName: isShowingTranslated ? "character.book.closed.fill" : "translate")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        Text(buttonTitle)
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(foregroundColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(backgroundFill, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(borderColor, lineWidth: 0.6)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isTranslating)
                .contextMenu {
                    if cachedText != nil {
                        Button("重新翻译", systemImage: "arrow.clockwise") {
                            Task {
                                await ai.retranslateMetadata(
                                    entityType: entityType,
                                    entityID: entityID,
                                    sourceText: sourceText,
                                    glossary: glossary
                                )
                            }
                        }
                    }
                }
                #if os(macOS)
                .onHover { inside in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHovering = inside
                    }
                }
                #endif
                .accessibilityIdentifier("ai-translate-pill-\(entityType.rawValue)")

                if inlineError, let errorText, !isTranslating {
                    SharedAIMetadataTranslationErrorRow(
                        ai: ai,
                        entityType: entityType,
                        entityID: entityID,
                        sourceText: sourceText,
                        glossary: glossary,
                        errorText: errorText,
                        onDarkCinemaSurface: onDarkCinemaSurface
                    )
                }
            }
            .task(id: "\(entityType.rawValue)|\(entityID)|\(AITranslationLanguageDetector.sourceHash(for: sourceText))|\(ai.autoTranslateForeignMetadata)") {
                guard ai.autoTranslateForeignMetadata,
                      ai.isActiveProviderReady,
                      cachedText == nil,
                      errorText == nil else { return }
                await ai.translateMetadata(
                    entityType: entityType,
                    entityID: entityID,
                    sourceText: sourceText,
                    glossary: glossary
                )
            }
        }
    }

    private var buttonTitle: String {
        if isTranslating { return "翻译中…" }
        if cachedText != nil {
            return isShowingTranslated ? "已译 · 看原文" : "显示译文"
        }
        return compactLabel
    }

    private var foregroundColor: Color {
        if isShowingTranslated {
            return onDarkCinemaSurface ? .white : SharedAITheme.accent
        }
        return onDarkCinemaSurface ? .white.opacity(0.86) : .primary
    }

    private var backgroundFill: Color {
        #if os(macOS)
        let hoverBoost: Double = isHovering ? 0.05 : 0
        #else
        let hoverBoost: Double = 0
        #endif
        if onDarkCinemaSurface {
            return isShowingTranslated ? SharedAITheme.accent.opacity(0.32 + hoverBoost) : Color.white.opacity(0.12 + hoverBoost)
        }
        return isShowingTranslated
            ? SharedAITheme.accent.opacity((scheme == .dark ? 0.20 : 0.12) + hoverBoost)
            : Color.primary.opacity((scheme == .dark ? 0.10 : 0.06) + hoverBoost)
    }

    private var borderColor: Color {
        if onDarkCinemaSurface {
            return isShowingTranslated ? SharedAITheme.accent.opacity(0.55) : Color.white.opacity(0.16)
        }
        return isShowingTranslated ? SharedAITheme.accent.opacity(0.35) : Color.primary.opacity(0.10)
    }
}

struct SharedAIMetadataTranslationErrorRow: View {
    @Bindable var ai: AICompanionModel
    let entityType: AITranslationEntityType
    let entityID: String
    let sourceText: String
    let glossary: [AITranslationGlossaryEntry]
    let errorText: String
    var onDarkCinemaSurface: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.orange)
            Text(errorText)
                .font(.caption2)
                .foregroundStyle(onDarkCinemaSurface ? Color.white.opacity(0.75) : Color.secondary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("重试") {
                Task {
                    await ai.translateMetadata(
                        entityType: entityType,
                        entityID: entityID,
                        sourceText: sourceText,
                        glossary: glossary
                    )
                }
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(SharedAITheme.accent)
            .buttonStyle(.plain)
        }
        .accessibilityIdentifier("ai-translate-error-\(entityType.rawValue)")
    }
}

struct SharedAISeasonEpisodesTranslatePill: View {
    @Bindable var ai: AICompanionModel
    let subject: Subject
    let episodes: [Episode]
    let glossary: [AITranslationGlossaryEntry]
    let episodeNumberLabel: (Episode) -> String
    var localizedTitle: ((Episode) -> String)? = nil
    var localizedSynopsis: ((Episode) -> String?)? = nil

    @Environment(\.colorScheme) private var scheme
    #if os(macOS)
    @State private var isHovering = false
    #endif

    private var episodeTuples: [(id: String, title: String, synopsis: String?)] {
        episodes.map { ep in
            let title = localizedTitle?(ep) ?? ep.title
            let syn = localizedSynopsis?(ep) ?? (ep.synopsis.isEmpty ? nil : ep.synopsis)
            return (id: ep.id, title: title, synopsis: (syn?.isEmpty == false) ? syn : nil)
        }
    }

    private var status: (translatableCount: Int, cachedCount: Int, isTranslating: Bool, showingTranslated: Bool, error: String?) {
        ai.seasonEpisodeTranslationStatus(subjectID: subject.id, episodes: episodeTuples)
    }

    private func canToggle(_ s: (translatableCount: Int, cachedCount: Int, isTranslating: Bool, showingTranslated: Bool, error: String?)) -> Bool {
        s.error == nil && s.cachedCount > 0 && (s.cachedCount >= s.translatableCount || ai.hasAttemptedSeasonTranslation(subjectID: subject.id))
    }

    private var episodesContentDigest: String {
        let joined = episodeTuples
            .map { "\($0.id)|\($0.title)|\($0.synopsis ?? "")" }
            .joined(separator: "\n")
        return AITranslationLanguageDetector.sourceHash(for: joined)
    }

    var body: some View {
        let s = status
        if s.translatableCount > 0 {
            VStack(alignment: .trailing, spacing: 4) {
                Button {
                    if canToggle(s) {
                        ai.toggleSeasonEpisodeTranslations(episodes: episodeTuples)
                    } else {
                        let inputs = episodeTuples.enumerated().map { idx, tuple in
                            AITranslationEpisodeInput(
                                id: tuple.id,
                                numberLabel: episodeNumberLabel(episodes[idx]),
                                title: tuple.title,
                                synopsis: tuple.synopsis
                            )
                        }
                        Task {
                            await ai.translateSeasonEpisodes(
                                subjectID: subject.id,
                                subjectTitle: subject.title,
                                episodes: inputs,
                                glossary: glossary
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if s.isTranslating {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: s.showingTranslated ? "character.book.closed.fill" : "translate")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        Text(labelTitle(for: s))
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(s.showingTranslated ? SharedAITheme.accent : .primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        {
                            #if os(macOS)
                            let hoverBoost: Double = isHovering ? 0.05 : 0
                            #else
                            let hoverBoost: Double = 0
                            #endif
                            return s.showingTranslated
                                ? SharedAITheme.accent.opacity((scheme == .dark ? 0.20 : 0.12) + hoverBoost)
                                : Color.primary.opacity((scheme == .dark ? 0.10 : 0.06) + hoverBoost)
                        }(),
                        in: Capsule()
                    )
                    .overlay {
                        Capsule().strokeBorder(
                            s.showingTranslated ? SharedAITheme.accent.opacity(0.35) : Color.primary.opacity(0.10),
                            lineWidth: 0.6
                        )
                    }
                }
                .buttonStyle(.plain)
                .disabled(s.isTranslating)
                #if os(macOS)
                .onHover { inside in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHovering = inside
                    }
                }
                #endif
                .accessibilityIdentifier("ai-translate-season-episodes-pill")
            }
            .task(id: "\(subject.id)|\(episodes.count)|\(episodesContentDigest)|\(ai.autoTranslateForeignMetadata)") {
                guard ai.autoTranslateForeignMetadata,
                      ai.isActiveProviderReady,
                      s.cachedCount < s.translatableCount,
                      !ai.hasAttemptedSeasonTranslation(subjectID: subject.id),
                      s.error == nil else { return }
                let inputs = episodeTuples.enumerated().map { idx, tuple in
                    AITranslationEpisodeInput(
                        id: tuple.id,
                        numberLabel: episodeNumberLabel(episodes[idx]),
                        title: tuple.title,
                        synopsis: tuple.synopsis
                    )
                }
                await ai.translateSeasonEpisodes(
                    subjectID: subject.id,
                    subjectTitle: subject.title,
                    episodes: inputs,
                    glossary: glossary
                )
            }
        }
    }

    private func labelTitle(
        for s: (translatableCount: Int, cachedCount: Int, isTranslating: Bool, showingTranslated: Bool, error: String?)
    ) -> String {
        if s.isTranslating { return "批量翻译中…" }
        if canToggle(s) {
            return s.showingTranslated ? "已译 · 原文" : "译文"
        }
        return "译本季 \(s.translatableCount) 集"
    }
}

enum AITranslationGlossaryBuilder {
    static func forSubject(_ subject: Subject, characters: [CatalogCredit] = []) -> [AITranslationGlossaryEntry] {
        var entries: [AITranslationGlossaryEntry] = []
        if !subject.originalTitle.isEmpty && subject.originalTitle != subject.title {
            entries.append(AITranslationGlossaryEntry(source: subject.originalTitle, target: subject.title))
        }
        if let aliases = subject.aliases {
            for alias in aliases.prefix(6) where AITranslationLanguageDetector.needsTranslation(alias, shortTitleMode: true) && alias != subject.title {
                entries.append(AITranslationGlossaryEntry(source: alias, target: subject.title))
            }
        }
        var seenSources = Set(entries.map(\.source))
        for credit in characters.prefix(12) {
            let charName = credit.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !charName.isEmpty && seenSources.insert(charName).inserted {
                let roleNote = credit.relation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let target = roleNote.isEmpty ? charName : "\(charName)（\(roleNote)）"
                entries.append(AITranslationGlossaryEntry(source: charName, target: target))
            }
            if let actorName = credit.actors?.first?.name.trimmingCharacters(in: .whitespacesAndNewlines),
               !actorName.isEmpty,
               seenSources.insert(actorName).inserted {
                entries.append(AITranslationGlossaryEntry(source: actorName, target: actorName))
            }
        }
        return entries
    }

    static func forCredit(name: String, originalName: String?, works: [Subject]) -> [AITranslationGlossaryEntry] {
        var entries: [AITranslationGlossaryEntry] = []
        if let originalName, !originalName.isEmpty, originalName != name {
            entries.append(AITranslationGlossaryEntry(source: originalName, target: name))
        }
        for work in works.prefix(10) {
            if !work.originalTitle.isEmpty && work.originalTitle != work.title {
                entries.append(AITranslationGlossaryEntry(source: work.originalTitle, target: work.title))
            }
        }
        return entries
    }

    static func forStudio(_ facts: StudioProfileFacts) -> [AITranslationGlossaryEntry] {
        var entries: [AITranslationGlossaryEntry] = []
        if let sub = facts.subtitleName, !sub.isEmpty, sub != facts.displayName {
            entries.append(AITranslationGlossaryEntry(source: sub, target: facts.displayName))
        }
        return entries
    }
}
#endif
