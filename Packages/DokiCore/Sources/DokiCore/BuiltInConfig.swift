import CryptoKit
import Foundation

/// Build-time embedded relay and personal-profile configuration.
///
/// The client never holds upstream TMDB or Dandanplay secrets; built-in
/// entries point at a Cloudflare Worker (`doki-relay`) that injects upstream
/// credentials and signatures server-side. Bangumi login tokens are never
/// embedded.
public struct DokiBuiltInConfig: Sendable, Equatable {
    public enum Profile: String, Codable, Sendable, Equatable {
        case none
        case personal
        case friends
        case `public`
    }

    public let profile: Profile
    public let tmdbRelayHost: String?
    public let tmdbRelayKey: String?
    public let danmakuRelayHost: String?
    public let danmakuRelayKey: String?
    public let bangumiCustomRoot: String?
    public let progressSyncServerURL: String?
    public let progressSyncToken: String?
    public let defaultSourceSubscriptionURL: String?
    public let defaultSourceSubscriptionName: String?

    public static let empty = DokiBuiltInConfig()
    public static let bundleResourceName = "DokiBuiltInConfig"
    public static let bundleResourceExtension = "bin"

    private static let magic: [UInt8] = [0x44, 0x4B, 0x42, 0x43] // "DKBC"
    private static let formatVersion: UInt8 = 0x01
    private static let saltLength = 32
    private static let headerLength = 4 + 1 + 32
    private static let maxPayloadBytes = 64 * 1024
    private static let pepper = Data("doki-built-in-config-v1-keystream-pepper".utf8)

    public init(
        profile: Profile = .none,
        tmdbRelayHost: String? = nil,
        tmdbRelayKey: String? = nil,
        danmakuRelayHost: String? = nil,
        danmakuRelayKey: String? = nil,
        bangumiCustomRoot: String? = nil,
        progressSyncServerURL: String? = nil,
        progressSyncToken: String? = nil,
        defaultSourceSubscriptionURL: String? = nil,
        defaultSourceSubscriptionName: String? = nil
    ) {
        self.profile = profile
        self.tmdbRelayHost = tmdbRelayHost.flatMap(TMDBImageRoute.normalizedRelayHost)
        self.tmdbRelayKey = Self.normalizedSecret(tmdbRelayKey)
        self.danmakuRelayHost = danmakuRelayHost.flatMap(Self.normalizedDanmakuRelayHost)
        self.danmakuRelayKey = Self.normalizedSecret(danmakuRelayKey)
        self.bangumiCustomRoot = bangumiCustomRoot.flatMap { BangumiRoute.custom($0)?.root }

        // Defense-in-depth: home SyncServer configuration is restricted solely
        // to the personal build profile.
        if profile == .personal,
           let rawURL = progressSyncServerURL,
           ProgressSyncConfiguration.validatedBaseURL(rawURL) != nil,
           let normalizedToken = Self.normalizedSecret(progressSyncToken) {
            self.progressSyncServerURL = ProgressSyncConfiguration.normalizeURLString(rawURL)
            self.progressSyncToken = normalizedToken
        } else {
            self.progressSyncServerURL = nil
            self.progressSyncToken = nil
        }

        // Default source aggregation subscription link is allowed across all
        // build profiles (personal / friends / public) when provided at build time.
        if let rawSub = defaultSourceSubscriptionURL,
           let validated = SourceSubscriptionURL.canonicalString(rawSub) {
            self.defaultSourceSubscriptionURL = validated
            let trimmedName = defaultSourceSubscriptionName?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.defaultSourceSubscriptionName = (trimmedName?.isEmpty == false) ? trimmedName : nil
        } else {
            self.defaultSourceSubscriptionURL = nil
            self.defaultSourceSubscriptionName = nil
        }
    }

    public var hasBuiltInTMDB: Bool { tmdbRelayHost != nil }
    public var hasBuiltInDanmaku: Bool { danmakuRelayHost != nil }
    public var hasBuiltInBangumiRoot: Bool { bangumiCustomRoot != nil }
    public var hasBuiltInSourceSubscription: Bool { defaultSourceSubscriptionURL != nil }
    public var hasBuiltInProgressSync: Bool {
        profile == .personal && progressSyncServerURL != nil && progressSyncToken != nil
    }

    public static func normalizedDanmakuRelayHost(_ raw: String) -> String? {
        guard let host = TMDBImageRoute.normalizedRelayHost(raw) else { return nil }
        if host == "dandanplay.net" || host.hasSuffix(".dandanplay.net") {
            return nil
        }
        return host
    }

    private static func normalizedSecret(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.count <= 512,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return nil
        }
        return trimmed
    }

    public static func loadBundled(from bundle: Bundle = .main) -> DokiBuiltInConfig {
        guard let url = bundle.url(
            forResource: bundleResourceName,
            withExtension: bundleResourceExtension
        ),
              let data = try? Data(contentsOf: url),
              let decoded = decode(data: data) else {
            return .empty
        }
        return decoded
    }

    public static func decode(data: Data) -> DokiBuiltInConfig? {
        guard data.count > headerLength,
              data.count <= headerLength + maxPayloadBytes,
              Array(data.prefix(4)) == magic,
              data[data.startIndex + 4] == formatVersion else {
            return nil
        }

        let saltStart = data.startIndex + 5
        let saltEnd = saltStart + saltLength
        let salt = data[saltStart..<saltEnd]
        let ciphertext = data[saltEnd...]
        let plaintext = xorTransform(ciphertext, salt: salt)

        guard let payload = try? JSONDecoder().decode(WirePayload.self, from: plaintext) else {
            return nil
        }
        let profile = Profile(rawValue: payload.profile ?? "") ?? .none
        return DokiBuiltInConfig(
            profile: profile,
            tmdbRelayHost: payload.tmdbRelayHost,
            tmdbRelayKey: payload.tmdbRelayKey,
            danmakuRelayHost: payload.danmakuRelayHost,
            danmakuRelayKey: payload.danmakuRelayKey,
            bangumiCustomRoot: payload.bangumiCustomRoot,
            progressSyncServerURL: payload.progressSyncServerURL,
            progressSyncToken: payload.progressSyncToken,
            defaultSourceSubscriptionURL: payload.defaultSourceSubscriptionURL,
            defaultSourceSubscriptionName: payload.defaultSourceSubscriptionName
        )
    }

    public static func encode(_ config: DokiBuiltInConfig, salt: Data? = nil) -> Data? {
        let effectiveSalt: Data
        if let salt {
            guard salt.count == saltLength else { return nil }
            effectiveSalt = salt
        } else {
            var bytes = [UInt8](repeating: 0, count: saltLength)
            for index in bytes.indices {
                bytes[index] = UInt8.random(in: 0...255)
            }
            effectiveSalt = Data(bytes)
        }

        let payload = WirePayload(
            profile: config.profile.rawValue,
            tmdbRelayHost: config.tmdbRelayHost,
            tmdbRelayKey: config.tmdbRelayKey,
            danmakuRelayHost: config.danmakuRelayHost,
            danmakuRelayKey: config.danmakuRelayKey,
            bangumiCustomRoot: config.bangumiCustomRoot,
            progressSyncServerURL: config.profile == .personal ? config.progressSyncServerURL : nil,
            progressSyncToken: config.profile == .personal ? config.progressSyncToken : nil,
            defaultSourceSubscriptionURL: config.defaultSourceSubscriptionURL,
            defaultSourceSubscriptionName: config.defaultSourceSubscriptionName
        )
        guard let json = try? JSONEncoder().encode(payload),
              json.count <= maxPayloadBytes else {
            return nil
        }

        var output = Data()
        output.reserveCapacity(headerLength + json.count)
        output.append(contentsOf: magic)
        output.append(formatVersion)
        output.append(effectiveSalt)
        output.append(xorTransform(json, salt: effectiveSalt))
        return output
    }

    private static func xorTransform<C: Collection>(_ input: C, salt: Data) -> Data where C.Element == UInt8 {
        var result = Data()
        result.reserveCapacity(input.count)
        var blockIndex: UInt32 = 0
        var keyBlock: [UInt8] = []
        var offsetInBlock = 32

        for byte in input {
            if offsetInBlock >= keyBlock.count {
                var digestInput = Data()
                digestInput.reserveCapacity(salt.count + pepper.count + 4)
                digestInput.append(salt)
                digestInput.append(pepper)
                var bigEndianIndex = blockIndex.bigEndian
                withUnsafeBytes(of: &bigEndianIndex) { digestInput.append(contentsOf: $0) }
                keyBlock = Array(SHA256.hash(data: digestInput))
                blockIndex &+= 1
                offsetInBlock = 0
            }
            result.append(byte ^ keyBlock[offsetInBlock])
            offsetInBlock += 1
        }
        return result
    }

    private struct WirePayload: Codable {
        let profile: String?
        let tmdbRelayHost: String?
        let tmdbRelayKey: String?
        let danmakuRelayHost: String?
        let danmakuRelayKey: String?
        let bangumiCustomRoot: String?
        let progressSyncServerURL: String?
        let progressSyncToken: String?
        let defaultSourceSubscriptionURL: String?
        let defaultSourceSubscriptionName: String?
    }
}
