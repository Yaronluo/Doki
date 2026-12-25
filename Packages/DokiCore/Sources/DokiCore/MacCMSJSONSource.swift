import Foundation

/// Adapter for standard MacCMS v10 JSON API endpoints (`api.php/provide/vod/?ac=detail`).
extension OnlineSourceClient {
    private struct MacCMSListResponse: Decodable {
        let list: [MacCMSVodItem]?
    }

    private struct MacCMSVodItem: Decodable {
        let vodID: String
        let vodName: String
        let vodPlayFrom: String?
        let vodPlayURL: String?

        private enum CodingKeys: String, CodingKey {
            case vod_id
            case vod_name
            case vod_play_from
            case vod_play_url
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let intID = try? container.decode(Int.self, forKey: .vod_id) {
                self.vodID = String(intID)
            } else {
                self.vodID = try container.decode(String.self, forKey: .vod_id)
            }
            self.vodName = try container.decode(String.self, forKey: .vod_name)
            self.vodPlayFrom = try? container.decodeIfPresent(String.self, forKey: .vod_play_from)
            self.vodPlayURL = try? container.decodeIfPresent(String.self, forKey: .vod_play_url)
        }
    }

    func macCMSJSONSearch(_ text: String, rule: OnlineSourceRule) async throws -> [OnlineSourceSubject] {
        var keyword = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        if rule.arguments.searchConfig.searchUseOnlyFirstWord == true {
            keyword = keyword.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        }
        if rule.arguments.searchConfig.searchRemoveSpecial == true {
            keyword = keyword.replacingOccurrences(of: #"[^\p{L}\p{N}\s]"#, with: "", options: .regularExpression)
        }
        guard !keyword.isEmpty,
              let query = keyword.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let searchURL = URL(
                string: rule.arguments.searchConfig.searchUrl
                    .replacingOccurrences(of: "{keyword}", with: query)
                    .replacingOccurrences(of: "{page}", with: "1")
              ) else {
            throw DirectServiceError("搜索关键词无效。")
        }

        let body = try await page(searchURL, rule: rule, throttle: true)
        let response = try JSONDecoder().decode(MacCMSListResponse.self, from: Data(body.utf8))
        let regex = try NSRegularExpression(
            pattern: rule.arguments.searchConfig.selectorChannelFormatFlattened?.matchEpisodeSortFromName
                ?? #"^(?:第\s*)?(?<ep>\d+(?:\.\d+)?)(?:\s*[话話集])?$"#
        )

        var subjects: [OnlineSourceSubject] = []
        var seen = Set<String>()
        for item in (response.list ?? []).prefix(40) {
            guard !item.vodID.isEmpty, !item.vodName.isEmpty,
                  var detailComponents = URLComponents(url: searchURL, resolvingAgainstBaseURL: false) else { continue }
            detailComponents.queryItems = [
                URLQueryItem(name: "ac", value: "detail"),
                URLQueryItem(name: "ids", value: item.vodID),
            ]
            guard let subjectURL = detailComponents.url,
                  seen.insert(subjectURL.absoluteString).inserted else { continue }

            let episodes = Self.parseMacCMSEpisodes(
                from: item,
                subjectURL: subjectURL,
                rule: rule,
                regex: regex
            )
            if !episodes.isEmpty {
                if macCMSEpisodeCache.count >= 60 {
                    macCMSEpisodeCache.removeAll()
                }
                macCMSEpisodeCache[subjectURL.absoluteString] = episodes
            }
            subjects.append(.init(
                id: OnlineSourceRule.identity(subjectURL.absoluteString),
                name: item.vodName,
                url: subjectURL,
                sourceID: rule.id
            ))
        }
        return subjects
    }

    func macCMSJSONEpisodes(_ subject: OnlineSourceSubject, rule: OnlineSourceRule, forceRefresh: Bool = false) async throws -> [OnlineSourceEpisode] {
        if !forceRefresh, let cached = macCMSEpisodeCache[subject.url.absoluteString], !cached.isEmpty {
            return cached
        }
        let body = try await page(subject.url, rule: rule, throttle: false)
        let response = try JSONDecoder().decode(MacCMSListResponse.self, from: Data(body.utf8))
        guard let item = response.list?.first else { return [] }
        let regex = try NSRegularExpression(
            pattern: rule.arguments.searchConfig.selectorChannelFormatFlattened?.matchEpisodeSortFromName
                ?? #"^(?:第\s*)?(?<ep>\d+(?:\.\d+)?)(?:\s*[话話集])?$"#
        )
        let episodes = Self.parseMacCMSEpisodes(from: item, subjectURL: subject.url, rule: rule, regex: regex)
        if !episodes.isEmpty {
            macCMSEpisodeCache[subject.url.absoluteString] = episodes
        }
        return episodes
    }

    func refreshedMacCMSEpisode(
        _ episode: OnlineSourceEpisode, subject: OnlineSourceSubject, rule: OnlineSourceRule
    ) async throws -> OnlineSourceEpisode? {
        let fresh = try await macCMSJSONEpisodes(subject, rule: rule, forceRefresh: true)
        let matches = fresh.filter {
            $0.channelID == episode.channelID && $0.channel == episode.channel
                && $0.position == episode.position && $0.number == episode.number && $0.title == episode.title
        }
        return matches.count == 1 ? matches.first : nil
    }

    private static func parseMacCMSEpisodes(
        from item: MacCMSVodItem,
        subjectURL: URL,
        rule: OnlineSourceRule,
        regex: NSRegularExpression
    ) -> [OnlineSourceEpisode] {
        let fromList = (item.vodPlayFrom ?? "").components(separatedBy: "$$$")
        let urlGroups = (item.vodPlayURL ?? "").components(separatedBy: "$$$")
        guard !urlGroups.isEmpty else { return [] }

        var channels: [(index: Int, name: String, pairs: [(title: String, url: URL)])] = []
        for (lineIndex, group) in urlGroups.enumerated() {
            let channelName: String
            if fromList.indices.contains(lineIndex) {
                let rawName = fromList[lineIndex].trimmingCharacters(in: .whitespacesAndNewlines)
                channelName = rawName.isEmpty ? "线路 \(lineIndex + 1)" : rawName
            } else {
                channelName = "线路 \(lineIndex + 1)"
            }
            var pairs: [(title: String, url: URL)] = []
            for rawEpisode in group.components(separatedBy: "#") {
                let trimmed = rawEpisode.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let parts = trimmed.split(separator: "$", maxSplits: 1, omittingEmptySubsequences: false)
                let title: String
                let urlText: String
                if parts.count == 2 {
                    title = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
                    urlText = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    title = "第\(pairs.count + 1)集"
                    urlText = trimmed
                }
                guard let mediaURL = URL(string: urlText),
                      let scheme = mediaURL.scheme?.lowercased(), ["http", "https"].contains(scheme),
                      mediaURL.user == nil, mediaURL.password == nil,
                      ["m3u8", "mp4"].contains(mediaURL.pathExtension.lowercased()) else {
                    continue
                }
                pairs.append((title: title.isEmpty ? "第\(pairs.count + 1)集" : title, url: mediaURL))
            }
            if !pairs.isEmpty {
                channels.append((index: lineIndex, name: channelName, pairs: pairs))
            }
        }

        // Drop low-res 1080zyk/yzzy fallback lines when any real direct stream channel exists.
        let hasHigherQualityChannel = channels.contains { channel in
            let lower = channel.name.lowercased()
            let host = channel.pairs.first?.url.host?.lowercased() ?? ""
            return !lower.contains("1080zyk") && !lower.contains("yzzy") && !host.contains("yzzy")
        }
        let filteredChannels = hasHigherQualityChannel
            ? channels.filter { channel in
                let lower = channel.name.lowercased()
                let host = channel.pairs.first?.url.host?.lowercased() ?? ""
                return !lower.contains("1080zyk") && !lower.contains("yzzy") && !host.contains("yzzy")
            }
            : channels

        // Prefer 1080p/direct M3U8 providers ahead of generic CDNs when multiple channels exist.
        let ordered = filteredChannels.sorted { lhs, rhs in
            Self.macCMSChannelPriority(lhs.name) < Self.macCMSChannelPriority(rhs.name)
        }

        var result: [OnlineSourceEpisode] = []
        var seen = Set<String>()
        for channel in ordered.prefix(12) {
            let channelID = OnlineSourceRule.identity(rule.id + "|" + subjectURL.absoluteString + "|line:" + String(channel.index))
            for (position, pair) in channel.pairs.prefix(1000).enumerated() {
                let identity = OnlineSourceRule.identity(channelID + "|" + pair.url.absoluteString)
                guard seen.insert(identity).inserted else { continue }
                let number = recognizedNumber(pair.title, regex: regex)
                result.append(.init(
                    id: identity,
                    number: number,
                    title: pair.title,
                    channel: channel.name,
                    url: pair.url,
                    channelID: channelID,
                    position: position,
                    numberingEvidence: number == nil ? nil : "rule-title-pattern-or-explicit-chinese"
                ))
            }
        }
        return result
    }

    private static func macCMSChannelPriority(_ name: String) -> Int {
        let lower = name.lowercased()
        if lower.contains("xiguam3u8") || lower.contains("modum3u8") || lower.contains("ffm3u8") { return 0 }
        if lower.contains("lzm3u8") { return 1 }
        if lower.contains("bfzy") || lower.contains("gsm3u8") || lower.contains("jinyingm3u8")
            || lower.contains("hym3u8") || lower.contains("dbm3u8") || lower.contains("ikm3u8") { return 2 }
        if lower.contains("1080zyk") || lower.contains("yzzy") { return 5 }
        return 3
    }
}
