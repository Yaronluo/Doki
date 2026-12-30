import Foundation

/// Single anime scene recognition hit returned by the trace.moe API.
public struct AITraceMoeMatch: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let anilistID: Int?
    public let titleNative: String?
    public let titleRomaji: String?
    public let titleEnglish: String?
    public let episode: String?
    public let fromSeconds: Double
    public let toSeconds: Double
    public let similarity: Double
    public let isAdult: Bool

    public init(
        id: String = UUID().uuidString,
        anilistID: Int? = nil,
        titleNative: String? = nil,
        titleRomaji: String? = nil,
        titleEnglish: String? = nil,
        episode: String? = nil,
        fromSeconds: Double,
        toSeconds: Double,
        similarity: Double,
        isAdult: Bool = false
    ) {
        self.id = id
        self.anilistID = anilistID
        self.titleNative = titleNative
        self.titleRomaji = titleRomaji
        self.titleEnglish = titleEnglish
        self.episode = episode
        self.fromSeconds = fromSeconds
        self.toSeconds = toSeconds
        self.similarity = similarity
        self.isAdult = isAdult
    }

    public var preferredTitle: String {
        for candidate in [titleNative, titleRomaji, titleEnglish] {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return "未知动画"
    }

    public var formattedTimestamp: String {
        let total = max(0, Int(fromSeconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public var similarityPercent: Int {
        max(0, min(100, Int((similarity * 100.0).rounded())))
    }
}

/// Pure Swift client for the public trace.moe anime screenshot recognition API.
/// Only sends the user's attached screenshot on explicit tool invocation (never automatically).
public struct AITraceMoeClient: Sendable {
    public enum TraceMoeError: Error, LocalizedError, Sendable {
        case emptyImage
        case invalidEndpoint
        case httpError(Int, String)
        case invalidResponse

        public var errorDescription: String? {
            switch self {
            case .emptyImage: return "未检测到可用于识番的图片数据。"
            case .invalidEndpoint: return "trace.moe 接口地址无效。"
            case .httpError(let code, let detail): return "trace.moe 识番接口返回 HTTP \(code)：\(detail)"
            case .invalidResponse: return "trace.moe 返回数据格式异常。"
            }
        }
    }

    private let endpointURL: URL
    private let transport: any AIHTTPTransport

    public init(
        endpointURL: URL = URL(string: "https://api.trace.moe/search?anilistInfo")!,
        transport: any AIHTTPTransport = URLSessionAIHTTPTransport()
    ) {
        self.endpointURL = endpointURL
        self.transport = transport
    }

    public func search(
        imageData: Data,
        mimeType: String = "image/jpeg",
        includeAdult: Bool = false
    ) async throws -> [AITraceMoeMatch] {
        guard !imageData.isEmpty else { throw TraceMoeError.emptyImage }
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 14
        request.setValue(mimeType.isEmpty ? "image/jpeg" : mimeType, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = imageData

        let response = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            let body = String(data: response.body.prefix(240), encoding: .utf8) ?? ""
            throw TraceMoeError.httpError(response.statusCode, body)
        }
        return try Self.parseResponse(response.body, includeAdult: includeAdult)
    }

    public static func parseResponse(_ data: Data, includeAdult: Bool = false) throws -> [AITraceMoeMatch] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["result"] as? [[String: Any]] else {
            throw TraceMoeError.invalidResponse
        }

        var parsed: [AITraceMoeMatch] = []
        for (idx, item) in results.enumerated() {
            let similarity = (item["similarity"] as? Double)
                ?? (item["similarity"] as? NSNumber)?.doubleValue
                ?? 0
            let fromSeconds = (item["from"] as? Double)
                ?? (item["from"] as? NSNumber)?.doubleValue
                ?? 0
            let toSeconds = (item["to"] as? Double)
                ?? (item["to"] as? NSNumber)?.doubleValue
                ?? fromSeconds

            let episode: String? = {
                if let s = item["episode"] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let i = item["episode"] as? Int {
                    return "\(i)"
                }
                if let d = item["episode"] as? Double {
                    return d.rounded() == d ? "\(Int(d))" : String(format: "%.1f", d)
                }
                if let n = item["episode"] as? NSNumber {
                    return n.stringValue
                }
                return nil
            }()

            var anilistID: Int?
            var titleNative: String?
            var titleRomaji: String?
            var titleEnglish: String?
            var isAdult = false

            if let anilist = item["anilist"] as? [String: Any] {
                anilistID = (anilist["id"] as? Int) ?? (anilist["id"] as? NSNumber)?.intValue
                isAdult = (anilist["isAdult"] as? Bool) ?? false
                if let title = anilist["title"] as? [String: Any] {
                    titleNative = title["native"] as? String
                    titleRomaji = title["romaji"] as? String
                    titleEnglish = title["english"] as? String
                }
            } else if let rawID = (item["anilist"] as? Int) ?? (item["anilist"] as? NSNumber)?.intValue {
                anilistID = rawID
            }

            if !includeAdult && isAdult {
                continue
            }

            if titleNative == nil, titleRomaji == nil, titleEnglish == nil,
               let filename = item["filename"] as? String, !filename.isEmpty {
                titleRomaji = filename
            }

            parsed.append(
                AITraceMoeMatch(
                    id: "tracemoe-\(anilistID ?? idx)-\(Int(fromSeconds.rounded()))-\(idx)",
                    anilistID: anilistID,
                    titleNative: titleNative,
                    titleRomaji: titleRomaji,
                    titleEnglish: titleEnglish,
                    episode: episode,
                    fromSeconds: fromSeconds,
                    toSeconds: toSeconds,
                    similarity: similarity,
                    isAdult: isAdult
                )
            )
        }

        return parsed.sorted { $0.similarity > $1.similarity }
    }
}
