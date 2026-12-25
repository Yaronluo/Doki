import Foundation
import libxml2

/// Declarative XPath configuration compatible with Kazumi (`Predidit/KazumiRules`) anime rules.
public struct KazumiConfig: Codable, Sendable, Equatable {
    public let baseURL: String
    public let searchURL: String
    public let searchList: String
    public let searchName: String
    public let searchResult: String
    public let chapterRoads: String
    public let chapterResult: String
    public let usePost: Bool?
    public let useWebview: Bool?
    public let userAgent: String?
    public let referer: String?

    public init(
        baseURL: String,
        searchURL: String,
        searchList: String,
        searchName: String,
        searchResult: String,
        chapterRoads: String,
        chapterResult: String,
        usePost: Bool? = nil,
        useWebview: Bool? = nil,
        userAgent: String? = nil,
        referer: String? = nil
    ) {
        self.baseURL = baseURL
        self.searchURL = searchURL
        self.searchList = searchList
        self.searchName = searchName
        self.searchResult = searchResult
        self.chapterRoads = chapterRoads
        self.chapterResult = chapterResult
        self.usePost = usePost
        self.useWebview = useWebview
        self.userAgent = userAgent
        self.referer = referer
    }

    public var isValid: Bool {
        let required = [baseURL, searchURL, searchList, searchName, searchResult, chapterRoads, chapterResult]
        guard required.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            return false
        }
        let sample = searchURL.replacingOccurrences(of: "@keyword", with: "test")
        guard let url = URL(string: sample), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            return false
        }
        return true
    }
}

/// Entry inside a Kazumi repository `index.json` (e.g. `Predidit/KazumiRules/main/index.json`).
public struct KazumiIndexEntry: Codable, Sendable, Equatable {
    public let name: String
    public let version: String?
    public let useNativePlayer: Bool?
    public let antiCrawlerEnabled: Bool?
    public let lastUpdate: Int64?

    public init(
        name: String,
        version: String? = nil,
        useNativePlayer: Bool? = nil,
        antiCrawlerEnabled: Bool? = nil,
        lastUpdate: Int64? = nil
    ) {
        self.name = name
        self.version = version
        self.useNativePlayer = useNativePlayer
        self.antiCrawlerEnabled = antiCrawlerEnabled
        self.lastUpdate = lastUpdate
    }
}

/// Lightweight, leak-free libxml2 HTML + XPath 1.0 evaluator for Kazumi rules.
/// Uses Darwin's built-in `libxml2` with `HTML_PARSE_NONET` so no external DTDs or entities are ever fetched.
public enum KazumiHTMLXPath {
    public struct LinkItem: Sendable, Equatable {
        public let text: String
        public let href: String
    }

    public struct SearchHit: Sendable, Equatable {
        public let name: String
        public let href: String
    }

    private static let parseOptions: Int32 =
        Int32(HTML_PARSE_RECOVER.rawValue)
        | Int32(HTML_PARSE_NOERROR.rawValue)
        | Int32(HTML_PARSE_NOWARNING.rawValue)
        | Int32(HTML_PARSE_NONET.rawValue)

    private static func relativeXPath(_ expr: String) -> String {
        let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("/") {
            return "." + trimmed
        }
        return trimmed
    }

    private static func textContent(of node: xmlNodePtr) -> String {
        guard let raw = xmlNodeGetContent(node) else { return "" }
        defer { free(raw) }
        return String(cString: raw)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func attribute(_ name: String, of node: xmlNodePtr) -> String? {
        guard let raw = xmlGetProp(node, name) else { return nil }
        defer { free(raw) }
        let value = String(cString: raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func evaluateNodes(_ expr: String, ctx: xmlXPathContextPtr, baseNode: xmlNodePtr?) -> [xmlNodePtr] {
        let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let query = baseNode != nil ? relativeXPath(trimmed) : trimmed
        ctx.pointee.node = baseNode
        guard let obj = xmlXPathEvalExpression(query, ctx) else { return [] }
        defer { xmlXPathFreeObject(obj) }
        guard obj.pointee.type == XPATH_NODESET,
              let nodeSet = obj.pointee.nodesetval,
              nodeSet.pointee.nodeNr > 0,
              let tab = nodeSet.pointee.nodeTab else {
            return []
        }
        var out: [xmlNodePtr] = []
        let count = min(Int(nodeSet.pointee.nodeNr), 1000)
        out.reserveCapacity(count)
        for i in 0..<count {
            if let ptr = tab[i] {
                out.append(ptr)
            }
        }
        return out
    }

    private static func evaluateString(_ expr: String, ctx: xmlXPathContextPtr, baseNode: xmlNodePtr?) -> String {
        let trimmed = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let query = baseNode != nil ? relativeXPath(trimmed) : trimmed
        ctx.pointee.node = baseNode
        guard let obj = xmlXPathEvalExpression(query, ctx) else { return "" }
        defer { xmlXPathFreeObject(obj) }
        switch obj.pointee.type {
        case XPATH_STRING:
            guard let ptr = obj.pointee.stringval else { return "" }
            return String(cString: ptr).trimmingCharacters(in: .whitespacesAndNewlines)
        case XPATH_NODESET:
            guard let nodeSet = obj.pointee.nodesetval,
                  nodeSet.pointee.nodeNr > 0,
                  let tab = nodeSet.pointee.nodeTab else { return "" }
            for i in 0..<Int(nodeSet.pointee.nodeNr) {
                if let node = tab[i] {
                    let t = textContent(of: node)
                    if !t.isEmpty { return t }
                }
            }
            return ""
        default:
            return ""
        }
    }

    private static func extractHref(from expr: String, ctx: xmlXPathContextPtr, baseNode: xmlNodePtr) -> String {
        let nodes = evaluateNodes(expr, ctx: ctx, baseNode: baseNode)
        for node in nodes {
            if node.pointee.type == XML_ATTRIBUTE_NODE {
                let value = textContent(of: node)
                if !value.isEmpty { return value }
            }
            if let href = attribute("href", of: node) {
                return href
            }
            let text = textContent(of: node)
            if text.hasPrefix("/") || text.hasPrefix("http://") || text.hasPrefix("https://") {
                return text
            }
        }
        return ""
    }

    public static func parseSearchResults(
        html: String,
        listXPath: String,
        nameXPath: String,
        resultXPath: String
    ) -> [SearchHit] {
        let utf8 = Array(html.utf8)
        guard !utf8.isEmpty else { return [] }
        return utf8.withUnsafeBufferPointer { buf -> [SearchHit] in
            guard let basePtr = buf.baseAddress else { return [] }
            guard let doc = htmlReadMemory(
                UnsafeRawPointer(basePtr).assumingMemoryBound(to: CChar.self),
                Int32(buf.count),
                nil,
                "UTF-8",
                parseOptions
            ) else { return [] }
            defer { xmlFreeDoc(doc) }
            guard let ctx = xmlXPathNewContext(doc) else { return [] }
            defer { xmlXPathFreeContext(ctx) }

            let containers = evaluateNodes(listXPath, ctx: ctx, baseNode: nil)
            var hits: [SearchHit] = []
            for container in containers.prefix(50) {
                var name = evaluateString(nameXPath, ctx: ctx, baseNode: container)
                if name.isEmpty {
                    let resultNodes = evaluateNodes(resultXPath, ctx: ctx, baseNode: container)
                    if let first = resultNodes.first {
                        name = attribute("title", of: first)
                            ?? attribute("alt", of: first)
                            ?? textContent(of: first)
                    }
                }
                let href = extractHref(from: resultXPath, ctx: ctx, baseNode: container)
                if !name.isEmpty, !href.isEmpty {
                    hits.append(SearchHit(name: name, href: href))
                }
            }
            return hits
        }
    }

    public static func parseChapterRoads(
        html: String,
        roadsXPath: String,
        resultXPath: String
    ) -> [[LinkItem]] {
        let utf8 = Array(html.utf8)
        guard !utf8.isEmpty else { return [] }
        return utf8.withUnsafeBufferPointer { buf -> [[LinkItem]] in
            guard let basePtr = buf.baseAddress else { return [] }
            guard let doc = htmlReadMemory(
                UnsafeRawPointer(basePtr).assumingMemoryBound(to: CChar.self),
                Int32(buf.count),
                nil,
                "UTF-8",
                parseOptions
            ) else { return [] }
            defer { xmlFreeDoc(doc) }
            guard let ctx = xmlXPathNewContext(doc) else { return [] }
            defer { xmlXPathFreeContext(ctx) }

            let roadNodes = evaluateNodes(roadsXPath, ctx: ctx, baseNode: nil)
            var roads: [[LinkItem]] = []
            for road in roadNodes.prefix(16) {
                let nodes = evaluateNodes(resultXPath, ctx: ctx, baseNode: road)
                var items: [LinkItem] = []
                for node in nodes.prefix(1000) {
                    let href: String
                    if node.pointee.type == XML_ATTRIBUTE_NODE {
                        href = textContent(of: node)
                    } else {
                        href = attribute("href", of: node) ?? ""
                    }
                    guard !href.isEmpty else { continue }
                    let label = textContent(of: node)
                    let title = !label.isEmpty ? label : (attribute("title", of: node) ?? "")
                    guard !title.isEmpty else { continue }
                    items.append(LinkItem(text: title, href: href))
                }
                if !items.isEmpty {
                    roads.append(items)
                }
            }
            return roads
        }
    }
}

extension OnlineSourceClient {
    func kazumiSearch(_ text: String, rule: OnlineSourceRule) async throws -> [OnlineSourceSubject] {
        guard let kz = rule.arguments.searchConfig.kazumiConfig, kz.isValid else {
            throw DirectServiceError("Kazumi 规则配置不完整。")
        }
        let keyword = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !keyword.isEmpty,
              let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            throw DirectServiceError("搜索关键词无效。")
        }

        let html: String
        let baseURL: URL
        if kz.usePost == true {
            let parts = kz.searchURL.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            guard let actionURL = URL(string: String(parts[0])),
                  ["http", "https"].contains(actionURL.scheme?.lowercased()) else {
                throw DirectServiceError("Kazumi 搜索接口地址无效。")
            }
            let bodyTemplate = parts.count > 1 ? String(parts[1]) : ""
            let formBody = bodyTemplate.replacingOccurrences(of: "@keyword", with: encoded)
            var request = URLRequest(url: actionURL)
            request.httpMethod = "POST"
            request.httpBody = Data(formBody.utf8)
            request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.setValue(
                (kz.userAgent?.isEmpty == false ? kz.userAgent : nil) ?? "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15",
                forHTTPHeaderField: "User-Agent"
            )
            let referer = (kz.referer?.isEmpty == false ? kz.referer : nil) ?? kz.baseURL
            request.setValue(referer, forHTTPHeaderField: "Referer")
            let response = try await sourceSend(request, rule: rule, redirectLimit: 3)
            let data = try response.checked()
            html = String(decoding: data, as: UTF8.self)
            baseURL = URL(string: kz.baseURL) ?? actionURL
        } else {
            let resolvedURLString = kz.searchURL.replacingOccurrences(of: "@keyword", with: encoded)
            guard let url = URL(string: resolvedURLString),
                  ["http", "https"].contains(url.scheme?.lowercased()) else {
                throw DirectServiceError("Kazumi 搜索链接无效。")
            }
            html = try await page(url, rule: rule, throttle: true)
            baseURL = URL(string: kz.baseURL) ?? url
        }

        return Self.parseKazumiSubjects(html: html, baseURL: baseURL, rule: rule)
    }

    public static func parseKazumiSubjects(html: String, baseURL: URL, rule: OnlineSourceRule) -> [OnlineSourceSubject] {
        guard let kz = rule.arguments.searchConfig.kazumiConfig else { return [] }
        let hits = KazumiHTMLXPath.parseSearchResults(
            html: html,
            listXPath: kz.searchList,
            nameXPath: kz.searchName,
            resultXPath: kz.searchResult
        )
        var results: [OnlineSourceSubject] = []
        var seen = Set<String>()
        for hit in hits.prefix(40) {
            guard let target = URL(string: hit.href, relativeTo: baseURL)?.absoluteURL,
                  let scheme = target.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  target.user == nil, target.password == nil,
                  seen.insert(target.absoluteString).inserted else { continue }
            results.append(.init(
                id: OnlineSourceRule.identity(target.absoluteString),
                name: hit.name,
                url: target,
                sourceID: rule.id
            ))
        }
        return results
    }

    func kazumiEpisodes(_ subject: OnlineSourceSubject, rule: OnlineSourceRule) async throws -> [OnlineSourceEpisode] {
        let html = try await page(subject.url, rule: rule, throttle: false)
        let baseURL = rule.arguments.searchConfig.kazumiConfig.flatMap { URL(string: $0.baseURL) } ?? subject.url
        return Self.parseKazumiEpisodes(html: html, baseURL: baseURL, subjectURL: subject.url, rule: rule)
    }

    public static func parseKazumiEpisodes(
        html: String,
        baseURL: URL,
        subjectURL: URL,
        rule: OnlineSourceRule
    ) -> [OnlineSourceEpisode] {
        guard let kz = rule.arguments.searchConfig.kazumiConfig else { return [] }
        let roads = KazumiHTMLXPath.parseChapterRoads(
            html: html,
            roadsXPath: kz.chapterRoads,
            resultXPath: kz.chapterResult
        )
        let defaultRegex = (try? NSRegularExpression(pattern: #"第\s*(?<ep>[0-9.]+)\s*[话話集]"#))!
        var episodes: [OnlineSourceEpisode] = []
        var seen = Set<String>()
        for (roadIndex, items) in roads.enumerated() {
            let label = "线路 \(roadIndex + 1)"
            let channelID = OnlineSourceRule.identity(rule.id + "|" + subjectURL.absoluteString + "|road:" + String(roadIndex))
            for (pos, item) in items.enumerated() {
                guard let target = URL(string: item.href, relativeTo: baseURL)?.absoluteURL,
                      let scheme = target.scheme?.lowercased(), ["http", "https"].contains(scheme),
                      target.user == nil, target.password == nil else { continue }
                let epID = OnlineSourceRule.identity(channelID + "|" + target.absoluteString)
                guard seen.insert(epID).inserted else { continue }
                let number = recognizedNumber(item.text, regex: defaultRegex)
                episodes.append(.init(
                    id: epID,
                    number: number,
                    title: item.text,
                    channel: label,
                    url: target,
                    channelID: channelID,
                    position: pos,
                    numberingEvidence: number == nil ? nil : "kazumi-xpath-title"
                ))
            }
        }
        return episodes
    }
}
