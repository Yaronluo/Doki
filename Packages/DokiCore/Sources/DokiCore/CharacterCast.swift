import Foundation

/// One row from Bangumi `GET /v0/characters/{id}/persons`.
///
/// The endpoint returns one row per (person, subject): the same voice actor can
/// appear several times across TV/OVA/films, games and live-action adaptations.
/// The public response also carries the subject type, which is the only reliable
/// way to tell a voice role from a live-action actor.
public struct CatalogCharacterCast: Decodable, Sendable {
    public let id: Int
    public let name: String
    public let type: Int?
    public let images: CatalogCredit.Images?
    public let subjectID: Int?
    public let subjectName: String?
    public let subjectNameCN: String?
    public let subjectType: Int?
    /// The character's relation to the subject (主角/配角/客串), not the person's role.
    public let characterRole: String?

    private enum CodingKeys: String, CodingKey {
        case id, name, type, images
        case subjectID = "subject_id"
        case subjectName = "subject_name"
        case subjectNameCN = "subject_name_cn"
        case subjectType = "subject_type"
        case characterRole = "staff"
    }

    public init(
        id: Int,
        name: String,
        type: Int? = nil,
        images: CatalogCredit.Images? = nil,
        subjectID: Int? = nil,
        subjectName: String? = nil,
        subjectNameCN: String? = nil,
        subjectType: Int? = nil,
        characterRole: String? = nil
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.images = images
        self.subjectID = subjectID
        self.subjectName = subjectName
        self.subjectNameCN = subjectNameCN
        self.subjectType = subjectType
        self.characterRole = characterRole
    }

    public var credit: CatalogCredit {
        CatalogCredit(id: id, name: name, type: type, images: images)
    }
}

/// A character's cast aggregated across every subject, with media counts.
public struct CharacterCastEntry: Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let images: CatalogCredit.Images?
    public let animeCount: Int
    public let gameCount: Int
    public let liveActionCount: Int
    public let otherCount: Int
    public let subjectNames: [String]

    public init(
        id: Int,
        name: String,
        images: CatalogCredit.Images? = nil,
        animeCount: Int = 0,
        gameCount: Int = 0,
        liveActionCount: Int = 0,
        otherCount: Int = 0,
        subjectNames: [String] = []
    ) {
        self.id = id
        self.name = name
        self.images = images
        self.animeCount = animeCount
        self.gameCount = gameCount
        self.liveActionCount = liveActionCount
        self.otherCount = otherCount
        self.subjectNames = subjectNames
    }

    /// Fallback for callers that only have a person credit (e.g. an older Hub
    /// proxy response without subject metadata).
    public init(credit: CatalogCredit) {
        self.init(id: credit.id, name: credit.name, images: credit.images)
    }

    public var credit: CatalogCredit {
        CatalogCredit(id: id, name: name, images: images)
    }

    public var isVoiceActor: Bool {
        animeCount + gameCount + otherCount > 0
    }

    public var isLiveActionActor: Bool {
        liveActionCount > 0
    }

    /// Full subtitle used on macOS/tvOS and by accessibility. Counts are
    /// scoped to this character's appearances so they are not mistaken for
    /// the voice actor's entire career filmography.
    public var detail: String {
        var parts: [String] = []
        if animeCount > 0 { parts.append("动画 \(animeCount) 部") }
        if gameCount > 0 { parts.append("游戏 \(gameCount) 部") }
        if otherCount > 0 { parts.append("其他 \(otherCount) 部") }
        if liveActionCount > 0 { parts.append("真人版 \(liveActionCount) 部") }
        guard !parts.isEmpty else { return "" }
        return "本角色 " + parts.joined(separator: " · ")
    }

    /// Compact subtitle for the single-line iPhone rail.
    public var compactDetail: String {
        var parts: [String] = []
        if animeCount > 0 { parts.append("动画 \(animeCount)") }
        if gameCount > 0 { parts.append("游戏 \(gameCount)") }
        if otherCount > 0 { parts.append("其他 \(otherCount)") }
        if liveActionCount > 0 { parts.append("真人版 \(liveActionCount)") }
        guard !parts.isEmpty else { return "" }
        return "本角色 " + parts.joined(separator: " · ")
    }
}

public struct CharacterCastBreakdown: Sendable {
    public let voiceActors: [CharacterCastEntry]
    public let liveActionActors: [CharacterCastEntry]
    public let hasSubjectMetadata: Bool

    public init(
        voiceActors: [CharacterCastEntry] = [],
        liveActionActors: [CharacterCastEntry] = [],
        hasSubjectMetadata: Bool = false
    ) {
        self.voiceActors = voiceActors
        self.liveActionActors = liveActionActors
        self.hasSubjectMetadata = hasSubjectMetadata
    }
}

public enum CharacterCastGrouping {
    /// Separates voice roles from live-action actors, deduplicates the same
    /// person across works and sorts voice actors by how much of the character's
    /// anime they cover. Live-action-only rows are never put in `voiceActors`.
    public static func breakdown(from rows: [CatalogCharacterCast]) -> CharacterCastBreakdown {
        guard rows.contains(where: { $0.subjectType != nil }) else {
            return CharacterCastBreakdown()
        }

        var aggregates: [Int: Aggregate] = [:]
        for (index, row) in rows.enumerated() {
            var aggregate = aggregates[row.id] ?? Aggregate(row: row)
            aggregate.merge(row, fallbackSubjectKey: -(index + 1))
            aggregates[row.id] = aggregate
        }

        let entries = aggregates.values.map(\.entry)
        let voiceActors = entries
            .filter(\.isVoiceActor)
            .sorted {
                if $0.animeCount != $1.animeCount { return $0.animeCount > $1.animeCount }
                if $0.gameCount != $1.gameCount { return $0.gameCount > $1.gameCount }
                if $0.otherCount != $1.otherCount { return $0.otherCount > $1.otherCount }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        let liveActionActors = entries
            .filter(\.isLiveActionActor)
            .sorted {
                if $0.liveActionCount != $1.liveActionCount { return $0.liveActionCount > $1.liveActionCount }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        return CharacterCastBreakdown(
            voiceActors: voiceActors,
            liveActionActors: liveActionActors,
            hasSubjectMetadata: true
        )
    }

    private struct Aggregate {
        let id: Int
        let name: String
        var images: CatalogCredit.Images?
        var animeSubjects: Set<Int> = []
        var gameSubjects: Set<Int> = []
        var liveActionSubjects: Set<Int> = []
        var otherSubjects: Set<Int> = []
        var subjectNames: [String] = []

        init(row: CatalogCharacterCast) {
            id = row.id
            name = row.name
            images = row.images
        }

        mutating func merge(_ row: CatalogCharacterCast, fallbackSubjectKey: Int) {
            if !Self.hasUsableImage(images), Self.hasUsableImage(row.images) {
                images = row.images
            }
            let key = row.subjectID ?? fallbackSubjectKey
            switch row.subjectType {
            case 2:
                animeSubjects.insert(key)
            case 4:
                gameSubjects.insert(key)
            case 6:
                liveActionSubjects.insert(key)
            default:
                otherSubjects.insert(key)
            }
            let name = row.subjectNameCN?.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackName = row.subjectName?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let name, !name.isEmpty, !subjectNames.contains(name) {
                subjectNames.append(name)
            } else if let fallbackName, !fallbackName.isEmpty, !subjectNames.contains(fallbackName) {
                subjectNames.append(fallbackName)
            }
        }

        var entry: CharacterCastEntry {
            CharacterCastEntry(
                id: id,
                name: name,
                images: images,
                animeCount: animeSubjects.count,
                gameCount: gameSubjects.count,
                liveActionCount: liveActionSubjects.count,
                otherCount: otherSubjects.count,
                subjectNames: subjectNames
            )
        }

        private static func hasUsableImage(_ images: CatalogCredit.Images?) -> Bool {
            guard let images else { return false }
            return [images.large, images.medium, images.small].contains {
                CatalogSubject.approvedImage($0) != nil
            }
        }
    }
}
