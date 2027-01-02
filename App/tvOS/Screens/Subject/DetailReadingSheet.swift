import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

enum DetailReading: String, Identifiable {
    case synopsis, rating, episode
    var id: String { rawValue }
}

struct DetailReadingSheet: View {
    let subject: Subject
    let episode: Episode?
    let content: DetailReading
    var synopsisOverride: String? = nil
    var taglineOverride: String? = nil
    var episodeTitleOverride: String? = nil
    var episodeSynopsisOverride: String? = nil
    var airDateOverride: String? = nil
    var characters: [CatalogCredit] = []
    var ai: AICompanionModel? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var title: String {
        switch content {
        case .synopsis: subject.title
        case .rating: "评分与资料"
        case .episode: episode.map {
            let resolvedTitle = (episodeTitleOverride ?? $0.title).trimmingCharacters(in: .whitespacesAndNewlines)
            return resolvedTitle.isEmpty ? "第 \($0.sort.formatted()) 话" : "第 \($0.sort.formatted()) 话 · \(resolvedTitle)"
        } ?? "本集详情"
        }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    HStack(alignment: .top, spacing: 40) {
                        Text(title).font(.system(size: 40, weight: .semibold)).accessibilityIdentifier("detail-reading-title")
                        Spacer()
                        if content == .synopsis, let ai {
                            let rawSynopsis = rawBodyText
                            if !rawSynopsis.isEmpty {
                                TVAIMetadataTranslateButton(
                                    ai: ai,
                                    entityType: .subjectSynopsis,
                                    entityID: subject.id,
                                    sourceText: rawSynopsis,
                                    glossary: TVAITranslationHelper.glossary(for: subject, characters: characters),
                                    label: "AI 翻译简介"
                                )
                            }
                        }
                    }
                    if content == .rating { statistics.focusable() }
                    else {
                        if content == .synopsis,
                           let tagline = taglineOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !tagline.isEmpty {
                            DokiDetailTaglineView(
                                tagline: tagline,
                                accentColor: TVDesignTokens.accent(for: scheme),
                                font: .system(size: 26, weight: .medium),
                                lineLimit: nil,
                                barWidth: 3.5,
                                spacing: 14
                            )
                            .frame(maxWidth: 1100, alignment: .leading)
                            .focusable()
                        }
                        ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                            Text(paragraph).font(.system(size: 28))
                                .lineSpacing(12).frame(maxWidth: 1100, alignment: .leading)
                                .focusable()
                        }
                    }
                }.padding(64)
            }.background(DokiBackground())
        }.dokiReadingPresentation(text: paragraphs.joined(separator: "\n\n"), minimumHeight: content == .rating ? 740 : 340)
    }
    private var rawBodyText: String {
        if content == .episode {
            let override = episodeSynopsisOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return override.isEmpty ? (episode?.synopsis ?? "") : override
        }
        let override = synopsisOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !override.isEmpty { return override }
        return subject.synopsis
    }

    private var paragraphs: [String] {
        let baseText = rawBodyText
        let text: String = {
            if content == .synopsis, let ai, !baseText.isEmpty {
                return TVAITranslationHelper.displayedText(
                    ai: ai,
                    entityType: .subjectSynopsis,
                    entityID: subject.id,
                    sourceText: baseText
                )
            }
            return baseText
        }()
        guard !text.isEmpty else { return ["暂无本集简介"] }
        let characters = Array(text)
        // Keep each native reading focus target shorter than the TV viewport.
        return stride(from: 0, to: characters.count, by: 260).map {
            String(characters[$0..<min($0 + 260, characters.count)])
        }
    }
    private var statistics: some View {
        VStack(alignment: .leading, spacing: 30) {
            if let score = subject.rating {
                Label(String(format: "%.1f / 10", score), systemImage: "star.fill")
                    .font(.system(size: 52, weight: .semibold)).foregroundStyle(DokiTheme.accent)
            }
            if let stats = subject.statistics {
                HStack(spacing: 36) {
                    if let rank = stats.rank, rank > 0 { Text("排名 #\(rank)") }
                    if let count = stats.ratingCount { Text("\(count.formatted()) 人评分") }
                }.font(DokiType.body)
                if !stats.distribution.isEmpty {
                    HStack(alignment: .bottom, spacing: 22) {
                        ForEach(1...10, id: \.self) { score in
                            let largest = max(1, stats.distribution.values.max() ?? 1)
                            let count = stats.distribution[String(score)] ?? 0
                            VStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 4).fill(DokiTheme.accent)
                                    .frame(width: 40, height: max(3, 140 * CGFloat(count) / CGFloat(largest)))
                                Text(String(score)).font(DokiType.caption)
                            }.accessibilityLabel("\(score) 分，\(count) 人")
                        }
                    }.frame(height: 180, alignment: .bottom)
                }
                HStack(spacing: 36) {
                    if let count = stats.collected { Text("收藏 \(count.formatted())") }
                    if let count = stats.watching { Text("在看 \(count.formatted())") }
                    if let count = stats.wish { Text("想看 \(count.formatted())") }
                }.font(DokiType.body)
            }
            Text([airDateOverride ?? subject.airDate, subject.season].compactMap { $0 }.joined(separator: " · ")).font(DokiType.body)
        }
    }
}
