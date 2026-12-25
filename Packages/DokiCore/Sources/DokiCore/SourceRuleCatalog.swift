import Foundation
import CryptoKit

public struct SourceRuleProvenance: Codable, Sendable {
    public let reference: String
    public let revision: String
    public let licenseStatus: String
}

/// Validates and normalizes public HTTPS source subscription URLs.
/// Allows benign query parameters (e.g. `?raw=1`, `?v=2`) required by community
/// hosts while rejecting plaintext HTTP, embedded credentials, and token-like params.
public enum SourceSubscriptionURL {
    private static let forbiddenQueryKeys: Set<String> = [
        "token", "access_token", "auth", "authorization", "key", "apikey", "api_key",
        "secret", "password", "passwd", "pwd", "sig", "signature", "cookie", "session", "jwt"
    ]

    public static func validate(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 2048,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.fragment == nil else {
            return nil
        }
        if let items = components.queryItems {
            for item in items {
                let lower = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if forbiddenQueryKeys.contains(lower) {
                    return nil
                }
            }
        }
        return components.url
    }

    public static func canonicalString(_ raw: String) -> String? {
        guard let url = validate(raw) else { return nil }
        return url.absoluteString
    }

    public static func stableID(for urlString: String) -> String {
        let normalized = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data(("sub-v1|" + normalized).utf8))
        return "sub-" + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    public static func defaultDisplayName(for url: URL) -> String {
        let filename = url.deletingPathExtension().lastPathComponent
        if !filename.isEmpty, filename != "/" {
            if let host = url.host, !host.isEmpty {
                return "\(filename) · \(host)"
            }
            return filename
        }
        return url.host ?? "片源订阅"
    }
}

/// One user-subscribed or build-seeded external source aggregation link.
public struct SourceSubscription: Codable, Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public var name: String
    public var url: String
    public var enabled: Bool
    public var autoUpdate: Bool
    public var isBuiltInDefault: Bool
    public var addedAt: Date
    public var lastUpdatedAt: Date?
    public var lastError: String?
    public var ruleCount: Int
    public var skippedCount: Int
    public var skippedSummary: String?
    public var etag: String?

    public init(
        id: String? = nil,
        name: String,
        url: String,
        enabled: Bool = true,
        autoUpdate: Bool = true,
        isBuiltInDefault: Bool = false,
        addedAt: Date = .now,
        lastUpdatedAt: Date? = nil,
        lastError: String? = nil,
        ruleCount: Int = 0,
        skippedCount: Int = 0,
        skippedSummary: String? = nil,
        etag: String? = nil
    ) {
        self.id = id ?? SourceSubscriptionURL.stableID(for: url)
        self.name = name
        self.url = url
        self.enabled = enabled
        self.autoUpdate = autoUpdate
        self.isBuiltInDefault = isBuiltInDefault
        self.addedAt = addedAt
        self.lastUpdatedAt = lastUpdatedAt
        self.lastError = lastError
        self.ruleCount = ruleCount
        self.skippedCount = skippedCount
        self.skippedSummary = skippedSummary
        self.etag = etag
    }

    public var syncPayload: SourceSubscriptionSyncPayload {
        SourceSubscriptionSyncPayload(
            id: id,
            name: name,
            url: url,
            enabled: enabled,
            autoUpdate: autoUpdate,
            addedAt: addedAt
        )
    }
}

/// Lightweight cross-device sync DTO stored in SyncServer `source_subscription` preferences.
/// Rules JSON stays cached locally on each device and is never pushed through SyncServer.
public struct SourceSubscriptionSyncPayload: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var url: String
    public var enabled: Bool
    public var autoUpdate: Bool
    public var addedAt: Date

    public init(
        id: String,
        name: String,
        url: String,
        enabled: Bool = true,
        autoUpdate: Bool = true,
        addedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.enabled = enabled
        self.autoUpdate = autoUpdate
        self.addedAt = addedAt
    }
}

/// Result of parsing a Doki or Animeko-compatible source subscription document.
public struct SourceSubscriptionParseReport: Sendable {
    public let catalogName: String?
    public let rules: [OnlineSourceRule]
    public let totalEntries: Int
    public let skippedNonOnline: Int
    public let skippedUnsupportedFormat: Int
    public let skippedUnsafe: Int
    public let skippedDuplicate: Int

    public init(
        catalogName: String?,
        rules: [OnlineSourceRule],
        totalEntries: Int,
        skippedNonOnline: Int = 0,
        skippedUnsupportedFormat: Int = 0,
        skippedUnsafe: Int = 0,
        skippedDuplicate: Int = 0
    ) {
        self.catalogName = catalogName
        self.rules = rules
        self.totalEntries = totalEntries
        self.skippedNonOnline = skippedNonOnline
        self.skippedUnsupportedFormat = skippedUnsupportedFormat
        self.skippedUnsafe = skippedUnsafe
        self.skippedDuplicate = skippedDuplicate
    }

    public var skippedCount: Int {
        skippedNonOnline + skippedUnsupportedFormat + skippedUnsafe + skippedDuplicate
    }

    public var skippedSummary: String? {
        var parts: [String] = []
        if skippedNonOnline > 0 { parts.append("\(skippedNonOnline) 条 BT/RSS/爬虫等非在线源") }
        if skippedUnsupportedFormat > 0 { parts.append("\(skippedUnsupportedFormat) 条暂未适配格式") }
        if skippedUnsafe > 0 { parts.append("\(skippedUnsafe) 条含敏感字段") }
        if skippedDuplicate > 0 { parts.append("\(skippedDuplicate) 条重复项") }
        return parts.isEmpty ? nil : "已跳过 " + parts.joined(separator: "、")
    }
}

public struct SourceRuleCatalog: Codable, Sendable {
    public let name: String?
    public let version: Int
    public let rules: [OnlineSourceRule]

    public init(name: String? = nil, version: Int = 1, rules: [OnlineSourceRule]) {
        self.name = name
        self.version = version
        self.rules = rules
    }

    public static let maxSubscriptionBytes = 2 * 1024 * 1024
    public static let maxRulesPerSubscription = 150

    private static let nonOnlineFactoryTokens: [String] = [
        "dmhy", "mikan", "acg.rip", "acgrip", "nyaa", "bangumi-moe", "bangumimoe",
        "rss", "torrent", "magnet", "bt", "ikaros", "jellyfin", "emby", "plex", "local", "webdav"
    ]

    private static let forbiddenSerializedTokens: [String] = [
        "\"authorization\"", "\"appsecret\"", "\"password\""
    ]

    /// Strict decoder for Doki-maintained catalog files.
    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 1024 * 1024 else { throw DirectServiceError("维护源文件过大。") }
        let catalog = try JSONDecoder().decode(Self.self, from: data)
        guard catalog.version == 1, catalog.rules.count <= 50,
              Set(catalog.rules.map(\.id)).count == catalog.rules.count,
              catalog.rules.allSatisfy({ $0.stableID?.hasPrefix("doki-maintained-") == true && $0.supported && $0.provenance != nil }) else {
            throw DirectServiceError("维护源版本、身份或来源信息无效。")
        }
        return catalog
    }

    /// Detects whether a subscription document is a Kazumi rule repository `index.json`
    /// (array of `{ "name": "...", "version": "...", "useNativePlayer": ... }` without inline selectors).
    public static func detectKazumiIndex(_ data: Data) -> [KazumiIndexEntry]? {
        guard !data.isEmpty, data.count <= maxSubscriptionBytes,
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
              !list.isEmpty else {
            return nil
        }
        // Reject if any item already looks like a full inline rule.
        if list.contains(where: { $0["factoryId"] != nil || $0["searchURL"] != nil || $0["searchList"] != nil || $0["api"] != nil }) {
            return nil
        }
        let hasKazumiIndexMarker = list.contains {
            $0["useNativePlayer"] != nil || $0["antiCrawlerEnabled"] != nil || $0["lastUpdate"] != nil
        }
        guard hasKazumiIndexMarker else { return nil }
        var entries: [KazumiIndexEntry] = []
        var seen: Set<String> = []
        for item in list {
            guard let rawName = item["name"] as? String else { continue }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty,
                  !name.contains("/"),
                  !name.contains(".."),
                  !name.contains("\\"),
                  seen.insert(name).inserted else { continue }
            entries.append(KazumiIndexEntry(
                name: name,
                version: item["version"] as? String,
                useNativePlayer: item["useNativePlayer"] as? Bool,
                antiCrawlerEnabled: item["antiCrawlerEnabled"] as? Bool,
                lastUpdate: (item["lastUpdate"] as? NSNumber)?.int64Value
            ))
        }
        return entries.isEmpty ? nil : entries
    }

    /// Decodes a single Kazumi rule JSON object into a native `kazumi-xpath` `OnlineSourceRule`.
    public static func decodeKazumiRule(_ data: Data) -> OnlineSourceRule? {
        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let lowered = String(decoding: data, as: UTF8.self).lowercased()
        if forbiddenSerializedTokens.contains(where: { lowered.contains($0) }) { return nil }
        return convertKazumiDictionary(dict)
    }

    private static func convertKazumiDictionary(_ dict: [String: Any]) -> OnlineSourceRule? {
        guard let searchURL = (dict["searchURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let searchList = (dict["searchList"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let searchName = (dict["searchName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let searchResult = (dict["searchResult"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let chapterRoads = (dict["chapterRoads"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let chapterResult = (dict["chapterResult"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !searchURL.isEmpty, !searchList.isEmpty, !chapterRoads.isEmpty, !chapterResult.isEmpty else {
            return nil
        }
        let rawBase = (dict["baseURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let derivedBase: String = {
            if let rawBase, !rawBase.isEmpty { return rawBase }
            if let parsed = URL(string: searchURL.replacingOccurrences(of: "@keyword", with: "test")),
               let scheme = parsed.scheme, let host = parsed.host {
                return "\(scheme)://\(host)/"
            }
            return ""
        }()
        let rawName = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayName = rawName.isEmpty ? (URL(string: derivedBase)?.host ?? "Kazumi 源") : rawName
        let ua = (dict["userAgent"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let referer = (dict["referer"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let usePost = dict["usePost"] as? Bool
        let useWebview = dict["useWebview"] as? Bool
        let kz = KazumiConfig(
            baseURL: derivedBase,
            searchURL: searchURL,
            searchList: searchList,
            searchName: searchName,
            searchResult: searchResult,
            chapterRoads: chapterRoads,
            chapterResult: chapterResult,
            usePost: usePost,
            useWebview: useWebview,
            userAgent: ua?.isEmpty == false ? ua : nil,
            referer: referer?.isEmpty == false ? referer : nil
        )
        guard kz.isValid else { return nil }
        let stableKey = "kazumi-" + OnlineSourceRule.identity(displayName.lowercased() + "|" + derivedBase.lowercased())
        let rule = OnlineSourceRule(
            stableID: stableKey,
            provenance: SourceRuleProvenance(
                reference: derivedBase,
                revision: (dict["version"] as? String) ?? "1.0",
                licenseStatus: "user-subscribed Kazumi XPath rule"
            ),
            factoryId: "kazumi-xpath",
            version: 1,
            arguments: .init(
                name: displayName,
                tier: 1,
                searchConfig: .init(
                    searchUrl: searchURL,
                    rawBaseUrl: derivedBase,
                    userAgent: ua?.isEmpty == false ? ua : nil,
                    kazumiConfig: kz
                )
            )
        )
        return rule.supported ? rule : nil
    }

    private static func convertTVBoxOrMacCMSSite(_ dict: [String: Any], fallbackKey: String? = nil) -> (rule: OnlineSourceRule?, isNonOnline: Bool) {
        let rawAPI = ((dict["api"] as? String) ?? (dict["url"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawName = ((dict["name"] as? String) ?? (dict["title"] as? String) ?? fallbackKey ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawKey = ((dict["key"] as? String) ?? fallbackKey ?? rawName)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let intType: Int? = {
            if let n = dict["type"] as? Int { return n }
            if let s = dict["type"] as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return nil
        }()
        // TVBox type 3/4 or `csp_*` Android jar/dex spiders are non-online native Android plugins.
        if rawAPI.lowercased().hasPrefix("csp_") || intType == 3 || intType == 4 || rawAPI.lowercased().hasSuffix(".jar") {
            return (nil, true)
        }
        guard !rawAPI.isEmpty,
              let parsed = URL(string: rawAPI),
              let scheme = parsed.scheme?.lowercased(), ["http", "https"].contains(scheme),
              parsed.host != nil, parsed.user == nil, parsed.password == nil else {
            return (nil, false)
        }
        // Only treat as MacCMS JSON API when type == 1 or URL clearly looks like a MacCMS / provide/vod JSON endpoint.
        let lowerAPI = rawAPI.lowercased()
        let looksLikeMacCMS = intType == 1
            || lowerAPI.contains("provide/vod")
            || lowerAPI.contains("api.php")
            || lowerAPI.contains("zyapi.php")
        if intType == 0 || lowerAPI.contains("/at/xml") {
            // Legacy XML-only endpoint not yet parsed by JSON adapter.
            return (nil, false)
        }
        guard looksLikeMacCMS else { return (nil, false) }

        let searchURL: String
        if rawAPI.contains("{keyword}") {
            searchURL = rawAPI
        } else {
            let sep = rawAPI.contains("?") ? "&" : "?"
            searchURL = rawAPI + "\(sep)ac=detail&wd={keyword}&pg={page}"
        }
        let displayName = rawName.isEmpty ? (parsed.host ?? "资源站") : rawName
        let stableKey = "maccms-" + OnlineSourceRule.identity((rawKey.isEmpty ? displayName : rawKey).lowercased() + "|" + rawAPI.lowercased())
        let rule = OnlineSourceRule(
            stableID: stableKey,
            provenance: SourceRuleProvenance(
                reference: rawAPI,
                revision: "1",
                licenseStatus: "user-subscribed MacCMS JSON API"
            ),
            factoryId: "maccms-json-api",
            version: 1,
            arguments: .init(
                name: displayName,
                tier: 1,
                searchConfig: .init(
                    searchUrl: searchURL,
                    searchUseOnlyFirstWord: true,
                    searchRemoveSpecial: true,
                    subjectFormatId: "a",
                    channelFormatId: "index-grouped"
                )
            )
        )
        return (rule.supported ? rule : nil, false)
    }

    /// Tolerant subscription decoder supporting:
    /// - Doki catalogs (`{ rules }`)
    /// - Animeko & CreamyCake (`{ mediaSources }`, `{ configs }`, `{ sources }`, `{ data }`)
    /// - MajoSissi (`{ exportedMediaSourceDataList: { mediaSources: [...] } }`)
    /// - Kazumi single rule or array of XPath rules (`searchURL` + `searchList` + `chapterRoads`)
    /// - TVBox / ZY-Player MacCMS sites (`{ sites: [...] }`, `{ tbl_site: [...] }`)
    /// - LibreTV / MoonTV MacCMS maps (`{ api_site: { key: { api, name } } }`)
    /// - Raw rule arrays (`[...]`) and single rule objects (`{...}`)
    /// Non-online sources (BT / RSS / Android jar spiders / Jellyfin / etc.) and unsupported formats are
    /// cleanly skipped and reported instead of failing the whole bundle.
    public static func decodeSubscription(_ data: Data, fallbackName: String? = nil) throws -> SourceSubscriptionParseReport {
        guard !data.isEmpty else {
            throw DirectServiceError("订阅内容为空。")
        }
        guard data.count <= maxSubscriptionBytes else {
            throw DirectServiceError("订阅文件过大（上限 2 MB）。")
        }
        let jsonObject: Any
        do {
            jsonObject = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw DirectServiceError("订阅链接返回的不是有效的 JSON 文件。")
        }

        var catalogName: String? = nil
        var rawEntries: [Any] = []
        var isTVBoxList = false

        if let dict = jsonObject as? [String: Any] {
            for key in ["name", "title", "catalogName"] {
                if let text = dict[key] as? String {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        catalogName = trimmed
                        break
                    }
                }
            }
            if let list = dict["rules"] as? [Any] {
                rawEntries = list
            } else if let list = dict["mediaSources"] as? [Any] {
                rawEntries = list
            } else if let exportedDict = dict["exportedMediaSourceDataList"] as? [String: Any],
                      let list = (exportedDict["mediaSources"] as? [Any])
                        ?? (exportedDict["rules"] as? [Any])
                        ?? (exportedDict["sources"] as? [Any]) {
                rawEntries = list
            } else if let list = dict["exportedMediaSourceDataList"] as? [Any] {
                rawEntries = list
            } else if let list = dict["configs"] as? [Any] {
                rawEntries = list
            } else if let list = dict["sources"] as? [Any] {
                rawEntries = list
            } else if let list = dict["data"] as? [Any] {
                rawEntries = list
            } else if let sites = (dict["sites"] as? [Any]) ?? (dict["tbl_site"] as? [Any]) {
                rawEntries = sites
                isTVBoxList = true
            } else if let apiSite = dict["api_site"] as? [String: Any] {
                for (key, value) in apiSite.sorted(by: { $0.key < $1.key }) {
                    if var entry = value as? [String: Any] {
                        if entry["key"] == nil { entry["key"] = key }
                        rawEntries.append(entry)
                    }
                }
                isTVBoxList = true
            } else if dict["factoryId"] != nil || (dict["searchURL"] != nil && dict["searchList"] != nil) {
                rawEntries = [dict]
            } else {
                throw DirectServiceError("未在 JSON 中找到可识别的片源列表（支持 Doki / Animeko / MajoSissi / Kazumi / TVBox / LibreTV）。")
            }
        } else if let list = jsonObject as? [Any] {
            rawEntries = list
        } else {
            throw DirectServiceError("订阅 JSON 顶层结构无效。")
        }

        let decoder = JSONDecoder()
        var accepted: [OnlineSourceRule] = []
        var seenIDs: Set<String> = []
        var skippedNonOnline = 0
        var skippedUnsupportedFormat = 0
        var skippedUnsafe = 0
        var skippedDuplicate = 0

        for entry in rawEntries {
            guard let itemDict = entry as? [String: Any] else {
                skippedUnsupportedFormat += 1
                continue
            }
            guard let itemData = try? JSONSerialization.data(withJSONObject: itemDict, options: []) else {
                skippedUnsupportedFormat += 1
                continue
            }
            let lowered = String(decoding: itemData, as: UTF8.self).lowercased()
            if forbiddenSerializedTokens.contains(where: { lowered.contains($0) }) {
                skippedUnsafe += 1
                continue
            }

            // 1. Kazumi XPath rule object (`searchURL` + `searchList` + `chapterRoads`)
            if itemDict["factoryId"] == nil,
               itemDict["searchURL"] != nil,
               itemDict["searchList"] != nil,
               itemDict["chapterRoads"] != nil {
                if let kzRule = convertKazumiDictionary(itemDict) {
                    if !seenIDs.insert(kzRule.id).inserted {
                        skippedDuplicate += 1
                    } else if accepted.count < maxRulesPerSubscription {
                        accepted.append(kzRule)
                    } else {
                        skippedUnsupportedFormat += 1
                    }
                } else {
                    skippedUnsupportedFormat += 1
                }
                continue
            }

            // 2. TVBox / ZY-Player / LibreTV MacCMS site entry
            if isTVBoxList || (itemDict["factoryId"] == nil && itemDict["api"] != nil) {
                let converted = convertTVBoxOrMacCMSSite(itemDict)
                if let siteRule = converted.rule {
                    if !seenIDs.insert(siteRule.id).inserted {
                        skippedDuplicate += 1
                    } else if accepted.count < maxRulesPerSubscription {
                        accepted.append(siteRule)
                    } else {
                        skippedUnsupportedFormat += 1
                    }
                } else if converted.isNonOnline {
                    skippedNonOnline += 1
                } else {
                    skippedUnsupportedFormat += 1
                }
                continue
            }

            // 3. Doki / Animeko / MajoSissi rule object
            let factory = ((itemDict["factoryId"] as? String) ?? (itemDict["type"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if isNonOnlineFactory(factory) {
                skippedNonOnline += 1
                continue
            }
            guard let rule = try? decoder.decode(OnlineSourceRule.self, from: itemData), rule.supported else {
                skippedUnsupportedFormat += 1
                continue
            }
            if !seenIDs.insert(rule.id).inserted {
                skippedDuplicate += 1
                continue
            }
            if accepted.count >= maxRulesPerSubscription {
                skippedUnsupportedFormat += 1
                continue
            }
            accepted.append(rule)
        }

        let report = SourceSubscriptionParseReport(
            catalogName: catalogName ?? fallbackName,
            rules: accepted,
            totalEntries: rawEntries.count,
            skippedNonOnline: skippedNonOnline,
            skippedUnsupportedFormat: skippedUnsupportedFormat,
            skippedUnsafe: skippedUnsafe,
            skippedDuplicate: skippedDuplicate
        )
        guard !accepted.isEmpty else {
            if let summary = report.skippedSummary {
                throw DirectServiceError("该订阅中没有 Doki 可用的在线片源（\(summary)）。")
            }
            throw DirectServiceError("订阅中没有可用的片源规则。")
        }
        return report
    }

    private static func isNonOnlineFactory(_ factory: String) -> Bool {
        guard !factory.isEmpty else { return false }
        if factory == "web-selector" || factory == "maccms-json-api"
            || factory == "kazumi-xpath" || factory == "anime1-native" || factory == "xifan-next-native" {
            return false
        }
        return nonOnlineFactoryTokens.contains { token in
            factory == token
                || factory.hasPrefix(token + "-")
                || factory.hasSuffix("-" + token)
                || factory.contains(token)
        }
    }

    /// Flexible JSON importer for user-supplied source rules (#15):
    /// supports Doki `{ rules }`, Animeko `{ mediaSources }`, MajoSissi, Kazumi JSON / `kazumi://` Base64,
    /// TVBox / LibreTV MacCMS lists, array `[rule, ...]`, or a single rule object.
    public static func decodeCustomImport(_ data: Data) throws -> [OnlineSourceRule] {
        guard data.count <= maxSubscriptionBytes else { throw DirectServiceError("导入的片源规则文件过大。") }
        var effectiveData = data
        let trimmedText = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedText.lowercased().hasPrefix("kazumi://") {
            let b64 = String(trimmedText.dropFirst("kazumi://".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let decoded = Data(base64Encoded: b64) {
                effectiveData = decoded
            }
        }
        if let report = try? decodeSubscription(effectiveData), !report.rules.isEmpty {
            return report.rules
        }
        let decoder = JSONDecoder()
        if let wrapper = try? decoder.decode(Self.self, from: effectiveData) {
            return wrapper.rules
        }
        if let array = try? decoder.decode([OnlineSourceRule].self, from: effectiveData) {
            return array
        }
        let single = try decoder.decode(OnlineSourceRule.self, from: effectiveData)
        return [single]
    }

    public static func encodeCustomRules(_ rules: [OnlineSourceRule]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(SourceRuleCatalog(version: 2, rules: rules))
    }

    /// Additional rules never erase the required community subscription.
    public func merging(_ community: [OnlineSourceRule]) -> [OnlineSourceRule] {
        rules + community.filter { other in !rules.contains(where: { $0.id == other.id }) }
    }
}
