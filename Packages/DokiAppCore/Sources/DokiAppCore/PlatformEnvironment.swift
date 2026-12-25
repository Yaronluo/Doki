import Foundation
import Security
import DokiCore
import DokiPlayback
#if os(iOS) && canImport(WidgetKit)
import WidgetKit
#endif
#if os(tvOS) && canImport(TVServices)
import TVServices
#endif

public struct ServiceCredentials: Codable, Sendable, Equatable {
    public var tmdb: String = ""
    public var dandanID: String = ""
    public var dandanSecret: String = ""
    public var tmdbRelayKey: String = ""

    public init(
        tmdb: String = "",
        dandanID: String = "",
        dandanSecret: String = "",
        tmdbRelayKey: String = ""
    ) {
        self.tmdb = tmdb
        self.dandanID = dandanID
        self.dandanSecret = dandanSecret
        self.tmdbRelayKey = tmdbRelayKey
    }

    private enum CodingKeys: String, CodingKey {
        case tmdb, dandanID, dandanSecret, tmdbRelayKey
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.tmdb = try container.decodeIfPresent(String.self, forKey: .tmdb) ?? ""
        self.dandanID = try container.decodeIfPresent(String.self, forKey: .dandanID) ?? ""
        self.dandanSecret = try container.decodeIfPresent(String.self, forKey: .dandanSecret) ?? ""
        self.tmdbRelayKey = try container.decodeIfPresent(String.self, forKey: .tmdbRelayKey) ?? ""
    }

    public var hasTMDB: Bool { !tmdb.isEmpty }
    public var hasDanmaku: Bool { !dandanID.isEmpty && !dandanSecret.isEmpty }
}

public typealias TVServiceCredentials = ServiceCredentials

// MARK: - Credentials

@MainActor
public protocol CredentialStore: AnyObject {
    var lastProvisioningError: String? { get set }
    #if DEBUG
    var testingNamespace: String? { get set }
    #endif
    func read(_ name: String) -> Data?
    func save(_ data: Data, name: String) throws
    func clear(_ name: String)
    @discardableResult func clearAll() -> Bool
    func services(importProvisioning: Bool) -> ServiceCredentials
}

public extension CredentialStore {
    var bangumiToken: String? {
        read("bangumi").flatMap { String(data: $0, encoding: .utf8) }
    }
}

@MainActor
public final class KeychainCredentialStore: CredentialStore {
    public static let tvShared = KeychainCredentialStore(servicePrefix: "com.doki.tv.direct")
    public static let iosShared = KeychainCredentialStore(servicePrefix: "com.doki.ios.direct")
    public static let macShared = KeychainCredentialStore(servicePrefix: "com.doki.mac.direct")

    public let servicePrefix: String
    public var lastProvisioningError: String?
    #if DEBUG
    public var testingNamespace: String?
    #endif

    public init(servicePrefix: String = "com.doki.direct") {
        self.servicePrefix = servicePrefix
    }

    private var service: String {
        #if DEBUG
        if let testingNamespace { return servicePrefix + ".test." + testingNamespace }
        #endif
        return servicePrefix
    }

    private func query(_ name: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name
        ]
    }

    @discardableResult
    public func clearAll() -> Bool {
        let status = SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ] as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    public func read(_ name: String) -> Data? {
        var query = query(name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    public func save(_ data: Data, name: String) throws {
        let base = query(name)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(base as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = base
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else {
                throw DirectServiceError("无法安全保存凭据（系统状态 \(added)）。")
            }
        } else if status != errSecSuccess {
            throw DirectServiceError("无法更新安全凭据（系统状态 \(status)）。")
        }
    }

    public func clear(_ name: String) {
        SecItemDelete(query(name) as CFDictionary)
    }

    /// One-shot Documents drop for simulator/dev hosts (mirrors `.doki-services.json`).
    /// File is deleted after a successful Keychain write; never log the token.
    @discardableResult
    public func importBangumiTokenProvisioningIfPresent() -> Bool {
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(".doki-bangumi-token")
        guard let data = try? Data(contentsOf: file) else { return false }
        do {
            guard data.count < 1024 else { throw DirectServiceError("本机 Bangumi 令牌配置过大。") }
            let token = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard token.count >= 16, token.count <= 512,
                  token.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
                throw DirectServiceError("本机 Bangumi 令牌格式无效。")
            }
            try save(Data(token.utf8), name: "bangumi")
            try FileManager.default.removeItem(at: file)
            lastProvisioningError = nil
            return true
        } catch {
            lastProvisioningError = (error as? any LocalizedError)?.errorDescription ?? "本机 Bangumi 令牌无法导入。"
            return false
        }
    }

    public func services(importProvisioning: Bool) -> ServiceCredentials {
        if importProvisioning {
            let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(".doki-services.json")
            if let data = try? Data(contentsOf: file) {
                do {
                    guard data.count < 16384 else { throw DirectServiceError("本机凭据配置过大。") }
                    let credentials = try JSONDecoder().decode(ServiceCredentials.self, from: data)
                    try save(JSONEncoder().encode(credentials), name: "services")
                    try FileManager.default.removeItem(at: file)
                    lastProvisioningError = nil
                } catch {
                    lastProvisioningError = (error as? any LocalizedError)?.errorDescription ?? "本机凭据配置无法导入。"
                }
            }
            _ = importBangumiTokenProvisioningIfPresent()
        }
        return read("services").flatMap { try? JSONDecoder().decode(ServiceCredentials.self, from: $0) } ?? .init()
    }
}

@MainActor
public final class InMemoryCredentialStore: CredentialStore {
    public var lastProvisioningError: String?
    #if DEBUG
    public var testingNamespace: String?
    #endif
    private var buckets: [String: [String: Data]] = [:]

    public init() {}

    private var activeBucketKey: String {
        #if DEBUG
        return testingNamespace ?? "__default__"
        #else
        return "__default__"
        #endif
    }

    public func read(_ name: String) -> Data? {
        buckets[activeBucketKey]?[name]
    }

    public func save(_ data: Data, name: String) throws {
        var bucket = buckets[activeBucketKey] ?? [:]
        bucket[name] = data
        buckets[activeBucketKey] = bucket
    }

    public func clear(_ name: String) {
        buckets[activeBucketKey]?.removeValue(forKey: name)
    }

    @discardableResult
    public func clearAll() -> Bool {
        buckets.removeValue(forKey: activeBucketKey)
        return true
    }

    public func services(importProvisioning: Bool) -> ServiceCredentials {
        read("services").flatMap { try? JSONDecoder().decode(ServiceCredentials.self, from: $0) } ?? .init()
    }
}

// MARK: - Artwork Cache & Routing

public protocol ArtworkCacheControlling: Sendable {
    @MainActor func installRouting(policy: BangumiRoutePolicy)
    @MainActor func resetHostPreference()
    @MainActor func prefetch(_ url: URL, pixelLimit: Int) async throws
    @MainActor func prefetch(_ url: URL, orientation: ArtworkOrientation) async throws
    @MainActor func prefetchTitleLogo(_ url: URL) async throws
    @MainActor func prefetchToDisk(_ url: URL) async
    @MainActor func clearMemoryCache()
}

public extension ArtworkCacheControlling {
    @MainActor func resetHostPreference() {}

    @MainActor
    func prefetch(_ url: URL) async throws {
        try await prefetch(url, pixelLimit: 1600)
    }
}

public struct NoopArtworkCacheController: ArtworkCacheControlling {
    public init() {}
    @MainActor public func installRouting(policy: BangumiRoutePolicy) {}
    @MainActor public func prefetch(_ url: URL, pixelLimit: Int) async throws {}
    @MainActor public func prefetch(_ url: URL, orientation: ArtworkOrientation) async throws {}
    @MainActor public func prefetchTitleLogo(_ url: URL) async throws {}
    @MainActor public func prefetchToDisk(_ url: URL) async {}
    @MainActor public func clearMemoryCache() {}
}

// MARK: - Resource Bundle

public protocol ResourceBundleProvider: Sendable {
    var shortVersion: String { get }
    var buildVersion: String { get }
    func url(forResource name: String, withExtension ext: String?, subdirectory: String?) -> URL?
}

public extension ResourceBundleProvider {
    func url(forResource name: String, withExtension ext: String?) -> URL? {
        url(forResource: name, withExtension: ext, subdirectory: nil)
    }
}

public struct MainBundleResourceProvider: ResourceBundleProvider {
    public init() {}

    public var shortVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
    }

    public var buildVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
    }

    public func url(forResource name: String, withExtension ext: String?, subdirectory: String?) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext, subdirectory: subdirectory)
    }
}

public struct DirectoryResourceBundleProvider: ResourceBundleProvider {
    public let rootURL: URL
    public let shortVersion: String
    public let buildVersion: String

    public init(rootURL: URL, shortVersion: String = "0.1.0", buildVersion: String = "1") {
        self.rootURL = rootURL
        self.shortVersion = shortVersion
        self.buildVersion = buildVersion
    }

    public func url(forResource name: String, withExtension ext: String?, subdirectory: String?) -> URL? {
        let filename = ext.map { "\($0.isEmpty ? name : "\(name).\($0)")" } ?? name
        let base = subdirectory.map { rootURL.appendingPathComponent($0, isDirectory: true) } ?? rootURL
        let direct = base.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        let fallback = rootURL.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }
}

// MARK: - Shared Snapshot Writer

public protocol SharedSnapshotWriter: Sendable {
    @discardableResult func saveTopShelfSnapshot(_ snapshot: TopShelfSnapshot) -> Bool
}

public struct AppGroupSnapshotWriter: SharedSnapshotWriter {
    public let groupIdentifier: String
    public let filename: String

    public init(
        groupIdentifier: String = DokiAppGroup.identifier,
        filename: String = DokiAppGroup.topShelfFilename
    ) {
        self.groupIdentifier = groupIdentifier
        self.filename = filename
    }

    public static var tvTopShelf: AppGroupSnapshotWriter { AppGroupSnapshotWriter() }

    public static var iosWidget: AppGroupSnapshotWriter {
        AppGroupSnapshotWriter(
            groupIdentifier: DokiAppGroup.iosIdentifier,
            filename: DokiAppGroup.widgetSnapshotFilename
        )
    }

    @discardableResult
    public func saveTopShelfSnapshot(_ snapshot: TopShelfSnapshot) -> Bool {
        let saved = DokiAppGroup.saveTopShelfSnapshot(
            snapshot,
            groupIdentifier: groupIdentifier,
            filename: filename
        )
        if saved {
            #if os(iOS) && canImport(WidgetKit)
            if groupIdentifier == DokiAppGroup.iosIdentifier {
                WidgetCenter.shared.reloadAllTimelines()
            }
            #elseif os(tvOS) && canImport(TVServices)
            if groupIdentifier == DokiAppGroup.tvIdentifier {
                TVTopShelfContentProvider.topShelfContentDidChange()
            }
            #endif
        }
        return saved
    }
}

public struct NoopSharedSnapshotWriter: SharedSnapshotWriter {
    public init() {}
    @discardableResult
    public func saveTopShelfSnapshot(_ snapshot: TopShelfSnapshot) -> Bool { true }
}

// MARK: - Transport & Media Inspector

public protocol BangumiTransportFactory: Sendable {
    func makeTransport() -> any BangumiTransport
}

public struct URLSessionBangumiTransportFactory: BangumiTransportFactory {
    public init() {}
    public func makeTransport() -> any BangumiTransport {
        URLSessionBangumiTransport()
    }
}

public protocol SourceMediaInspecting: Sendable {
    @MainActor func inspect(_ resolved: DirectResolvedAsset) async throws -> SourceMediaProbe
}

/// Requests a brief OS background execution window (e.g. `UIApplication.beginBackgroundTask`
/// on iOS/tvOS) so in-flight sync pushes finish cleanly when the user leaves the app.
@MainActor
public protocol BackgroundTaskRunning: AnyObject {
    func run(name: String, operation: @escaping @MainActor () async -> Void)
}

@MainActor
public final class NoopBackgroundTaskRunner: BackgroundTaskRunning {
    public init() {}
    public func run(name: String, operation: @escaping @MainActor () async -> Void) {
        Task { @MainActor in
            await operation()
        }
    }
}

// MARK: - Platform Environment

@MainActor
public struct PlatformEnvironment {
    public var credentialStore: any CredentialStore
    public var artworkCache: any ArtworkCacheControlling
    public var resources: any ResourceBundleProvider
    public var snapshotWriter: any SharedSnapshotWriter
    public var transportFactory: any BangumiTransportFactory
    public var mediaInspector: any SourceMediaInspecting
    public var clientTokenName: String
    public var builtInConfig: DokiBuiltInConfig
    public var platformID: String
    public var webKitResolver: (any WebKitMediaResolving)?
    public var backgroundTaskRunner: any BackgroundTaskRunning

    public init(
        credentialStore: any CredentialStore,
        artworkCache: any ArtworkCacheControlling,
        resources: any ResourceBundleProvider,
        snapshotWriter: any SharedSnapshotWriter,
        transportFactory: any BangumiTransportFactory,
        mediaInspector: any SourceMediaInspecting,
        clientTokenName: String,
        builtInConfig: DokiBuiltInConfig = .empty,
        platformID: String = "tvos",
        webKitResolver: (any WebKitMediaResolving)? = nil,
        backgroundTaskRunner: (any BackgroundTaskRunning)? = nil
    ) {
        self.credentialStore = credentialStore
        self.artworkCache = artworkCache
        self.resources = resources
        self.snapshotWriter = snapshotWriter
        self.transportFactory = transportFactory
        self.mediaInspector = mediaInspector
        self.clientTokenName = clientTokenName
        self.builtInConfig = builtInConfig
        self.platformID = platformID
        self.webKitResolver = webKitResolver
        self.backgroundTaskRunner = backgroundTaskRunner ?? NoopBackgroundTaskRunner()
    }

    public static func resolvedAppBuiltInConfig() -> DokiBuiltInConfig {
        #if DEBUG
        let process = ProcessInfo.processInfo
        if process.arguments.contains("--demo-builtin-services") {
            return DokiBuiltInConfig(
                profile: .personal,
                tmdbRelayHost: "tmdb.demo.invalid",
                tmdbRelayKey: "demo-key",
                danmakuRelayHost: "dandan.demo.invalid",
                danmakuRelayKey: "demo-key"
            )
        }
        let isUITestOrFixture = process.environment["DOKI_UI_TESTING"] == "1"
            || process.arguments.contains("--demo-fixtures")
            || process.environment["XCTestConfigurationFilePath"] != nil
        if isUITestOrFixture && process.environment["DOKI_USE_PROVISIONED_SERVICES"] != "1" {
            return .empty
        }
        #endif
        return DokiBuiltInConfig.loadBundled()
    }

    public static var defaultFactory: @MainActor () -> PlatformEnvironment = {
        PlatformEnvironment(
            credentialStore: KeychainCredentialStore.tvShared,
            artworkCache: NoopArtworkCacheController(),
            resources: MainBundleResourceProvider(),
            snapshotWriter: AppGroupSnapshotWriter(),
            transportFactory: URLSessionBangumiTransportFactory(),
            mediaInspector: NativeSourceMediaInspectorAdapter(),
            clientTokenName: DokiClientIdentity.defaultTokenName,
            builtInConfig: .empty
        )
    }

    public static func testing(
        credentials: InMemoryCredentialStore = .init(),
        resourceDirectory: URL? = nil,
        snapshotWriter: any SharedSnapshotWriter = NoopSharedSnapshotWriter(),
        transportFactory: any BangumiTransportFactory = URLSessionBangumiTransportFactory(),
        builtInConfig: DokiBuiltInConfig = .empty,
        platformID: String = "tvos",
        webKitResolver: (any WebKitMediaResolving)? = nil
    ) -> PlatformEnvironment {
        PlatformEnvironment(
            credentialStore: credentials,
            artworkCache: NoopArtworkCacheController(),
            resources: resourceDirectory.map { DirectoryResourceBundleProvider(rootURL: $0) }
                ?? MainBundleResourceProvider(),
            snapshotWriter: snapshotWriter,
            transportFactory: transportFactory,
            mediaInspector: NativeSourceMediaInspectorAdapter(),
            clientTokenName: DokiClientIdentity.defaultTokenName,
            builtInConfig: builtInConfig,
            platformID: platformID,
            webKitResolver: webKitResolver
        )
    }
}
