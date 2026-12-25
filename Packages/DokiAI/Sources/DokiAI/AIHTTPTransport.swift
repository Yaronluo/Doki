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
            completionHandler(nil)
            return
        }

        // Never allow HTTPS -> HTTP downgrade.
        if origScheme == "https" && targetScheme != "https" {
            completionHandler(nil)
            return
        }
        // Never allow a public host to redirect into private/loopback space (SSRF guard).
        if !AISourceURLSanitizer.isPrivateOrLoopbackHost(origHost)
            && AISourceURLSanitizer.isPrivateOrLoopbackHost(targetHost) {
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

public final class URLSessionAIHTTPTransport: AIHTTPTransport, @unchecked Sendable {
    private let session: URLSession
    private let ownsSession: Bool
    private let redirectGuard: AIRedirectGuardDelegate?

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
            self.ownsSession = false
            self.redirectGuard = nil
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 300
            config.waitsForConnectivity = false
            let guardDelegate = AIRedirectGuardDelegate()
            self.redirectGuard = guardDelegate
            self.session = URLSession(configuration: config, delegate: guardDelegate, delegateQueue: nil)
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
