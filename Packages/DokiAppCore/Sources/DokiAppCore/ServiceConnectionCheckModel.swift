import Foundation
import Observation
import DokiCore

/// State for the explicit, read-only "check connection" action on the services
/// pages.
///
/// Three rules are enforced here rather than in a view:
/// 1. every check is bounded (a request that hangs cannot leave the page
///    "checking" forever);
/// 2. a check can be cancelled, and a cancelled check never publishes a result;
/// 3. a result is only published if the saved configuration still has the
///    revision the user checked. A slow answer for an old token can therefore
///    never be shown as the state of the newly saved token.
@MainActor
@Observable
public final class ServiceConnectionCheckModel {
    public enum Service: String, CaseIterable, Identifiable, Sendable {
        case tmdb
        case danmaku

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .tmdb: "TMDB 图片"
            case .danmaku: "弹弹play"
            }
        }
    }

    public enum State: Equatable {
        case idle
        case checking
        case result(ServiceCheckResult)
    }

    /// Bounds in seconds; a real network check normally finishes well inside it.
    public static let defaultTimeout: TimeInterval = 12

    public private(set) var states: [Service: State] = [:]
    @ObservationIgnored private var tasks: [Service: Task<Void, Never>] = [:]
    @ObservationIgnored public let timeout: TimeInterval

    public init(timeout: TimeInterval = ServiceConnectionCheckModel.defaultTimeout) {
        self.timeout = timeout
    }

    public func state(_ service: Service) -> State { states[service] ?? .idle }

    public func isChecking(_ service: Service) -> Bool { state(service) == .checking }

    /// Runs one bounded, cancellable check.
    ///
    /// - Parameters:
    ///   - revision: the credential revision the user asked to check.
    ///   - currentRevision: re-read after the request returns.
    ///   - operation: performs the read-only request.
    public func check(
        _ service: Service,
        revision: Int,
        currentRevision: @escaping @MainActor () -> Int,
        operation: @escaping @Sendable () async throws -> ServiceCheckResult
    ) {
        cancel(service)
        states[service] = .checking
        let timeout = self.timeout
        tasks[service] = Task { [weak self] in
            let outcome: Result<ServiceCheckResult, any Error> = await Self.bounded(seconds: timeout, operation)
            guard let self, !Task.isCancelled else { return }
            // A newer save invalidated what was being checked.
            guard currentRevision() == revision else {
                if self.states[service] == .checking { self.states[service] = .idle }
                return
            }
            switch outcome {
            case .success(let result):
                self.states[service] = .result(result)
            case .failure(let error):
                if error is CancellationError { return }
                if error is CheckTimeout { self.states[service] = .result(.timedOut(seconds: timeout)) }
                else { self.states[service] = .result(.failure(error)) }
            }
            self.tasks[service] = nil
        }
    }

    public func cancel(_ service: Service) {
        tasks[service]?.cancel()
        tasks[service] = nil
        if states[service] == .checking { states[service] = .idle }
    }

    public func cancelAll() {
        for service in Service.allCases { cancel(service) }
    }

    /// Saved credentials changed. In-flight checks are cancelled and their
    /// results are dropped so the page never mixes two configurations.
    public func invalidate() {
        cancelAll()
        states.removeAll()
    }

    private struct CheckTimeout: Error {}

    private static func bounded(
        seconds: TimeInterval,
        _ operation: @escaping @Sendable () async throws -> ServiceCheckResult
    ) async -> Result<ServiceCheckResult, any Error> {
        await withTaskGroup(of: Result<ServiceCheckResult, any Error>.self) { group in
            group.addTask {
                do { return .success(try await operation()) }
                catch { return .failure(error) }
            }
            group.addTask {
                do {
                    try await Task.sleep(for: .seconds(seconds))
                    return .failure(CheckTimeout())
                } catch {
                    return .failure(error)
                }
            }
            let first = await group.next() ?? .failure(CheckTimeout())
            group.cancelAll()
            return first
        }
    }
}
