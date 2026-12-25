import Foundation

/// Detail-page presentation for the explicit Bangumi prequel/sequel chain.
///
/// The chain only contains entries Doki already follows through explicit
/// prequel/sequel relations. Titles and shared words never add entries here.
/// When Bangumi's title does not state a season, the menu label uses the
/// entry's position among the same media kind as a navigation aid; it does not
/// rewrite the subject's metadata season badge.
public struct SubjectSeriesPresentation: Sendable, Equatable {
    public enum MediaKind: Sendable, Equatable {
        case episodic
        case film
    }

    public struct MenuSection: Sendable, Equatable {
        public let title: String?
        public let items: [Subject]
        public let isExtraGroup: Bool

        public init(title: String?, items: [Subject], isExtraGroup: Bool) {
            self.title = title
            self.items = items
            self.isExtraGroup = isExtraGroup
        }
    }

    /// `nil` means this subject has no sibling or related series entries.
    /// The detail page must then render `sectionTitle` without a menu.
    public let menuTitle: String?
    /// Grouped sections rendered inside the native series switcher menu.
    public let menuSections: [MenuSection]
    /// Heading used when there is no menu; films read "正片", episodic works
    /// keep the existing "剧集" heading.
    public let sectionTitle: String
    public let isFilm: Bool

    public var showsMenu: Bool { menuTitle != nil }

    /// Whether Bangumi reports this subject as a film rather than an episodic work.
    public static func isFilm(_ subject: Subject) -> Bool {
        mediaKind(for: subject) == .film
    }

    /// Compact secondary label shown for spin-offs / OVAs / alternate versions inside the menu.
    public static func extraMenuSubtitle(for subject: Subject) -> String? {
        var parts: [String] = []
        if subject.year > 0 {
            parts.append("\(subject.year)")
        }
        let platform = subject.season.trimmingCharacters(in: .whitespacesAndNewlines)
        if !platform.isEmpty {
            parts.append(platform)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public init(subject: Subject, series: [Subject]) {
        self.init(subject: subject, seasonSeries: series, allSeries: series)
    }

    public init(subject: Subject, seasonSeries: [Subject], allSeries: [Subject]) {
        let kind = Self.mediaKind(for: subject)
        isFilm = kind == .film
        sectionTitle = kind == .film ? "正片" : "剧集"

        let orderedSeason = Self.ordered(seasonSeries)
        let orderedAll = Self.ordered(allSeries)
        let seasonIDs = Set(orderedSeason.map(\.id))
        let extraSeries = orderedAll.filter { !seasonIDs.contains($0.id) }

        guard orderedAll.count > 1 || orderedSeason.count > 1 else {
            menuTitle = nil
            menuSections = []
            return
        }

        if extraSeries.isEmpty {
            menuSections = [MenuSection(title: nil, items: orderedSeason, isExtraGroup: false)]
        } else if orderedSeason.count > 1 {
            let primaryTitle = orderedSeason.contains(where: \.isFilm) ? "正传与剧场版" : "正传"
            menuSections = [
                MenuSection(title: primaryTitle, items: orderedSeason, isExtraGroup: false),
                MenuSection(title: "衍生 · OVA · 其他", items: extraSeries, isExtraGroup: true)
            ]
        } else {
            let currentItems = orderedSeason.isEmpty ? [subject] : orderedSeason
            menuSections = [
                MenuSection(title: "当前作品", items: currentItems, isExtraGroup: false),
                MenuSection(title: "系列关联", items: extraSeries, isExtraGroup: true)
            ]
        }

        guard orderedSeason.count > 1 else {
            menuTitle = sectionTitle
            return
        }

        if let badge = subject.seasonBadge {
            menuTitle = badge
            return
        }

        let peers = orderedSeason.filter { Self.mediaKind(for: $0) == kind }
        let peersHaveDates = peers.allSatisfy {
            !($0.airDate ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if peers.count > 1, peersHaveDates,
           let index = peers.firstIndex(where: { $0.id == subject.id }) {
            menuTitle = kind == .film ? "第 \(index + 1) 部" : "第 \(index + 1) 季"
            return
        }

        switch kind {
        case .film:
            menuTitle = "剧场版"
        case .episodic:
            let platform = subject.season.trimmingCharacters(in: .whitespacesAndNewlines)
            menuTitle = Self.knownEpisodicPlatforms.contains(platform.uppercased()) ? platform : "系列"
        }
    }

    private static let knownEpisodicPlatforms: Set<String> = ["TV", "WEB", "OVA", "ONA"]

    public static func ordered(_ series: [Subject]) -> [Subject] {
        series.sorted {
            seriesSortKey(for: $0) < seriesSortKey(for: $1)
        }
    }

    private static func seriesSortKey(for subject: Subject) -> (String, Int) {
        let airDate = (subject.airDate ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (airDate.isEmpty ? "9999" : airDate, subject.bgmSubjectId)
    }

    private static func mediaKind(for subject: Subject) -> MediaKind {
        subject.isFilm ? .film : .episodic
    }
}
