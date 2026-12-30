#if os(tvOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Shared glossary builder & resolved-text helper for tvOS metadata translation.
enum TVAITranslationHelper {
    @MainActor
    static func displayedText(
        ai: AICompanionModel,
        entityType: AITranslationEntityType,
        entityID: String,
        sourceText: String
    ) -> String {
        guard !sourceText.isEmpty,
              ai.isShowingTranslatedMetadata(entityType: entityType, entityID: entityID, sourceText: sourceText),
              let cached = ai.cachedTranslation(entityType: entityType, entityID: entityID, sourceText: sourceText) else {
            return sourceText
        }
        return cached
    }

    static func glossary(for subject: Subject, characters: [CatalogCredit] = []) -> [AITranslationGlossaryEntry] {
        var entries: [AITranslationGlossaryEntry] = []
        if !subject.originalTitle.isEmpty && subject.originalTitle != subject.title {
            entries.append(AITranslationGlossaryEntry(source: subject.originalTitle, target: subject.title))
        }
        if let aliases = subject.aliases {
            for alias in aliases.prefix(6)
            where AITranslationLanguageDetector.needsTranslation(alias, shortTitleMode: true) && alias != subject.title {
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

    static func glossary(forCreditName name: String, originalName: String?, works: [Subject]) -> [AITranslationGlossaryEntry] {
        var entries: [AITranslationGlossaryEntry] = []
        if let originalName, !originalName.isEmpty, originalName != name {
            entries.append(AITranslationGlossaryEntry(source: originalName, target: name))
        }
        for work in works.prefix(10) where !work.originalTitle.isEmpty && work.originalTitle != work.title {
            entries.append(AITranslationGlossaryEntry(source: work.originalTitle, target: work.title))
        }
        return entries
    }

    static func glossary(for studio: StudioProfileFacts) -> [AITranslationGlossaryEntry] {
        var entries: [AITranslationGlossaryEntry] = []
        if let sub = studio.subtitleName, !sub.isEmpty, sub != studio.displayName {
            entries.append(AITranslationGlossaryEntry(source: sub, target: studio.displayName))
        }
        return entries
    }
}

/// 10-foot focusable translation capsule for tvOS reading sheets (subject synopsis,
/// credit bio, studio bio). Invisible when source text is already Simplified Chinese.
struct TVAIMetadataTranslateButton: View {
    @Bindable var ai: AICompanionModel
    let entityType: AITranslationEntityType
    let entityID: String
    let sourceText: String
    let glossary: [AITranslationGlossaryEntry]
    var shortTitleMode: Bool = false
    var label: String = "AI 翻译为中文"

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
            HStack(spacing: 16) {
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
                    HStack(spacing: 10) {
                        if isTranslating {
                            ProgressView()
                        } else {
                            Image(systemName: isShowingTranslated ? "character.book.closed.fill" : "translate")
                        }
                        Text(buttonTitle)
                    }
                    .font(.system(size: 22, weight: .semibold))
                }
                .disabled(isTranslating)
                .accessibilityIdentifier("tv-ai-translate-\(entityType.rawValue)")

                if cachedText != nil && !isTranslating {
                    Button {
                        Task {
                            await ai.retranslateMetadata(
                                entityType: entityType,
                                entityID: entityID,
                                sourceText: sourceText,
                                glossary: glossary
                            )
                        }
                    } label: {
                        Label("重译", systemImage: "arrow.clockwise")
                            .font(.system(size: 20, weight: .medium))
                    }
                    .accessibilityIdentifier("tv-ai-retranslate-\(entityType.rawValue)")
                }

                if let errorText, !isTranslating {
                    Text(errorText)
                        .font(.system(size: 20))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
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
        if isTranslating { return "AI 翻译中…" }
        if cachedText != nil {
            return isShowingTranslated ? "已译 · 查看原文" : "显示中文译文"
        }
        return label
    }
}
#endif
