import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A single candidate URL discovered from web search or public repositories
/// before local `SourceRuleCatalog` decoding and verification.
public struct AIWebDiscoveryCandidate: Sendable, Equatable, Hashable {
    public let url: String
    public let title: String
    public let snippet: String
    public let origin: String
    public let priorityScore: Int

    public init(
        url: String,
        title: String = "",
        snippet: String = "",
        origin: String,
        priorityScore: Int = 0
    ) {
        self.url = url
        self.title = title
        self.snippet = snippet
        self.origin = origin
        self.priorityScore = priorityScore
    }
}

/// Pure URL extractor, normalizer, and anti-SSRF / anti-secret safety filter for
/// AI-discovered source subscription links.
public enum AISourceURLSanitizer {
    private static let forbiddenQueryKeys: Set<String> = [
        "token", "access_token", "auth", "authorization", "key", "apikey", "api_key",
        "secret", "password", "passwd", "pwd", "sig", "signature", "cookie", "session", "jwt"
    ]

    private static let ignoredPathExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "bmp",
        "mp4", "mkv", "webm", "avi", "mp3", "flac", "wav",
        "zip", "tar", "gz", "7z", "rar", "apk", "ipa", "dmg", "exe", "pkg", "deb", "pdf",
        "css", "woff", "woff2", "ttf", "otf", "md"
    ]

    /// Extracts all unique, sanitized HTTPS subscription candidate URLs from arbitrary text/Markdown/JSON.
    public static func extractCandidateURLs(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let pattern = #"https?://[^\s<>"'`\)\]\},;。，、）】》；：“”‘’！？「」『』]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var seen = Set<String>()
        var results: [String] = []
        let trimChars: Set<Character> = [".", ",", ";", ":", "!", "?", "'", "\"", ")", "]", "。", "，", "、", "）", "】", "》", "；", "："]
        for match in regex.matches(in: text, range: nsRange) {
            guard let range = Range(match.range, in: text) else { continue }
            var raw = String(text[range])
            while let last = raw.last, trimChars.contains(last) {
                raw.removeLast()
            }
            if let sanitized = sanitizePublicHTTPSURL(raw), seen.insert(sanitized).inserted {
                results.append(sanitized)
            }
        }
        return results
    }

    /// Normalizes common GitHub file-view URLs into direct raw download links and enforces
    /// strict public HTTPS safety (rejecting plaintext HTTP, credentials, tokens, fragments,
    /// private/loopback networks, and binary/media assets).
    public static func sanitizePublicHTTPSURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2048 else { return nil }

        // Validate scheme, credentials, query tokens, fragment, and host BEFORE GitHub raw normalization.
        guard let initial = URLComponents(string: trimmed),
              initial.scheme?.lowercased() == "https",
              let initialHost = initial.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !initialHost.isEmpty,
              initial.user == nil,
              initial.password == nil,
              initial.fragment == nil,
              !isPrivateOrLoopbackHost(initialHost) else {
            return nil
        }

        if let queryItems = initial.queryItems {
            for item in queryItems {
                let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if forbiddenQueryKeys.contains(key) {
                    return nil
                }
            }
        }

        let normalized = normalizeGitHubRawURL(trimmed)

        guard let components = URLComponents(string: normalized),
              components.scheme?.lowercased() == "https",
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.fragment == nil,
              !isPrivateOrLoopbackHost(host) else {
            return nil
        }

        if let queryItems = components.queryItems {
            for item in queryItems {
                let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if forbiddenQueryKeys.contains(key) {
                    return nil
                }
            }
        }

        let ext = (components.path as NSString).pathExtension.lowercased()
        if !ext.isEmpty && ignoredPathExtensions.contains(ext) {
            return nil
        }
        // Reject bare GitHub repository homepages and web-only views (they are HTML, not subscription JSON).
        if host == "github.com" {
            let parts = components.path.split(separator: "/")
            if parts.count <= 2 {
                return nil
            }
            if parts.count >= 3 && [
                "issues", "pulls", "discussions", "wiki", "actions",
                "stargazers", "forks", "releases", "tree", "commits", "blame", "compare", "network", "graphs"
            ].contains(String(parts[2]).lowercased()) {
                return nil
            }
        }

        return components.url?.absoluteString
    }

    /// Converts `https://github.com/{owner}/{repo}/blob/{ref}/{path}` into
    /// `https://raw.githubusercontent.com/{owner}/{repo}/{ref}/{path}` while preserving percent-encoding.
    public static func normalizeGitHubRawURL(_ raw: String) -> String {
        guard let comps = URLComponents(string: raw),
              comps.host?.lowercased() == "github.com" else {
            return raw
        }
        let segments = comps.percentEncodedPath.split(separator: "/").map(String.init)
        if segments.count >= 5, segments[2] == "blob" || segments[2] == "raw" {
            let owner = segments[0]
            let repo = segments[1]
            let ref = segments[3]
            let filePath = segments.dropFirst(4).joined(separator: "/")
            return "https://raw.githubusercontent.com/\(owner)/\(repo)/\(ref)/\(filePath)"
        }
        return raw
    }

    /// Extracts public HTTPS citation URLs for general web search (allows `#fragment`,
    /// `.pdf`/`.md`, and GitHub web pages while still rejecting plaintext HTTP, credentials,
    /// auth query tokens, and private/loopback hosts).
    public static func extractCitationURLs(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let pattern = #"https?://[^\s<>"'`\)\]\},;。，、）】》；：“”‘’！？「」『』]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var seen = Set<String>()
        var results: [String] = []
        let trimChars: Set<Character> = [".", ",", ";", ":", "!", "?", "'", "\"", ")", "]", "。", "，", "、", "）", "】", "》", "；", "："]
        for match in regex.matches(in: text, range: nsRange) {
            guard let range = Range(match.range, in: text) else { continue }
            var raw = String(text[range])
            while let last = raw.last, trimChars.contains(last) {
                raw.removeLast()
            }
            if let sanitized = sanitizePublicCitationURL(raw), seen.insert(sanitized).inserted {
                results.append(sanitized)
            }
        }
        return results
    }

    public static func sanitizePublicCitationURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2048 else { return nil }
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              !isPrivateOrLoopbackHost(host) else {
            return nil
        }
        if let queryItems = components.queryItems {
            for item in queryItems {
                let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if forbiddenQueryKeys.contains(key) {
                    return nil
                }
            }
        }
        return components.url?.absoluteString
    }

    /// Heuristic score ranking likely subscription manifests above generic web links.
    public static func subscriptionLikelihoodScore(url: String, title: String = "", snippet: String = "") -> Int {
        let lowerURL = url.lowercased()
        let lowerMeta = "\(title) \(snippet)".lowercased()
        var score = 0

        if lowerURL.hasSuffix(".json") || lowerURL.contains(".json?") { score += 45 }
        if lowerURL.hasSuffix("index.json") || lowerURL.contains("index.json?") { score += 25 }
        if lowerURL.contains("raw.githubusercontent.com") || lowerURL.contains("gist.githubusercontent.com") || lowerURL.contains("jsdelivr.net") {
            score += 20
        }
        for token in ["kazumi", "animeko", "mediasources", "maccms", "doki", "source", "rules", "sub", "tvbox", "libretv"] {
            if lowerURL.contains(token) { score += 12 }
            if lowerMeta.contains(token) { score += 5 }
        }
        for penalty in ["dmhy", "nyaa", "mikan", "torrent", "magnet", "rss"] {
            if lowerURL.contains(penalty) { score -= 30 }
        }
        // Match standalone `bt` segment only so words like `subtitles` are not penalized.
        if lowerURL.range(of: #"(?<![a-z0-9])bt(?![a-z0-9])"#, options: .regularExpression) != nil {
            score -= 30
        }
        return score
    }

    public static func isPrivateOrLoopbackHost(_ host: String) -> Bool {
        var h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if h.hasPrefix("[") && h.hasSuffix("]") {
            h = String(h.dropFirst().dropLast())
        }
        // Strip IPv6 zone identifier if present (e.g., fe80::1%en0)
        if let pctIdx = h.firstIndex(of: "%") {
            h = String(h[..<pctIdx])
        }
        while h.hasSuffix(".") {
            h.removeLast()
        }
        guard !h.isEmpty else { return true }

        if h == "localhost" || h.hasSuffix(".localhost") || h == "0.0.0.0" {
            return true
        }
        if h.hasSuffix(".local") || h.hasSuffix(".internal") || h.hasSuffix(".lan") || h.hasSuffix(".home.arpa") {
            return true
        }

        // Canonical IPv4 parsing (handles decimal, 1/2/3-part, octal 0177.0.0.1, hex 0x7f000001, integer 2130706433).
        var addr4 = in_addr()
        if inet_aton(h, &addr4) != 0 {
            let hostOrder = UInt32(bigEndian: addr4.s_addr)
            return isPrivateIPv4(hostOrder)
        }

        // Canonical IPv6 parsing (handles ::1, 0:0:0:0:0:0:0:1, ::, fe80::/10, fc00::/7, ::ffff:127.0.0.1, etc.).
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, h, &addr6) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            guard bytes.count == 16 else { return true }
            // Unspecified :: or Loopback ::1
            let first15Zero = bytes[0..<15].allSatisfy { $0 == 0 }
            if first15Zero && (bytes[15] == 0 || bytes[15] == 1) {
                return true
            }
            // Unique local fc00::/7
            if (bytes[0] & 0xFE) == 0xFC { return true }
            // Link-local fe80::/10
            if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }
            // Deprecated site-local fec0::/10
            if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0xC0 { return true }
            // Multicast ff00::/8
            if bytes[0] == 0xFF { return true }
            // IPv4-mapped ::ffff:0:0/96
            let isIPv4Mapped = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
            if isIPv4Mapped {
                let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
                return isPrivateIPv4(v4)
            }
            // IPv4-compatible ::/96 (e.g. ::127.0.0.1)
            let isIPv4Compatible = bytes[0..<12].allSatisfy { $0 == 0 }
            if isIPv4Compatible {
                let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
                return isPrivateIPv4(v4)
            }
            // IPv4-translated ::ffff:0:0:0/96
            let isIPv4Translated = bytes[0..<8].allSatisfy { $0 == 0 }
                && bytes[8] == 0xFF && bytes[9] == 0xFF && bytes[10] == 0x00 && bytes[11] == 0x00
            if isIPv4Translated {
                let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
                return isPrivateIPv4(v4)
            }
            // NAT64 well-known prefix 64:ff9b::/96 & local-use 64:ff9b:1::/48
            if bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xFF && bytes[3] == 0x9B {
                if bytes[4..<12].allSatisfy({ $0 == 0 }) {
                    let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
                    return isPrivateIPv4(v4)
                }
                if bytes[4] == 0x00 && bytes[5] == 0x01 {
                    return true
                }
            }
            // 6to4 2002::/16 (embeds IPv4 in bytes 2...5)
            if bytes[0] == 0x20 && bytes[1] == 0x02 {
                let v4 = (UInt32(bytes[2]) << 24) | (UInt32(bytes[3]) << 16) | (UInt32(bytes[4]) << 8) | UInt32(bytes[5])
                return isPrivateIPv4(v4)
            }
        }

        return false
    }

    private static func isPrivateIPv4(_ ip: UInt32) -> Bool {
        let a = (ip >> 24) & 0xFF
        let b = (ip >> 16) & 0xFF
        if a == 0 || a == 10 || a == 127 { return true }
        if a == 169 && b == 254 { return true }
        if a == 192 && b == 168 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 100 && (64...127).contains(b) { return true }
        if a >= 224 { return true } // Multicast & reserved
        return false
    }
}

/// Dual-track web discovery engine for finding public anime source subscription URLs.
/// Zero hardcoded streaming sites: every link is discovered live via enabled tracks
/// (Provider Native Web Search, optional Tavily/SearXNG, and built-in GitHub public repo search),
/// then handed to Doki's local `SourceRuleCatalog` verifier.
public final class AISourceDiscoveryService: Sendable {
    private let transport: any AIHTTPTransport

    public init(transport: any AIHTTPTransport = URLSessionAIHTTPTransport()) {
        self.transport = transport
    }

    public struct DiscoveryResult: Sendable, Equatable {
        public let candidates: [AIWebDiscoveryCandidate]
        public let usedOrigins: [String]
        public let notes: [String]

        public init(candidates: [AIWebDiscoveryCandidate], usedOrigins: [String], notes: [String] = []) {
            self.candidates = candidates
            self.usedOrigins = usedOrigins
            self.notes = notes
        }
    }

    public func discover(
        query: String,
        settings: AIWebSearchSettings,
        tavilyAPIKey: String?,
        nativeSearchProvider: (@Sendable () async -> [AIWebDiscoveryCandidate])? = nil,
        maxCandidates: Int = 12
    ) async -> DiscoveryResult {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var allCandidates: [AIWebDiscoveryCandidate] = []
        var usedOrigins: [String] = []
        var notes: [String] = []

        await withTaskGroup(of: (String?, [AIWebDiscoveryCandidate], String?).self) { group in
            if settings.allowNativeWebSearch, let nativeSearchProvider {
                group.addTask {
                    let hits = await nativeSearchProvider()
                    return hits.isEmpty ? (nil, [], nil) : ("模型原生联网", hits, nil)
                }
            }

            if settings.fallbackProvider == .tavily,
               let key = tavilyAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines),
               !key.isEmpty {
                group.addTask {
                    do {
                        let hits = try await self.searchTavily(query: trimmedQuery, apiKey: key, limit: 8)
                        return ("Tavily 搜索", hits, nil)
                    } catch {
                        return (nil, [], "Tavily 搜索暂不可用：\(AIError.sanitize(error.localizedDescription, secret: key))")
                    }
                }
            } else if settings.fallbackProvider == .searxng {
                let rawBase = settings.searxngBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawBase.isEmpty {
                    group.addTask {
                        do {
                            let hits = try await self.searchSearXNG(query: trimmedQuery, baseURLString: rawBase, limit: 8)
                            return ("SearXNG 搜索", hits, nil)
                        } catch {
                            return (nil, [], "SearXNG 搜索暂不可用：\(AIError.sanitize(error.localizedDescription, secret: nil))")
                        }
                    }
                }
            }

            // Always run built-in zero-config GitHub public repository discovery in parallel.
            group.addTask {
                do {
                    let hits = try await self.searchGitHubPublicSubscriptions(userQuery: trimmedQuery, limit: 10)
                    return ("GitHub 公开仓", hits, nil)
                } catch {
                    return (nil, [], "GitHub 公开仓检索暂不可用：\(error.localizedDescription)")
                }
            }

            for await (origin, hits, note) in group {
                if let origin { usedOrigins.append(origin) }
                allCandidates.append(contentsOf: hits)
                if let note { notes.append(note) }
            }
        }

        // Deduplicate by canonical URL, keeping highest score.
        var bestByURL: [String: AIWebDiscoveryCandidate] = [:]
        for item in allCandidates {
            guard let cleanURL = AISourceURLSanitizer.sanitizePublicHTTPSURL(item.url) else { continue }
            let heuristicScore = AISourceURLSanitizer.subscriptionLikelihoodScore(url: cleanURL, title: item.title, snippet: item.snippet)
            let computedScore = item.priorityScore > 0 ? max(item.priorityScore, heuristicScore) : heuristicScore
            let normalized = AIWebDiscoveryCandidate(
                url: cleanURL,
                title: item.title,
                snippet: item.snippet,
                origin: item.origin,
                priorityScore: computedScore
            )
            if let existing = bestByURL[cleanURL] {
                if normalized.priorityScore > existing.priorityScore {
                    bestByURL[cleanURL] = normalized
                }
            } else {
                bestByURL[cleanURL] = normalized
            }
        }

        let ranked = bestByURL.values
            .sorted { lhs, rhs in
                if lhs.priorityScore != rhs.priorityScore { return lhs.priorityScore > rhs.priorityScore }
                return lhs.url < rhs.url
            }
            .prefix(maxCandidates)

        return DiscoveryResult(
            candidates: Array(ranked),
            usedOrigins: Array(Set(usedOrigins)).sorted(),
            notes: notes
        )
    }

    // MARK: - Built-in GitHub Public Repository Discovery

    /// Searches public GitHub repositories for community-maintained anime source
    /// subscription manifests (Kazumi `index.json`, Animeko `mediaSources`, MacCMS / Doki JSON)
    /// without hardcoding any specific streaming site or repo URL.
    public func searchGitHubPublicSubscriptions(userQuery: String, limit: Int = 10) async throws -> [AIWebDiscoveryCandidate] {
        var searchQueries: [String] = []
        let cleanUser = userQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        // Reserve budget per query track so a specific-title query can never crowd out
        // the Kazumi/Animeko rule-repository search.
        var queryBudgets: [Int] = []
        if !cleanUser.isEmpty && cleanUser.count <= 60 {
            searchQueries.append("\(cleanUser) json")
            queryBudgets.append(2)
        }
        // GitHub repository search matches name/description/topics only (not file contents);
        // "index.json"/"mediaSources" rarely appear there, so use terms that actually hit
        // community rule/subscription repositories.
        searchQueries.append("kazumi rules")
        queryBudgets.append(3)
        searchQueries.append("animeko source")
        queryBudgets.append(3)

        let maxRepos = 6
        var repos: [(fullName: String, branch: String, description: String)] = []
        var seenRepos = Set<String>()
        var succeededSearchCalls = 0
        var lastError: (any Error)?

        for (qIndex, q) in searchQueries.prefix(3).enumerated() {
            try Task.checkCancellation()
            if repos.count >= maxRepos { break }
            let budget = queryBudgets[min(qIndex, queryBudgets.count - 1)]
            var comps = URLComponents(string: "https://api.github.com/search/repositories")
            comps?.queryItems = [
                URLQueryItem(name: "q", value: q),
                URLQueryItem(name: "sort", value: "updated"),
                URLQueryItem(name: "order", value: "desc"),
                URLQueryItem(name: "per_page", value: "\(max(budget, 3))")
            ]
            guard let url = comps?.url else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 8
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("Doki-AI-Discovery/1.0", forHTTPHeaderField: "User-Agent")

            let resp: AIHTTPResponse
            do {
                resp = try await transport.data(for: req)
            } catch is CancellationError {
                throw CancellationError()
            } catch let aiErr as AIError where aiErr == .cancelled {
                throw aiErr
            } catch {
                lastError = error
                continue
            }
            guard (200..<300).contains(resp.statusCode) else {
                lastError = AIError.httpStatus(resp.statusCode, "GitHub 搜索受限或不可用")
                continue
            }
            succeededSearchCalls += 1
            guard let json = try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any],
                  let items = json["items"] as? [[String: Any]] else {
                continue
            }

            var takenFromQuery = 0
            for item in items {
                guard takenFromQuery < budget, repos.count < maxRepos else { break }
                guard let fullName = item["full_name"] as? String,
                      (item["archived"] as? Bool) != true,
                      seenRepos.insert(fullName).inserted else { continue }
                let branch = (item["default_branch"] as? String) ?? "main"
                let desc = (item["description"] as? String) ?? ""
                repos.append((fullName: fullName, branch: branch, description: desc))
                takenFromQuery += 1
            }
        }

        if succeededSearchCalls == 0, let lastError {
            throw lastError
        }
        try Task.checkCancellation()
        guard !repos.isEmpty else { return [] }

        var candidates: [AIWebDiscoveryCandidate] = []
        await withTaskGroup(of: [AIWebDiscoveryCandidate].self) { group in
            for repo in repos.prefix(maxRepos) {
                group.addTask {
                    await self.inspectGitHubRepoForJSON(
                        fullName: repo.fullName,
                        branch: repo.branch,
                        description: repo.description
                    )
                }
            }
            for await found in group {
                candidates.append(contentsOf: found)
            }
        }
        candidates.sort { lhs, rhs in
            if lhs.priorityScore != rhs.priorityScore { return lhs.priorityScore > rhs.priorityScore }
            return lhs.url < rhs.url
        }
        return Array(candidates.prefix(limit))
    }

    private static let skippedConfigJSONNames: Set<String> = [
        "package.json", "package-lock.json", "tsconfig.json", "composer.json",
        "manifest.json", "renovate.json", ".eslintrc.json", "bower.json", "vercel.json"
    ]
    private static let scannedSubdirectories = ["rules", "sources", "subscriptions", "config", "configs"]

    private func inspectGitHubRepoForJSON(
        fullName: String,
        branch: String,
        description: String
    ) async -> [AIWebDiscoveryCandidate] {
        guard let url = URL(string: "https://api.github.com/repos/\(fullName)/contents") else {
            return []
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 6
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Doki-AI-Discovery/1.0", forHTTPHeaderField: "User-Agent")

        guard let resp = try? await transport.data(for: req),
              (200..<300).contains(resp.statusCode),
              let entries = try? JSONSerialization.jsonObject(with: resp.body) as? [[String: Any]] else {
            return []
        }

        var found: [AIWebDiscoveryCandidate] = []
        var directoriesToScan: [String] = []
        for entry in entries {
            let entryType = entry["type"] as? String
            guard let name = entry["name"] as? String else { continue }
            if entryType == "file" {
                if let candidate = Self.makeCandidate(from: entry, fullName: fullName, branch: branch, description: description, displayPath: name) {
                    found.append(candidate)
                }
            } else if entryType == "dir", Self.scannedSubdirectories.contains(name.lowercased()) {
                directoriesToScan.append(name)
            }
        }

        // Also scan common rules/sources subdirectories so repos that keep JSON manifests
        // in `rules/` or `sources/` are not missed.
        for dir in directoriesToScan.prefix(3) {
            if Task.isCancelled { break }
            guard let dirURL = URL(string: "https://api.github.com/repos/\(fullName)/contents/\(dir)") else { continue }
            var dirReq = URLRequest(url: dirURL)
            dirReq.httpMethod = "GET"
            dirReq.timeoutInterval = 6
            dirReq.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            dirReq.setValue("Doki-AI-Discovery/1.0", forHTTPHeaderField: "User-Agent")
            guard let dirResp = try? await transport.data(for: dirReq),
                  (200..<300).contains(dirResp.statusCode),
                  let dirEntries = try? JSONSerialization.jsonObject(with: dirResp.body) as? [[String: Any]] else {
                continue
            }
            for entry in dirEntries.prefix(20) {
                guard let name = entry["name"] as? String,
                      let candidate = Self.makeCandidate(from: entry, fullName: fullName, branch: branch, description: description, displayPath: "\(dir)/\(name)") else {
                    continue
                }
                found.append(candidate)
            }
        }
        return found
    }

    private static func makeCandidate(
        from entry: [String: Any],
        fullName: String,
        branch: String,
        description: String,
        displayPath: String
    ) -> AIWebDiscoveryCandidate? {
        guard (entry["type"] as? String) == "file",
              let name = entry["name"] as? String else { return nil }
        let lower = name.lowercased()
        guard lower.hasSuffix(".json") else { return nil }
        guard !skippedConfigJSONNames.contains(lower) else { return nil }
        let encodedPath = displayPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? displayPath
        let downloadURL = (entry["download_url"] as? String)
            ?? "https://raw.githubusercontent.com/\(fullName)/\(branch)/\(encodedPath)"
        guard let clean = AISourceURLSanitizer.sanitizePublicHTTPSURL(downloadURL) else { return nil }
        return AIWebDiscoveryCandidate(
            url: clean,
            title: "\(fullName) / \(displayPath)",
            snippet: description,
            origin: "GitHub 公开仓",
            priorityScore: AISourceURLSanitizer.subscriptionLikelihoodScore(
                url: clean,
                title: fullName,
                snippet: description
            )
        )
    }

    // MARK: - Optional Tavily Web Search

    public func searchTavily(query: String, apiKey: String, limit: Int = 8) async throws -> [AIWebDiscoveryCandidate] {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw AIError.missingAPIKey("Tavily")
        }
        guard let url = URL(string: "https://api.tavily.com/search") else {
            throw AIError.invalidEndpoint("https://api.tavily.com/search")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let effectiveQuery = query.isEmpty ? "kazumi animeko json source subscription rules" : "\(query) json source rules"
        let body: [String: Any] = [
            "api_key": trimmedKey,
            "query": effectiveQuery,
            "search_depth": "basic",
            "max_results": min(10, max(1, limit)),
            "include_raw_content": false
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let resp = try await transport.data(for: req)
        guard (200..<300).contains(resp.statusCode) else {
            throw AIError.httpStatus(resp.statusCode, "Tavily 搜索请求失败")
        }
        return parseTavilyResponse(resp.body, limit: limit)
    }

    public func parseTavilyResponse(_ data: Data, limit: Int = 8) -> [AIWebDiscoveryCandidate] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return []
        }
        var out: [AIWebDiscoveryCandidate] = []
        for item in results {
            let title = (item["title"] as? String) ?? ""
            let content = (item["content"] as? String) ?? ""
            if let rawURL = item["url"] as? String,
               let clean = AISourceURLSanitizer.sanitizePublicHTTPSURL(rawURL) {
                out.append(AIWebDiscoveryCandidate(
                    url: clean,
                    title: title,
                    snippet: content,
                    origin: "Tavily 搜索",
                    priorityScore: AISourceURLSanitizer.subscriptionLikelihoodScore(url: clean, title: title, snippet: content)
                ))
            }
            for embedded in AISourceURLSanitizer.extractCandidateURLs(from: content) {
                out.append(AIWebDiscoveryCandidate(
                    url: embedded,
                    title: title,
                    snippet: content,
                    origin: "Tavily 搜索",
                    priorityScore: AISourceURLSanitizer.subscriptionLikelihoodScore(url: embedded, title: title, snippet: content)
                ))
            }
            if out.count >= limit * 2 { break }
        }
        return Array(out.prefix(limit * 2))
    }

    // MARK: - Optional Self-Hosted SearXNG Search

    public func searchSearXNG(query: String, baseURLString: String, limit: Int = 8) async throws -> [AIWebDiscoveryCandidate] {
        let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let baseURL = URL(string: trimmed),
              let scheme = baseURL.scheme?.lowercased(),
              let host = baseURL.host?.lowercased(),
              !host.isEmpty else {
            throw AIError.invalidEndpoint(trimmed)
        }
        if scheme != "https" {
            let allowLocalHTTP = scheme == "http" && AISourceURLSanitizer.isPrivateOrLoopbackHost(host)
            guard allowLocalHTTP else {
                throw AIError.insecureEndpoint
            }
        }

        var trimmedPath = baseURL.path
        while trimmedPath.hasSuffix("/") { trimmedPath.removeLast() }
        let searchURL = trimmedPath.lowercased().hasSuffix("/search")
            ? baseURL
            : baseURL.appendingPathComponent("search")
        var comps = URLComponents(url: searchURL, resolvingAgainstBaseURL: false)
        let effectiveQuery = query.isEmpty ? "kazumi animeko rules index.json" : "\(query) json rules"
        var queryItems = (comps?.queryItems ?? []).filter { $0.name != "format" && $0.name != "q" }
        queryItems.append(URLQueryItem(name: "format", value: "json"))
        queryItems.append(URLQueryItem(name: "q", value: effectiveQuery))
        comps?.queryItems = queryItems
        guard let finalURL = comps?.url else {
            throw AIError.invalidEndpoint(trimmed)
        }

        var req = URLRequest(url: finalURL)
        req.httpMethod = "GET"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let resp = try await transport.data(for: req)
        guard (200..<300).contains(resp.statusCode) else {
            throw AIError.httpStatus(resp.statusCode, "SearXNG 搜索请求失败")
        }
        return parseSearXNGResponse(resp.body, limit: limit)
    }

    // MARK: - General-Purpose Web Search (Tavily / SearXNG without source-rule suffix pollution)

    public func searchGeneralWeb(
        query: String,
        settings: AIWebSearchSettings,
        tavilyAPIKey: String?,
        limit: Int = 5
    ) async -> (results: [AIWebSearchResult], origin: String?) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ([], nil) }
        let boundedLimit = min(8, max(1, limit))

        if settings.fallbackProvider == .tavily,
           let key = tavilyAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !key.isEmpty,
           let url = URL(string: "https://api.tavily.com/search") {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 12
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "api_key": key,
                "query": trimmed,
                "search_depth": "basic",
                "max_results": boundedLimit,
                "include_raw_content": false
            ]
            if let encoded = try? JSONSerialization.data(withJSONObject: body) {
                req.httpBody = encoded
                if let resp = try? await transport.data(for: req),
                   (200..<300).contains(resp.statusCode),
                   let root = try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any],
                   let items = root["results"] as? [[String: Any]] {
                    let parsed: [AIWebSearchResult] = items.prefix(boundedLimit).compactMap { item in
                        let title = ((item["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let link = ((item["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let snippet = ((item["content"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !title.isEmpty || !snippet.isEmpty else { return nil }
                        return AIWebSearchResult(
                            title: String(title.prefix(120)),
                            url: String(link.prefix(400)),
                            snippet: String(snippet.prefix(360)),
                            origin: "Tavily 搜索"
                        )
                    }
                    if !parsed.isEmpty { return (parsed, "Tavily 搜索") }
                }
            }
        }

        if settings.fallbackProvider == .searxng {
            let rawBase = settings.searxngBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if let baseURL = URL(string: rawBase),
               let scheme = baseURL.scheme?.lowercased(),
               let host = baseURL.host?.lowercased(),
               !host.isEmpty,
               (scheme == "https" || (scheme == "http" && AISourceURLSanitizer.isPrivateOrLoopbackHost(host))) {
                var trimmedPath = baseURL.path
                while trimmedPath.hasSuffix("/") { trimmedPath.removeLast() }
                let searchURL = trimmedPath.lowercased().hasSuffix("/search")
                    ? baseURL
                    : baseURL.appendingPathComponent("search")
                var comps = URLComponents(url: searchURL, resolvingAgainstBaseURL: false)
                var queryItems = (comps?.queryItems ?? []).filter { $0.name != "format" && $0.name != "q" }
                queryItems.append(URLQueryItem(name: "format", value: "json"))
                queryItems.append(URLQueryItem(name: "q", value: trimmed))
                comps?.queryItems = queryItems
                if let finalURL = comps?.url {
                    var req = URLRequest(url: finalURL)
                    req.httpMethod = "GET"
                    req.timeoutInterval = 12
                    req.setValue("application/json", forHTTPHeaderField: "Accept")
                    if let resp = try? await transport.data(for: req),
                       (200..<300).contains(resp.statusCode),
                       let root = try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any],
                       let items = root["results"] as? [[String: Any]] {
                        let parsed: [AIWebSearchResult] = items.prefix(boundedLimit).compactMap { item in
                            let title = ((item["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            let link = ((item["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            let snippet = ((item["content"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !title.isEmpty || !snippet.isEmpty else { return nil }
                            return AIWebSearchResult(
                                title: String(title.prefix(120)),
                                url: String(link.prefix(400)),
                                snippet: String(snippet.prefix(360)),
                                origin: "SearXNG 搜索"
                            )
                        }
                        if !parsed.isEmpty { return (parsed, "SearXNG 搜索") }
                    }
                }
            }
        }

        return ([], nil)
    }

    public func parseSearXNGResponse(_ data: Data, limit: Int = 8) -> [AIWebDiscoveryCandidate] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return []
        }
        var out: [AIWebDiscoveryCandidate] = []
        for item in results {
            let title = (item["title"] as? String) ?? ""
            let content = (item["content"] as? String) ?? ""
            if let rawURL = item["url"] as? String,
               let clean = AISourceURLSanitizer.sanitizePublicHTTPSURL(rawURL) {
                out.append(AIWebDiscoveryCandidate(
                    url: clean,
                    title: title,
                    snippet: content,
                    origin: "SearXNG 搜索",
                    priorityScore: AISourceURLSanitizer.subscriptionLikelihoodScore(url: clean, title: title, snippet: content)
                ))
            }
            for embedded in AISourceURLSanitizer.extractCandidateURLs(from: content) {
                out.append(AIWebDiscoveryCandidate(
                    url: embedded,
                    title: title,
                    snippet: content,
                    origin: "SearXNG 搜索",
                    priorityScore: AISourceURLSanitizer.subscriptionLikelihoodScore(url: embedded, title: title, snippet: content)
                ))
            }
            if out.count >= limit * 2 { break }
        }
        return Array(out.prefix(limit * 2))
    }
}
