import Foundation
import DokiCore

/// Handles one proxied request. URLSession delivers bounded chunks on a serial
/// delegate queue; writing a chunk before accepting the next one supplies back
/// pressure without buffering an entire HLS segment.
///
/// A transfer can run on its own private session (used by tests) or on the
/// playback proxy's shared `MediaProxyHTTPClient` so HLS segments reuse the
/// same connection.
final class MediaProxyTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let validateHost: @Sendable (String) async throws -> Void
    private let requestForURL: @Sendable (URL) -> URLRequest
    private let onResponse: @Sendable (HTTPURLResponse) throws -> Void
    private let onData: @Sendable (Data) throws -> Void
    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private weak var httpClient: MediaProxyHTTPClient?
    private var continuation: CheckedContinuation<Void, any Error>?
    private var cancelled = false
    private var suspended = false
    // Accessed only on the serial delegate queue.
    private var failure: (any Error)?
    private var redirects = 0

    init(validateHost: @escaping @Sendable (String) async throws -> Void,
         requestForURL: @escaping @Sendable (URL) -> URLRequest,
         onResponse: @escaping @Sendable (HTTPURLResponse) throws -> Void,
         onData: @escaping @Sendable (Data) throws -> Void) {
        self.validateHost = validateHost; self.requestForURL = requestForURL
        self.onResponse = onResponse; self.onData = onData
    }

    /// Standalone transfer with its own ephemeral session. Kept for tests and
    /// for callers that need a one-off request.
    func run(_ request: URLRequest) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                lock.lock()
                guard !cancelled else {
                    lock.unlock(); continuation.resume(throwing: CancellationError()); return
                }
                let config = URLSessionConfiguration.ephemeral
                config.httpCookieStorage = nil; config.httpShouldSetCookies = false
                config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 3600
                let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
                let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
                self.continuation = continuation; self.session = session
                let task = session.dataTask(with: request)
                self.task = task
                task.resume()
                lock.unlock()
            }
        } onCancel: { self.cancel() }
    }

    /// Transfer on the playback session's shared client.
    func run(on client: MediaProxyHTTPClient, request: URLRequest) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                lock.lock()
                guard !cancelled else {
                    lock.unlock(); continuation.resume(throwing: CancellationError()); return
                }
                self.continuation = continuation
                self.httpClient = client
                lock.unlock()

                guard let task = client.createTask(self, request: request) else {
                    lock.lock()
                    self.continuation = nil
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                lock.lock()
                if self.cancelled {
                    let completion = self.continuation
                    self.continuation = nil
                    lock.unlock()
                    client.finish(task)
                    task.cancel()
                    completion?.resume(throwing: CancellationError())
                    return
                }
                self.task = task
                let shouldSuspend = self.suspended
                lock.unlock()
                if !shouldSuspend { task.resume() }
            }
        } onCancel: { self.cancel() }
    }

    func suspendReading() {
        lock.lock()
        guard !cancelled, !suspended else { lock.unlock(); return }
        suspended = true
        let activeTask = task
        lock.unlock()
        activeTask?.suspend()
    }

    func resumeReading() {
        lock.lock()
        guard !cancelled, suspended else { lock.unlock(); return }
        suspended = false
        let activeTask = task
        lock.unlock()
        activeTask?.resume()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let wasSuspended = suspended
        suspended = false
        let activeSession = session
        let activeTask = task
        lock.unlock()
        activeTask?.cancel()
        if wasSuspended {
            activeTask?.resume()
        }
        activeSession?.invalidateAndCancel()
    }

    /// Ensures transfers registered on a shared `MediaProxyHTTPClient` never
    /// leak their continuation if the client is invalidated before `URLSession`
    /// delivers `didCompleteWithError`.
    func abortForInvalidation() {
        lock.lock()
        cancelled = true
        let wasSuspended = suspended
        suspended = false
        let activeTask = task
        let completion = continuation
        continuation = nil
        self.task = nil
        lock.unlock()
        activeTask?.cancel()
        if wasSuspended {
            activeTask?.resume()
        }
        completion?.resume(throwing: CancellationError())
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw DirectServiceError("媒体响应无效。") }
            try onResponse(http)
            completionHandler(.allow)
        } catch { failure = error; completionHandler(.cancel) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do { try onData(data) }
        catch { failure = error; dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        redirects += 1
        guard redirects <= 3, let url = request.url,
              ["http", "https"].contains(url.scheme ?? ""), url.user == nil, url.password == nil,
              !(response.url?.scheme == "https" && url.scheme == "http"),
              let host = url.host else { completionHandler(nil); return }
        // Check BEFORE following. Rebuild headers for the new origin so a source
        // Cookie never rides URLSession's automatic cross-origin redirects.
        Task {
            do { try await validateHost(host); completionHandler(requestForURL(url)) }
            catch { completionHandler(nil) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        lock.lock()
        let completion = continuation
        continuation = nil
        let standaloneSession = self.session
        self.session = nil
        self.task = nil
        lock.unlock()
        // The shared client owns its session and unregisters this handler
        // after this method returns; only a standalone transfer closes its own.
        standaloneSession?.finishTasksAndInvalidate()
        if let error = failure ?? error { completion?.resume(throwing: error) }
        else { completion?.resume() }
    }
}
