import Foundation
import DokiCore
import DokiAppCore

extension PlatformEnvironment {
    static func macOS() -> PlatformEnvironment {
        #if DEBUG
        let useInMemoryCredentials = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.arguments.contains("--demo-capture-offline")
        let credentials: any CredentialStore = useInMemoryCredentials
            ? InMemoryCredentialStore()
            : KeychainCredentialStore.macShared
        #else
        let credentials: any CredentialStore = KeychainCredentialStore.macShared
        #endif
        return PlatformEnvironment(
            credentialStore: credentials,
            artworkCache: PhoneMacArtworkCacheController(),
            resources: MainBundleResourceProvider(),
            snapshotWriter: NoopSharedSnapshotWriter(),
            transportFactory: URLSessionBangumiTransportFactory(),
            mediaInspector: NativeSourceMediaInspectorAdapter(),
            clientTokenName: DokiClientIdentity.defaultTokenName,
            builtInConfig: PlatformEnvironment.resolvedAppBuiltInConfig(),
            platformID: "macos",
            webKitResolver: WebKitMediaResolverAdapter()
        )
    }
}
