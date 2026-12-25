import Foundation

/// A manual source choice remembered for one Bangumi subject.
///
/// The important part is that it stores the position inside the site's channel,
/// not the site's episode number: sites may number from 0, use absolute series
/// numbers, restart each season at 1, or append OVAs. `playedAsSort` records
/// which Bangumi episode that position was played as, so the next episode can
/// be found as `episodeIndex + (targetSort - playedAsSort)`.
public struct ManualSourceMemory: Codable, Sendable, Equatable {
    public let anchor: OnlineSourceEpisode?
    public let ruleRevision: String?
    public let subjectID: String
    public let ruleID: String
    public let ruleHost: String
    public let ruleName: String
    public let subject: OnlineSourceSubject
    public let channelIndex: Int
    public let channelName: String?
    public let episodeIndex: Int
    public let playedAsSort: Double
    /// Signed episode number offset (`siteNumber - playedAsSort`) when the anchored
    /// site episode carries a regular numeric episode number. Enables resilient
    /// lookup across interleaved recaps/SPs (e.g. `14.5 总集篇`).
    public let episodeOffset: Double?
    public let coordinateSystem: EpisodeChannelCoordinateSystem?
    public let updatedAt: Date
    /// When the user explicitly chose this line. Optional for memories written
    /// before cross-device source handoff existed; those must not outrank a
    /// synced last-used binding merely because a local replay bumped updatedAt.
    public var choiceAt: Date?
    public var consecutiveFailures: Int
    public var unavailableUntil: Date?
    public var revision: Int

    public init(
        subjectID: String,
        ruleID: String,
        ruleHost: String,
        ruleName: String,
        subject: OnlineSourceSubject,
        channelIndex: Int,
        channelName: String?,
        episodeIndex: Int,
        playedAsSort: Double,
        updatedAt: Date = .now,
        choiceAt: Date? = nil,
        consecutiveFailures: Int = 0,
        unavailableUntil: Date? = nil,
        revision: Int = 1,
        anchor: OnlineSourceEpisode? = nil,
        ruleRevision: String? = nil,
        episodeOffset: Double? = nil,
        coordinateSystem: EpisodeChannelCoordinateSystem? = nil
    ) {
        self.anchor = anchor
        self.ruleRevision = ruleRevision
        self.subjectID = subjectID
        self.ruleID = ruleID
        self.ruleHost = ruleHost
        self.ruleName = ruleName
        self.subject = subject
        self.channelIndex = channelIndex
        self.channelName = channelName
        self.episodeIndex = episodeIndex
        self.playedAsSort = playedAsSort
        self.episodeOffset = episodeOffset
        self.coordinateSystem = coordinateSystem
        self.updatedAt = updatedAt
        self.choiceAt = choiceAt
        self.consecutiveFailures = consecutiveFailures
        self.unavailableUntil = unavailableUntil
        self.revision = revision
    }

    /// Build a memory from the flat episode list returned by a source.
    ///
    /// `episodes` must be the list in site order. The channel is located by the
    /// selected episode's channel name (and then by identity), so duplicate
    /// channel names still keep the same position as the manual picker showed.
    public static func make(
        subjectID: String,
        rule: OnlineSourceRule,
        subject: OnlineSourceSubject,
        episodes: [OnlineSourceEpisode],
        selected: OnlineSourceEpisode,
        playedAsSort: Double,
        now: Date = .now
    ) -> ManualSourceMemory? {
        let channels = ManualEpisodeLayout.channels(episodes)
        guard let channelIndex = channels.firstIndex(where: { channel in
            channel.episodes.contains { $0 == selected }
        }),
              let episodeIndex = channels[channelIndex].episodes.firstIndex(where: { $0.id == selected.id }),
              playedAsSort.isFinite, playedAsSort >= 0
        else { return nil }

        let inferredOffset: Double? = {
            guard SourceEpisodeMapper.isRegular(selected),
                  let siteNumber = selected.number,
                  siteNumber.isFinite,
                  abs(playedAsSort.rounded() - playedAsSort) < 0.0001,
                  abs(siteNumber.rounded() - siteNumber) < 0.0001 else { return nil }
            return siteNumber - playedAsSort
        }()
        let inferredSystem: EpisodeChannelCoordinateSystem? = {
            guard let offset = inferredOffset else { return nil }
            if abs(offset) < 0.001 {
                return playedAsSort > 1.001 ? .seriesContinuation : .standard
            }
            if offset < -0.001 { return .seasonRestarted }
            return nil
        }()

        return ManualSourceMemory(
            subjectID: subjectID,
            ruleID: rule.id,
            ruleHost: Self.host(of: rule),
            ruleName: rule.name,
            subject: subject,
            channelIndex: channelIndex,
            channelName: channels[channelIndex].name,
            episodeIndex: episodeIndex,
            playedAsSort: playedAsSort,
            updatedAt: now,
            choiceAt: now,
            anchor: selected,
            ruleRevision: rule.cacheIdentity,
            episodeOffset: inferredOffset,
            coordinateSystem: inferredSystem
        )
    }

    public static func host(of rule: OnlineSourceRule) -> String {
        URL(string: rule.arguments.searchConfig.searchUrl)?.host ?? ""
    }
}

public struct ManualEpisodeLayout: Sendable, Equatable {
    public let id: String
    public let name: String
    public let episodes: [OnlineSourceEpisode]

    /// Group episodes by channel while preserving the site order.
    public static func channels(_ episodes: [OnlineSourceEpisode]) -> [ManualEpisodeLayout] {
        var order: [String] = []
        var groups: [String: [OnlineSourceEpisode]] = [:]
        for episode in episodes {
            let name = episode.channelID ?? episode.channel
            if groups[name] == nil {
                order.append(name)
                groups[name] = []
            }
            groups[name, default: []].append(episode)
        }
        return order.map { ManualEpisodeLayout(id: $0, name: groups[$0]?.first?.channel ?? $0, episodes: groups[$0] ?? []) }
    }

    /// Number of positions between two Bangumi episodes inside one channel.
    ///
    /// Only the same numbering class is mapped (both regular, or the same
    /// fractional special type); a fractional difference is rejected. This is
    /// deliberately independent of the site's own episode numbers.
    public static func offsetIndex(from playedAsSort: Double, to targetSort: Double, baseIndex: Int) -> Int? {
        guard playedAsSort.isFinite, targetSort.isFinite, playedAsSort >= 0, targetSort >= 0 else { return nil }
        let playedFraction = playedAsSort - playedAsSort.rounded(.down)
        let targetFraction = targetSort - targetSort.rounded(.down)
        guard abs(playedFraction - targetFraction) < 0.0001 else { return nil }
        let delta = targetSort - playedAsSort
        guard abs(delta.rounded() - delta) < 0.0001 else { return nil }
        let index = baseIndex + Int(delta.rounded())
        return index >= 0 ? index : nil
    }
}

public struct ManualReplayMiss: Sendable, Equatable {
    public let reason: String
    /// A source-level failure (fetch/resolve) that should feed the cooldown.
    public let countsAsFailure: Bool
    /// The remembered channel no longer exists; the caller may delete the memory.
    public let invalidatesMemory: Bool
    /// Skip automatic replay for this many seconds without deleting the memory.
    public let cooldownSeconds: TimeInterval?

    public init(reason: String, countsAsFailure: Bool = false, invalidatesMemory: Bool = false, cooldownSeconds: TimeInterval? = nil) {
        self.reason = reason
        self.countsAsFailure = countsAsFailure
        self.invalidatesMemory = invalidatesMemory
        self.cooldownSeconds = cooldownSeconds
    }
}

public enum ManualReplayResult: Sendable {
    /// The remembered channel/episode was resolved; `memory` contains the
    /// updated position and failure counters to write back with CAS.
    case hit(OnlinePlaybackResult, ManualSourceMemory)
    /// No usable memory. `miss` is for diagnostics/UI, never a reason to stop playback.
    case miss(ManualReplayMiss)
}
