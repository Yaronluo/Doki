import Foundation
import DokiCore

public enum HLSAdFilteringMode: String, Codable, CaseIterable, Sendable {
    case smart
    case all
    case off

    public var title: String {
        switch self {
        case .smart: "智能过滤"
        case .all: "强制全部"
        case .off: "关闭"
        }
    }
}

/// Lightweight MPEG-TS PTS extractor and HLS discontinuity ad-break filter,
/// matching the heuristic in `animeko` / `izuko` (`HlsManifestFilter`).
public enum HLSManifestFilter {
    public struct Result: Sendable, Equatable {
        public let playlist: String
        public let removedSegments: Int
        public let removedDuration: Double
    }

    private struct SegmentGroup {
        var lines: [String]
        var segmentURLs: [URL]
        var totalDuration: Double
    }

    public static let maxAdBreakDuration: Double = 65

    /// Synchronous structural + domain-mismatch filter (fast path when PTS
    /// probing isn't needed or during offline manifest processing).
    public static func filter(
        _ playlist: String,
        baseURL: URL,
        mode: HLSAdFilteringMode = .smart
    ) -> Result {
        guard mode != .off, isEligibleVOD(playlist) else {
            return Result(playlist: playlist, removedSegments: 0, removedDuration: 0)
        }
        let parsed = parse(playlist, baseURL: baseURL)
        guard parsed.groups.count >= 2 else {
            return Result(playlist: playlist, removedSegments: 0, removedDuration: 0)
        }
        let dominantHost = dominantFeatureHost(in: parsed.groups)
        var keptIndices: [Int] = []
        var removedSegments = 0
        var removedDuration = 0.0

        for (index, group) in parsed.groups.enumerated() {
            let groupHost = group.segmentURLs.first?.host?.lowercased()
            let hostDiffers = dominantHost != nil && groupHost != nil && groupHost != dominantHost
            let shortBreak = group.totalDuration > 0 && group.totalDuration <= maxAdBreakDuration
            let looksLikeAd = shortBreak && (mode == .all || hostDiffers || looksLikeAdURL(group.segmentURLs))
            if looksLikeAd {
                removedSegments += group.segmentURLs.count
                removedDuration += group.totalDuration
            } else {
                keptIndices.append(index)
            }
        }

        // Never drop everything if every group looked short.
        guard !keptIndices.isEmpty, removedSegments > 0 else {
            return Result(playlist: playlist, removedSegments: 0, removedDuration: 0)
        }
        return Result(
            playlist: rebuild(header: parsed.header, footer: parsed.footer, groups: parsed.groups, keptIndices: keptIndices),
            removedSegments: removedSegments,
            removedDuration: removedDuration
        )
    }

    /// Async PTS-aware discontinuity filter: probes the first few KB of
    /// segment groups across `#EXT-X-DISCONTINUITY` boundaries to identify
    /// independent-timeline ad breaks even when hosted on the same CDN.
    public static func filter(
        _ playlist: String,
        baseURL: URL,
        mode: HLSAdFilteringMode,
        probeSegment: @escaping @Sendable (URL) async -> Data?
    ) async -> Result {
        guard mode != .off, isEligibleVOD(playlist) else {
            return Result(playlist: playlist, removedSegments: 0, removedDuration: 0)
        }
        let parsed = parse(playlist, baseURL: baseURL)
        guard parsed.groups.count >= 2 else {
            return Result(playlist: playlist, removedSegments: 0, removedDuration: 0)
        }
        let dominantHost = dominantFeatureHost(in: parsed.groups)
        var structuralAdIndices = Set<Int>()
        for (index, group) in parsed.groups.enumerated() {
            let groupHost = group.segmentURLs.first?.host?.lowercased()
            let hostDiffers = dominantHost != nil && groupHost != nil && groupHost != dominantHost
            let shortBreak = group.totalDuration > 0 && group.totalDuration <= maxAdBreakDuration
            if shortBreak && (mode == .all || hostDiffers || looksLikeAdURL(group.segmentURLs)) {
                structuralAdIndices.insert(index)
            }
        }

        let candidateIndices = parsed.groups.indices.filter { index in
            guard !structuralAdIndices.contains(index) else { return false }
            let group = parsed.groups[index]
            return group.totalDuration > 0 && group.totalDuration <= maxAdBreakDuration && !group.segmentURLs.isEmpty
        }

        var groupStartPTS: [Int: Double] = [:]
        if mode == .smart, !candidateIndices.isEmpty, candidateIndices.count <= 24 {
            var indicesToProbe = Set<Int>()
            for idx in candidateIndices {
                indicesToProbe.insert(idx)
                if let prev = (0..<idx).last(where: { !structuralAdIndices.contains($0) && !parsed.groups[$0].segmentURLs.isEmpty }) {
                    indicesToProbe.insert(prev)
                }
                if let next = ((idx + 1)..<parsed.groups.count).first(where: { !structuralAdIndices.contains($0) && !parsed.groups[$0].segmentURLs.isEmpty }) {
                    indicesToProbe.insert(next)
                }
            }
            let sortedProbeIndices = indicesToProbe.sorted()
            await withTaskGroup(of: (Int, Double?).self) { group in
                var cursor = 0
                func enqueue() {
                    while cursor < sortedProbeIndices.count {
                        let idx = sortedProbeIndices[cursor]
                        cursor += 1
                        guard let url = parsed.groups[idx].segmentURLs.first else { continue }
                        group.addTask {
                            guard let data = await probeSegment(url) else { return (idx, nil) }
                            return (idx, extractFirstMPEGTSPTS(from: data))
                        }
                        return
                    }
                }
                for _ in 0..<min(4, sortedProbeIndices.count) { enqueue() }
                for await (idx, pts) in group {
                    if let pts { groupStartPTS[idx] = pts }
                    enqueue()
                }
            }
        }

        var keptIndices: [Int] = []
        var removedSegments = 0
        var removedDuration = 0.0
        var lastKeptEndPTS: Double?

        for (index, group) in parsed.groups.enumerated() {
            if structuralAdIndices.contains(index) {
                removedSegments += group.segmentURLs.count
                removedDuration += group.totalDuration
                continue
            }
            let shortBreak = group.totalDuration > 0 && group.totalDuration <= maxAdBreakDuration
            let pts = groupStartPTS[index]

            var ptsDiscontinuity = false
            if mode == .smart, shortBreak, let pts {
                if let expected = lastKeptEndPTS {
                    if pts < 5.0 && expected > 15.0 {
                        ptsDiscontinuity = true
                    } else if index < parsed.groups.count - 1, abs(pts - expected) > 3.0 {
                        // Only treat a mid-stream PTS jump as a spliced ad if the
                        // next kept group recovers closer to the expected timeline.
                        let nextIdx = ((index + 1)..<parsed.groups.count).first { !structuralAdIndices.contains($0) }
                        if let nextIdx, let nextPTS = groupStartPTS[nextIdx],
                           abs(nextPTS - expected) <= 5.0 || abs(nextPTS - expected) < abs(pts - expected) {
                            ptsDiscontinuity = true
                        }
                    }
                } else if index == 0,
                          let nextIdx = ((index + 1)..<parsed.groups.count).first(where: { !structuralAdIndices.contains($0) }),
                          let nextPTS = groupStartPTS[nextIdx],
                          pts < 5.0, nextPTS < 5.0 || abs(nextPTS - (pts + group.totalDuration)) > 3.0 {
                    // Pre-roll ad resets timeline for the actual episode.
                    ptsDiscontinuity = true
                }
            }

            if shortBreak && ptsDiscontinuity {
                removedSegments += group.segmentURLs.count
                removedDuration += group.totalDuration
                continue
            }
            keptIndices.append(index)
            if let pts {
                lastKeptEndPTS = pts + group.totalDuration
            } else if let prev = lastKeptEndPTS {
                lastKeptEndPTS = prev + group.totalDuration
            }
        }

        guard !keptIndices.isEmpty, removedSegments > 0 else {
            return Result(playlist: playlist, removedSegments: 0, removedDuration: 0)
        }
        return Result(
            playlist: rebuild(header: parsed.header, footer: parsed.footer, groups: parsed.groups, keptIndices: keptIndices),
            removedSegments: removedSegments,
            removedDuration: removedDuration
        )
    }

    /// Parses the first MPEG-TS PES PTS (90 kHz clock -> seconds), preferring video
    /// elementary stream PES packets (`0xE0...0xEF`) over audio (`0xC0...0xDF`) so
    /// audio lead-in offsets never skew discontinuity boundary comparison.
    public static func extractFirstMPEGTSPTS(from raw: Data) -> Double? {
        let data = MPEGTSPrefixStripper.stripOffset(in: raw).map { Data(raw.dropFirst($0)) } ?? raw
        let packetSize = 188
        guard data.count >= packetSize else { return nil }
        var startOffset = 0
        // Locate first TS sync byte 0x47 aligned to packet stride.
        while startOffset + packetSize < data.count {
            if data[startOffset] == 0x47,
               startOffset + packetSize >= data.count || data[startOffset + packetSize] == 0x47 {
                break
            }
            startOffset += 1
            if startOffset > packetSize { return nil }
        }
        var offset = startOffset
        var fallbackPTS: Double?
        while offset + packetSize <= data.count {
            if data[offset] != 0x47 {
                offset += 1
                continue
            }
            let pusi = (data[offset + 1] & 0x40) != 0
            let adaptationControl = (data[offset + 3] >> 4) & 0x03
            var payloadStart = offset + 4
            if adaptationControl == 2 || adaptationControl == 3 {
                guard payloadStart < offset + packetSize else { offset += packetSize; continue }
                let len = Int(data[payloadStart])
                payloadStart += 1 + len
            }
            if pusi, adaptationControl == 1 || adaptationControl == 3,
               payloadStart + 14 <= offset + packetSize,
               data[payloadStart] == 0x00, data[payloadStart + 1] == 0x00, data[payloadStart + 2] == 0x01 {
                let streamID = data[payloadStart + 3]
                let flags2 = data[payloadStart + 7]
                let ptsDtsFlags = (flags2 >> 6) & 0x03
                if ptsDtsFlags >= 2 {
                    let p = payloadStart + 9
                    guard p + 5 <= offset + packetSize else { offset += packetSize; continue }
                    let pts32_30 = UInt64((data[p] >> 1) & 0x07) << 30
                    let pts29_22 = UInt64(data[p + 1]) << 22
                    let pts21_15 = UInt64((data[p + 2] >> 1) & 0x7F) << 15
                    let pts14_7 = UInt64(data[p + 3]) << 7
                    let pts6_0 = UInt64((data[p + 4] >> 1) & 0x7F)
                    let pts = pts32_30 | pts29_22 | pts21_15 | pts14_7 | pts6_0
                    let seconds = Double(pts) / 90_000.0
                    let isVideoStream = (0xE0...0xEF).contains(streamID)
                    if isVideoStream {
                        return seconds
                    }
                    if fallbackPTS == nil {
                        fallbackPTS = seconds
                    }
                }
            }
            offset += packetSize
        }
        return fallbackPTS
    }

    // MARK: - Private parsing

    private static func isEligibleVOD(_ playlist: String) -> Bool {
        if playlist.contains("#EXT-X-STREAM-INF")
            || playlist.contains("#EXT-X-KEY")
            || playlist.contains("#EXT-X-SESSION-KEY")
            || playlist.contains("#EXT-X-BYTERANGE") {
            return false
        }
        return playlist.contains("#EXT-X-ENDLIST") || playlist.contains("#EXT-X-PLAYLIST-TYPE:VOD")
    }

    private static func parse(_ playlist: String, baseURL: URL) -> (header: [String], groups: [SegmentGroup], footer: [String]) {
        let rawLines = playlist.components(separatedBy: "\n").map {
            $0.hasSuffix("\r") ? String($0.dropLast()) : $0
        }
        var header: [String] = []
        var groups: [SegmentGroup] = []
        var footer: [String] = []

        var currentLines: [String] = []
        var currentURLs: [URL] = []
        var currentDuration = 0.0
        var pendingExtinf = 0.0
        var seenFirstSegmentOrExtinf = false
        var seenEndlist = false

        func flushGroup() {
            if !currentLines.isEmpty || !currentURLs.isEmpty {
                groups.append(SegmentGroup(lines: currentLines, segmentURLs: currentURLs, totalDuration: currentDuration))
                currentLines = []
                currentURLs = []
                currentDuration = 0
            }
        }

        for line in rawLines {
            if seenEndlist {
                footer.append(line)
                continue
            }
            if line == "#EXT-X-ENDLIST" {
                seenEndlist = true
                flushGroup()
                footer.append(line)
                continue
            }
            if line == "#EXT-X-DISCONTINUITY" {
                if seenFirstSegmentOrExtinf {
                    flushGroup()
                }
                continue
            }
            if line.hasPrefix("#EXTINF:") {
                seenFirstSegmentOrExtinf = true
                let rawDuration = line.dropFirst("#EXTINF:".count).split(separator: ",").first ?? ""
                pendingExtinf = Double(rawDuration.trimmingCharacters(in: .whitespaces)) ?? 0
                currentLines.append(line)
                continue
            }
            if !seenFirstSegmentOrExtinf {
                header.append(line)
                continue
            }
            currentLines.append(line)
            if !line.isEmpty, !line.hasPrefix("#") {
                if let url = URL(string: line.trimmingCharacters(in: .whitespaces), relativeTo: baseURL)?.absoluteURL {
                    currentURLs.append(url)
                }
                currentDuration += pendingExtinf
                pendingExtinf = 0
            }
        }
        flushGroup()
        return (header, groups, footer)
    }

    private static func rebuild(header: [String], footer: [String], groups: [SegmentGroup], keptIndices: [Int]) -> String {
        let leadingDropped = keptIndices.first ?? 0
        var lines: [String]
        if leadingDropped > 0 {
            lines = header.map { line in
                guard line.hasPrefix("#EXT-X-DISCONTINUITY-SEQUENCE:"),
                      let raw = Int(line.dropFirst("#EXT-X-DISCONTINUITY-SEQUENCE:".count).trimmingCharacters(in: .whitespaces)) else {
                    return line
                }
                return "#EXT-X-DISCONTINUITY-SEQUENCE:\(raw + leadingDropped)"
            }
        } else {
            lines = header
        }
        for (pos, idx) in keptIndices.enumerated() {
            if pos > 0 {
                // Every boundary between distinct parsed groups originally had an
                // `#EXT-X-DISCONTINUITY` tag (encoder/PTS/PMT/audio config reset).
                // Dropping it between adjacent kept groups causes AVPlayer's audio
                // decoder to lose sync and go silent mid-episode.
                lines.append("#EXT-X-DISCONTINUITY")
            }
            lines.append(contentsOf: groups[idx].lines)
        }
        lines.append(contentsOf: footer)
        return lines.joined(separator: "\n")
    }

    private static func dominantFeatureHost(in groups: [SegmentGroup]) -> String? {
        var durationsByHost: [String: Double] = [:]
        for group in groups {
            guard let host = group.segmentURLs.first?.host?.lowercased() else { continue }
            durationsByHost[host, default: 0] += group.totalDuration
        }
        return durationsByHost.max(by: { $0.value < $1.value })?.key
    }

    private static func looksLikeAdURL(_ urls: [URL]) -> Bool {
        urls.contains { url in
            let path = url.path.lowercased()
            return path.contains("/ad/") || path.contains("/ads/") || path.contains("guanggao")
        }
    }
}
