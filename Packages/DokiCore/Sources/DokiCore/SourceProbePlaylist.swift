import Foundation

/// Small HLS reader used only for sampling. AVPlayer owns playback and rendition selection.
public struct SourceProbePlaylist: Sendable {
    public struct Variant: Sendable {
        public let url: URL
        public let width: Int?
        public let height: Int?
        public let bitrate: Double?
        public let codecs: String?
    }
    public let variant: Variant?
    public let segment: URL?

    public static func parse(_ text: String, baseURL: URL) throws -> Self {
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") else {
            throw DirectServiceError("视频没有返回有效 HLS 清单。")
        }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var variants: [Variant] = []
        var attributes: String?
        var segment: URL?
        for line in lines {
            if line.hasPrefix("#EXT-X-STREAM-INF:") { attributes = line; continue }
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let url = URL(string: line, relativeTo: baseURL)?.absoluteURL,
                  ["http", "https"].contains(url.scheme), url.user == nil, url.password == nil else {
                throw DirectServiceError("HLS 子资源地址不受支持。")
            }
            if let raw = attributes {
                func value(_ key: String) -> String? {
                    guard let range = raw.range(of: "(?:[:,])" + key + "=(\\\"[^\\\"]*\\\"|[^,]*)", options: .regularExpression) else { return nil }
                    return raw[range].split(separator: "=", maxSplits: 1).last.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\\\"")) }
                }
                let size = value("RESOLUTION")?.split(separator: "x").compactMap { Int($0) } ?? []
                variants.append(.init(url: url, width: size.count == 2 ? size[0] : nil, height: size.count == 2 ? size[1] : nil,
                    bitrate: value("AVERAGE-BANDWIDTH").flatMap(Double.init) ?? value("BANDWIDTH").flatMap(Double.init), codecs: value("CODECS")))
                attributes = nil
            } else if segment == nil { segment = url }
        }
        return .init(variant: variants.max { ($0.height ?? 0, $0.bitrate ?? 0) < ($1.height ?? 0, $1.bitrate ?? 0) }, segment: segment)
    }
}
