#if os(macOS)
import Foundation
import os

/// Lightweight background main-thread stall detector for macOS.
///
/// Pings `DispatchQueue.main` on a background `.utility` timer every 500 ms.
/// If a ping stays unacknowledged past `stallThresholdSeconds` (default 1.5 s),
/// logs a sanitized diagnostic event via `os.Logger` so any future beachball
/// leaves actionable context (duration + last known UI phase) without touching
/// the blocked main thread.
final class MacMainThreadWatchdog: @unchecked Sendable {
    static let shared = MacMainThreadWatchdog()

    private let logger = Logger(subsystem: "com.doki.mac", category: "watchdog")
    private let queue = DispatchQueue(label: "Doki.mac.main-thread-watchdog", qos: .utility)
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var pingInFlight = false
    private var pingDispatchedAt: UInt64 = 0
    private var reportedCurrentStall = false
    private var contextLabel = "idle"
    private let stallThresholdSeconds: Double = 1.5

    private init() {}

    func startIfAllowed() {
        let env = ProcessInfo.processInfo.environment
        if env["DOKI_UI_TESTING"] == "1" || env["XCTestConfigurationFilePath"] != nil {
            return
        }
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--demo-capture-dir") || args.contains("--demo-fixtures") {
            return
        }

        queue.async { [self] in
            let alreadyRunning = lock.withLock { timer != nil }
            guard !alreadyRunning else { return }

            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now() + .seconds(2), repeating: .milliseconds(500), leeway: .milliseconds(100))
            source.setEventHandler { [weak self] in
                self?.tick()
            }
            lock.withLock {
                timer = source
                pingInFlight = false
                reportedCurrentStall = false
            }
            source.resume()
        }
    }

    func updateContext(_ label: String) {
        lock.withLock {
            contextLabel = label
        }
    }

    func stop() {
        queue.async { [self] in
            let active = lock.withLock { () -> DispatchSourceTimer? in
                let t = timer
                timer = nil
                pingInFlight = false
                reportedCurrentStall = false
                return t
            }
            active?.cancel()
        }
    }

    private func tick() {
        let now = DispatchTime.now().uptimeNanoseconds
        let state = lock.withLock { () -> (inFlight: Bool, dispatchedAt: UInt64, reported: Bool, context: String) in
            (pingInFlight, pingDispatchedAt, reportedCurrentStall, contextLabel)
        }

        if state.inFlight {
            let elapsed = Double(now &- state.dispatchedAt) / 1_000_000_000.0
            if elapsed >= stallThresholdSeconds, !state.reported {
                lock.withLock { reportedCurrentStall = true }
                logger.fault("Main thread unresponsive for \(elapsed, format: .fixed(precision: 2))s (context: \(state.context, privacy: .public))")
            }
            return
        }

        lock.withLock {
            pingInFlight = true
            pingDispatchedAt = now
            reportedCurrentStall = false
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let resolvedAt = DispatchTime.now().uptimeNanoseconds
            let report = self.lock.withLock { () -> (wasReported: Bool, elapsed: Double, context: String) in
                let elapsed = Double(resolvedAt &- self.pingDispatchedAt) / 1_000_000_000.0
                let wasReported = self.reportedCurrentStall
                let ctx = self.contextLabel
                self.pingInFlight = false
                self.reportedCurrentStall = false
                return (wasReported, elapsed, ctx)
            }
            if report.wasReported {
                self.logger.notice("Main thread recovered after \(report.elapsed, format: .fixed(precision: 2))s (context: \(report.context, privacy: .public))")
            }
        }
    }
}
#endif
