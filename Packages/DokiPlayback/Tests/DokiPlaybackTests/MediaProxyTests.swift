import Foundation
import Testing
import DokiCore
@testable import DokiPlayback

struct MediaProxyTests {
    private let base = URL(string: "https://cdn.example/path/master.m3u8")!

    private func proxy(_ url: URL) -> URL? {
        guard let host = url.host else { return nil }
        let data = Data(url.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return URL(string: "http://127.0.0.1:9999/s/token/\(data)?host=\(host)")
    }

    @Test func rewritesVariantSegmentsKeysAndMaps() {
        let playlist = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=1280000,RESOLUTION=1280x720
        https://cdn.example/path/720.m3u8
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="zh",URI="audio.m3u8"
        """
        let output = HLSPlaylistRewriter.rewrite(playlist, baseURL: base, makeProxyURL: proxy)
        #expect(output.contains("http://127.0.0.1:9999/s/token/"))
        #expect(output.contains("URI=\"http://127.0.0.1:9999/s/token/"))
        #expect(!output.contains("https://cdn.example/path/720.m3u8"))
        #expect(output.contains("#EXTM3U"))
    }

    @Test func rewritesMediaPlaylistKeyAndMapRelativeToFinalURL() {
        let playlist = """
        #EXTM3U
        #EXT-X-MAP:URI="init.mp4"
        #EXT-X-KEY:METHOD=AES-128,URI="key.bin"
        #EXTINF:4,
        seg-1.ts
        """
        let output = HLSPlaylistRewriter.rewrite(playlist, baseURL: URL(string: "https://cdn.example/path/index.m3u8")!, makeProxyURL: proxy)
        #expect(output.contains("URI=\"http://127.0.0.1:9999/s/token/"))
        #expect(!output.contains("URI=\"key.bin\""))
        #expect(output.contains("seg-1.ts") == false)
        #expect(output.contains("http://127.0.0.1:9999/s/token/"))
    }

    @Test func leavesNonHTTPAndUnknownTagsAlone() {
        let playlist = """
        #EXTM3U
        #EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://key"
        #EXT-X-CUSTOM:URI="relative"
        #EXT-X-ENDLIST
        """
        let output = HLSPlaylistRewriter.rewrite(playlist, baseURL: base, makeProxyURL: proxy)
        #expect(output.contains("skd://key"))
        #expect(output.contains("#EXT-X-CUSTOM:URI=\"relative\""))
        #expect(output.contains("#EXT-X-ENDLIST"))
    }
}

import Network

private final class PortGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UInt16, any Error>?

    init(_ continuation: CheckedContinuation<UInt16, any Error>) {
        self.continuation = continuation
    }

    func succeed(_ port: UInt16) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: port)
    }

    func fail(_ error: any Error) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(throwing: error)
    }
}

private final class LocalHTTPServer: @unchecked Sendable {
    struct Response {
        let status: Int
        let contentType: String
        let body: Data
        var extra: [String: String] = [:]
        var bodyDelay: TimeInterval = 0
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "Doki.test-origin")
    private let handler: @Sendable (String, [String: String]) -> Response
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var port: UInt16 = 0

    init(handler: @escaping @Sendable (String, [String: String]) -> Response) throws {
        self.handler = handler
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            let gate = PortGate(continuation)
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard let port = self?.listener.port?.rawValue else {
                        gate.fail(DirectServiceError("test listener has no port"))
                        return
                    }
                    self?.port = port
                    gate.succeed(port)
                case .failed(let error):
                    gate.fail(error)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
    }

    private func accept(_ connection: NWConnection) {
        connections[ObjectIdentifier(connection)] = connection
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] data, _, isComplete, _ in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            guard let range = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete { connection.cancel() } else { self.receive(connection, buffer: buffer) }
                return
            }
            let header = buffer.subdata(in: 0..<range.lowerBound)
            let text = String(decoding: header, as: UTF8.self)
            let lines = text.components(separatedBy: "\r\n")
            let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let isHEAD = lines.first?.uppercased().hasPrefix("HEAD ") == true
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            let response = self.handler(path, headers)
            let body = response.body
            let extra = response.extra.map { "\($0.key): \($0.value)\r\n" }.joined()
            let head = "HTTP/1.1 \(response.status) OK\r\nContent-Type: \(response.contentType)\r\nContent-Length: \(body.count)\r\n\(extra)Connection: close\r\n\r\n"
            if isHEAD {
                connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in connection.cancel() })
            } else if response.bodyDelay > 0 {
                let prefix = Data(body.prefix(4096))
                connection.send(content: Data(head.utf8) + prefix, completion: .contentProcessed { _ in })
                let remaining = Data(body.dropFirst(prefix.count))
                self.queue.asyncAfter(deadline: .now() + response.bodyDelay) {
                    connection.send(content: remaining, completion: .contentProcessed { _ in connection.cancel() })
                }
            } else {
                var payload = Data(head.utf8); payload.append(body)
                connection.send(content: payload, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
}

private final class HeaderRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: [String: String]] = [:]

    func record(_ path: String, _ headers: [String: String]) {
        lock.lock(); values[path] = headers; lock.unlock()
    }

    func snapshot() -> [String: [String: String]] {
        lock.lock(); defer { lock.unlock() }
        return values
    }
}

struct MediaProxyIntegrationTests {
    @Test func preCancelledTransferDoesNotContactTheOrigin() async throws {
        let seen = HeaderRecorder()
        let origin = try LocalHTTPServer { path, headers in
            seen.record(path, headers)
            return .init(status: 200, contentType: "video/mp2t", body: Data([1]))
        }
        let port = try await origin.start(); defer { origin.stop() }
        let transfer = MediaProxyTransfer(validateHost: { _ in }, requestForURL: { URLRequest(url: $0) },
                                          onResponse: { _ in }, onData: { _ in })
        transfer.cancel()
        await #expect(throws: CancellationError.self) {
            try await transfer.run(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/cancelled.ts")!))
        }
        #expect(seen.snapshot().isEmpty)
    }

    @Test func playlistCredentialsAreRejectedBeforeSendingAChildRequest() async throws {
        let seen = HeaderRecorder()
        let origin = try LocalHTTPServer { path, headers in
            seen.record(path, headers)
            return .init(status: 200, contentType: "application/vnd.apple.mpegurl", body: Data("#EXTM3U\n#EXTINF:4,\nhttp://synthetic:synthetic@cdn.example/segment.ts\n".utf8))
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(assetURL: URL(string: "http://127.0.0.1:\(port)/master.m3u8")!, headers: [:], validateHost: { _ in })
        defer { proxy.stop() }
        let (data, _) = try await URLSession.shared.data(from: proxy.localURL)
        let child = try #require(String(decoding: data, as: UTF8.self).split(separator: "\n").first { $0.hasPrefix("http") })
        let (_, response) = try await URLSession.shared.data(from: URL(string: String(child))!)
        #expect((response as? HTTPURLResponse)?.statusCode == 403)
        #expect(seen.snapshot().count == 1)
    }

    @Test func hlsSegmentArrivesBeforeTheWholeResponse() async throws {
        let origin = try LocalHTTPServer { _, _ in
            .init(status: 200, contentType: "video/mp2t", body: Data(repeating: 9, count: 128 * 1024), bodyDelay: 2)
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(assetURL: URL(string: "http://127.0.0.1:\(port)/segment.ts")!, headers: [:], validateHost: { _ in })
        defer { proxy.stop() }
        let start = Date()
        let (bytes, _) = try await URLSession.shared.bytes(from: proxy.localURL)
        var received = 0
        for try await _ in bytes {
            received += 1
            if received == 1024 { break }
        }
        bytes.task.cancel()
        #expect(received == 1024)
        #expect(Date().timeIntervalSince(start) < 1.5, "A slow segment must not block the first media bytes")
    }

    @Test func redirectIsValidatedBeforeAnyPrivateRequest() async throws {
        let seen = HeaderRecorder()
        let origin = try LocalHTTPServer { path, headers in
            seen.record(path, headers)
            return .init(status: 302, contentType: "text/plain", body: Data(), extra: ["Location": "http://forbidden.example/private.mp4"])
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(assetURL: URL(string: "http://127.0.0.1:\(port)/video.mp4")!, headers: ["Cookie": "source=value"], validateHost: { host in
            if host == "forbidden.example" { throw DirectServiceError("blocked") }
        })
        defer { proxy.stop() }
        // Use a client that refuses the returned redirect too. The upstream
        // validator must prevent the proxy itself from following it.
        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config, delegate: NoTestRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (_, response) = try await session.data(from: proxy.localURL)
        #expect((response as? HTTPURLResponse)?.statusCode == 302)
        #expect(seen.snapshot()["/video.mp4"]?["cookie"] == "source=value")
        #expect(seen.snapshot()["/private.mp4"] == nil)
    }

    @Test func allowedCrossHostRedirectRebuildsHeadersWithoutCookie() async throws {
        let seen = HeaderRecorder()
        let destination = try LocalHTTPServer { path, headers in
            seen.record(path, headers)
            return .init(status: 200, contentType: "video/mp4", body: Data([1, 2, 3]))
        }
        let destinationPort = try await destination.start(); defer { destination.stop() }
        let origin = try LocalHTTPServer { _, _ in
            .init(status: 302, contentType: "text/plain", body: Data(), extra: ["Location": "http://localhost:\(destinationPort)/final.mp4"])
        }
        let originPort = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(assetURL: URL(string: "http://127.0.0.1:\(originPort)/media.mp4")!, headers: ["Cookie": "source=value", "User-Agent": "Synthetic"], validateHost: { _ in })
        defer { proxy.stop() }
        let (body, response) = try await URLSession.shared.data(from: proxy.localURL)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(body == Data([1, 2, 3]))
        #expect(seen.snapshot()["/final.mp4"]?["cookie"] == nil)
        #expect(seen.snapshot()["/final.mp4"]?["user-agent"] == "Synthetic")
    }

    @Test func progressiveMP4PreservesHeadLengthAndExactOpenEndedRange() async throws {
        let seen = HeaderRecorder()
        let chunk = Data(repeating: 7, count: 1024 * 1024)
        let origin = try LocalHTTPServer { path, headers in
            seen.record(path, headers)
            if headers["range"] != nil {
                return .init(status: 206, contentType: "video/mp4", body: chunk,
                             extra: ["Content-Range": "bytes 0-1048575/1048576", "Accept-Ranges": "bytes"])
            }
            return .init(status: 200, contentType: "video/mp4", body: Data(repeating: 0, count: 512))
        }
        let port = try await origin.start()
        defer { origin.stop() }
        let proxy = try MediaProxyServer.start(assetURL: URL(string: "http://127.0.0.1:\(port)/video.mp4")!, headers: [:], validateHost: { _ in })
        defer { proxy.stop() }
        var request = URLRequest(url: proxy.localURL)
        request.httpMethod = "HEAD"
        let (headBody, head) = try await URLSession.shared.data(for: request)
        #expect(head.expectedContentLength == 512)
        #expect(headBody.isEmpty)
        request.httpMethod = "GET"
        request.setValue("bytes=0-", forHTTPHeaderField: "Range")
        let (data, response) = try await URLSession.shared.data(for: request)
        #expect(seen.snapshot()["/video.mp4"]?["range"] == "bytes=0-")
        #expect((response as? HTTPURLResponse)?.statusCode == 206)
        #expect((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range") == "bytes 0-1048575/1048576")
        #expect(data == chunk)
    }

    @Test func hlsByteRangeIsNotSilentlyShortened() async throws {
        let seen = HeaderRecorder()
        let chunk = Data(repeating: 9, count: 2 * 1024 * 1024)
        let origin = try LocalHTTPServer { path, headers in
            seen.record(path, headers)
            return .init(status:206, contentType:"video/mp4", body:chunk,
                         extra:["Content-Range":"bytes 100-2097251/3000000"])
        }
        let port = try await origin.start()
        defer { origin.stop() }
        let proxy = try MediaProxyServer.start(assetURL:URL(string:"http://127.0.0.1:\(port)/segment.m4s")!, headers:[:], validateHost:{ _ in })
        defer { proxy.stop() }
        var request = URLRequest(url:proxy.localURL)
        request.setValue("bytes=100-2097251", forHTTPHeaderField:"Range")
        let (data,response) = try await URLSession.shared.data(for:request)
        #expect(seen.snapshot()["/segment.m4s"]?["range"] == "bytes=100-2097251")
        #expect((response as? HTTPURLResponse)?.value(forHTTPHeaderField:"Content-Range") == "bytes 100-2097251/3000000")
        #expect(data == chunk)
    }

    @Test func listenerRebindsOnTheSamePortAfterTheSystemReclaimsIt() async throws {
        let origin = try LocalHTTPServer { _, _ in
            .init(status: 200, contentType: "video/mp2t", body: Data("TS".utf8))
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/segment.ts")!,
            headers: [:],
            validateHost: { _ in }
        )
        defer { proxy.stop() }
        let first = try await URLSession.shared.data(from: proxy.localURL)
        #expect((first.1 as? HTTPURLResponse)?.statusCode == 200)

        proxy.breakListenerForTest()
        try await Task.sleep(for: .milliseconds(250))
        let second = try await URLSession.shared.data(from: proxy.localURL)
        #expect((second.1 as? HTTPURLResponse)?.statusCode == 200,
                "Existing player URLs must keep working after the listener socket is recreated")
    }

    @Test func concurrentRequestsShareOneHostValidation() async throws {
        let counter = LockedCounter()
        let origin = try LocalHTTPServer { _, _ in
            .init(status: 200, contentType: "video/mp2t", body: Data("TS".utf8))
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/segment.ts")!,
            headers: [:],
            validateHost: { _ in
                counter.increment()
                try await Task.sleep(for: .milliseconds(120))
            }
        )
        defer { proxy.stop() }
        async let first = URLSession.shared.data(from: proxy.localURL)
        async let second = URLSession.shared.data(from: proxy.localURL)
        _ = try await (first, second)
        #expect(counter.value == 1,
                "Concurrent segment requests for a new host must share one validation")
    }

    @Test func repeatedRequestsValidateTheSameHostOnce() async throws {
        let counter = LockedCounter()
        let origin = try LocalHTTPServer { path, _ in
            switch path {
            case "/master.m3u8":
                return .init(status: 200, contentType: "application/vnd.apple.mpegurl", body: Data("""
                #EXTM3U
                #EXTINF:4,
                seg.ts
                """.utf8))
            default:
                return .init(status: 200, contentType: "video/mp2t", body: Data("TS".utf8))
            }
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/master.m3u8")!,
            headers: [:],
            validateHost: { _ in counter.increment() }
        )
        defer { proxy.stop() }
        let (masterData, _) = try await URLSession.shared.data(from: proxy.localURL)
        let master = String(decoding: masterData, as: UTF8.self)
        let segmentLine = try #require(master.split(separator: "\n").first { $0.hasPrefix("http") })
        let segmentURL = try #require(URL(string: String(segmentLine)))
        _ = try await URLSession.shared.data(from: segmentURL)
        // Master playlist and segment are the same host; the validation cache
        // must prevent a second blocking DNS/public-host check per segment.
        #expect(counter.value == 1)
    }

    @Test func injectsHeadersAndRewritesPlaylistChildren() async throws {
        let seen = HeaderRecorder()
        let origin = try LocalHTTPServer { path, headers in
            seen.record(path, headers)
            switch path {
            case "/master.m3u8":
                return .init(status: 200, contentType: "application/vnd.apple.mpegurl", body: Data("""
                #EXTM3U
                #EXT-X-STREAM-INF:BANDWIDTH=1280000
                variant.m3u8
                """.utf8))
            case "/variant.m3u8":
                return .init(status: 200, contentType: "application/vnd.apple.mpegurl", body: Data("""
                #EXTM3U
                #EXTINF:4,
                seg.ts
                """.utf8))
            default:
                return .init(status: 200, contentType: "video/mp2t", body: Data("TS".utf8))
            }
        }
        let port = try await origin.start()
        defer { origin.stop() }
        let assetURL = URL(string: "http://127.0.0.1:\(port)/master.m3u8")!
        let proxy = try MediaProxyServer.start(
            assetURL: assetURL,
            headers: ["User-Agent": "DokiTest", "Referer": "https://source.example/"],
            validateHost: { _ in }
        )
        defer { proxy.stop() }

        let (masterData, masterResponse) = try await URLSession.shared.data(from: proxy.localURL)
        let master = String(decoding: masterData, as: UTF8.self)
        #expect((masterResponse as? HTTPURLResponse)?.statusCode == 200)
        #expect(!master.contains("variant.m3u8\n"))
        #expect(master.contains("http://127.0.0.1:"))

        let variantLine = master.split(separator: "\n").first { $0.hasPrefix("http://127.0.0.1:") }
        let variantURL = try #require(variantLine.flatMap { URL(string: String($0)) })
        let (variantData, _) = try await URLSession.shared.data(from: variantURL)
        let variant = String(decoding: variantData, as: UTF8.self)
        #expect(variant.contains("http://127.0.0.1:"))
        let segmentLine = variant.split(separator: "\n").first { $0.hasPrefix("http://127.0.0.1:") }
        let segmentURL = try #require(segmentLine.flatMap { URL(string: String($0)) })
        let (segmentData, _) = try await URLSession.shared.data(from: segmentURL)
        #expect(segmentData == Data("TS".utf8))

        let recorded = seen.snapshot()
        let masterHeaders = recorded["/master.m3u8"] ?? [:]
        let segmentHeaders = recorded["/seg.ts"] ?? [:]
        #expect(masterHeaders["referer"] == "https://source.example/")
        #expect(masterHeaders["user-agent"] == "DokiTest")
        #expect(segmentHeaders["referer"] == "https://source.example/")
        #expect(segmentHeaders["user-agent"] == "DokiTest")
    }
}

private final class NoTestRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock(); count += 1; lock.unlock()
    }

    var value: Int {
        lock.lock(); defer { lock.unlock() }; return count
    }
}

extension MediaProxyIntegrationTests {
    @Test func aFourthMediaRedirectIsNotFollowed() async throws {
        let seen = HeaderRecorder()
        let origin = try LocalHTTPServer { path, headers in
            seen.record(path, headers)
            let number = Int(path.dropFirst()) ?? 0
            return .init(status: 302, contentType: "text/plain", body: Data(), extra: ["Location": "/\(number + 1)"])
        }
        let port = try await origin.start(); defer { origin.stop() }
        let transfer = MediaProxyTransfer(validateHost: { _ in }, requestForURL: { URLRequest(url: $0) },
                                          onResponse: { _ in }, onData: { _ in })
        try await transfer.run(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/0")!))
        #expect(Set(seen.snapshot().keys) == Set(["/0", "/1", "/2", "/3"]))
    }

    @Test func stoppingTheProxyWhileRequestsStartDoesNotHang() async throws {
        let origin = try LocalHTTPServer { _, _ in
            .init(status: 200, contentType: "video/mp2t", body: Data(repeating: 1, count: 1000), bodyDelay: 0.01)
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(assetURL: URL(string: "http://127.0.0.1:\(port)/segment.ts")!, headers: [:])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 2
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); proxy.stop() }
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<24 { group.addTask { _ = try? await session.data(from: proxy.localURL) } }
            group.addTask { try? await Task.sleep(for: .milliseconds(5)); proxy.stop() }
        }
    }

    @Test func pausedClientOverFiveSecondsStillReceivesCompleteBody() async throws {
        let totalBytes = 6 * 1024 * 1024
        let payload = Data(repeating: 0x5A, count: totalBytes)
        let origin = try LocalHTTPServer { _, _ in
            .init(status: 200, contentType: "video/mp4", body: payload,
                  extra: ["Accept-Ranges": "bytes", "ETag": "\"v1\""])
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/video.mp4")!,
            headers: [:],
            validateHost: { _ in }
        )
        defer { proxy.stop() }

        let received = try await readThroughPausedSocket(url: proxy.localURL, pauseAfterBytes: 64 * 1024, pauseSeconds: 5.6)
        #expect(received.headers.contains("ETag: \"v1\""))
        #expect(received.body.count == totalBytes,
                "Pausing client reads for >5s must apply backpressure instead of triggering SO_SNDTIMEO truncation")
    }

    @Test func slowClientExceedingEightMiBDoesNotAbortTransfer() async throws {
        let totalBytes = 12 * 1024 * 1024
        let payload = Data(repeating: 0x3C, count: totalBytes)
        let origin = try LocalHTTPServer { _, _ in
            .init(status: 200, contentType: "video/mp4", body: payload)
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/large.mp4")!,
            headers: [:],
            validateHost: { _ in }
        )
        defer { proxy.stop() }

        let received = try await readThroughPausedSocket(url: proxy.localURL, pauseAfterBytes: 32 * 1024, pauseSeconds: 1.5)
        #expect(received.body.count == totalBytes,
                "Fast origin >8 MiB with a paused reader must suspend/resume upstream rather than throwing '客户端读取过慢'")
    }

    @Test func stoppingTheProxyWhileClientIsPausedDoesNotHang() async throws {
        let totalBytes = 12 * 1024 * 1024
        let payload = Data(repeating: 0x2A, count: totalBytes)
        let origin = try LocalHTTPServer { _, _ in
            .init(status: 200, contentType: "video/mp4", body: payload)
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/paused-stop.mp4")!,
            headers: [:],
            validateHost: { _ in }
        )

        let started = CFAbsoluteTimeGetCurrent()
        let received = try await readThroughPausedSocket(
            url: proxy.localURL,
            pauseAfterBytes: 32 * 1024,
            pauseSeconds: 0.4,
            beforeResume: { proxy.stop() }
        )
        let elapsed = CFAbsoluteTimeGetCurrent() - started
        #expect(received.body.count >= 32 * 1024)
        #expect(received.body.count < totalBytes)
        #expect(elapsed < 3, "Stopping the proxy while a stream is backpressure-suspended must abort cleanly")
    }

    @Test func proxiedLargeTSSegmentUnderSmartHLSFilterTransfersExactContentLength() async throws {
        let segmentBytes = 3_500_000
        let segmentData = Data(repeating: 0x47, count: segmentBytes)
        let origin = try LocalHTTPServer { path, _ in
            if path == "/index.m3u8" {
                let playlist = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:6\n#EXTINF:5.0,\n/seg0.ts\n#EXT-X-ENDLIST\n"
                return .init(status: 200, contentType: "application/vnd.apple.mpegurl", body: Data(playlist.utf8))
            }
            if path == "/seg0.ts" {
                return .init(status: 200, contentType: "video/mp2t", body: segmentData)
            }
            return .init(status: 404, contentType: "text/plain", body: Data())
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/index.m3u8")!,
            headers: [:],
            hlsAdFilteringMode: .smart,
            validateHost: { _ in }
        )
        defer { proxy.stop() }

        let (playlistData, playlistResp) = try await URLSession.shared.data(from: proxy.localURL)
        #expect((playlistResp as? HTTPURLResponse)?.statusCode == 200)
        let rewritten = String(decoding: playlistData, as: UTF8.self)
        let proxiedLine = try #require(rewritten.split(separator: "\n").first { !$0.hasPrefix("#") && !$0.isEmpty })
        let proxiedSegURL = try #require(URL(string: String(proxiedLine)))
        let (segBody, segResp) = try await URLSession.shared.data(from: proxiedSegURL)
        let http = try #require(segResp as? HTTPURLResponse)
        #expect(http.statusCode == 200)
        #expect(http.value(forHTTPHeaderField: "Content-Length") == "\(segmentBytes)")
        #expect(segBody.count == segmentBytes)
    }

    @Test func stripsPNGPrefixFromDisguisedMPEGTSAndUpdatesContentLengthAndType() async throws {
        let pngSig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let pngIEND: [UInt8] = [0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]
        var prefix = Data(pngSig)
        prefix.append(Data(repeating: 0xAA, count: 120 - pngSig.count - pngIEND.count))
        prefix.append(contentsOf: pngIEND)
        #expect(prefix.count == 120)

        var ts = Data()
        for i in 0..<4 {
            var pkt = [UInt8](repeating: UInt8(0x10 + i), count: 188)
            pkt[0] = 0x47
            pkt[1] = 0x40
            pkt[2] = 0x00
            pkt[3] = 0x10
            ts.append(contentsOf: pkt)
        }
        let disguised = prefix + ts

        let origin = try LocalHTTPServer { _, _ in
            .init(status: 200, contentType: "image/png", body: disguised)
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/seg.png")!,
            headers: [:],
            validateHost: { _ in }
        )
        defer { proxy.stop() }

        let (body, response) = try await URLSession.shared.data(from: proxy.localURL)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 200)
        #expect(http.value(forHTTPHeaderField: "Content-Type")?.lowercased().contains("video/mp2t") == true)
        #expect(http.value(forHTTPHeaderField: "Content-Length") == "\(ts.count)")
        #expect(body == ts)
    }

    @Test func rewritesOctetStreamNonMP4ExtensionToMP4WhenMediaTypeHintIsSet() async throws {
        var mp4Bytes = Data([0x00, 0x00, 0x00, 0x18])
        mp4Bytes.append(contentsOf: Array("ftypisom".utf8))
        mp4Bytes.append(Data(repeating: 0x55, count: 1024))
        let mp4 = mp4Bytes
        let origin = try LocalHTTPServer { _, headers in
            if headers["range"] == "bytes=0-15" {
                return .init(
                    status: 206,
                    contentType: "application/octet-stream",
                    body: Data(mp4.prefix(16)),
                    extra: ["Content-Range": "bytes 0-15/\(mp4.count)", "Accept-Ranges": "bytes"]
                )
            }
            return .init(
                status: 200,
                contentType: "application/octet-stream",
                body: mp4,
                extra: ["Accept-Ranges": "bytes"]
            )
        }
        let port = try await origin.start(); defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/ep1.mknvideo")!,
            headers: [:],
            mediaTypeHint: "mp4",
            validateHost: { _ in }
        )
        defer { proxy.stop() }
        #expect(proxy.localURL.path.hasSuffix("/media.mp4"))

        var headReq = URLRequest(url: proxy.localURL)
        headReq.httpMethod = "HEAD"
        let (_, headResp) = try await URLSession.shared.data(for: headReq)
        #expect((headResp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased() == "video/mp4")

        var rangeReq = URLRequest(url: proxy.localURL)
        rangeReq.setValue("bytes=0-15", forHTTPHeaderField: "Range")
        let (rangeBody, rangeResp) = try await URLSession.shared.data(for: rangeReq)
        #expect((rangeResp as? HTTPURLResponse)?.statusCode == 206)
        #expect((rangeResp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased() == "video/mp4")
        #expect(rangeBody == Data(mp4.prefix(16)))

        let (fullBody, fullResp) = try await URLSession.shared.data(from: proxy.localURL)
        #expect((fullResp as? HTTPURLResponse)?.statusCode == 200)
        #expect((fullResp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased() == "video/mp4")
        #expect(fullBody == mp4)
    }

    @Test func extractsMPEGTSPTSAfterStrippingPNGPrefix() {
        let pngSig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let pngIEND: [UInt8] = [0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]
        var prefix = Data(pngSig)
        prefix.append(Data(repeating: 0xAA, count: 120 - pngSig.count - pngIEND.count))
        prefix.append(contentsOf: pngIEND)

        // TS packet with PUSI=1 + PES header with 90kHz PTS = 90000 (1.0s)
        var pkt = [UInt8](repeating: 0xFF, count: 188)
        pkt[0] = 0x47
        pkt[1] = 0x40 // PUSI = 1
        pkt[2] = 0x00
        pkt[3] = 0x10 // adaptation = 1 (payload only)
        // PES start code 00 00 01 E0
        pkt[4] = 0x00; pkt[5] = 0x00; pkt[6] = 0x01; pkt[7] = 0xE0
        pkt[8] = 0x00; pkt[9] = 0x00
        pkt[10] = 0x80 // flags
        pkt[11] = 0x80 // PTS_DTS_flags = 10 (PTS only)
        pkt[12] = 0x05 // PES_header_data_length
        // Encode PTS = 90000 (0x00015F90):
        // bits 32..30 = 0 -> b0 = 0x21
        // bits 29..22 = 0 -> b1 = 0x00
        // bits 21..15 = 2 -> b2 = (2 << 1) | 1 = 0x05
        // bits 14..7  = 0xBF -> b3 = 0xBF
        // bits 6..0   = 0x10 -> b4 = (0x10 << 1) | 1 = 0x21
        let pts: UInt64 = 90_000
        pkt[13] = UInt8(0x21 | (((pts >> 30) & 0x07) << 1))
        pkt[14] = UInt8((pts >> 22) & 0xFF)
        pkt[15] = UInt8((((pts >> 15) & 0x7F) << 1) | 0x01)
        pkt[16] = UInt8((pts >> 7) & 0xFF)
        pkt[17] = UInt8(((pts & 0x7F) << 1) | 0x01)

        var secondPkt = [UInt8](repeating: 0xFF, count: 188)
        secondPkt[0] = 0x47

        let combined = prefix + Data(pkt) + Data(secondPkt)
        let extracted = HLSManifestFilter.extractFirstMPEGTSPTS(from: combined)
        #expect(extracted != nil)
        #expect(abs((extracted ?? 0) - 1.0) < 0.001)
    }

    @Test func extractFirstMPEGTSPTSPrefersVideoPESOverLeadingAudioPES() {
        func makePESPacket(streamID: UInt8, ptsSeconds: Double) -> Data {
            var pkt = [UInt8](repeating: 0xFF, count: 188)
            pkt[0] = 0x47
            pkt[1] = 0x40
            pkt[2] = 0x00
            pkt[3] = 0x10
            pkt[4] = 0x00; pkt[5] = 0x00; pkt[6] = 0x01; pkt[7] = streamID
            pkt[8] = 0x00; pkt[9] = 0x00
            pkt[10] = 0x80
            pkt[11] = 0x80
            pkt[12] = 0x05
            let pts = UInt64((ptsSeconds * 90_000.0).rounded())
            pkt[13] = UInt8(0x21 | (((pts >> 30) & 0x07) << 1))
            pkt[14] = UInt8((pts >> 22) & 0xFF)
            pkt[15] = UInt8((((pts >> 15) & 0x7F) << 1) | 0x01)
            pkt[16] = UInt8((pts >> 7) & 0xFF)
            pkt[17] = UInt8(((pts & 0x7F) << 1) | 0x01)
            return Data(pkt)
        }

        let audioFirst = makePESPacket(streamID: 0xC0, ptsSeconds: 5.0)
        let videoSecond = makePESPacket(streamID: 0xE0, ptsSeconds: 12.0)
        let preferred = HLSManifestFilter.extractFirstMPEGTSPTS(from: audioFirst + videoSecond)
        #expect(preferred != nil)
        #expect(abs((preferred ?? 0) - 12.0) < 0.001)

        // Audio-only packet still falls back cleanly to audio PTS.
        let audioOnly = HLSManifestFilter.extractFirstMPEGTSPTS(from: audioFirst + audioFirst)
        #expect(audioOnly != nil)
        #expect(abs((audioOnly ?? 0) - 5.0) < 0.001)
    }

    @Test func hlsLookaheadPrefetchesUpcomingSegmentsAndCachesBackwardSeeks() async throws {
        let hitCounts = HitCounter()
        let segBodies: [String: Data] = Dictionary(uniqueKeysWithValues: (0..<6).map { idx in
            ("/seg-\(idx).ts", Data(repeating: UInt8(10 + idx), count: 32 * 1024))
        })
        let origin = try LocalHTTPServer { path, _ in
            hitCounts.increment(path)
            if path == "/index.m3u8" {
                let m3u8 = """
                #EXTM3U
                #EXT-X-TARGETDURATION:6
                #EXTINF:6.0,
                seg-0.ts
                #EXTINF:6.0,
                seg-1.ts
                #EXTINF:6.0,
                seg-2.ts
                #EXTINF:6.0,
                seg-3.ts
                #EXTINF:6.0,
                seg-4.ts
                #EXTINF:6.0,
                seg-5.ts
                #EXT-X-ENDLIST
                """
                return .init(status: 200, contentType: "application/vnd.apple.mpegurl", body: Data(m3u8.utf8))
            }
            if let body = segBodies[path] {
                return .init(status: 200, contentType: "video/mp2t", body: body)
            }
            return .init(status: 404, contentType: "text/plain", body: Data())
        }
        let port = try await origin.start()
        defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/index.m3u8")!,
            headers: [:],
            hlsAdFilteringMode: .off,
            hlsPrefetchEnabled: true,
            validateHost: { _ in }
        )
        defer { proxy.stop() }

        let (playlistData, _) = try await URLSession.shared.data(from: proxy.localURL)
        let rewritten = String(decoding: playlistData, as: UTF8.self)
        let segmentURLs = rewritten.components(separatedBy: "\n").compactMap { line -> URL? in
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.hasPrefix("http://") ? URL(string: t) : nil
        }
        #expect(segmentURLs.count == 6)

        // Wait briefly for initial prefetch (0, 1, 2) to warm up.
        let deadline = Date().addingTimeInterval(3)
        while hitCounts.count(for: "/seg-2.ts") == 0, Date() < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }

        // Request segment 0: served from prefetch cache, does NOT re-hit origin.
        let (s0, r0) = try await URLSession.shared.data(from: segmentURLs[0])
        #expect((r0 as? HTTPURLResponse)?.statusCode == 200)
        #expect(s0 == segBodies["/seg-0.ts"])
        #expect(hitCounts.count(for: "/seg-0.ts") == 1)

        // Wait for lookahead triggered by segment 0 to warm segment 3/4.
        let lookaheadDeadline = Date().addingTimeInterval(3)
        while hitCounts.count(for: "/seg-4.ts") == 0, Date() < lookaheadDeadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(hitCounts.count(for: "/seg-3.ts") == 1)
        #expect(hitCounts.count(for: "/seg-4.ts") == 1)

        // Backward seek to segment 0 still hits LRU memory cache.
        let (s0Again, _) = try await URLSession.shared.data(from: segmentURLs[0])
        #expect(s0Again == segBodies["/seg-0.ts"])
        #expect(hitCounts.count(for: "/seg-0.ts") == 1)
    }

    @Test func preloadedHLSPlaylistServesWithoutRefetchingOrigin() async throws {
        let hitCounts = HitCounter()
        let origin = try LocalHTTPServer { path, _ in
            hitCounts.increment(path)
            if path == "/seg-0.ts" {
                return .init(status: 200, contentType: "video/mp2t", body: Data(repeating: 4, count: 4096))
            }
            return .init(status: 500, contentType: "text/plain", body: Data())
        }
        let port = try await origin.start()
        defer { origin.stop() }
        let playlistURL = URL(string: "http://127.0.0.1:\(port)/master.m3u8")!
        let m3u8 = """
        #EXTM3U
        #EXT-X-TARGETDURATION:6
        #EXTINF:6.0,
        seg-0.ts
        #EXT-X-ENDLIST
        """
        let preloaded = [
            playlistURL: PreloadedHLSPlaylist(url: playlistURL, finalURL: playlistURL, text: m3u8, fetchedAt: .now)
        ]
        let proxy = try MediaProxyServer.start(
            assetURL: playlistURL,
            headers: [:],
            hlsAdFilteringMode: .off,
            hlsPrefetchEnabled: true,
            preloadedPlaylists: preloaded,
            validateHost: { _ in }
        )
        defer { proxy.stop() }

        let (data, resp) = try await URLSession.shared.data(from: proxy.localURL)
        #expect((resp as? HTTPURLResponse)?.statusCode == 200)
        #expect(hitCounts.count(for: "/master.m3u8") == 0, "Preloaded playlist must avoid a duplicate origin fetch")
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("/s/"))
    }

    @Test func parallelClosedRangeMP4CachesHeadSplitsChunksAndPrefetchesAhead() async throws {
        let totalSize = 3 * 1024 * 1024
        let fullData = Data((0..<totalSize).map { UInt8($0 % 251) })
        let headCount = HitCounter()
        let rangeRequests = RangeRecorder()
        let origin = try LocalHTTPServer { path, headers in
            if let rawRange = headers["range"] {
                rangeRequests.append(rawRange)
                let cleaned = rawRange.replacingOccurrences(of: "bytes=", with: "")
                let parts = cleaned.split(separator: "-")
                let start = Int(parts[0]) ?? 0
                let end = min(totalSize - 1, Int(parts[1]) ?? (totalSize - 1))
                let slice = fullData.subdata(in: start..<(end + 1))
                return .init(
                    status: 206,
                    contentType: "video/mp4",
                    body: slice,
                    extra: ["Content-Range": "bytes \(start)-\(end)/\(totalSize)", "Accept-Ranges": "bytes"]
                )
            }
            headCount.increment(path)
            return .init(
                status: 200,
                contentType: "video/mp4",
                body: fullData,
                extra: ["Accept-Ranges": "bytes"]
            )
        }
        let port = try await origin.start()
        defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/movie.mp4")!,
            headers: [:],
            mediaTypeHint: "mp4",
            parallelRangeMP4: true,
            validateHost: { _ in }
        )
        defer { proxy.stop() }

        // First closed 1.5 MiB window (0 ..< 1.5 MiB)
        let firstEnd = 1_572_863
        var req1 = URLRequest(url: proxy.localURL)
        req1.setValue("bytes=0-\(firstEnd)", forHTTPHeaderField: "Range")
        let (data1, resp1) = try await URLSession.shared.data(for: req1)
        #expect((resp1 as? HTTPURLResponse)?.statusCode == 206)
        #expect((resp1 as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range") == "bytes 0-\(firstEnd)/\(totalSize)")
        #expect(data1 == fullData.subdata(in: 0..<(firstEnd + 1)))

        // Wait briefly for read-ahead chunks past 1.5 MiB to land.
        try await Task.sleep(for: .milliseconds(150))

        // Second closed 1.5 MiB window (1.5 MiB ..< 3 MiB)
        let secondStart = firstEnd + 1
        let secondEnd = totalSize - 1
        var req2 = URLRequest(url: proxy.localURL)
        req2.setValue("bytes=\(secondStart)-\(secondEnd)", forHTTPHeaderField: "Range")
        let (data2, resp2) = try await URLSession.shared.data(for: req2)
        #expect((resp2 as? HTTPURLResponse)?.statusCode == 206)
        #expect(data2 == fullData.subdata(in: secondStart..<(secondEnd + 1)))

        // HEAD was cached after the first request.
        #expect(headCount.count(for: "/movie.mp4") == 1)
        // Multiple 512 KiB chunks were used and not re-fetched redundantly across the boundary.
        let recorded = rangeRequests.snapshot()
        #expect(recorded.count == 6, "Expected exactly 6 aligned 512 KiB chunks for 3 MiB without duplicate fetches, got \(recorded.count)")
    }

    @Test func smartHLSDiscontinuityProbeTimesOutQuicklyInsteadOfHanging() async throws {
        let m3u8 = """
        #EXTM3U
        #EXT-X-TARGETDURATION:6
        #EXTINF:5.0,
        ad.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:6.0,
        main-0.ts
        #EXTINF:6.0,
        main-1.ts
        #EXT-X-ENDLIST
        """
        let origin = try LocalHTTPServer { path, _ in
            if path == "/index.m3u8" {
                return .init(status: 200, contentType: "application/vnd.apple.mpegurl", body: Data(m3u8.utf8))
            }
            // Delay segment probe beyond the 2s hard cap.
            return .init(status: 200, contentType: "video/mp2t", body: Data(repeating: 1, count: 16 * 1024), bodyDelay: 5)
        }
        let port = try await origin.start()
        defer { origin.stop() }
        let proxy = try MediaProxyServer.start(
            assetURL: URL(string: "http://127.0.0.1:\(port)/index.m3u8")!,
            headers: [:],
            hlsAdFilteringMode: .smart,
            hlsPrefetchEnabled: false,
            validateHost: { _ in }
        )
        defer { proxy.stop() }

        let start = Date()
        let (data, resp) = try await URLSession.shared.data(from: proxy.localURL)
        let elapsed = Date().timeIntervalSince(start)
        #expect((resp as? HTTPURLResponse)?.statusCode == 200)
        #expect(!data.isEmpty)
        #expect(elapsed < 4.0, "Slow discontinuity probe must time out quickly (took \(elapsed)s)")
    }

    @Test func hlsPrefetcherStopsRetryingFailedSegmentAndChecksTaskIdentity() async throws {
        let attempts = HitCounter()
        let seg0 = URL(string: "https://cdn.example/0.ts")!
        let seg1 = URL(string: "https://cdn.example/1.ts")!
        let prefetcher = HLSSegmentPrefetcher(lookaheadCount: 2, maxConcurrentPrefetches: 2) { url in
            attempts.increment(url.path)
            if url == seg0 {
                return nil
            }
            return HLSSegmentPrefetcher.CachedSegment(statusCode: 200, contentType: "video/mp2t", body: Data("OK".utf8))
        }
        defer { prefetcher.cancelAll() }

        prefetcher.registerPlaylistSegments([seg0, seg1])
        try await Task.sleep(for: .milliseconds(250))

        #expect(attempts.count(for: "/0.ts") <= 2, "Failed prefetch must never loop infinitely")
        #expect(attempts.count(for: "/1.ts") == 1)
        #expect(prefetcher.cachedSegment(for: seg1)?.body == Data("OK".utf8))
    }

    @Test func localPackServerStreamsRangedContentAndDecodesPercentPaths() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("doki-localpack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let payload = Data((0..<200_000).map { UInt8($0 % 251) })
        let fileURL = dir.appendingPathComponent("episode 1.mp4")
        try payload.write(to: fileURL)

        let server = try LocalPackHTTPServer.start(directory: dir, entryRelativePath: "episode%201.mp4")
        defer { server.stop() }

        var req = URLRequest(url: server.entryURL)
        req.setValue("bytes=1024-69631", forHTTPHeaderField: "Range")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let http = try #require(resp as? HTTPURLResponse)
        #expect(http.statusCode == 206)
        #expect(http.value(forHTTPHeaderField: "Content-Range") == "bytes 1024-69631/\(payload.count)")
        #expect(data == payload.subdata(in: 1024..<69632))
    }

    @Test func hlsManifestFilterPreservesDiscontinuitySequenceAndColdOpen() async throws {
        let playlist = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-DISCONTINUITY-SEQUENCE:2
        #EXTINF:10.0,
        intro-0.ts
        #EXTINF:10.0,
        intro-1.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:30.0,
        main-0.ts
        #EXT-X-ENDLIST
        """
        let result = await HLSManifestFilter.filter(
            playlist,
            baseURL: URL(string: "https://cdn.example/index.m3u8")!,
            mode: .smart
        ) { _ in
            nil
        }
        #expect(result.removedSegments == 0)
        #expect(result.playlist.contains("#EXT-X-DISCONTINUITY-SEQUENCE:2"))
        #expect(result.playlist.contains("intro-0.ts"))
    }

    @Test func hlsManifestFilterPreservesDiscontinuityBetweenAdjacentKeptGroupsWhenAdRemoved() async throws {
        let playlist = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-DISCONTINUITY-SEQUENCE:2
        #EXTINF:10.0,
        https://ads.example/ad/preroll.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:40.0,
        https://cdn.example/part1-0.ts
        #EXTINF:40.0,
        https://cdn.example/part1-1.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:40.0,
        https://cdn.example/part2-0.ts
        #EXTINF:40.0,
        https://cdn.example/part2-1.ts
        #EXT-X-ENDLIST
        """
        let result = HLSManifestFilter.filter(
            playlist,
            baseURL: URL(string: "https://cdn.example/index.m3u8")!,
            mode: .smart
        )
        #expect(result.removedSegments == 1)
        #expect(!result.playlist.contains("preroll.ts"))
        #expect(result.playlist.contains("#EXT-X-DISCONTINUITY-SEQUENCE:3"))
        #expect(result.playlist.contains("part1-1.ts\n#EXT-X-DISCONTINUITY\n#EXTINF:40.0,\nhttps://cdn.example/part2-0.ts"))
    }
}

private final class HitCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func increment(_ path: String) {
        lock.withLock { counts[path, default: 0] += 1 }
    }
    func count(for path: String) -> Int {
        lock.withLock { counts[path, default: 0] }
    }
}

private final class RangeRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var ranges: [String] = []
    func append(_ value: String) {
        lock.withLock { ranges.append(value) }
    }
    func snapshot() -> [String] {
        lock.withLock { ranges }
    }
}

private func readThroughPausedSocket(
    url: URL,
    pauseAfterBytes: Int,
    pauseSeconds: TimeInterval,
    beforeResume: (@Sendable () -> Void)? = nil
) async throws -> (headers: String, body: Data) {
    guard let host = url.host, let port = url.port,
          let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
        throw DirectServiceError("invalid local proxy URL")
    }
    let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .tcp)
    let queue = DispatchQueue(label: "Doki.test-paused-client")
    defer { connection.cancel() }

    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func take() -> Bool {
                lock.lock(); defer { lock.unlock() }
                guard !done else { return false }
                done = true
                return true
            }
        }
        let once = Once()
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if once.take() { continuation.resume() }
            case .failed(let error):
                if once.take() { continuation.resume(throwing: error) }
            case .cancelled:
                if once.take() { continuation.resume(throwing: CancellationError()) }
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    let request = "GET \(url.path) HTTP/1.1\r\nHost: \(host):\(port)\r\nConnection: close\r\n\r\n"
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        connection.send(content: Data(request.utf8), completion: .contentProcessed { error in
            if let error { continuation.resume(throwing: error) } else { continuation.resume() }
        })
    }

    var buffer = Data()
    var headerText: String?
    var bodyStart = Data()
    while headerText == nil {
        let chunk = try await receiveChunk(from: connection)
        guard let chunk, !chunk.isEmpty else { break }
        buffer.append(chunk)
        if let separator = buffer.range(of: Data("\r\n\r\n".utf8)) {
            headerText = String(decoding: buffer.subdata(in: 0..<separator.lowerBound), as: UTF8.self)
            bodyStart = buffer.subdata(in: separator.upperBound..<buffer.count)
        }
    }
    var body = bodyStart
    while body.count < pauseAfterBytes {
        guard let chunk = try await receiveChunk(from: connection), !chunk.isEmpty else { break }
        body.append(chunk)
    }
    try await Task.sleep(for: .seconds(pauseSeconds))
    beforeResume?()
    while let chunk = try await receiveChunk(from: connection), !chunk.isEmpty {
        body.append(chunk)
    }
    return (headerText ?? "", body)
}

private func receiveChunk(from connection: NWConnection) async throws -> Data? {
    try await withCheckedThrowingContinuation { continuation in
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                continuation.resume(returning: data)
            } else if isComplete {
                continuation.resume(returning: nil)
            } else if let error {
                if case .posix(let code) = error, code == .ENODATA {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(throwing: error)
                }
            } else {
                continuation.resume(returning: nil)
            }
        }
    }
}
