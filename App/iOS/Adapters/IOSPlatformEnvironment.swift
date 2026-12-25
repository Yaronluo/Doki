import Foundation
import UIKit
import DokiCore
import DokiAppCore

@MainActor
private final class IOSBackgroundTaskRunner: BackgroundTaskRunning {
    func run(name: String, operation: @escaping @MainActor () async -> Void) {
        var taskID: UIBackgroundTaskIdentifier = .invalid
        taskID = UIApplication.shared.beginBackgroundTask(withName: name) {
            if taskID != .invalid {
                UIApplication.shared.endBackgroundTask(taskID)
                taskID = .invalid
            }
        }
        Task { @MainActor in
            await operation()
            if taskID != .invalid {
                UIApplication.shared.endBackgroundTask(taskID)
                taskID = .invalid
            }
        }
    }
}

extension PlatformEnvironment {
    static func iOS() -> PlatformEnvironment {
        PlatformEnvironment(
            credentialStore: KeychainCredentialStore.iosShared,
            artworkCache: PhoneMacArtworkCacheController(),
            resources: MainBundleResourceProvider(),
            snapshotWriter: AppGroupSnapshotWriter.iosWidget,
            transportFactory: URLSessionBangumiTransportFactory(),
            mediaInspector: NativeSourceMediaInspectorAdapter(),
            clientTokenName: DokiClientIdentity.defaultTokenName,
            builtInConfig: PlatformEnvironment.resolvedAppBuiltInConfig(),
            platformID: "ios",
            webKitResolver: WebKitMediaResolverAdapter(),
            backgroundTaskRunner: IOSBackgroundTaskRunner()
        )
    }
}
