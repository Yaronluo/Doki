import Foundation

public struct AIHTTPResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }
}

public struct AIHTTPStreamResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let chunks: AsyncThrowingStream<Data, any Error>

    public init(
        statusCode: Int,
        headers: [String: String] = [:],
        chunks: AsyncThrowingStream<Data, any Error>
    ) {
        self.statusCode = statusCode
        self.headers = headers
        self.chunks = chunks
    }
}

public protocol AIHTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> AIHTTPResponse
    func stream(for request: URLRequest) async throws -> AIHTTPStreamResponse
}

private final class AIRedirectGuardDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private static let maxRedirects = 3
    private static let sensitiveHeaders: [String] = [
        "Authorization",
        "x-api-key",
        "x-goog-api-key",
        "Cookie"
    ]

    private let lock = NSLock()
    private var hopCounts: [Int: Int] = [:]
    private var blockedReasons: [Int: String] = [:]

    func takeBlockedReason(for taskIdentifier: Int) -> String? {
        lock.withLock { blockedReasons.removeValue(forKey: taskIdentifier) }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let hops: Int = lock.withLock {
            let next = (hopCounts[task.taskIdentifier] ?? 0) + 1
            hopCounts[task.taskIdentifier] = next
            return next
        }
        guard hops <= Self.maxRedirects else {
            lock.withLock { blockedReasons[task.taskIdentifier] = "重定向超过 3 次安全上限，已中止请求。" }
            completionHandler(nil)
            return
        }

        guard let originalURL = task.originalRequest?.url ?? response.url,
              let targetURL = request.url,
              let origScheme = originalURL.scheme?.lowercased(),
              let targetScheme = targetURL.scheme?.lowercased(),
              let origHost = originalURL.host?.lowercased(),
              let targetHost = targetURL.host?.lowercased(),
              !targetHost.isEmpty else {
            lock.withLock { blockedReasons[task.taskIdentifier] = "重定向目标地址无效，已中止请求。" }
            completionHandler(nil)
            return
        }

        // Never allow HTTPS -> HTTP downgrade.
        if origScheme == "https" && targetScheme != "https" {
            lock.withLock { blockedReasons[task.taskIdentifier] = "安全策略已拦截 HTTPS 降级至 HTTP 的重定向。" }
            completionHandler(nil)
            return
        }
        // Never allow a public host to redirect into private/loopback space (SSRF guard).
        if !AISourceURLSanitizer.isPrivateOrLoopbackHost(origHost)
            && AISourceURLSanitizer.isPrivateOrLoopbackHost(targetHost) {
            lock.withLock { blockedReasons[task.taskIdentifier] = "安全策略已拦截指向内网或回环地址的重定向。" }
            completionHandler(nil)
            return
        }

        let sameOrigin = origScheme == targetScheme
            && origHost == targetHost
            && (originalURL.port == targetURL.port)

        if sameOrigin {
            completionHandler(request)
            return
        }

        // Reject cross-origin redirects that would replay a POST body (e.g. 307/308 containing JSON `api_key`).
        if request.httpMethod?.uppercased() == "POST", request.httpBody != nil {
            lock.withLock { blockedReasons[task.taskIdentifier] = "安全策略已拦截跨源 POST 重定向，请检查接口地址是否填写正确。" }
            completionHandler(nil)
            return
        }

        // Strip all credential / API-key headers on cross-origin redirects.
        var sanitized = request
        for header in Self.sensitiveHeaders {
            sanitized.setValue(nil, forHTTPHeaderField: header)
        }
        completionHandler(sanitized)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        _ = lock.withLock {
            hopCounts.removeValue(forKey: task.taskIdentifier)
        }
    }
}

/// Chunk-oriented `URLSessionDataDelegate` that delivers raw network `Data` buffers directly
/// to an `AsyncThrowingStream` (zero per-byte async suspension overhead) while enforcing the
/// same redirect & SSRF security policy.
private final class AIStreamingSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct ActiveStream {
        var headerContinuation: CheckedContinuation<AIHTTPStreamResponse, any Error>?
        var chunkContinuation: AsyncThrowingStream<Data, any Error>.Continuation?
    }

    private let redirectGuard = AIRedirectGuardDelegate()
    private let lock = NSLock()
    private var streams: [Int: ActiveStream] = [:]

    func register(taskID: Int, headerContinuation: CheckedContinuation<AIHTTPStreamResponse, any Error>) {
        lock.withLock {
            streams[taskID] = ActiveStream(headerContinuation: headerContinuation, chunkContinuation: nil)
        }
    }

    func unregister(taskID: Int) {
        let removed: ActiveStream? = lock.withLock {
            streams.removeValue(forKey: taskID)
        }
        removed?.headerContinuation?.resume(throwing: AIError.cancelled)
        removed?.chunkContinuation?.finish(throwing: AIError.cancelled)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        redirectGuard.urlSession(
            session,
            task: task,
            willPerformHTTPRedirection: response,
            newRequest: request,
            completionHandler: completionHandler
        )
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let taskID = dataTask.taskIdentifier
        if let blocked = redirectGuard.takeBlockedReason(for: taskID) {
            let headerCont: CheckedContinuation<AIHTTPStreamResponse, any Error>? = lock.withLock {
                streams.removeValue(forKey: taskID)?.headerContinuation
            }
            headerCont?.resume(throwing: AIError.networkFailure(blocked))
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            let headerCont: CheckedContinuation<AIHTTPStreamResponse, any Error>? = lock.withLock {
                streams.removeValue(forKey: taskID)?.headerContinuation
            }
            headerCont?.resume(throwing: AIError.networkFailure("服务器未返回有效的 HTTP 响应。"))
            completionHandler(.cancel)
            return
        }

        var normalizedHeaders: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let k = key as? String {
                normalizedHeaders[k.lowercased()] = String(describing: value)
            }
        }

        var chunkCont: AsyncThrowingStream<Data, any Error>.Continuation?
        let stream = AsyncThrowingStream<Data, any Error> { continuation in
            chunkCont = continuation
            continuation.onTermination = { [weak dataTask] _ in
                dataTask?.cancel()
            }
        }

        let headerCont: CheckedContinuation<AIHTTPStreamResponse, any Error>? = lock.withLock {
            guard var entry = streams[taskID] else { return nil }
            let cont = entry.headerContinuation
            entry.headerContinuation = nil
            entry.chunkContinuation = chunkCont
            streams[taskID] = entry
            return cont
        }

        guard let headerCont else {
            completionHandler(.cancel)
            return
        }
        headerCont.resume(
            returning: AIHTTPStreamResponse(
                statusCode: http.statusCode,
                headers: normalizedHeaders,
                chunks: stream
            )
        )
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !data.isEmpty else { return }
        let chunkCont: AsyncThrowingStream<Data, any Error>.Continuation? = lock.withLock {
            streams[dataTask.taskIdentifier]?.chunkContinuation
        }
        chunkCont?.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let taskID = task.taskIdentifier
        redirectGuard.urlSession(session, task: task, didCompleteWithError: error)
        let blockedReason = redirectGuard.takeBlockedReason(for: taskID)
        let entry: ActiveStream? = lock.withLock {
            streams.removeValue(forKey: taskID)
        }
        guard let entry else { return }

        if let blockedReason {
            let err = AIError.networkFailure(blockedReason)
            entry.headerContinuation?.resume(throwing: err)
            entry.chunkContinuation?.finish(throwing: err)
            return
        }

        if let error {
            let mapped: AIError
            if let urlErr = error as? URLError, urlErr.code == .cancelled {
                mapped = .cancelled
            } else if error is CancellationError {
                mapped = .cancelled
            } else {
                mapped = .networkFailure(error.localizedDescription)
            }
            entry.headerContinuation?.resume(throwing: mapped)
            entry.chunkContinuation?.finish(throwing: mapped)
        } else {
            entry.headerContinuation?.resume(throwing: AIError.networkFailure("服务器提前关闭了连接。"))
            entry.chunkContinuation?.finish()
        }
    }
}

public final class URLSessionAIHTTPTransport: AIHTTPTransport, @unchecked Sendable {
    private let session: URLSession
    private let ownsSession: Bool
    private let streamDelegate: AIStreamingSessionDelegate?

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
            self.ownsSession = false
            self.streamDelegate = nil
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 300
            config.waitsForConnectivity = false
            let delegate = AIStreamingSessionDelegate()
            self.streamDelegate = delegate
            self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            self.ownsSession = true
        }
    }

    deinit {
        if ownsSession {
            session.invalidateAndCancel()
        }
    }

    public func data(for request: URLRequest) async throws -> AIHTTPResponse {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AIError.networkFailure("服务器未返回有效的 HTTP 响应。")
            }
            if (300..<400).contains(http.statusCode), ownsSession {
                throw AIError.networkFailure("安全策略已拦截重定向（HTTP \(http.statusCode)），请检查接口地址是否填写正确。")
            }
            return AIHTTPResponse(
                statusCode: http.statusCode,
                headers: Self.normalizeHeaders(http.allHeaderFields),
                body: data
            )
        } catch let error as AIError {
            throw error
        } catch is CancellationError {
            throw AIError.cancelled
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw AIError.cancelled
        } catch {
            throw AIError.networkFailure(error.localizedDescription)
        }
    }

    public func stream(for request: URLRequest) async throws -> AIHTTPStreamResponse {
        if let streamDelegate {
            let dataTask = session.dataTask(with: request)
            let taskID = dataTask.taskIdentifier
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    streamDelegate.register(taskID: taskID, headerContinuation: continuation)
                    dataTask.resume()
                }
            } onCancel: {
                dataTask.cancel()
                streamDelegate.unregister(taskID: taskID)
            }
        }

        // Fallback when caller injected a custom `URLSession` (e.g. URLProtocol tests).
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AIError.networkFailure("服务器未返回有效的 HTTP 响应。")
            }
            let headers = Self.normalizeHeaders(http.allHeaderFields)
            let stream = AsyncThrowingStream<Data, any Error> { continuation in
                let task = Task {
                    do {
                        var pending = Data()
                        pending.reserveCapacity(1024)
                        for try await byte in bytes {
                            try Task.checkCancellation()
                            pending.append(byte)
                            if byte == 0x0A || pending.count >= 512 {
                                continuation.yield(pending)
                                pending.removeAll(keepingCapacity: true)
                            }
                        }
                        if !pending.isEmpty {
                            continuation.yield(pending)
                        }
                        continuation.finish()
                    } catch is CancellationError {
                        continuation.finish(throwing: AIError.cancelled)
                    } catch let urlError as URLError where urlError.code == .cancelled {
                        continuation.finish(throwing: AIError.cancelled)
                    } catch {
                        continuation.finish(throwing: AIError.networkFailure(error.localizedDescription))
                    }
                }
                continuation.onTermination = { _ in
                    task.cancel()
                }
            }
            return AIHTTPStreamResponse(statusCode: http.statusCode, headers: headers, chunks: stream)
        } catch let error as AIError {
            throw error
        } catch is CancellationError {
            throw AIError.cancelled
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw AIError.cancelled
        } catch {
            throw AIError.networkFailure(error.localizedDescription)
        }
    }

    private static func normalizeHeaders(_ fields: [AnyHashable: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in fields {
            if let k = key as? String {
                result[k.lowercased()] = String(describing: value)
            }
        }
        return result
    }
}
