import Foundation

/// One URLSession for the whole playback proxy.
///
/// The previous implementation created a URLSession per playlist/segment
/// request. URLSession sessions do not share connections with each other, so
/// every HLS segment paid a DNS lookup and a fresh TLS handshake; measured
/// handshakes for the catalog's CDNs are 0.4-1.7 seconds. A session-scoped
/// client lets the playlists, keys and segments reuse the same HTTP/2
/// connection.
final class MediaProxyHTTPClient: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let delegateQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "Doki.media-proxy.session"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private let lock = NSLock()
    private var handlers: [Int: MediaProxyTransfer] = [:]
    private var session: URLSession?
    private let metricsEnabled = ProcessInfo.processInfo.environment["DOKI_PROXY_METRICS"] == "1"

    override init() {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 3600
        config.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
    }

    func createTask(_ handler: MediaProxyTransfer, request: URLRequest) -> URLSessionDataTask? {
        lock.lock()
        guard let session else { lock.unlock(); return nil }
        let task = session.dataTask(with: request)
        handlers[task.taskIdentifier] = handler
        lock.unlock()
        return task
    }

    func finish(_ task: URLSessionTask?) {
        guard let task else { return }
        lock.lock()
        handlers.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
    }

    func invalidate() {
        let session: URLSession?
        let pending: [MediaProxyTransfer]
        lock.lock()
        session = self.session
        self.session = nil
        pending = Array(handlers.values)
        handlers.removeAll()
        lock.unlock()
        session?.invalidateAndCancel()
        pending.forEach { $0.abortForInvalidation() }
    }

    private func handler(for task: URLSessionTask) -> MediaProxyTransfer? {
        lock.lock()
        defer { lock.unlock() }
        return handlers[task.taskIdentifier]
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        handler(for: dataTask)?.urlSession(session, dataTask: dataTask, didReceive: response, completionHandler: completionHandler)
            ?? completionHandler(.cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handler(for: dataTask)?.urlSession(session, dataTask: dataTask, didReceive: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let handler = handler(for: task) else {
            completionHandler(nil)
            return
        }
        handler.urlSession(session, task: task, willPerformHTTPRedirection: response,
                           newRequest: request, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        handler(for: task)?.urlSession(session, task: task, didCompleteWithError: error)
        finish(task)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard metricsEnabled else { return }
        for transaction in metrics.transactionMetrics {
            let protocolName = transaction.networkProtocolName ?? "?"
            let reused = transaction.isReusedConnection ? "reused" : "new"
            let tls: String
            if let start = transaction.secureConnectionStartDate,
               let end = transaction.secureConnectionEndDate {
                tls = String(format: "%.0fms", end.timeIntervalSince(start) * 1000)
            } else {
                tls = "no-tls"
            }
            let connect: String
            if let start = transaction.connectStartDate,
               let end = transaction.connectEndDate {
                connect = String(format: "%.0fms", end.timeIntervalSince(start) * 1000)
            } else {
                connect = "no-connect"
            }
            NSLog("DOKI_PROXY protocol=%@ connection=%@ connect=%@ tls=%@ host=%@",
                  protocolName, reused, connect, tls, transaction.request.url?.host ?? "?")
        }
    }
}
