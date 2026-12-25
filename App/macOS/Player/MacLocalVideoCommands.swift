#if os(macOS)
import AVFoundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DokiCore
import DokiAppCore

/// Imports local AVPlayer-native video files (MP4/MOV/M4V), parses `(title, episode)`
/// from the filename, registers a local `Subject` & `Episode`, and auto-loads real
/// Dandanplay danmaku matching when configured.
enum MacLocalVideoImporter {
    static var allowedVideoTypes: [UTType] {
        let m4v = UTType(filenameExtension: "m4v")
        return [.mpeg4Movie, .quickTimeMovie, .mpeg] + (m4v.map { [$0] } ?? [])
    }

    /// Parses anime filenames such as:
    /// `[Lilith-Raws] 葬送的芙莉莲 - 03 [Baha 1080p AVC].mp4` -> `("葬送的芙莉莲", 3)`
    /// `Frieren.S01E12.1080p.mp4` -> `("Frieren", 12)`
    static func parseFilename(_ filename: String) -> (title: String, episode: Int) {
        let base = (filename as NSString).deletingPathExtension
        var cleaned = base
            .replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\([^\)]*(1080p|720p|4K|HEVC|x264|x265|AAC|FLAC|Baha|WEB)[^\)]*\)"#, with: " ", options: [.regularExpression, .caseInsensitive])

        var episode = 1
        let epPatterns = [
            #"(?i)S\d+E(\d{1,3})"#,
            #"第\s*(\d{1,3})\s*[话集話]"#,
            #"(?i)\bEP?(\d{1,3})\b"#,
            #"\s-\s*(\d{1,3})(?:\s|$)"#,
            #"\s(\d{1,3})$"#
        ]
        for pattern in epPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
               match.numberOfRanges > 1,
               let numRange = Range(match.range(at: 1), in: cleaned),
               let parsed = Int(cleaned[numRange]),
               let fullRange = Range(match.range, in: cleaned) {
                episode = parsed
                cleaned.replaceSubrange(fullRange, with: " ")
                break
            }
        }

        cleaned = cleaned
            .replacingOccurrences(of: #"(?i)\b(1080p|720p|2160p|4K|BDRip|WebRip|HEVC|x264|x265|AVC|AAC|CHS|CHT)\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-")))

        let finalTitle = cleaned.isEmpty ? base : cleaned
        return (finalTitle, max(1, episode))
    }

    @MainActor
    static func openPanel(into model: AppModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = allowedVideoTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "选择本地视频（.mp4 / .mov / .m4v），将自动解析番名与第几话并匹配弹弹play 弹幕"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openLocalURL(url, into: model)
    }

    @MainActor
    static func openLocalURL(_ url: URL, into model: AppModel) {
        let (title, epNumber) = parseFilename(url.lastPathComponent)
        let subjectID = "local-\(title.lowercased())"
        let episodeID = "\(subjectID)-ep-\(epNumber)"

        let subject = Subject(
            id: subjectID,
            bgmSubjectId: 0,
            title: title,
            originalTitle: title,
            tagline: "本地文件",
            synopsis: "从本地磁盘打开：\(url.path)",
            year: Calendar.current.component(.year, from: .now),
            season: "本地",
            genres: ["本地视频"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#5B8DF9",
            rating: nil,
            totalEpisodes: max(1, epNumber),
            weekday: 0,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false
        )
        let episode = Episode(
            id: episodeID,
            bgmEpisodeId: 0,
            subjectID: subjectID,
            number: epNumber,
            sort: Double(epNumber),
            title: url.lastPathComponent,
            synopsis: "",
            durationSeconds: 0,
            airDate: nil,
            availability: .available
        )

        model.catalogSubjects[subjectID] = subject
        var existingEps = model.catalogEpisodes[subjectID] ?? []
        if !existingEps.contains(where: { $0.id == episodeID }) {
            existingEps.append(episode)
            model.catalogEpisodes[subjectID] = existingEps
        }
        model.rebuildEpisodeIndex()

        let route = PlaybackRoute(
            episodeID: episodeID,
            subjectID: subjectID,
            subjectTitle: title,
            episodeNumber: epNumber,
            episodeTitle: url.lastPathComponent,
            sourceID: "local-file",
            sourceDisplayName: "本地视频（.\(url.pathExtension.lowercased())）",
            startAtSeconds: 0,
            durationSeconds: 0,
            mediaURL: url
        )
        model.playerRoute = route

        Task { @MainActor in
            let asset = AVURLAsset(url: url)
            if let duration = try? await asset.load(.duration),
               duration.seconds.isFinite, duration.seconds > 0 {
                let updatedEp = Episode(
                    id: episodeID,
                    bgmEpisodeId: 0,
                    subjectID: subjectID,
                    number: epNumber,
                    sort: Double(epNumber),
                    title: url.lastPathComponent,
                    synopsis: "",
                    durationSeconds: duration.seconds,
                    airDate: nil,
                    availability: .available
                )
                if var list = model.catalogEpisodes[subjectID],
                   let idx = list.firstIndex(where: { $0.id == episodeID }) {
                    list[idx] = updatedEp
                    model.catalogEpisodes[subjectID] = list
                    model.rebuildEpisodeIndex()
                }
            }
            if model.danmakuConfigurationState.isConfigured && !model.usesFixtures {
                model.danmakuPreferences.enabled = true
                await model.searchRealDanmaku(episode, query: title, autoConfirm: true)
            } else {
                model.ensureFixtureDanmakuMapping(for: episode)
                model.danmakuPreferences.enabled = true
            }
        }
    }
}
#endif
