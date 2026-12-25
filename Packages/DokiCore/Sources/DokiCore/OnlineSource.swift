import Foundation
import CryptoKit
import SwiftSoup

public struct OnlineSourceRule: Codable, Identifiable, Sendable {
    public struct Arguments: Codable, Sendable {
        public let name: String
        public let tier: Int?
        public let channelTiers: [String: Int]?
        public let supportedPlatforms: [String]?
        public let requiresWebKit: Bool?
        public let networkHint: String?
        public let searchConfig: Search

        private enum CodingKeys: String, CodingKey {
            case name, tier, channelTiers, supportedPlatforms, requiresWebKit, networkHint, searchConfig
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.name = try c.decode(String.self, forKey: .name)
            if let intTier = try? c.decodeIfPresent(Int.self, forKey: .tier) {
                self.tier = intTier
            } else if let strTier = try? c.decodeIfPresent(String.self, forKey: .tier) {
                let normalized = strTier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let stripped = normalized.hasPrefix("t") ? String(normalized.dropFirst()) : normalized
                self.tier = Int(stripped)
            } else {
                self.tier = nil
            }
            self.channelTiers = try c.decodeIfPresent([String: Int].self, forKey: .channelTiers)
            self.supportedPlatforms = try c.decodeIfPresent([String].self, forKey: .supportedPlatforms)
            self.requiresWebKit = try c.decodeIfPresent(Bool.self, forKey: .requiresWebKit)
            self.networkHint = try c.decodeIfPresent(String.self, forKey: .networkHint)
            self.searchConfig = try c.decode(Search.self, forKey: .searchConfig)
        }

        public init(
            name: String,
            tier: Int? = nil,
            channelTiers: [String: Int]? = nil,
            supportedPlatforms: [String]? = nil,
            requiresWebKit: Bool? = nil,
            networkHint: String? = nil,
            searchConfig: Search
        ) {
            self.name = name
            self.tier = tier
            self.channelTiers = channelTiers
            self.supportedPlatforms = supportedPlatforms
            self.requiresWebKit = requiresWebKit
            self.networkHint = networkHint
            self.searchConfig = searchConfig
        }
    }
    public struct Search: Codable, Sendable {
        public struct Links: Codable, Sendable { public let selectLists: String?; public let selectNames: String?; public let selectLinks: String?; public let linkTemplate: String?; public let nameAttribute: String?; public let selectAliases: String? }
        public struct Channels: Codable, Sendable { public let selectChannelNames: String?; public let selectEpisodeLists: String?; public let selectEpisodesFromList: String?; public let selectEpisodeLinksFromList: String?; public let selectEpisodes: String?; public let selectEpisodeLinks: String?; public let matchEpisodeSortFromName: String? }
        public struct Video: Codable, Sendable {
            public struct Headers: Codable, Sendable { public let referer: String?; public let userAgent: String? }
            public let addHeadersToVideo: Headers?
            public let enableNestedUrl: Bool?
            public let matchNestedUrl: String?
            public let matchVideoUrl: String?
            public let cookies: String?
        }
        public struct ResolveVideo: Codable, Sendable {
            public let requestUrl: String?
            public let matchPageUrl: String?
            public let method: String?
            public let requestHeaders: String?
            public let requestBody: String?
            public let selectUrlJsonPath: String?
            public let selectUrlRegex: String?
            public let scriptTransform: String?
        }
        public let nativeResolver: String?
        public let searchUrl: String
        public let mirrorUrls: [String]?
        public let rawBaseUrl: String?
        public let userAgent: String?
        public let searchUseOnlyFirstWord: Bool?
        public let searchRemoveSpecial: Bool?
        public let requestInterval: Int?
        public let subjectFormatId: String
        public let channelFormatId: String
        public let selectorSubjectFormatA: Links?
        public let selectorSubjectFormatIndexed: Links?
        public let selectorSubjectFormatJsonPathIndexed: Links?
        public let selectorChannelFormatFlattened: Channels?
        public let selectorChannelFormatNoChannel: Channels?
        public let matchVideo: Video?
        public let resolveVideo: ResolveVideo?
        public let kazumiConfig: KazumiConfig?

        private enum CodingKeys: String, CodingKey {
            case nativeResolver, searchUrl, mirrorUrls, rawBaseUrl, userAgent
            case searchUseOnlyFirstWord, searchRemoveSpecial, requestInterval
            case subjectFormatId, channelFormatId
            case selectorSubjectFormatA, selectorSubjectFormatIndexed, selectorSubjectFormatJsonPathIndexed
            case selectorChannelFormatFlattened, selectorChannelFormatNoChannel
            case matchVideo, resolveVideo, kazumiConfig
        }

        public init(
            nativeResolver: String? = nil,
            searchUrl: String,
            mirrorUrls: [String]? = nil,
            rawBaseUrl: String? = nil,
            userAgent: String? = nil,
            searchUseOnlyFirstWord: Bool? = nil,
            searchRemoveSpecial: Bool? = nil,
            requestInterval: Int? = nil,
            subjectFormatId: String = "a",
            channelFormatId: String = "index-grouped",
            selectorSubjectFormatA: Links? = nil,
            selectorSubjectFormatIndexed: Links? = nil,
            selectorSubjectFormatJsonPathIndexed: Links? = nil,
            selectorChannelFormatFlattened: Channels? = nil,
            selectorChannelFormatNoChannel: Channels? = nil,
            matchVideo: Video? = nil,
            resolveVideo: ResolveVideo? = nil,
            kazumiConfig: KazumiConfig? = nil
        ) {
            self.nativeResolver = nativeResolver
            self.searchUrl = searchUrl
            self.mirrorUrls = mirrorUrls
            self.rawBaseUrl = rawBaseUrl
            self.userAgent = userAgent
            self.searchUseOnlyFirstWord = searchUseOnlyFirstWord
            self.searchRemoveSpecial = searchRemoveSpecial
            self.requestInterval = requestInterval
            self.subjectFormatId = subjectFormatId
            self.channelFormatId = channelFormatId
            self.selectorSubjectFormatA = selectorSubjectFormatA
            self.selectorSubjectFormatIndexed = selectorSubjectFormatIndexed
            self.selectorSubjectFormatJsonPathIndexed = selectorSubjectFormatJsonPathIndexed
            self.selectorChannelFormatFlattened = selectorChannelFormatFlattened
            self.selectorChannelFormatNoChannel = selectorChannelFormatNoChannel
            self.matchVideo = matchVideo
            self.resolveVideo = resolveVideo
            self.kazumiConfig = kazumiConfig
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.nativeResolver = try c.decodeIfPresent(String.self, forKey: .nativeResolver)
            self.searchUrl = try c.decode(String.self, forKey: .searchUrl)
            self.mirrorUrls = try c.decodeIfPresent([String].self, forKey: .mirrorUrls)
            self.rawBaseUrl = try c.decodeIfPresent(String.self, forKey: .rawBaseUrl)
            self.userAgent = try c.decodeIfPresent(String.self, forKey: .userAgent)
            self.searchUseOnlyFirstWord = try c.decodeIfPresent(Bool.self, forKey: .searchUseOnlyFirstWord)
            self.searchRemoveSpecial = try c.decodeIfPresent(Bool.self, forKey: .searchRemoveSpecial)
            self.requestInterval = try c.decodeIfPresent(Int.self, forKey: .requestInterval)
            self.subjectFormatId = try c.decodeIfPresent(String.self, forKey: .subjectFormatId) ?? "a"
            self.channelFormatId = try c.decodeIfPresent(String.self, forKey: .channelFormatId) ?? "index-grouped"
            self.selectorSubjectFormatA = try c.decodeIfPresent(Links.self, forKey: .selectorSubjectFormatA)
            self.selectorSubjectFormatIndexed = try c.decodeIfPresent(Links.self, forKey: .selectorSubjectFormatIndexed)
            self.selectorSubjectFormatJsonPathIndexed = try c.decodeIfPresent(Links.self, forKey: .selectorSubjectFormatJsonPathIndexed)
            self.selectorChannelFormatFlattened = try c.decodeIfPresent(Channels.self, forKey: .selectorChannelFormatFlattened)
            self.selectorChannelFormatNoChannel = try c.decodeIfPresent(Channels.self, forKey: .selectorChannelFormatNoChannel)
            self.matchVideo = try c.decodeIfPresent(Video.self, forKey: .matchVideo)
            self.resolveVideo = try c.decodeIfPresent(ResolveVideo.self, forKey: .resolveVideo)
            self.kazumiConfig = try c.decodeIfPresent(KazumiConfig.self, forKey: .kazumiConfig)
        }
    }
    public let stableID: String?
    public let provenance: SourceRuleProvenance?
    public let factoryId: String
    public let version: Int
    public let arguments: Arguments

    public init(
        stableID: String? = nil,
        provenance: SourceRuleProvenance? = nil,
        factoryId: String,
        version: Int,
        arguments: Arguments
    ) {
        self.stableID = stableID
        self.provenance = provenance
        self.factoryId = factoryId
        self.version = version
        self.arguments = arguments
    }

    private enum CodingKeys: String, CodingKey {
        case stableID, id, provenance, factoryId, version, arguments
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let explicitStable = try c.decodeIfPresent(String.self, forKey: .stableID)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackID = try c.decodeIfPresent(String.self, forKey: .id)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let explicitStable, !explicitStable.isEmpty {
            self.stableID = explicitStable
        } else if let fallbackID, !fallbackID.isEmpty {
            self.stableID = fallbackID
        } else {
            self.stableID = nil
        }
        self.provenance = try c.decodeIfPresent(SourceRuleProvenance.self, forKey: .provenance)
        self.factoryId = try c.decode(String.self, forKey: .factoryId)
        if let explicitVersion = try c.decodeIfPresent(Int.self, forKey: .version) {
            self.version = explicitVersion
        } else {
            self.version = (self.factoryId == "web-selector") ? 2 : 1
        }
        self.arguments = try c.decode(Arguments.self, forKey: .arguments)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(stableID, forKey: .stableID)
        try c.encodeIfPresent(provenance, forKey: .provenance)
        try c.encode(factoryId, forKey: .factoryId)
        try c.encode(version, forKey: .version)
        try c.encode(arguments, forKey: .arguments)
    }
    public var id: String { stableID ?? Self.identity(arguments.searchConfig.searchUrl.components(separatedBy: "/").prefix(3).joined(separator: "/") + "|" + arguments.name) }
    public var cacheIdentity: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return Self.identity("resource-v2|" + String(decoding: (try? encoder.encode(self)) ?? Data(), as: UTF8.self))
    }
    public var name: String { arguments.name }
    public var supported: Bool {
        if factoryId == "anime1-native", version == 1 { return arguments.searchConfig.searchUrl == "https://anime1.me/animelist.json" }
        if factoryId == "xifan-next-native", version == 1 { return arguments.searchConfig.searchUrl == "https://api.xifanacg.com" }
        if factoryId == "maccms-json-api", version == 1 {
            return ["http", "https"].contains(URL(string: arguments.searchConfig.searchUrl.replacingOccurrences(of: "{keyword}", with: "test").replacingOccurrences(of: "{page}", with: "1"))?.scheme)
        }
        if factoryId == "kazumi-xpath", version == 1 {
            return arguments.searchConfig.kazumiConfig?.isValid == true
        }
        return factoryId == "web-selector" && version == 2 && ["a", "indexed", "json-path-indexed"].contains(arguments.searchConfig.subjectFormatId) && ["index-grouped", "no-channel"].contains(arguments.searchConfig.channelFormatId) && ["http", "https"].contains(URL(string: arguments.searchConfig.searchUrl.replacingOccurrences(of: "{keyword}", with: "test").replacingOccurrences(of: "{page}", with: "1"))?.scheme)
    }

    public func isSupported(on platform: String) -> Bool {
        let normalized = platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "tvos", arguments.requiresWebKit == true {
            return false
        }
        if let platforms = arguments.supportedPlatforms, !platforms.isEmpty {
            return platforms.contains {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized
            }
        }
        return true
    }

    public var isProxyPreferred: Bool {
        arguments.networkHint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "proxy"
    }

    /// Whether resolving playable media for this rule may invoke the headless
    /// WebKit sniffer (explicit `requiresWebKit`, or a Kazumi rule that allows
    /// WebView fallback).
    public var mayUseWebKit: Bool {
        if arguments.requiresWebKit == true { return true }
        if factoryId == "kazumi-xpath", arguments.searchConfig.kazumiConfig?.useWebview != false {
            return true
        }
        return false
    }

    public static func identity(_ value: String) -> String { SHA256.hash(data: Data(value.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() }
}

public struct WebKitSniffedMedia: Sendable, Equatable {
    public let url: URL
    public let mediaType: String
    public let headers: [String: String]
    public let userAgent: String?

    public init(url: URL, mediaType: String, headers: [String: String] = [:], userAgent: String? = nil) {
        self.url = url
        self.mediaType = mediaType
        self.headers = headers
        self.userAgent = userAgent
    }
}

public protocol WebKitMediaResolving: Sendable {
    func resolve(pageURL: URL, timeoutSeconds: TimeInterval) async -> WebKitSniffedMedia?
}
public struct OnlineSourceSubject: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let sourceID: String
    /// Site-provided alternate names (`vod_sub` and similar). Optional so old
    /// persisted bindings still decode; identity still needs a real name match.
    public let aliases: [String]?

    public init(id: String, name: String, url: URL, sourceID: String, aliases: [String]? = nil) {
        self.id = id
        self.name = name
        self.url = url
        self.sourceID = sourceID
        self.aliases = aliases
    }
}
public struct OnlineSourceEpisode: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let number: Double?
    public let channelID: String?
    public let position: Int?
    public let numberingEvidence: String?
    public var contentKind: String {
        if title.range(of: #"(?i)Event|Making|Recording|Location|花絮|特典"#, options: .regularExpression) != nil { return "bonus" }
        if title.range(of: #"(?i)^(SP|OVA|OAD)|特别篇|特別篇|番外"#, options: .regularExpression) != nil { return "special" }
        if title.contains("全集") { return "collection" }
        if title.range(of: #"[上下]篇"#, options: .regularExpression) != nil { return "part" }
        if title.range(of: #"(?i)^\d{3,4}[pi]$"#, options: .regularExpression) != nil { return "qualityVariant" }
        return number == nil ? "unknown" : "numbered"
    }
    public let title: String
    public let channel: String
    public let url: URL

    public init(id: String, number: Double?, title: String, channel: String, url: URL, channelID: String? = nil, position: Int? = nil, numberingEvidence: String? = nil) {
        self.id = id
        self.number = number
        self.channelID = channelID
        self.numberingEvidence = numberingEvidence
        self.position = position
        self.title = title
        self.channel = channel
        self.url = url
    }
}
public struct DirectResolvedAsset: Sendable {
    public let mediaID: String
    public let url: URL
    public let resolvedAt: Date
    public let mediaType: String
    public let userAgent: String?
    /// Headers the player/proxy must send for playlists, segments and keys.
    public let headers: [String: String]
    public let probe: SourceMediaProbe?
    public let preloadedPlaylists: [URL: PreloadedHLSPlaylist]
    public var requiresProxy: Bool {
        probe?.disguisedTS == true
            || (mediaType == "mp4" && url.pathExtension.lowercased() != "mp4")
            || (mediaType == "m3u8" && url.pathExtension.lowercased() != "m3u8")
    }
    public init(mediaID: String, url: URL, resolvedAt: Date = .now, mediaType: String, userAgent: String? = nil, headers: [String: String] = [:], probe: SourceMediaProbe? = nil, preloadedPlaylists: [URL: PreloadedHLSPlaylist] = [:]) {
        self.probe = probe
        self.preloadedPlaylists = preloadedPlaylists
        self.mediaID = mediaID; self.url = url; self.resolvedAt = resolvedAt; self.mediaType = mediaType; self.userAgent = userAgent; self.headers = headers
    }
}
public actor OnlineSourceClient {
    let http: DirectHTTP
    private var nextRequests: [String: Date] = [:]
    private var nextPageRequests: [String: Date] = [:]
    private var sourceSessions: [String: [HTTPCookie]] = [:]
    var macCMSEpisodeCache: [String: [OnlineSourceEpisode]] = [:]
    private struct CachedSearch: Sendable {
        let date: Date
        let results: [OnlineSourceSubject]
        /// Empty results expire quickly: a transient site hiccup must not hide
        /// a page for the whole positive-cache window.
        let ttl: TimeInterval
    }
    private var searchCache: [String: CachedSearch] = [:]
    private var searchWrites: [String: UUID] = [:]
    private let webKitResolver: (any WebKitMediaResolving)?
    public init(http: DirectHTTP = DirectHTTP(), webKitResolver: (any WebKitMediaResolving)? = nil) {
        self.http = http
        self.webKitResolver = webKitResolver
    }
    func page(_ url: URL, rule: OnlineSourceRule, throttle: Bool) async throws -> String {
        let host = url.host ?? ""
        let now = Date()
        if throttle {
            let reserved = max(now, nextRequests[host] ?? now)
            nextRequests[host] = reserved.addingTimeInterval(Double(min(10000, max(1000, rule.arguments.searchConfig.requestInterval ?? 3000))) / 1000)
            if reserved > now { try await Task.sleep(for: .seconds(reserved.timeIntervalSince(now))) }
            try Task.checkCancellation()
        } else {
            // Search results, subject page, episode page and play page of one
            // rule are a single user action. Keep only a small politeness gap,
            // not the multi-second search interval.
            let reserved = max(now, nextPageRequests[host] ?? now)
            nextPageRequests[host] = reserved.addingTimeInterval(0.25)
            if reserved > now { try await Task.sleep(for: .seconds(reserved.timeIntervalSince(now))) }
            try Task.checkCancellation()
        }
        var request = URLRequest(url: url)
        request.setValue(rule.arguments.searchConfig.matchVideo?.addHeadersToVideo?.userAgent ?? rule.arguments.searchConfig.userAgent ?? "Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let origin = URLComponents(url: url, resolvingAgainstBaseURL: false).map { parts -> String in
            var origin = parts; origin.path = "/"; origin.query = nil; origin.fragment = nil; return origin.string ?? ""
        } ?? ""
        request.setValue(origin, forHTTPHeaderField: "Referer")
        var response = try await sourceSend(request, rule: rule, redirectLimit: 0)
        for _ in 0..<3 where (300..<400).contains(response.status) {
            guard let location = response.headers["location"], let next = URL(string: location, relativeTo: response.url)?.absoluteURL,
                  next.host == url.host, next.user == nil, next.password == nil,
                  next.scheme == "https" || url.scheme == "http" && next.scheme == "http" else { throw DirectServiceError("片源跳转到了其他站点，请更新规则后再试。") }
            request.url = next
            response = try await sourceSend(request, rule: rule, redirectLimit: 0)
        }
        let data = try response.checked()
        let html = String(decoding: data, as: UTF8.self)
        guard !html.contains("cf-chl-"), !html.contains("captcha_challenge"), !html.contains("安全验证") else { throw DirectServiceError("源站需要浏览器验证，电视暂不支持此源。") }
        return html
    }
    public func invalidateSearch(for rules: [OnlineSourceRule]) {
        let prefixes = rules.map { $0.cacheIdentity + "|" }
        searchCache = searchCache.filter { key, _ in !prefixes.contains(where: { key.hasPrefix($0) }) }
        searchWrites = searchWrites.filter { key, _ in !prefixes.contains(where: { key.hasPrefix($0) }) }
    }
    public func search(_ text: String, rule: OnlineSourceRule, forceRefresh: Bool = false) async throws -> [OnlineSourceSubject] {
        guard rule.supported else { throw DirectServiceError("该源的规则版本或类型暂不支持，已保留在订阅中。") }
        if rule.factoryId == "anime1-native" { return try await anime1Search(text, rule: rule) }
        if rule.factoryId == "xifan-next-native" { return try await xifanNextSearch(text, rule: rule) }
        if rule.factoryId == "maccms-json-api" { return try await macCMSJSONSearch(text, rule: rule) }
        if rule.factoryId == "kazumi-xpath" { return try await kazumiSearch(text, rule: rule) }
        let cacheKey = rule.cacheIdentity + "|search-names-v2|" + text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !forceRefresh, let cached = searchCache[cacheKey], Date().timeIntervalSince(cached.date) < cached.ttl {
            return cached.results
        }
        let writeToken = UUID()
        searchWrites[cacheKey] = writeToken
        defer { if searchWrites[cacheKey] == writeToken { searchWrites.removeValue(forKey: cacheKey) } }
        let config = rule.arguments.searchConfig
        var keyword = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        if config.searchUseOnlyFirstWord == true { keyword = keyword.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "" }
        if config.searchRemoveSpecial == true { keyword = keyword.replacingOccurrences(of: #"[^\p{L}\p{N}\s]"#, with: "", options: .regularExpression) }
        guard !keyword.isEmpty, let query = keyword.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: config.searchUrl.replacingOccurrences(of: "{keyword}", with: query).replacingOccurrences(of: "{page}", with: "1")) else { throw DirectServiceError("搜索关键词无效。") }
        let results: [OnlineSourceSubject]
        do {
            let body = try await page(url, rule: rule, throttle: true)
            results = try Self.parseSubjects(body, url: url, rule: rule)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard Self.shouldRetryWithMirror(error),
                  let mirrors = config.mirrorUrls, !mirrors.isEmpty else {
                throw error
            }
            var fallbackResults: [OnlineSourceSubject]?
            var lastError: any Error = error
            for mirror in mirrors {
                guard let mirrorURL = Self.mirrorSearchURL(from: url, mirror: mirror) else { continue }
                do {
                    let body = try await page(mirrorURL, rule: rule, throttle: false)
                    fallbackResults = try Self.parseSubjects(body, url: mirrorURL, rule: rule)
                    break
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastError = error
                }
            }
            guard let fallbackResults else { throw lastError }
            results = fallbackResults
        }
        if searchCache.count >= 60,
           let oldest = searchCache.min(by: { $0.value.date < $1.value.date })?.key {
            searchCache.removeValue(forKey: oldest)
        }
        try Task.checkCancellation()
        if searchWrites[cacheKey] == writeToken {
            searchCache[cacheKey] = CachedSearch(date: .now, results: results, ttl: results.isEmpty ? 60 : 900)
        }
        return results
    }
    public static func parseSubjects(_ html: String, url: URL, rule: OnlineSourceRule) throws -> [OnlineSourceSubject] {
        let config = rule.arguments.searchConfig
        if config.subjectFormatId == "json-path-indexed" { return try parseJSONSubjects(html, url: url, rule: rule) }
        let doc = try SwiftSoup.parse(html, url.absoluteString)
        let indexed = config.subjectFormatId == "indexed"
        let selector = indexed ? config.selectorSubjectFormatIndexed?.selectLinks : config.selectorSubjectFormatA?.selectLists
        guard let selector, !selector.isEmpty else { throw DirectServiceError("搜索选择器缺失。") }
        let links = try doc.select(selector).array()
        let names = indexed ? try doc.select(config.selectorSubjectFormatIndexed?.selectNames ?? selector).array() : links
        var result: [OnlineSourceSubject] = [], seen = Set<String>()
        for (index, link) in links.prefix(40).enumerated() {
            let href = try link.attr("href")
            guard !href.isEmpty, let target = URL(string: href, relativeTo: url)?.absoluteURL, ["http", "https"].contains(target.scheme), target.host == url.host else { continue }
            let nameElement = names.indices.contains(index) ? names[index] : link
            let nameAttribute = (indexed ? config.selectorSubjectFormatIndexed : config.selectorSubjectFormatA)?.nameAttribute
            let name = try nameAttribute?.isEmpty == false ? nameElement.attr(nameAttribute!) : nameElement.text()
            guard !name.isEmpty, seen.insert(target.absoluteString).inserted else { continue }
            result.append(.init(id: OnlineSourceRule.identity(target.absoluteString), name: name, url: target, sourceID: rule.id))
        }
        return result
    }
    public func episodes(_ subject: OnlineSourceSubject, rule: OnlineSourceRule) async throws -> [OnlineSourceEpisode] {
        guard subject.sourceID == rule.id, rule.supported else { throw DirectServiceError("片源身份不一致。") }
        if rule.factoryId == "anime1-native" { return try await anime1Episodes(subject, rule: rule) }
        if rule.factoryId == "xifan-next-native" { return try await xifanNextEpisodes(subject, rule: rule) }
        if rule.factoryId == "maccms-json-api" { return try await macCMSJSONEpisodes(subject, rule: rule) }
        if rule.factoryId == "kazumi-xpath" { return try await kazumiEpisodes(subject, rule: rule) }
        let result = try Self.parseEpisodes(await page(subject.url, rule: rule, throttle: false), url: subject.url, rule: rule)
        return result
    }
    public static func parseEpisodes(_ html: String, url: URL, rule: OnlineSourceRule) throws -> [OnlineSourceEpisode] {
        let doc = try SwiftSoup.parse(html, url.absoluteString), config = rule.arguments.searchConfig
        let single = config.channelFormatId == "no-channel"
        let channel = single ? config.selectorChannelFormatNoChannel : config.selectorChannelFormatFlattened
        let lists = single ? [doc as Element] : try doc.select(channel?.selectEpisodeLists ?? ".invalid-selector").array()
        let labelSelector = channel?.selectChannelNames
        let labels = try doc.select(labelSelector?.isEmpty == false ? labelSelector! : ".invalid-selector").array()
        let pattern = channel?.matchEpisodeSortFromName ?? #"第\s*(?<ep>[0-9.]+)\s*[话集]"#
        let regex = try NSRegularExpression(pattern: pattern)
        var result: [OnlineSourceEpisode] = [], seen = Set<String>()
        for (index, list) in lists.prefix(12).enumerated() {
            let links = try list.select((single ? channel?.selectEpisodes : channel?.selectEpisodesFromList) ?? "a").array()
            let label: String
            if labels.indices.contains(index) {
                let text = try labels[index].text().trimmingCharacters(in: .whitespacesAndNewlines)
                let alt = try labels[index].attr("alt").trimmingCharacters(in: .whitespacesAndNewlines)
                let titleAttr = try labels[index].attr("title").trimmingCharacters(in: .whitespacesAndNewlines)
                let picked = !text.isEmpty ? text : (!alt.isEmpty ? alt : titleAttr)
                label = picked.isEmpty ? "线路 \(index + 1)" : picked
            } else {
                label = "线路 \(index + 1)"
            }
            let linkSelector = single ? channel?.selectEpisodeLinks : channel?.selectEpisodeLinksFromList
            let anchors = try (linkSelector?.isEmpty == false ? list.select(linkSelector!).array() : links)
            for (linkIndex, link) in links.prefix(1000).enumerated() {
                let title = try link.text()
                let anchor = anchors.indices.contains(linkIndex) ? anchors[linkIndex] : link
                var href = try anchor.attr("href")
                if href.isEmpty { href = try link.parent()?.attr("href") ?? "" }
                guard !href.isEmpty, let target = URL(string: href, relativeTo: url)?.absoluteURL,
                      ["http", "https"].contains(target.scheme), target.host == url.host,
                      target.user == nil, target.password == nil else { continue }
                let channelID = OnlineSourceRule.identity(rule.id + "|" + url.absoluteString + "|line:" + String(index))
                let identity = OnlineSourceRule.identity(channelID + "|" + target.absoluteString)
                guard seen.insert(identity).inserted else { continue }
                let number = recognizedNumber(title, regex: regex)
                result.append(.init(id: identity, number: number, title: title, channel: label, url: target,
                                    channelID: channelID, position: linkIndex, numberingEvidence: number == nil ? nil : "rule-title-pattern-or-explicit-chinese"))
            }
        }
        return result
    }
    /// Number recognition is independent of resource extraction. Quality labels
    /// and bonus filenames must never become episode ordinals, while valid
    /// episode markers accompanied by quality tags (e.g. "第01话 1080P") still parse.
    static func recognizedNumber(_ title: String, regex: NSRegularExpression) -> Double? {
        if title.range(of: #"(?i)Event|Making|Recording|Location|花絮|特典|全集|[上下]篇|预告|預告|抢先|搶先|先导|先導"#, options: .regularExpression) != nil { return nil }
        let cleaned = title.replacingOccurrences(
            of: #"(?i)(?:\[|\(|【)?\s*\d{3,4}\s*[pPiI]\s*(?:\]|\)|】)?"#,
            with: " ",
            options: .regularExpression
        )
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        // Explicit SxxEyy pattern (e.g. "S02E01" or "S2E13") extracts the episode number cleanly
        // before falling back to generic rule regexes that might grab the season digit.
        if let sxeRegex = try? NSRegularExpression(pattern: #"(?i)(?:^|[\s\[（(【\-_.])S\s*0*[0-9]{1,2}\s*E\s*0*([0-9]+(?:\.[0-9]+)?)(?:$|[\s\]）)】\-_.])"#),
           let match = sxeRegex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
           match.numberOfRanges > 1,
           let range = Range(match.range(at: 1), in: cleaned),
           let number = Double(cleaned[range]), number.isFinite, number >= 0 {
            return number
        }
        if let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
           let range = Range(match.range(withName: "ep"), in: cleaned),
           let number = Double(cleaned[range]), number.isFinite, number >= 0 { return number }
        if let match = cleaned.range(of: #"^第[零〇一二三四五六七八九十百两]+[话話集](?:$|[\s\[（(【])"#, options: .regularExpression) {
            let token = String(cleaned[match]).replacingOccurrences(of: #"[\s\[（(【]$"#, with: "", options: .regularExpression)
            let text = String(token.dropFirst().dropLast())
            let digits: [Character: Int] = ["零":0,"〇":0,"一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9]
            var total = 0, digit = 0
            for c in text {
                if c == "十" || c == "百" { total += max(1, digit) * (c == "十" ? 10 : 100); digit = 0 }
                else if let n = digits[c] { digit = n }
            }
            return Double(total + digit)
        }
        // Safe explicit fallbacks for rules whose strict `^...$` regex missed
        // trailing labels/subtitles or `EP01` style prefixes.
        let fallbackPatterns = [
            #"第\s*([0-9]+(?:\.[0-9]+)?)\s*[话話集]"#,
            #"(?i)(?:^|[\s\[（(【\-_.])(?:EP|E)\s*0*([0-9]+(?:\.[0-9]+)?)(?:$|[\s\]）)】\-_.])"#,
            #"^0*([0-9]+(?:\.[0-9]+)?)\s*[话話集](?:$|[\s\[（(【完])"#,
            #"^0*([0-9]+(?:\.[0-9]+)?)(?:\s*[\[(（【]?\s*(?:HD|BD|UHD|4K|超清|高清|标清|中字|简中|繁中|双语|生肉|熟肉|修正|无修|内嵌|外挂|完结|全|END|FIN)\s*[\])）】]?)+$"#,
        ]
        for pattern in fallbackPatterns {
            guard let fallbackRegex = try? NSRegularExpression(pattern: pattern),
                  let match = fallbackRegex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
                  match.numberOfRanges > 1,
                  let range = Range(match.range(at: 1), in: cleaned),
                  let number = Double(cleaned[range]), number.isFinite, number >= 0 else { continue }
            return number
        }
        return nil
    }

    private static func mediaHeaders(_ rule: OnlineSourceRule) -> [String: String] {
        let config = rule.arguments.searchConfig
        var headers: [String: String] = [:]
        if let userAgent = config.matchVideo?.addHeadersToVideo?.userAgent ?? config.userAgent {
            headers["User-Agent"] = userAgent
        }
        if let referer = config.matchVideo?.addHeadersToVideo?.referer, !referer.isEmpty {
            headers["Referer"] = referer
        }
        headers["Sec-Fetch-Dest"] = "video"
        headers["Sec-Fetch-Mode"] = "no-cors"
        headers["Sec-Fetch-Site"] = "cross-site"
        // Source cookies stay on the source origin (page requests). The media
        // host is often a different CDN; only UA/Referer cross that boundary.
        return headers
    }

    public func resolve(_ episode: OnlineSourceEpisode, rule: OnlineSourceRule) async throws -> DirectResolvedAsset {
        guard rule.supported else { throw DirectServiceError("源暂未支持。") }
        if rule.factoryId == "anime1-native" { return try await anime1Resolve(episode, rule: rule) }
        if rule.factoryId == "xifan-next-native" { return try await xifanNextResolve(episode, rule: rule) }
        var current = episode.url
        var target: URL?
        var sniffedMedia: WebKitSniffedMedia?
        if rule.factoryId == "maccms-json-api" {
            target = episode.url
        } else if rule.arguments.requiresWebKit == true {
            guard let webKitResolver else {
                throw DirectServiceError("此片源需要浏览器引擎（仅支持 iPhone / Mac）。")
            }
            guard let sniffed = await webKitResolver.resolve(pageURL: episode.url, timeoutSeconds: 10) else {
                throw DirectServiceError("浏览器未能捕获到可播放的视频地址。")
            }
            sniffedMedia = sniffed
            target = sniffed.url
        } else if rule.arguments.searchConfig.nativeResolver == "aki-player-api" { target = try await akiMediaURL(episode, rule: rule) }
        else if rule.arguments.searchConfig.nativeResolver == "animoe-bg-native" { target = try await animoeBGMediaURL(episode, rule: rule) }
        else if rule.arguments.searchConfig.nativeResolver == "dm84-player-api" { target = try await dm84MediaURL(episode, rule: rule) }
        else if rule.arguments.searchConfig.nativeResolver == "mifun-player-api" { target = try await mifunMediaURL(episode, rule: rule) }
        else if rule.arguments.searchConfig.nativeResolver == "7sefun-player-api" { target = try await sefunMediaURL(episode, rule: rule) }
        else if rule.arguments.searchConfig.nativeResolver == "cyfz-player-api" { target = try await cyfzMediaURL(episode, rule: rule) }
        else if rule.arguments.searchConfig.nativeResolver == "moonci-player-api" { target = try await moonciMediaURL(episode, rule: rule) }
        else if rule.arguments.searchConfig.nativeResolver == "lm6-player-api" { target = try await lm6MediaURL(episode, rule: rule) }
        else if rule.arguments.searchConfig.nativeResolver == "mgnacg-player-api" { target = try await mgnacgMediaURL(episode, rule: rule) }
        else {
            do { target = try await resolveAPI(episode.url, rule: rule) }
            catch is CancellationError { throw CancellationError() } catch { }
        }
        try Task.checkCancellation()
        var visited = Set<URL>()
        for _ in 0..<3 where target == nil {
            guard visited.insert(current).inserted else { break }
            let html = try await page(current, rule: rule, throttle: false)
            if let media = try? Self.extractMedia(html, baseURL: current, rule: rule) { target = media; break }
            let doc = try SwiftSoup.parse(html)
            guard let frame = try doc.select("iframe[src]").first(), let nested = URL(string: try frame.attr("src"), relativeTo: current)?.absoluteURL,
                  ["http", "https"].contains(nested.scheme), nested.user == nil, nested.password == nil,
                  nested.host == episode.url.host || Self.allowedNested(nested, rule: rule) else { break }
            current = nested
        }
        if target == nil,
           rule.factoryId == "kazumi-xpath",
           rule.arguments.searchConfig.kazumiConfig?.useWebview != false,
           let webKitResolver,
           let sniffed = await webKitResolver.resolve(pageURL: episode.url, timeoutSeconds: 10) {
            sniffedMedia = sniffed
            target = sniffed.url
        }
        guard var target, let targetHost = target.host, targetHost.contains("."), !targetHost.hasSuffix(".local"), target.user == nil, target.password == nil, ["http", "https"].contains(target.scheme), target.port == nil || (1...65535).contains(target.port!) else { throw DirectServiceError("此线路需要浏览器或额外解析，暂不支持电视直播放。") }
        var assetHeaders = Self.mediaHeaders(rule)
        if let sniffedHeaders = sniffedMedia?.headers {
            for (key, value) in sniffedHeaders where !value.isEmpty {
                assetHeaders[key] = value
            }
        }
        var preloadedPlaylists: [URL: PreloadedHLSPlaylist] = [:]
        // Every media URL passes through the same public-network transport before AVKit.
        var mediaType = (sniffedMedia?.mediaType.isEmpty == false ? sniffedMedia?.mediaType : nil) ?? target.pathExtension.lowercased()
        if mediaType == "m3u8" {
            let (response, resolvedHeaders) = try await mediaProbeWithHeaderFallback(target, method: "GET", headers: assetHeaders)
            assetHeaders = resolvedHeaders
            let raw = try response.checked(isSourceMediaResponse: true)
            let manifestText = try HLSManifestDecoder.text(raw)
            guard manifestText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") else { throw DirectServiceError("视频地址没有返回有效 HLS 清单。") }
            let entry = PreloadedHLSPlaylist(url: target, finalURL: response.url, text: manifestText, fetchedAt: .now)
            preloadedPlaylists[target] = entry
            if response.url != target { preloadedPlaylists[response.url] = entry }
            target = response.url
        } else if mediaType != "mp4" {
            // Unknown extension: check HEAD first, falling back to a bounded
            // prefix GET when the CDN answers octet-stream, empty type, or fails HEAD.
            var needsPrefixCheck = false
            do {
                let (response, resolvedHeaders) = try await mediaProbeWithHeaderFallback(target, method: "HEAD", headers: assetHeaders)
                assetHeaders = resolvedHeaders
                if (200..<300).contains(response.status) {
                    let type = response.headers["content-type"]?.lowercased() ?? ""
                    if type.contains("mpegurl") {
                        let (manifest, manifestHeaders) = try await mediaProbeWithHeaderFallback(response.url, method: "GET", headers: assetHeaders)
                        assetHeaders = manifestHeaders
                        let manifestText = try HLSManifestDecoder.text(manifest.checked(isSourceMediaResponse: true))
                        guard manifestText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") else { throw DirectServiceError("视频地址没有返回有效 HLS 清单。") }
                        let entry = PreloadedHLSPlaylist(url: response.url, finalURL: manifest.url, text: manifestText, fetchedAt: .now)
                        preloadedPlaylists[response.url] = entry
                        if manifest.url != response.url { preloadedPlaylists[manifest.url] = entry }
                        target = manifest.url; mediaType = "m3u8"
                    } else if type.hasPrefix("video/mp4") {
                        target = response.url; mediaType = "mp4"
                    } else if type.contains("octet-stream") || type.isEmpty {
                        target = response.url
                        needsPrefixCheck = true
                    } else {
                        throw DirectServiceError("该地址尚未确认为原生视频。")
                    }
                } else {
                    needsPrefixCheck = true
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as DirectServiceError where error.message == "该地址尚未确认为原生视频。" {
                throw error
            } catch {
                needsPrefixCheck = true
            }
            if needsPrefixCheck {
                let (prefixResp, resolvedHeaders) = try await mediaProbeWithHeaderFallback(target, method: "GET", headers: assetHeaders, prefix: true)
                assetHeaders = resolvedHeaders
                let prefixData = try prefixResp.checked(isSourceMediaResponse: true)
                let prefixText = String(decoding: prefixData.prefix(256), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if MPEGTSPrefixStripper.isMP4Prefix(prefixData) {
                    target = prefixResp.url; mediaType = "mp4"
                } else if prefixText.hasPrefix("#EXTM3U") {
                    let (manifest, manifestHeaders) = try await mediaProbeWithHeaderFallback(prefixResp.url, method: "GET", headers: assetHeaders)
                    assetHeaders = manifestHeaders
                    let manifestText = try HLSManifestDecoder.text(manifest.checked(isSourceMediaResponse: true))
                    guard manifestText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") else { throw DirectServiceError("视频地址没有返回有效 HLS 清单。") }
                    let entry = PreloadedHLSPlaylist(url: prefixResp.url, finalURL: manifest.url, text: manifestText, fetchedAt: .now)
                    preloadedPlaylists[prefixResp.url] = entry
                    if manifest.url != prefixResp.url { preloadedPlaylists[manifest.url] = entry }
                    target = manifest.url; mediaType = "m3u8"
                } else {
                    throw DirectServiceError("该地址尚未确认为原生视频。")
                }
            }
        }
        return DirectResolvedAsset(mediaID: episode.id, url: target, resolvedAt: .now, mediaType: mediaType,
                                   userAgent: assetHeaders["User-Agent"], headers: assetHeaders, probe: nil,
                                   preloadedPlaylists: preloadedPlaylists)
    }
    /// Resolve a fresh address once when the media server rejects or no
    /// longer has the initial link. A site page that returns 403/404 is not
    /// a stale media address and must be surfaced without a duplicate attempt.
    public func resolvePlayable(
        _ episode: OnlineSourceEpisode,
        rule: OnlineSourceRule,
        subject: OnlineSourceSubject,
        onAttempt: (@Sendable (SourceAttemptStage, Bool, SourceMediaProbe?) async -> Void)? = nil
    ) async throws -> DirectResolvedAsset {
        var current = episode
        var stage = SourceAttemptStage.resolution
        var mayRefresh = true
        do {
            while true {
                do {
                    try Task.checkCancellation()
                    stage = .resolution
                    let asset = try await resolve(current, rule: rule)
                    try Task.checkCancellation()
                    await onAttempt?(.resolution, true, nil)
                    stage = .probe
                    let sampled = try await probe(asset)
                    try Task.checkCancellation()
                    await onAttempt?(.probe, true, sampled.probe)
                    guard current.id != episode.id else { return sampled }
                    return DirectResolvedAsset(
                        mediaID: episode.id, url: sampled.url, resolvedAt: sampled.resolvedAt,
                        mediaType: sampled.mediaType, userAgent: sampled.userAgent, headers: sampled.headers,
                        probe: sampled.probe, preloadedPlaylists: sampled.preloadedPlaylists
                    )
                } catch let error as DirectServiceError where mayRefresh
                    && error.isSourceMediaResponse && (error.status == 403 || error.status == 404) {
                    try Task.checkCancellation()
                    mayRefresh = false
                    if rule.factoryId == "maccms-json-api" {
                        guard subject.sourceID == rule.id,
                              let replacement = try await refreshedMacCMSEpisode(episode, subject: subject, rule: rule)
                        else { throw error }
                        current = replacement
                    }
                    continue
                }
            }
        } catch {
            try Task.checkCancellation()
            await onAttempt?(stage, false, nil)
            throw error
        }
    }

    /// Sample one rendition and one media prefix, never cache the signed URLs.
    public func probe(_ asset: DirectResolvedAsset) async throws -> DirectResolvedAsset {
        let started = Date()
        var metadata = SourceMediaProbe()
        var effectiveHeaders = asset.headers
        var current = asset.url
        var preloaded = asset.preloadedPlaylists
        if asset.mediaType == "m3u8" {
            var foundMedia = false
            for _ in 0..<3 {
                let text: String
                let baseURL: URL
                if let cached = preloaded[current], Date.now.timeIntervalSince(cached.fetchedAt) <= 30 {
                    text = cached.text
                    baseURL = cached.finalURL
                } else {
                    let headers = Self.probeHeaders(effectiveHeaders, origin: asset.url, destination: current)
                    let (response, recoveredHeaders) = try await mediaProbeWithHeaderFallback(current, method: "GET", headers: headers)
                    if recoveredHeaders["Referer"] == nil, effectiveHeaders["Referer"] != nil {
                        effectiveHeaders.removeValue(forKey: "Referer")
                        effectiveHeaders.removeValue(forKey: "Origin")
                    }
                    text = try HLSManifestDecoder.text(response.checked(isSourceMediaResponse: true))
                    baseURL = response.url
                    if preloaded.count < 4 {
                        let entry = PreloadedHLSPlaylist(url: current, finalURL: baseURL, text: text, fetchedAt: .now)
                        preloaded[current] = entry
                        if baseURL != current, preloaded.count < 4 {
                            preloaded[baseURL] = entry
                        }
                    }
                }
                let playlist = try SourceProbePlaylist.parse(text, baseURL: baseURL)
                if let variant = playlist.variant {
                    metadata.width = variant.width; metadata.height = variant.height
                    metadata.declaredBitrate = variant.bitrate; metadata.codecs = variant.codecs
                    current = variant.url
                } else if let segment = playlist.segment {
                    current = segment; foundMedia = true; break
                } else { throw DirectServiceError("HLS 清单没有可抽样的媒体分片。") }
            }
            guard foundMedia else { throw DirectServiceError("HLS 清单层级过深。") }
        }
        let headers = Self.probeHeaders(effectiveHeaders, origin: asset.url, destination: current)
        let sampleStart = Date()
        let (response, recoveredHeaders) = try await mediaProbeWithHeaderFallback(current, method: "GET", headers: headers, prefix: true)
        let sampleElapsed = max(0.001, Date().timeIntervalSince(sampleStart))
        if recoveredHeaders["Referer"] == nil, effectiveHeaders["Referer"] != nil {
            effectiveHeaders.removeValue(forKey: "Referer")
            effectiveHeaders.removeValue(forKey: "Origin")
        }
        let data = try response.checked(isSourceMediaResponse: true)
        let type = response.headers["content-type"]?.lowercased() ?? ""
        let start = String(decoding: data.prefix(128), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard data.count >= 16, !type.contains("text/html"), !type.contains("application/json"),
              !start.hasPrefix("<!doctype"), !start.hasPrefix("<html"), !start.hasPrefix("{\""), !start.hasPrefix("#extm3u") else {
            throw DirectServiceError("媒体抽样返回网页、错误信息或空内容。")
        }
        metadata.mediaHost = response.url.host?.lowercased()
        if let contentRange = response.headers["content-range"],
           let totalPart = contentRange.split(separator: "/").last,
           let total = Int64(totalPart.trimmingCharacters(in: .whitespaces)) {
            metadata.contentLength = total
        } else if let rawLength = response.headers["content-length"],
                  let length = Int64(rawLength.trimmingCharacters(in: .whitespaces)) {
            metadata.contentLength = length
        }
        if asset.mediaType == "m3u8" {
            metadata.disguisedTS = (MPEGTSPrefixStripper.stripOffset(in: data) != nil)
        } else if asset.mediaType == "mp4",
                  let dims = MPEGTSPrefixStripper.extractMP4Dimensions(from: data) {
            metadata.width = dims.width
            metadata.height = dims.height
        }
        metadata.sampledBytes = data.count
        if data.count > 0 {
            metadata.sampleBytesPerSecond = Double(data.count) / sampleElapsed
        }
        metadata.elapsedSeconds = Date().timeIntervalSince(started)
        return DirectResolvedAsset(mediaID: asset.mediaID, url: asset.url, resolvedAt: asset.resolvedAt,
            mediaType: asset.mediaType, userAgent: asset.userAgent, headers: effectiveHeaders, probe: metadata,
            preloadedPlaylists: preloaded)
    }

    private func mediaProbeWithHeaderFallback(_ url: URL, method: String, headers: [String: String], prefix: Bool = false) async throws -> (DirectResponse, [String: String]) {
        let response = try await mediaProbe(url, method: method, headers: headers, prefix: prefix)
        let hasAntiHotlinkHeaders = headers.keys.contains { ["referer", "origin"].contains($0.lowercased()) }
        if [400, 401, 403].contains(response.status), hasAntiHotlinkHeaders {
            let stripped = headers.filter { !["referer", "origin"].contains($0.key.lowercased()) }
            let retry = try await mediaProbe(url, method: method, headers: stripped, prefix: prefix)
            if (200..<300).contains(retry.status) {
                return (retry, stripped)
            }
        }
        return (response, headers)
    }

    private static func probeHeaders(_ headers: [String: String], origin: URL, destination: URL) -> [String: String] {
        headers.filter { $0.key.lowercased() != "cookie" || origin.host == destination.host }
    }

    private func mediaProbe(_ url: URL, method: String, headers: [String: String], prefix: Bool = false) async throws -> DirectResponse {
        let originHost = url.host
        var request = URLRequest(url: url); request.httpMethod = method
        if prefix { request.setValue("bytes=0-65535", forHTTPHeaderField: "Range") }
        request.setValue(headers["User-Agent"] ?? "Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        if let referer = headers["Referer"] { request.setValue(referer, forHTTPHeaderField: "Referer") }
        if let origin = headers["Origin"] { request.setValue(origin, forHTTPHeaderField: "Origin") }
        for _ in 0..<4 {
            let cookie = request.url?.host == originHost ? headers["Cookie"] : nil
            let response = try await http.send(request, maxBytes: prefix ? 65536 : method == "HEAD" ? 1024 : 1024 * 1024, sourceRequest: true, sourceCookie: cookie, timeout: 6)
            if !(300..<400).contains(response.status) { return response }
            guard let location = response.headers["location"], let next = URL(string: location, relativeTo: response.url)?.absoluteURL,
                  next.scheme == "https" || response.url.scheme == "http" && next.scheme == "http" else { throw DirectServiceError("视频跳转无效。") }
            // Only the non-secret UA is preserved. Cookies and account headers never cross CDN origins.
            request.url = next
        }
        throw DirectServiceError("视频地址跳转次数过多。")
    }
    func sourceSend(_ request: URLRequest, rule: OnlineSourceRule, redirectLimit: Int? = nil) async throws -> DirectResponse {
        var allowedHosts = Set<String>()
        if let primary = URL(string: rule.arguments.searchConfig.searchUrl.replacingOccurrences(of: "{keyword}", with: "test"))?.host?.lowercased() {
            allowedHosts.insert(primary)
        }
        for mirror in rule.arguments.searchConfig.mirrorUrls ?? [] {
            if let host = URLComponents(string: mirror)?.host?.lowercased() {
                allowedHosts.insert(host)
            }
        }
        let requestHost = request.url?.host?.lowercased()
        let sameOrigin = requestHost.map { allowedHosts.contains($0) } ?? false
        var cookies = sameOrigin ? (rule.arguments.searchConfig.matchVideo?.cookies ?? "").split(separator: "\n").map(String.init) : []
        if sameOrigin, let requestHost {
            cookies += (sourceSessions[rule.id] ?? []).filter { cookie in
                let validDate = cookie.expiresDate.map { $0 > Date() } ?? true
                let path = request.url?.path ?? "/"
                let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
                let hostMatches = domain == requestHost || requestHost.hasSuffix(".\(domain)")
                return validDate && hostMatches && (!cookie.isSecure || request.url?.scheme == "https") && (path == cookie.path || path.hasPrefix(cookie.path.hasSuffix("/") ? cookie.path : cookie.path + "/"))
            }.map { $0.name + "=" + $0.value }
        }
        let response = try await http.send(request, sourceRequest: true, sourceCookie: cookies.isEmpty ? nil : cookies.joined(separator: "; "), redirectLimit: redirectLimit)
        if sameOrigin, let requestHost, let header = response.headers["set-cookie"] {
            let fresh = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: response.url)
                .filter {
                    let domain = $0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
                    return domain == requestHost
                }
            var stored = sourceSessions[rule.id] ?? []
            for cookie in fresh {
                stored.removeAll { $0.name == cookie.name && $0.domain.lowercased() == cookie.domain.lowercased() }
                stored.append(cookie)
            }
            sourceSessions[rule.id] = Array(stored.suffix(32))
        }
        return response
    }
    static func sourceRegex(_ pattern: String) throws -> NSRegularExpression {
        guard pattern.count <= 4096 else { throw DirectServiceError("源规则表达式过长。") }
        // Exported v2 rules escape regex backslashes once more inside their JSON strings.
        return try NSRegularExpression(pattern: pattern.replacingOccurrences(of: "\\\\", with: "\\"))
    }
    private static func matchesVideo(_ url: URL, rule: OnlineSourceRule) -> Bool {
        guard !allowedNested(url, rule: rule), let pattern = rule.arguments.searchConfig.matchVideo?.matchVideoUrl,
              let regex = try? sourceRegex(pattern) else { return false }
        return regex.firstMatch(in: url.absoluteString, range: NSRange(url.absoluteString.startIndex..., in: url.absoluteString)) != nil
    }
    private func resolveAPI(_ pageURL: URL, rule: OnlineSourceRule) async throws -> URL? {
        guard let config = rule.arguments.searchConfig.resolveVideo, let requestUrl = config.requestUrl, !requestUrl.isEmpty else { return nil }
        var variables = ["pageUrl": pageURL.absoluteString]
        if let pattern = config.matchPageUrl, !pattern.isEmpty {
            let regex = try Self.sourceRegex(pattern)
            guard let match = regex.firstMatch(in: pageURL.absoluteString, range: NSRange(pageURL.absoluteString.startIndex..., in: pageURL.absoluteString)) else { return nil }
            let names = try NSRegularExpression(pattern: #"\(\?<([A-Za-z][A-Za-z0-9_]*)>"#)
            for item in names.matches(in: pattern, range: NSRange(pattern.startIndex..., in: pattern)) {
                guard let range = Range(item.range(at: 1), in: pattern) else { continue }
                let name = String(pattern[range])
                if let value = Range(match.range(withName: name), in: pageURL.absoluteString) { variables[name] = String(pageURL.absoluteString[value]) }
            }
        }
        func expand(_ text: String) -> String { variables.reduce(text) { $0.replacingOccurrences(of: "{" + $1.key + "}", with: $1.value) } }
        guard let url = URL(string: expand(requestUrl)) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = config.method?.uppercased() ?? "GET"
        guard ["GET", "POST"].contains(request.httpMethod) else { throw DirectServiceError("取流接口请求方法暂不支持。") }
        for line in (config.requestHeaders ?? "").split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, ["content-type", "accept", "user-agent", "referer"].contains(parts[0].lowercased()) else { throw DirectServiceError("取流接口包含不支持的请求头。") }
            request.setValue(expand(parts[1]), forHTTPHeaderField: parts[0])
        }
        if request.httpMethod == "POST" { request.httpBody = Data(expand(config.requestBody ?? "").utf8) }
        let response = try await sourceSend(request, rule: rule).checked()
        var raw: String?
        if let path = config.selectUrlJsonPath, !path.isEmpty {
            raw = try BoundedJSONPath.strings(JSONSerialization.jsonObject(with: response), path: path).first
        }
        if raw == nil, let pattern = config.selectUrlRegex, !pattern.isEmpty {
            let text = String(decoding: response, as: UTF8.self), regex = try Self.sourceRegex(pattern)
            if let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) {
                raw = Range(match.range(withName: "v"), in: text).map { String(text[$0]) } ?? Range(match.range, in: text).map { String(text[$0]) }
            }
        }
        if let rawValue = raw, let transform = config.scriptTransform, !transform.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            raw = try await SourceScriptEvaluator.evaluate(script: transform, input: rawValue)
        }
        guard let raw, let result = URL(string: raw), ["http", "https"].contains(result.scheme), result.user == nil, result.password == nil else { return nil }
        return result
    }
    private static func shouldRetryWithMirror(_ error: any Error) -> Bool {
        guard let serviceError = error as? DirectServiceError else { return false }
        switch serviceError.kind {
        case .network, .timeout, .dns:
            return true
        case .http:
            return (serviceError.status ?? 0) >= 500
        default:
            return false
        }
    }
    private static func mirrorSearchURL(from primary: URL, mirror: String) -> URL? {
        guard let mirrorParts = URLComponents(string: mirror),
              let scheme = mirrorParts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = mirrorParts.host, !host.isEmpty,
              var components = URLComponents(url: primary, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.scheme = scheme
        components.host = host
        components.port = mirrorParts.port
        return components.url
    }
    private static func allowedNested(_ url: URL, rule: OnlineSourceRule) -> Bool {
        guard rule.arguments.searchConfig.matchVideo?.enableNestedUrl == true,
              let pattern = rule.arguments.searchConfig.matchVideo?.matchNestedUrl, pattern.count < 2048,
              let regex = try? sourceRegex(pattern) else { return false }
        return regex.firstMatch(in: url.absoluteString, range: NSRange(url.absoluteString.startIndex..., in: url.absoluteString)) != nil
    }
    static func parseJSONSubjects(_ json: String, url: URL, rule: OnlineSourceRule) throws -> [OnlineSourceSubject] {
        let config = rule.arguments.searchConfig
        guard let names = config.selectorSubjectFormatJsonPathIndexed?.selectNames, let links = config.selectorSubjectFormatJsonPathIndexed?.selectLinks else { throw DirectServiceError("JSON 搜索规则缺失。") }
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let nameValues = try BoundedJSONPath.strings(object, path: names), linkValues = try BoundedJSONPath.strings(object, path: links)
        let aliasPath = config.selectorSubjectFormatJsonPathIndexed?.selectAliases
        let aliasValues = try aliasPath.map { try BoundedJSONPath.strings(object, path: $0) } ?? []
        let base = config.rawBaseUrl.flatMap { $0.isEmpty ? nil : URL(string: $0) } ?? url
        var result: [OnlineSourceSubject] = [], seen = Set<URL>()
        for (index, pair) in zip(nameValues, linkValues).prefix(40).enumerated() {
            let (name, link) = pair
            let template = config.selectorSubjectFormatJsonPathIndexed?.linkTemplate
            let relative = template.map { $0.replacingOccurrences(of: "{value}", with: link.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") } ?? link
            guard !name.isEmpty, let target = URL(string: relative, relativeTo: base)?.absoluteURL,
                  ["http", "https"].contains(target.scheme), target.user == nil, target.password == nil,
                  target.host == base.host, seen.insert(target).inserted else { continue }
            let aliases = index < aliasValues.count
                ? Array(Set([aliasValues[index].trimmingCharacters(in: .whitespacesAndNewlines)]))
                    .filter { !$0.isEmpty && $0 != name }
                    .sorted()
                : []
            result.append(.init(id: OnlineSourceRule.identity(target.absoluteString), name: name, url: target,
                                sourceID: rule.id, aliases: aliases.isEmpty ? nil : aliases))
        }
        return result
    }
    public static func extractMedia(_ html: String, baseURL: URL? = nil, rule: OnlineSourceRule? = nil) throws -> URL {
        let doc = try SwiftSoup.parse(html)
        let video = try doc.select("video[src],video source[src]").first()
        var raw = try video?.attr("src")
        let declaredMP4 = try video?.attr("type") == "video/mp4"
        if raw == nil || raw?.isEmpty == true {
            let regex = try NSRegularExpression(pattern: #"(?:var|let|const)\s+player_[A-Za-z0-9_]+\s*=\s*(\{.*?\})\s*(?:;|</script>)"#, options: [.dotMatchesLineSeparators])
            if let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)), let range = Range(match.range(at: 1), in: html) {
                struct Payload: Decodable { let url: String; let encrypt: Int? }
                let payload = try JSONDecoder().decode(Payload.self, from: Data(html[range].utf8))
                switch payload.encrypt ?? 0 {
                case 0: raw = payload.url
                case 1: raw = payload.url.removingPercentEncoding
                case 2: raw = Data(base64Encoded: payload.url).flatMap { String(data: $0, encoding: .utf8) }?.removingPercentEncoding
                default: break
                }
            }
        }
        if (raw == nil || raw?.isEmpty == true), let rule, let pattern = rule.arguments.searchConfig.matchVideo?.matchVideoUrl {
            let regex = try Self.sourceRegex(pattern)
            // Inspect literal URLs only. No remote script execution or browser emulation.
            let literals = try NSRegularExpression(pattern: #"https?://[^\s\"'<>]+"#)
            for match in literals.matches(in: html, range: NSRange(html.startIndex..., in: html)).prefix(100) {
                guard let range = Range(match.range, in: html) else { continue }
                let value = String(html[range]).replacingOccurrences(of: "&amp;", with: "&")
                if let found = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) {
                    raw = Range(found.range(withName: "v"), in: value).map { String(value[$0]) } ?? value
                    break
                }
            }
        }
        guard let raw else { throw DirectServiceError("此线路需要浏览器或额外解析，暂不支持电视直播放。") }
        var media = raw
        for _ in 0..<2 {
            guard let outer = URLComponents(string: media),
                  let nested = outer.queryItems?.first(where: { ["url", "v"].contains($0.name) })?.value,
                  let url = URL(string: nested), ["http", "https"].contains(url.scheme) else { break }
            media = nested
        }
        guard let url = URL(string: media, relativeTo: baseURL)?.absoluteURL, ["http", "https"].contains(url.scheme), url.user == nil, url.password == nil, (url.port == nil || (1...65535).contains(url.port!)),
              (["m3u8", "mp4"].contains(url.pathExtension.lowercased()) || declaredMP4 || rule.map { Self.matchesVideo(url, rule: $0) } == true), let host = url.host, host.contains("."),
              !host.hasSuffix(".local"), !["127.0.0.1", "0.0.0.0", "::1", "[::1]"].contains(host), !host.hasPrefix("127.") else { throw DirectServiceError("此线路需要浏览器或额外解析，暂不支持电视直播放。") }
        if let rule, let pattern = rule.arguments.searchConfig.matchVideo?.matchVideoUrl, !pattern.isEmpty,
           !Self.matchesVideo(url, rule: rule) { throw DirectServiceError("该地址不符合此源的视频匹配规则。") }
        return url
    }
}
