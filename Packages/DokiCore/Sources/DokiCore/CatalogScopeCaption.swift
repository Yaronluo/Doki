import Foundation

/// Concise editorial inline caption for the 「番剧库 / 片库」 header line across
/// macOS and tvOS. Keeps zero extra vertical height while surfacing active
/// filter context and bounded Bangumi window size honestly.
public enum CatalogScopeCaption {
    public static func make(
        query: CatalogLibraryQuery,
        loadedCount: Int,
        reportedTotal: Int?
    ) -> String {
        let normalized = query.normalized
        var parts: [String] = []

        if let year = normalized.year {
            if let season = normalized.season {
                parts.append("\(year) \(shortSeason(season))")
            } else {
                parts.append("\(year) 年")
            }
        }
        if let form = normalized.form {
            parts.append(form.title)
        }
        if let tag = normalized.tag, !tag.isEmpty {
            parts.append(tag)
        }
        if let minRating = normalized.minimumRating, minRating > 0 {
            parts.append(String(format: "%.1f 分+", minRating))
        }
        if let minVotes = normalized.minimumVotes, minVotes > 0 {
            parts.append("\(minVotes) 评+")
        }

        if parts.isEmpty {
            parts.append("\(normalized.sort.title)排序")
        }

        if normalized.excludeFollowed {
            parts.append("仅看未追")
        }

        if let total = reportedTotal, total > 0 {
            if total >= CatalogLibraryPager.searchWindow && normalized.sort != .latest {
                parts.append("收录 1,000+ 部")
            } else {
                parts.append("收录 \(total) 部")
            }
        } else if loadedCount > 0 {
            parts.append("已载入 \(loadedCount) 部")
        }

        return parts.joined(separator: " · ")
    }

    private static func shortSeason(_ season: CatalogLibrarySeason) -> String {
        switch season {
        case .winter: "冬"
        case .spring: "春"
        case .summer: "夏"
        case .fall: "秋"
        }
    }
}
