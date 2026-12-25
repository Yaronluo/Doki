import Foundation
import Darwin
import DokiCore

/// A loopback HTTP proxy used only for one playback asset.
///
/// AVPlayer can set a User-Agent through public API, but it cannot attach
/// Referer/Cookie headers to HLS playlists, segments or keys. The proxy binds
/// 127.0.0.1, exposes one unguessable token, injects the source headers and
/// rewrites HLS URIs so every child request comes back through the same token.
///
/// The listener is a POSIX socket rather than NWListener: the Network
/// framework listener is unavailable on some restricted hosts, while a plain
/// loopback socket is the same mechanism used by other local media servers.
public final class MediaProxyServer: @unchecked Sendable {
    public let localURL: URL
    /// Pure loopback URL (`127.0.0.1`) that works even when LAN Wi-Fi roams or
    /// VPN/proxy virtual interfaces intercept local LAN addresses.
    public let loopbackURL: URL

    private let token: String
    private let baseURL: URL
    private let rootPath: String
    private let headers: [String: String]
    private var listenFD: Int32
    private let listenPort: UInt16
    private let queue = DispatchQueue(label: "Doki.media-proxy.state")
    /// Request header reads block on a socket timeout, so each accepted
    /// connection gets its own queue instead of serialising every segment
    /// behind one slow client.
    private let workQueue = DispatchQueue(label: "Doki.media-proxy.work", attributes: .concurrent)
    private let httpClient = MediaProxyHTTPClient()
    private let validationCache = HostValidationCache()
    private struct ActiveRelay {
        let cancel: @Sendable () -> Void
        let abort: @Sendable () -> Void
    }

    private let transferLock = NSLock()
    private var activeRelays: [UUID: ActiveRelay] = [:]
    private let hostLock = NSLock()
    private var allowedHosts: Set<String>
    private var stopped = false
    private let validateHost: @Sendable (String) async throws -> Void
    private let allowLANConnections: Bool
    private let mediaTypeHint: String?
    private let hlsAdFilteringMode: HLSAdFilteringMode
    private let parallelRangeMP4: Bool
    private let hlsPrefetchEnabled: Bool
    private var hlsPrefetcher: HLSSegmentPrefetcher?
    private let mp4RangeCache: MP4RangeCache?
    private let preloadedLock = NSLock()
    private var preloadedPlaylists: [URL: PreloadedHLSPlaylist]
    private let onAdsRemoved: (@Sendable (Int) -> Void)?
    private let adCountLock = NSLock()
    private var totalAdsRemoved = 0

    public var adsRemovedCount: Int {
        adCountLock.withLock { totalAdsRemoved }
    }

    private init(listenFD: Int32, port: UInt16, baseURL: URL, headers: [String: String], token: String,
                 allowLANConnections: Bool,
                 mediaTypeHint: String?,
                 hlsAdFilteringMode: HLSAdFilteringMode,
                 parallelRangeMP4: Bool,
                 hlsPrefetchEnabled: Bool,
                 preloadedPlaylists: [URL: PreloadedHLSPlaylist],
                 onAdsRemoved: (@Sendable (Int) -> Void)?,
                 validateHost: @escaping @Sendable (String) async throws -> Void) {
        self.listenFD = listenFD
        self.listenPort = port
        self.baseURL = baseURL
        self.headers = headers
        self.token = token
        self.allowLANConnections = allowLANConnections
        self.mediaTypeHint = mediaTypeHint
        self.hlsAdFilteringMode = hlsAdFilteringMode
        self.parallelRangeMP4 = parallelRangeMP4
        self.hlsPrefetchEnabled = hlsPrefetchEnabled
        self.mp4RangeCache = parallelRangeMP4 ? MP4RangeCache() : nil
        self.preloadedPlaylists = preloadedPlaylists
        self.onAdsRemoved = onAdsRemoved
        self.validateHost = validateHost
        self.allowedHosts = Set(([baseURL.host] + preloadedPlaylists.values.map { $0.finalURL.host }).compactMap { $0 })
        let ext = baseURL.pathExtension.lowercased()
        let hint = mediaTypeHint?.lowercased()
        if hint == "m3u8" || ext == "m3u8" {
            self.rootPath = "master.m3u8"
        } else if hint == "mp4" || ext == "mp4" {
            self.rootPath = "media.mp4"
        } else {
            self.rootPath = "media"
        }
        let host = allowLANConnections ? (Self.localLANIPAddress() ?? "127.0.0.1") : "127.0.0.1"
        self.localURL = URL(string: "http://\(host):\(port)/s/\(token)/\(rootPath)")!
        self.loopbackURL = URL(string: "http://127.0.0.1:\(port)/s/\(token)/\(rootPath)")!
        if hlsPrefetchEnabled {
            self.hlsPrefetcher = HLSSegmentPrefetcher { [weak self] segmentURL in
                await self?.fetchHLSSegmentForPrefetch(segmentURL)
            }
        }
    }

    deinit { stop() }

    public static func start(
        assetURL: URL,
        headers: [String: String],
        mediaTypeHint: String? = nil,
        hlsAdFilteringMode: HLSAdFilteringMode = .smart,
        parallelRangeMP4: Bool = false,
        hlsPrefetchEnabled: Bool = true,
        preloadedPlaylists: [URL: PreloadedHLSPlaylist] = [:],
        allowLANConnections: Bool = false,
        onAdsRemoved: (@Sendable (Int) -> Void)? = nil,
        // Callers may inject their own host hook; Doki no longer restricts the
        // address class (2026-11-09, reference-client parity), so the default is
        // a no-op.
        validateHost: @escaping @Sendable (String) async throws -> Void = { _ in }
    ) throws -> MediaProxyServer {
        guard ["http", "https"].contains(assetURL.scheme ?? ""), assetURL.user == nil, assetURL.password == nil,
              let host = assetURL.host, !host.isEmpty else {
            throw DirectServiceError("媒体地址无效。")
        }
        let listener = try bindListener(port: 0, allowLAN: allowLANConnections)
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let server = MediaProxyServer(listenFD: listener.fd, port: listener.port, baseURL: assetURL, headers: headers,
                                      token: token, allowLANConnections: allowLANConnections,
                                      mediaTypeHint: mediaTypeHint, hlsAdFilteringMode: hlsAdFilteringMode,
                                      parallelRangeMP4: parallelRangeMP4,
                                      hlsPrefetchEnabled: hlsPrefetchEnabled,
                                      preloadedPlaylists: preloadedPlaylists,
                                      onAdsRemoved: onAdsRemoved,
                                      validateHost: validateHost)
        server.startAccepting()
        return server
    }

    public func stop() {
        queue.sync {
            guard !stopped else { return }
            stopped = true
            shutdown(listenFD, SHUT_RDWR)
            close(listenFD)
            transferLock.lock()
            let active = Array(activeRelays.values)
            transferLock.unlock()
            active.forEach {
                $0.cancel()
                $0.abort()
            }
        }
        hlsPrefetcher?.cancelAll()
        mp4RangeCache?.cancelAll()
        preloadedLock.withLock { preloadedPlaylists.removeAll() }
        httpClient.invalidate()
    }

    private func startAccepting() {
        let workQueue = self.workQueue
        Thread.detachNewThread { [weak self] in
            while true {
                guard let self else { return }
                let fd = self.currentListenFD
                if fd < 0 { return }
                var address = sockaddr()
                var length = socklen_t(MemoryLayout<sockaddr>.size)
                let client = accept(fd, &address, &length)
                if client < 0 {
                    if self.isStopped { break }
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    // The runtime can invalidate the listening socket while the
                    // app is suspended (Apple TN2277). The player still holds
                    // URLs with this port, so listen again on the SAME port.
                    if !self.rebindListener() {
                        Thread.sleep(forTimeInterval: 1)
                    }
                    continue
                }
                workQueue.async { [weak self] in
                    guard let self else {
                        close(client)
                        return
                    }
                    self.handle(client)
                }
            }
        }
    }

    private var isStopped: Bool {
        queue.sync { stopped }
    }

    private var currentListenFD: Int32 {
        queue.sync { stopped ? -1 : listenFD }
    }

    /// Recreate the listening socket on the same port so playlists and segments
    /// already handed to AVPlayer keep working after app suspension.
    private func rebindListener() -> Bool {
        var result = false
        queue.sync {
            guard !stopped else { return }
            // Close the old descriptor BEFORE binding. Otherwise the kernel can
            // reuse the same numeric descriptor for the new listener and the
            // following cleanup would close the socket we just created.
            let old = listenFD
            if old >= 0 {
                shutdown(old, SHUT_RDWR)
                close(old)
                listenFD = -1
            }
            guard let rebound = try? Self.bindListener(port: listenPort, allowLAN: allowLANConnections) else { return }
            listenFD = rebound.fd
            result = true
        }
        return result
    }

    /// Test seam: simulate the system reclaiming the listening socket.
    func breakListenerForTest() {
        queue.sync {
            shutdown(listenFD, SHUT_RDWR)
            close(listenFD)
        }
    }

    private static func bindListener(port: UInt16, allowLAN: Bool) throws -> (fd: Int32, port: UInt16) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw DirectServiceError("媒体代理无法创建套接字。") }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = allowLAN ? INADDR_ANY : inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 16) == 0 else {
            close(fd)
            throw DirectServiceError("媒体代理无法监听本机端口。")
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard named == 0 else { close(fd); throw DirectServiceError("媒体代理端口不可用。") }
        return (fd, UInt16(bigEndian: actual.sin_port))
    }

    public static func localLANIPAddress() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var fallback: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let iface = cursor {
            defer { cursor = iface.pointee.ifa_next }
            let flags = Int32(iface.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let addr = iface.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: iface.pointee.ifa_name)
            // Never advertise cellular (pdp_ip*) or VPN/tunnel/peer-to-peer virtual
            // interfaces as the LAN host for AirPlay or TV casting.
            if name.hasPrefix("pdp_ip") || name.hasPrefix("utun") || name.hasPrefix("ipsec")
                || name.hasPrefix("ppp") || name.hasPrefix("awdl") || name.hasPrefix("llw") {
                continue
            }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let ok = getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
            if ok == 0 {
                let ip = String(decoding: hostname.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                guard !ip.hasPrefix("169.254.") else { continue }
                if (name == "en0" || name == "en1") && isPrivateLANIPv4(ip) { return ip }
                if fallback == nil, isPrivateLANIPv4(ip) { fallback = ip }
            }
        }
        return fallback
    }

    private static func isPrivateLANIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 172, (16...31).contains(parts[1]) { return true }
        if parts[0] == 192, parts[1] == 168 { return true }
        return false
    }

    private func handle(_ fd: Int32) {
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        guard let request = readRequest(fd) else {
            close(fd)
            return
        }
        let prefix = "/s/\(token)"
        guard request.path.hasPrefix(prefix) else {
            respond(fd, status: 403, reason: "Forbidden", body: Data(), contentType: "text/plain")
            return
        }
        let remainder = String(request.path.dropFirst(prefix.count))
        let target: URL
        if remainder.isEmpty || remainder == "/" || remainder == "/\(rootPath)" {
            target = baseURL
        } else {
            let encoded = String(remainder.drop(while: { $0 == "/" }))
            guard let url = Self.decodeURL(encoded) else {
                respond(fd, status: 400, reason: "Bad Request", body: Data(), contentType: "text/plain")
                return
            }
            target = url
        }
        guard target.user == nil, target.password == nil, let host = target.host, isAllowed(host) else {
            respond(fd, status: 403, reason: "Forbidden", body: Data(), contentType: "text/plain")
            return
        }
        Task {
            do {
                try await validationCache.validate(host, using: validateHost)
                try await relay(target, method: request.method, range: request.range, requestHost: request.host, to: fd)
            } catch {
                // relay closes its socket; initial host validation owns it until then.
                respond(fd, status: 502, reason: "Bad Gateway", body: Data(), contentType: "text/plain")
            }
        }
    }

    private struct Request {
        let method: String
        let path: String
        let range: String?
        let host: String?
    }

    private func readRequest(_ fd: Int32) -> Request? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            let count = recv(fd, &chunk, chunk.count, 0)
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 { return nil }
            buffer.append(chunk, count: count)
            if buffer.count > 32 * 1024 { return nil }
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                return parse(buffer.subdata(in: 0..<range.lowerBound))
            }
        }
        return nil
    }

    private func parse(_ header: Data) -> Request? {
        guard let text = String(data: header, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        guard method == "GET" || method == "HEAD" else { return nil }
        var range: String?
        var host: String?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name == "range" { range = value }
            else if name == "host" { host = value }
        }
        return Request(method: method, path: String(parts[1]), range: range, host: host)
    }

    private static func validateMediaRange(_ raw: String) throws {
        let value = raw.trimmingCharacters(in: .whitespaces)
        guard value.hasPrefix("bytes="), value.count <= 80 else { throw DirectServiceError("媒体分段范围无效。") }
        let parts = value.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { throw DirectServiceError("媒体分段范围无效。") }
        if parts[0].isEmpty, let suffix = UInt64(parts[1]), suffix > 0 { return }
        guard let start = UInt64(parts[0]), start <= UInt64(Int64.max) else { throw DirectServiceError("媒体分段范围无效。") }
        if !parts[1].isEmpty {
            guard let end = UInt64(parts[1]), end >= start, end <= UInt64(Int64.max) else { throw DirectServiceError("媒体分段范围无效。") }
        }
    }

    private func headerValue(_ target: String) -> String? {
        let lower = target.lowercased()
        return headers.first { $0.key.lowercased() == lower }?.value
    }

    private func mediaRequest(_ url: URL, method: String, range: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(headerValue("User-Agent") ?? "Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        if let referer = headerValue("Referer") { request.setValue(referer, forHTTPHeaderField: "Referer") }
        for (name, value) in headers {
            let lower = name.lowercased()
            if lower.hasPrefix("sec-fetch-") || lower == "origin" || lower == "accept-language" {
                request.setValue(value, forHTTPHeaderField: name)
            }
        }
        if let cookie = headerValue("Cookie"), url.host == baseURL.host { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return request
    }

    private static let prefixSniffLimit = 8192

    /// Buffer only playlists (at most 1 MiB) and an 8 KiB leading prefix for
    /// disguised TS/MP4 responses; forward all remaining media incrementally.
    private func relay(_ url: URL, method: String, range: String?, requestHost: String?, to fd: Int32) async throws {
        if let range { try Self.validateMediaRange(range) }
        let rewriteBase = proxyBasePrefix(forRequestHost: requestHost)
        if method == "GET", range == nil,
           let preloaded = consumeFreshPreloadedPlaylist(for: url),
           preloaded.text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") {
            let sink = MediaProxyClientSink(fd: fd)
            let identity = UUID()
            register(ActiveRelay(cancel: {}, abort: { sink.abort() }), id: identity)
            defer { unregister(identity) }
            do {
                try await writeFilteredPlaylist(
                    preloaded.text,
                    baseURL: preloaded.finalURL,
                    statusCode: 200,
                    rewriteBase: rewriteBase,
                    sink: sink
                )
            } catch {
                try? sink.write(Data("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
            }
            await sink.finish()
            return
        }

        if let hlsPrefetcher, method == "GET", range == nil, hlsPrefetcher.tracks(url) {
            hlsPrefetcher.notifyRequested(url: url)
            var hit = hlsPrefetcher.cachedSegment(for: url)
            if hit == nil {
                hit = await hlsPrefetcher.awaitInFlight(for: url)
            }
            if let hit {
                let sink = MediaProxyClientSink(fd: fd)
                let identity = UUID()
                register(ActiveRelay(cancel: {}, abort: { sink.abort() }), id: identity)
                defer { unregister(identity) }
                var header = "HTTP/1.1 \(hit.statusCode) \(Self.reason(for: hit.statusCode))\r\nConnection: close\r\n"
                header += "Content-Type: \(hit.contentType)\r\n"
                header += "Content-Length: \(hit.body.count)\r\n"
                if let etag = hit.etag { header += "ETag: \(etag)\r\n" }
                if let modified = hit.lastModified { header += "Last-Modified: \(modified)\r\n" }
                header += "\r\n"
                try? sink.write(Data(header.utf8))
                try? sink.write(hit.body)
                await sink.finish()
                return
            }
        }

        let isMP4Target = url.pathExtension.lowercased() == "mp4" || mediaTypeHint?.lowercased() == "mp4"
        if parallelRangeMP4, method == "GET", isMP4Target,
           let parsedBounds = Self.parseByteRange(range),
           await tryParallelMP4Relay(url, startByte: parsedBounds.start, endByte: parsedBounds.end, requestedRange: range, to: fd) {
            return
        }
        let state = RelayState()
        let shouldCaptureForPrefetchCache = (hlsPrefetcher != nil && method == "GET" && range == nil && (hlsPrefetcher?.tracks(url) == true))
        if shouldCaptureForPrefetchCache {
            state.cacheCopy = Data()
        }
        let maxCachedSegmentBytes = hlsPrefetcher?.maxSingleSegmentBytes ?? (12 * 1024 * 1024)
        let sink = MediaProxyClientSink(fd: fd)
        let hint = mediaTypeHint?.lowercased()
        let transfer = MediaProxyTransfer(validateHost: { [validationCache, validateHost] host in
            try await validationCache.validate(host, using: validateHost)
        },
            requestForURL: { [self] in mediaRequest($0, method: method, range: range) },
            onResponse: { response in
                state.response = response
                let type = response.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
                let ctLower = type.lowercased()
                state.playlist = method != "HEAD" && (response.url?.pathExtension.lowercased() == "m3u8" || ctLower.contains("mpegurl"))
                if state.playlist {
                    state.cacheCopy = nil
                    guard response.expectedContentLength <= 1024 * 1024 else { throw DirectServiceError("播放列表过大。") }
                } else {
                    if response.statusCode != 200 || response.expectedContentLength > Int64(maxCachedSegmentBytes) {
                        state.cacheCopy = nil
                    }
                    let shouldSniff = method == "GET" && range == nil && (200...299).contains(response.statusCode)
                        && (ctLower.hasPrefix("image/") || ctLower.contains("octet-stream") || ctLower.contains("mp2t"))
                    if shouldSniff {
                        state.sniffingPrefix = true
                    } else {
                        let overrideCT = (hint == "mp4" && ctLower.contains("octet-stream")) ? "video/mp4" : nil
                        state.effectiveContentType = overrideCT ?? type
                        state.headersSent = true
                        try sink.write(Self.buildResponseHeader(response, contentTypeOverride: overrideCT))
                    }
                }
            }, onData: { data in
                if state.playlist {
                    guard state.data.count + data.count <= 1024 * 1024 else { throw DirectServiceError("播放列表过大。") }
                    state.data.append(data)
                } else if state.sniffingPrefix {
                    state.data.append(data)
                    if let offset = MPEGTSPrefixStripper.stripOffset(in: state.data),
                       let response = state.response {
                        try Self.flushSniffedPrefix(response: response, state: state, sink: sink, hint: hint, forcedOffset: offset)
                    } else if state.data.count >= 12,
                              !MPEGTSPrefixStripper.hasImageMagicPrefix(state.data),
                              let response = state.response {
                        try Self.flushSniffedPrefix(response: response, state: state, sink: sink, hint: hint)
                    } else if state.data.count >= Self.prefixSniffLimit,
                              let response = state.response {
                        try Self.flushSniffedPrefix(response: response, state: state, sink: sink, hint: hint)
                    }
                } else if method != "HEAD" {
                    if let existing = state.cacheCopy {
                        if existing.count + data.count <= maxCachedSegmentBytes {
                            state.cacheCopy?.append(data)
                        } else {
                            state.cacheCopy = nil
                        }
                    }
                    try sink.write(data)
                }
            })
        sink.setBackpressureHandlers(
            onHighWater: { [weak transfer] in transfer?.suspendReading() },
            onLowWater: { [weak transfer] in transfer?.resumeReading() },
            onDisconnect: { [weak transfer] in transfer?.cancel() }
        )
        let identity = UUID()
        register(ActiveRelay(cancel: { transfer.cancel() }, abort: { sink.abort() }), id: identity)
        defer { unregister(identity) }
        do {
            try await transfer.run(on: httpClient, request: mediaRequest(url, method: method, range: range))
            if !state.playlist, state.sniffingPrefix, !state.headersSent, let response = state.response {
                try Self.flushSniffedPrefix(response: response, state: state, sink: sink, hint: hint)
            }
            if !state.playlist, let response = state.response, response.statusCode == 200,
               let body = state.cacheCopy, !body.isEmpty,
               let prefetcher = hlsPrefetcher {
                let ct = state.effectiveContentType ?? response.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
                prefetcher.storeCompleted(
                    HLSSegmentPrefetcher.CachedSegment(
                        statusCode: 200,
                        contentType: ct,
                        body: body,
                        etag: response.value(forHTTPHeaderField: "ETag"),
                        lastModified: response.value(forHTTPHeaderField: "Last-Modified")
                    ),
                    for: url
                )
            }
            if state.playlist, let response = state.response {
                let text = try HLSManifestDecoder.text(state.data)
                guard text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") else {
                    throw DirectServiceError("源站没有返回有效播放列表。")
                }
                let finalBase = response.url ?? url
                try await writeFilteredPlaylist(
                    text,
                    baseURL: finalBase,
                    statusCode: response.statusCode,
                    rewriteBase: rewriteBase,
                    sink: sink
                )
            }
        } catch {
            if !state.headersSent {
                try? sink.write(Data("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
            }
        }
        await sink.finish()
    }

    private func writeFilteredPlaylist(
        _ text: String,
        baseURL: URL,
        statusCode: Int,
        rewriteBase: String,
        sink: MediaProxyClientSink
    ) async throws {
        let filtered = await HLSManifestFilter.filter(
            text,
            baseURL: baseURL,
            mode: hlsAdFilteringMode
        ) { [self] segmentURL in
            await self.probeSegmentPrefix(segmentURL)
        }
        if filtered.removedSegments > 0 {
            adCountLock.withLock { totalAdsRemoved += filtered.removedSegments }
            onAdsRemoved?(filtered.removedSegments)
        }
        let isVOD = text.contains("#EXT-X-ENDLIST") || text.contains("#EXT-X-PLAYLIST-TYPE:VOD")
        let segmentsToPrefetch = isVOD ? Self.extractMediaSegmentURLs(from: filtered.playlist, baseURL: baseURL) : []
        if !segmentsToPrefetch.isEmpty {
            hlsPrefetcher?.registerPlaylistSegments(segmentsToPrefetch)
        }
        let rewritten = HLSPlaylistRewriter.rewrite(filtered.playlist, baseURL: baseURL) { [self] in proxyURL(for: $0, basePrefix: rewriteBase) }
        // respond closes the descriptor itself; write here to retain one owner.
        let body = Data(rewritten.utf8)
        let header = "HTTP/1.1 \(statusCode) \(Self.reason(for: statusCode))\r\nContent-Type: application/vnd.apple.mpegurl\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        try sink.write(Data(header.utf8) + body)
    }

    private func consumeFreshPreloadedPlaylist(for url: URL, now: Date = .now) -> PreloadedHLSPlaylist? {
        preloadedLock.withLock {
            guard let entry = preloadedPlaylists.removeValue(forKey: url) else { return nil }
            guard now.timeIntervalSince(entry.fetchedAt) <= 30 else { return nil }
            return entry
        }
    }

    private static func extractMediaSegmentURLs(from playlist: String, baseURL: URL) -> [URL] {
        guard !playlist.contains("#EXT-X-STREAM-INF"),
              !playlist.contains("#EXT-X-BYTERANGE"),
              playlist.contains("#EXTINF") else { return [] }
        var urls: [URL] = []
        for rawLine in playlist.components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"),
                  let url = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL,
                  ["http", "https"].contains(url.scheme ?? "") else { continue }
            urls.append(url)
        }
        return urls
    }

    private func fetchHLSSegmentForPrefetch(_ segmentURL: URL) async -> HLSSegmentPrefetcher.CachedSegment? {
        guard let host = segmentURL.host else { return nil }
        do {
            try await validationCache.validate(host, using: validateHost)
        } catch { return nil }
        let limit = hlsPrefetcher?.maxSingleSegmentBytes ?? (12 * 1024 * 1024)
        let collector = BoundedSegmentCollector(limit: limit)
        let headerBox = ProbeHeaderCollector()
        let transfer = MediaProxyTransfer(
            validateHost: { [validationCache, validateHost] h in
                try await validationCache.validate(h, using: validateHost)
            },
            requestForURL: { [self] u in
                var req = mediaRequest(u, method: "GET", range: nil)
                req.timeoutInterval = 10
                return req
            },
            onResponse: { response in
                headerBox.set(response)
                guard response.statusCode == 200 else { throw CancellationError() }
                let ctLower = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                guard !ctLower.contains("mpegurl"),
                      response.expectedContentLength <= Int64(limit) else {
                    throw CancellationError()
                }
            },
            onData: { data in
                guard collector.append(data) else { throw CancellationError() }
            }
        )
        do {
            var req = mediaRequest(segmentURL, method: "GET", range: nil)
            req.timeoutInterval = 10
            try await transfer.run(on: httpClient, request: req)
        } catch {
            return nil
        }
        guard let response = headerBox.get(), response.statusCode == 200 else { return nil }
        let rawData = collector.snapshot()
        guard !rawData.isEmpty else { return nil }
        let rawCT = response.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
        let ctLower = rawCT.lowercased()
        let hint = mediaTypeHint?.lowercased()
        let finalData: Data
        let effectiveCT: String
        if let tsOffset = MPEGTSPrefixStripper.stripOffset(in: rawData), tsOffset > 0 {
            finalData = Data(rawData.dropFirst(tsOffset))
            effectiveCT = "video/mp2t"
        } else {
            finalData = rawData
            if (MPEGTSPrefixStripper.isMP4Prefix(rawData) || hint == "mp4") && ctLower.contains("octet-stream") {
                effectiveCT = "video/mp4"
            } else {
                effectiveCT = rawCT
            }
        }
        return HLSSegmentPrefetcher.CachedSegment(
            statusCode: 200,
            contentType: effectiveCT,
            body: finalData,
            etag: response.value(forHTTPHeaderField: "ETag"),
            lastModified: response.value(forHTTPHeaderField: "Last-Modified")
        )
    }

    private func probeSegmentPrefix(_ segmentURL: URL) async -> Data? {
        guard let host = segmentURL.host else { return nil }
        do {
            try await validationCache.validate(host, using: validateHost)
        } catch { return nil }
        let collector = ProbeCollector()
        let transfer = MediaProxyTransfer(
            validateHost: { [validationCache, validateHost] h in
                try await validationCache.validate(h, using: validateHost)
            },
            requestForURL: { [self] u in
                var req = mediaRequest(u, method: "GET", range: "bytes=0-8191")
                req.timeoutInterval = 2.0
                return req
            },
            onResponse: { response in
                guard (200...299).contains(response.statusCode) else { throw DirectServiceError("探针状态无效") }
            },
            onData: { data in
                let shouldCancel = collector.append(data, limit: 8192)
                if shouldCancel { throw CancellationError() }
            }
        )
        var initialRequest = mediaRequest(segmentURL, method: "GET", range: "bytes=0-8191")
        initialRequest.timeoutInterval = 2.0
        let request = initialRequest
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [httpClient] in
                try? await transfer.run(on: httpClient, request: request)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                transfer.cancel()
            }
            await group.next()
            group.cancelAll()
        }
        let captured = collector.snapshot()
        return captured.isEmpty ? nil : captured
    }

    private static func parseByteRange(_ raw: String?) -> (start: Int64, end: Int64?)? {
        guard let raw else { return (0, nil) }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("bytes=") else { return nil }
        let parts = trimmed.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let start = Int64(parts[0]), start >= 0 else { return nil }
        if parts[1].isEmpty {
            return (start, nil)
        }
        guard let end = Int64(parts[1]), end >= start else { return nil }
        return (start, end)
    }

    private func tryParallelMP4Relay(_ url: URL, startByte: Int64, endByte: Int64?, requestedRange: String?, to fd: Int32) async -> Bool {
        let headInfo: MP4RangeCache.HeadInfo
        if let cached = mp4RangeCache?.cachedHeadInfo(for: url) {
            guard cached.acceptRanges, cached.totalLength >= ParallelRangeTransfer.minimumEligibleLength else {
                return false
            }
            headInfo = cached
        } else {
            let headerCollector = ProbeHeaderCollector()
            let headTransfer = MediaProxyTransfer(
                validateHost: { [validationCache, validateHost] h in
                    try await validationCache.validate(h, using: validateHost)
                },
                requestForURL: { [self] u in mediaRequest(u, method: "HEAD", range: nil) },
                onResponse: { response in headerCollector.set(response) },
                onData: { _ in }
            )
            let negativeHead = MP4RangeCache.HeadInfo(
                totalLength: 0,
                acceptRanges: false,
                contentType: "",
                etag: nil,
                lastModified: nil
            )
            do {
                try await headTransfer.run(on: httpClient, request: mediaRequest(url, method: "HEAD", range: nil))
            } catch {
                mp4RangeCache?.storeHeadInfo(negativeHead, for: url)
                return false
            }
            guard let head = headerCollector.get(),
                  (200...299).contains(head.statusCode),
                  head.expectedContentLength >= ParallelRangeTransfer.minimumEligibleLength else {
                mp4RangeCache?.storeHeadInfo(negativeHead, for: url)
                return false
            }
            let acceptRanges = (head.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased()
            guard acceptRanges.contains("bytes") else {
                mp4RangeCache?.storeHeadInfo(negativeHead, for: url)
                return false
            }
            let rawCT = head.value(forHTTPHeaderField: "Content-Type")
            let effectiveCT = (mediaTypeHint?.lowercased() == "mp4" && (rawCT?.lowercased().contains("octet-stream") ?? true))
                ? "video/mp4"
                : (rawCT ?? "video/mp4")
            let fresh = MP4RangeCache.HeadInfo(
                totalLength: head.expectedContentLength,
                acceptRanges: true,
                contentType: effectiveCT,
                etag: head.value(forHTTPHeaderField: "ETag"),
                lastModified: head.value(forHTTPHeaderField: "Last-Modified")
            )
            mp4RangeCache?.storeHeadInfo(fresh, for: url)
            headInfo = fresh
        }

        let totalLength = headInfo.totalLength
        guard startByte < totalLength else { return false }
        let effectiveEnd = min(endByte ?? (totalLength - 1), totalLength - 1)
        guard effectiveEnd >= startByte else { return false }
        let remaining = effectiveEnd - startByte + 1

        let chunkFetcher: @Sendable (Int64, Int64) async throws -> Data = { [self] s, e in
            let expectedLength = Int(e - s + 1)
            let chunkData = BoundedSegmentCollector(limit: expectedLength)
            let chunkTransfer = MediaProxyTransfer(
                validateHost: { [validationCache, validateHost] h in
                    try await validationCache.validate(h, using: validateHost)
                },
                requestForURL: { [self] u in mediaRequest(u, method: "GET", range: "bytes=\(s)-\(e)") },
                onResponse: { resp in
                    let allowsFull200 = (s == 0 && e == totalLength - 1)
                    guard resp.statusCode == 206 || (resp.statusCode == 200 && allowsFull200) else {
                        throw DirectServiceError("Range 请求失败 \(resp.statusCode)")
                    }
                },
                onData: { d in
                    guard chunkData.append(d) else {
                        throw DirectServiceError("Range 分块超出预期长度")
                    }
                }
            )
            try await chunkTransfer.run(on: httpClient, request: mediaRequest(url, method: "GET", range: "bytes=\(s)-\(e)"))
            let snapshot = chunkData.snapshot()
            guard snapshot.count == expectedLength else {
                throw DirectServiceError("Range 分块数据不完整")
            }
            return snapshot
        }

        let status = requestedRange == nil ? 200 : 206
        var header = "HTTP/1.1 \(status) \(Self.reason(for: status))\r\nConnection: close\r\n"
        header += "Content-Type: \(headInfo.contentType)\r\n"
        header += "Content-Length: \(remaining)\r\n"
        header += "Accept-Ranges: bytes\r\n"
        if status == 206 {
            header += "Content-Range: bytes \(startByte)-\(effectiveEnd)/\(totalLength)\r\n"
        }
        if let etag = headInfo.etag { header += "ETag: \(etag)\r\n" }
        if let modified = headInfo.lastModified { header += "Last-Modified: \(modified)\r\n" }
        header += "\r\n"

        if remaining < ParallelRangeTransfer.minimumEligibleLength {
            guard let cachedData = mp4RangeCache?.readCachedRange(url: url, startByte: startByte, endByte: effectiveEnd) else {
                return false
            }
            let sink = MediaProxyClientSink(fd: fd)
            let identity = UUID()
            register(ActiveRelay(cancel: {}, abort: { sink.abort() }), id: identity)
            defer { unregister(identity) }
            try? sink.write(Data(header.utf8))
            try? sink.write(cachedData)
            mp4RangeCache?.prefetchAhead(url: url, afterByte: effectiveEnd, totalLength: totalLength, fetcher: chunkFetcher)
            await sink.finish()
            return true
        }

        let sink = MediaProxyClientSink(fd: fd)
        let parallel = ParallelRangeTransfer(maxConcurrency: 4)
        sink.setBackpressureHandlers(
            onHighWater: { [weak parallel] in parallel?.suspendReading() },
            onLowWater: { [weak parallel] in parallel?.resumeReading() },
            onDisconnect: { [weak parallel] in parallel?.cancel() }
        )

        let identity = UUID()
        register(ActiveRelay(cancel: { parallel.cancel() }, abort: { sink.abort() }), id: identity)
        defer { unregister(identity) }

        do {
            try sink.write(Data(header.utf8))
            let cache = mp4RangeCache
            try await parallel.stream(startByte: startByte, endByte: effectiveEnd) { s, e in
                if let cache {
                    return try await cache.fetchSubrange(url: url, startByte: s, endByte: e, totalLength: totalLength, fetcher: chunkFetcher)
                } else {
                    return try await chunkFetcher(s, e)
                }
            } onData: { data in
                try sink.write(data)
            }
            mp4RangeCache?.prefetchAhead(url: url, afterByte: effectiveEnd, totalLength: totalLength, fetcher: chunkFetcher)
        } catch {
            // Stream closed or aborted cleanly by sink.
        }
        await sink.finish()
        return true
    }

    private final class BoundedSegmentCollector: @unchecked Sendable {
        private let lock = NSLock()
        private let limit: Int
        private var data = Data()
        init(limit: Int) { self.limit = limit }
        func append(_ chunk: Data) -> Bool {
            lock.withLock {
                guard data.count + chunk.count <= limit else { return false }
                data.append(chunk)
                return true
            }
        }
        func snapshot() -> Data { lock.withLock { data } }
    }

    private final class ProbeCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func append(_ chunk: Data, limit: Int) -> Bool {
            lock.withLock {
                let remaining = max(0, limit - data.count)
                if remaining > 0 { data.append(chunk.prefix(remaining)) }
                return data.count >= limit
            }
        }
        func snapshot() -> Data { lock.withLock { data } }
    }

    private final class ProbeHeaderCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var response: HTTPURLResponse?
        func set(_ value: HTTPURLResponse) { lock.withLock { response = value } }
        func get() -> HTTPURLResponse? { lock.withLock { response } }
    }

    // Response/data callbacks are serialized by MediaProxyTransfer. Completion is
    // awaited before reading the final playlist; no buffers are shared across requests.
    /// Per-connection non-blocking writer with high/low-water backpressure.
    /// URLSession's delegate queue is shared across transfers, so slow or paused
    /// client sockets enqueue bounded chunks here and suspend upstream reads
    /// instead of blocking the shared delegate or aborting on SO_SNDTIMEO.
    private final class MediaProxyClientSink: @unchecked Sendable {
        private enum SendResult {
            case wrote(Int)
            case wouldBlock
            case failed
        }

        private let fd: Int32
        private let queue = DispatchQueue(label: "Doki.media-proxy.client")
        private let lock = NSLock()
        private let writeSource: any DispatchSourceWrite
        private var chunks: [Data] = []
        private var headOffset = 0
        private var pendingBytes = 0
        private var failed = false
        private var aborted = false
        private var finishing = false
        private var closed = false
        private var sourceResumed = false
        private var sourceCancelled = false
        private var finishContinuation: CheckedContinuation<Void, Never>?
        private var onHighWater: (@Sendable () -> Void)?
        private var onLowWater: (@Sendable () -> Void)?
        private var onDisconnect: (@Sendable () -> Void)?
        private var isHighWater = false
        private let highWaterMark = 2 * 1024 * 1024
        private let lowWaterMark = 512 * 1024

        init(fd: Int32) {
            self.fd = fd
            let flags = fcntl(fd, F_GETFL, 0)
            if flags >= 0 {
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            }
            let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
            self.writeSource = source
            source.setEventHandler { [weak self] in
                self?.drain()
            }
            source.setCancelHandler {
                close(fd)
            }
        }

        deinit {
            lock.lock()
            let needsCancel = !sourceCancelled
            if needsCancel {
                sourceCancelled = true
                closed = true
                if !sourceResumed {
                    sourceResumed = true
                    writeSource.resume()
                }
            }
            lock.unlock()
            if needsCancel {
                writeSource.cancel()
            }
        }

        func setBackpressureHandlers(
            onHighWater: @escaping @Sendable () -> Void,
            onLowWater: @escaping @Sendable () -> Void,
            onDisconnect: @escaping @Sendable () -> Void
        ) {
            lock.lock()
            self.onHighWater = onHighWater
            self.onLowWater = onLowWater
            self.onDisconnect = onDisconnect
            lock.unlock()
        }

        func write(_ data: Data) throws {
            guard !data.isEmpty else { return }
            var triggerHighWater: (@Sendable () -> Void)?
            lock.lock()
            if closed || failed || aborted || finishing {
                lock.unlock()
                throw CancellationError()
            }
            chunks.append(data)
            pendingBytes += data.count
            if !isHighWater, pendingBytes >= highWaterMark {
                isHighWater = true
                triggerHighWater = onHighWater
            }
            resumeSourceLocked()
            lock.unlock()
            triggerHighWater?()
        }

        func abort() {
            lock.lock()
            aborted = true
            clearPendingLocked()
            cancelSourceLocked()
            let completion = finishContinuation
            finishContinuation = nil
            lock.unlock()
            completion?.resume()
        }

        /// Drain queued writes and close the connection exactly once.
        func finish() async {
            await withCheckedContinuation { continuation in
                lock.lock()
                if sourceCancelled || aborted || failed || (chunks.isEmpty && !sourceResumed) {
                    finishing = true
                    cancelSourceLocked()
                    lock.unlock()
                    continuation.resume()
                    return
                }
                finishing = true
                finishContinuation = continuation
                resumeSourceLocked()
                lock.unlock()
            }
        }

        private func drain() {
            var triggerLowWater: (@Sendable () -> Void)?
            while true {
                lock.lock()
                if closed || failed || aborted {
                    clearPendingLocked()
                    cancelSourceLocked()
                    let completion = finishContinuation
                    finishContinuation = nil
                    lock.unlock()
                    triggerLowWater?()
                    completion?.resume()
                    return
                }
                guard !chunks.isEmpty else {
                    if isHighWater {
                        isHighWater = false
                        triggerLowWater = onLowWater
                    }
                    if finishing {
                        cancelSourceLocked()
                        let completion = finishContinuation
                        finishContinuation = nil
                        lock.unlock()
                        triggerLowWater?()
                        completion?.resume()
                    } else {
                        suspendSourceLocked()
                        lock.unlock()
                        triggerLowWater?()
                    }
                    return
                }
                let currentChunk = chunks[0]
                let offset = headOffset
                lock.unlock()

                switch Self.sendChunk(currentChunk, from: offset, to: fd) {
                case .wrote(let count):
                    lock.lock()
                    if closed || failed || aborted || chunks.isEmpty {
                        clearPendingLocked()
                        cancelSourceLocked()
                        let completion = finishContinuation
                        finishContinuation = nil
                        lock.unlock()
                        triggerLowWater?()
                        completion?.resume()
                        return
                    }
                    headOffset += count
                    pendingBytes = max(0, pendingBytes - count)
                    if headOffset >= chunks[0].count {
                        chunks.removeFirst()
                        headOffset = 0
                    }
                    if isHighWater, pendingBytes <= lowWaterMark {
                        isHighWater = false
                        triggerLowWater = onLowWater
                    }
                    lock.unlock()
                    if let callback = triggerLowWater {
                        callback()
                        triggerLowWater = nil
                    }
                case .wouldBlock:
                    if let callback = triggerLowWater {
                        callback()
                    }
                    return
                case .failed:
                    lock.lock()
                    failed = true
                    clearPendingLocked()
                    cancelSourceLocked()
                    let disconnectCallback = onDisconnect
                    let completion = finishContinuation
                    finishContinuation = nil
                    lock.unlock()
                    triggerLowWater?()
                    disconnectCallback?()
                    completion?.resume()
                    return
                }
            }
        }

        private func resumeSourceLocked() {
            guard !sourceCancelled, !sourceResumed else { return }
            sourceResumed = true
            writeSource.resume()
        }

        private func suspendSourceLocked() {
            guard !sourceCancelled, sourceResumed else { return }
            sourceResumed = false
            writeSource.suspend()
        }

        private func cancelSourceLocked() {
            guard !sourceCancelled else { return }
            sourceCancelled = true
            closed = true
            if !sourceResumed {
                sourceResumed = true
                writeSource.resume()
            }
            writeSource.cancel()
        }

        private func clearPendingLocked() {
            chunks.removeAll()
            headOffset = 0
            pendingBytes = 0
            isHighWater = false
        }

        private static func sendChunk(_ data: Data, from offset: Int, to fd: Int32) -> SendResult {
            let remaining = data.count - offset
            guard remaining > 0 else { return .wrote(0) }
            return data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return .wrote(remaining) }
                while true {
                    let count = send(fd, base.advanced(by: offset), remaining, 0)
                    if count > 0 { return .wrote(count) }
                    if count == 0 { return .failed }
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK { return .wouldBlock }
                    return .failed
                }
            }
        }
    }

    private static func buildResponseHeader(
        _ response: HTTPURLResponse,
        contentTypeOverride: String? = nil,
        stripPrefixBytes: Int = 0
    ) -> Data {
        var header = "HTTP/1.1 \(response.statusCode) \(Self.reason(for: response.statusCode))\r\nConnection: close\r\n"
        for name in ["Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "ETag", "Last-Modified"] {
            if name == "Content-Type", let contentTypeOverride {
                header += "Content-Type: \(contentTypeOverride)\r\n"
            } else if name == "Content-Length", stripPrefixBytes > 0,
                      let raw = response.value(forHTTPHeaderField: name),
                      let length = Int64(raw.trimmingCharacters(in: .whitespaces)),
                      length >= Int64(stripPrefixBytes) {
                header += "Content-Length: \(length - Int64(stripPrefixBytes))\r\n"
            } else if let value = response.value(forHTTPHeaderField: name) {
                header += "\(name): \(value)\r\n"
            }
        }
        if let contentTypeOverride, response.value(forHTTPHeaderField: "Content-Type") == nil {
            header += "Content-Type: \(contentTypeOverride)\r\n"
        }
        return Data((header + "\r\n").utf8)
    }

    private static func flushSniffedPrefix(
        response: HTTPURLResponse,
        state: RelayState,
        sink: MediaProxyClientSink,
        hint: String?,
        forcedOffset: Int? = nil
    ) throws {
        let ctLower = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let tsOffset = forcedOffset ?? MPEGTSPrefixStripper.stripOffset(in: state.data)
        let overrideCT: String?
        let bodyChunk: Data
        if let tsOffset, tsOffset > 0 {
            overrideCT = "video/mp2t"
            bodyChunk = Data(state.data.dropFirst(tsOffset))
        } else {
            if (MPEGTSPrefixStripper.isMP4Prefix(state.data) || hint == "mp4") && ctLower.contains("octet-stream") {
                overrideCT = "video/mp4"
            } else {
                overrideCT = nil
            }
            bodyChunk = state.data
        }
        let header = buildResponseHeader(
            response,
            contentTypeOverride: overrideCT,
            stripPrefixBytes: (tsOffset ?? 0) > 0 ? (tsOffset ?? 0) : 0
        )
        state.sniffingPrefix = false
        state.headersSent = true
        state.effectiveContentType = overrideCT ?? response.value(forHTTPHeaderField: "Content-Type")
        if state.cacheCopy != nil {
            state.cacheCopy = bodyChunk
        }
        state.data.removeAll(keepingCapacity: false)
        try sink.write(header)
        if !bodyChunk.isEmpty {
            try sink.write(bodyChunk)
        }
    }

    private final class RelayState: @unchecked Sendable {
        var response: HTTPURLResponse?
        var playlist = false
        var sniffingPrefix = false
        var headersSent = false
        var effectiveContentType: String?
        var cacheCopy: Data?
        var data = Data()
    }
    private func register(_ relay: ActiveRelay, id: UUID) {
        transferLock.lock(); activeRelays[id] = relay; transferLock.unlock()
        if isStopped {
            relay.cancel()
            relay.abort()
        }
    }
    private func unregister(_ id: UUID) {
        transferLock.lock(); activeRelays.removeValue(forKey: id); transferLock.unlock()
    }

    private func isAllowed(_ host: String) -> Bool {
        hostLock.lock(); defer { hostLock.unlock() }
        return allowedHosts.contains(host)
    }

    private func proxyBasePrefix(forRequestHost requestHost: String?) -> String {
        if let rawHost = requestHost?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           rawHost == "127.0.0.1:\(listenPort)" || rawHost == "localhost:\(listenPort)" || rawHost == "127.0.0.1" || rawHost == "localhost" {
            return loopbackURL.deletingLastPathComponent().absoluteString
        }
        return localURL.deletingLastPathComponent().absoluteString
    }

    private func proxyURL(for url: URL, basePrefix: String) -> URL? {
        guard ["http", "https"].contains(url.scheme ?? ""), let host = url.host else { return nil }
        hostLock.lock(); allowedHosts.insert(host); hostLock.unlock()
        let encoded = Self.encodeURL(url)
        return URL(string: basePrefix + encoded)
    }

    private func respond(
        _ fd: Int32,
        status: Int,
        reason: String,
        body: Data,
        contentType: String,
        extra: [String: String] = [:],
        headOnly: Bool = false,
        representationLength: Int64? = nil
    ) {
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(representationLength ?? Int64(body.count))\r\n"
        for (name, value) in extra { header += "\(name): \(value)\r\n" }
        header += "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        if !headOnly { payload.append(body) }
        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let sent = send(fd, base.advanced(by: offset), raw.count - offset, 0)
                if sent < 0 && errno == EINTR { continue }
                if sent <= 0 { break }
                offset += sent
            }
        }
        close(fd)
    }

    private static func encodeURL(_ url: URL) -> String {
        Data(url.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func decodeURL(_ value: String) -> URL? {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        guard let data = Data(base64Encoded: base64), let text = String(data: data, encoding: .utf8) else { return nil }
        return URL(string: text)
    }

    private static func reason(for status: Int) -> String {
        switch status {
        case 200: "OK"
        case 206: "Partial Content"
        case 301: "Moved Permanently"
        case 302: "Found"
        case 304: "Not Modified"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 416: "Range Not Satisfiable"
        case 429: "Too Many Requests"
        case 500: "Internal Server Error"
        case 502: "Bad Gateway"
        case 503: "Service Unavailable"
        default: "Response"
        }
    }
}

public enum HLSPlaylistRewriter {
    public static func rewrite(_ playlist: String, baseURL: URL, makeProxyURL: (URL) -> URL?) -> String {
        let lines = playlist.components(separatedBy: "\n")
        var output: [String] = []
        output.reserveCapacity(lines.count)
        for rawLine in lines {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            if line.isEmpty {
                output.append(line)
                continue
            }
            if line.hasPrefix("#") {
                if isKnownURITag(line) {
                    output.append(rewriteURIAttribute(line, baseURL: baseURL, makeProxyURL: makeProxyURL))
                } else {
                    output.append(line)
                }
            } else if let url = URL(string: line.trimmingCharacters(in: .whitespaces), relativeTo: baseURL)?.absoluteURL,
                      ["http", "https"].contains(url.scheme ?? ""),
                      let proxied = makeProxyURL(url) {
                output.append(proxied.absoluteString)
            } else {
                output.append(line)
            }
        }
        return output.joined(separator: "\n")
    }

    private static func rewriteURIAttribute(_ line: String, baseURL: URL, makeProxyURL: (URL) -> URL?) -> String {
        guard line.contains("URI="), let regex = uriRegex else { return line }
        let range = NSRange(line.startIndex..., in: line)
        var result = line
        for match in regex.matches(in: line, range: range).reversed() {
            guard let valueRange = Range(match.range(at: 1), in: line),
                  let wholeRange = Range(match.range, in: result) else { continue }
            let value = String(line[valueRange])
            guard let url = URL(string: value, relativeTo: baseURL)?.absoluteURL,
                  ["http", "https"].contains(url.scheme ?? ""),
                  let proxied = makeProxyURL(url) else { continue }
            result.replaceSubrange(wholeRange, with: "URI=\"\(proxied.absoluteString)\"")
        }
        return result
    }

    private static func isKnownURITag(_ line: String) -> Bool {
        ["#EXT-X-KEY:", "#EXT-X-SESSION-KEY:", "#EXT-X-MAP:", "#EXT-X-MEDIA:",
         "#EXT-X-I-FRAME-STREAM-INF:", "#EXT-X-PART:", "#EXT-X-PRELOAD-HINT:"]
            .contains { line.hasPrefix($0) }
    }

    private static let uriRegex = try? NSRegularExpression(pattern: #"URI="([^"]+)""#)
}


/// Caches successful and failed DNS/public-host checks for a short time. The
/// old proxy resolved and validated every segment request, which added a
/// blocking DNS lookup to every HLS segment. Redirects and newly discovered
/// hosts still go through the real validator; only repeated checks for the
/// same host are coalesced.
private final class HostValidationCache: @unchecked Sendable {
    private struct Entry {
        let expiresAt: Date
        let failure: String?
    }

    private let stateQueue = DispatchQueue(label: "Doki.media-proxy.host-validation")
    private var entries: [String: Entry] = [:]
    private var inFlight: [String: Task<Void, any Error>] = [:]

    func validate(_ host: String, using validate: @escaping @Sendable (String) async throws -> Void) async throws {
        let now = Date()
        let cached = stateQueue.sync { entries[host] }
        if let cached, cached.expiresAt > now {
            if let failure = cached.failure { throw DirectServiceError(failure) }
            return
        }
        // First segment of a new host can arrive several at a time. Share one
        // validation task instead of running getaddrinfo for each request.
        let task: Task<Void, any Error> = stateQueue.sync {
            if let existing = inFlight[host] { return existing }
            let started = Task { try await validate(host) }
            inFlight[host] = started
            return started
        }
        do {
            try await task.value
            stateQueue.sync {
                inFlight.removeValue(forKey: host)
                entries[host] = Entry(expiresAt: now.addingTimeInterval(300), failure: nil)
            }
        } catch {
            let message = (error as? any LocalizedError)?.errorDescription ?? "已阻止访问该媒体地址。"
            stateQueue.sync {
                inFlight.removeValue(forKey: host)
                entries[host] = Entry(expiresAt: now.addingTimeInterval(15), failure: message)
            }
            throw error
        }
    }
}
