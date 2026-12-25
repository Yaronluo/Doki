import Foundation
import Network
import Observation

@MainActor
@Observable
public final class NetworkState {
    public var online = false
    private let monitor = NWPathMonitor()

    public init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in self?.online = satisfied }
        }
        monitor.start(queue: DispatchQueue(label: "Doki.network-state"))
    }

    deinit { monitor.cancel() }
}

public typealias TVNetworkState = NetworkState
